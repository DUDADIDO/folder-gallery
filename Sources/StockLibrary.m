#import "StockLibrary.h"
#import <dlfcn.h>
#import <objc/message.h>

typedef struct { NSUInteger dataSourceIdentifier; NSInteger section; NSInteger item; NSInteger subitem; } PXSimpleIndexPath;

@implementation StockSection
@end

@implementation StockLibrary

static id managerFor(NSInteger level) {
    static NSMutableDictionary *managers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/PhotosUICore.framework/PhotosUICore", RTLD_NOW);
        managers = [NSMutableDictionary dictionary];
    });
    id existing = managers[@(level)];
    if (existing) return existing;
    Class configClass = NSClassFromString(@"PXCuratedLibraryAssetsDataSourceManagerConfiguration");
    Class managerClass = NSClassFromString(@"PXCuratedLibraryAssetsDataSourceManager");
    if (!configClass || !managerClass) return nil;
    id config = ((id (*)(id, SEL, id, BOOL))objc_msgSend)(configClass, NSSelectorFromString(@"configurationWithPhotoLibrary:enableDays:"), [PHPhotoLibrary sharedPhotoLibrary], NO);
    (void)managerClass;
    // 순정 구성이 단계마다 만들어 둔 자료 매니저 (해·달·날·전체)
    id levelConfig = ((id (*)(id, SEL, long))objc_msgSend)(config, NSSelectorFromString(@"configurationForZoomLevel:"), level);
    id manager = [levelConfig valueForKey:@"assetsDataSourceManager"];
    if (manager) managers[@(level)] = manager;
    return manager;
}

+ (NSString *)probe:(NSInteger)zoomLevel {
    __block NSString *result = @"";
    dispatch_sync(dispatch_get_main_queue(), ^{
        id manager = managerFor(zoomLevel);
        id ds = [manager valueForKey:@"dataSource"];
        NSInteger sections = ds ? ((NSInteger (*)(id, SEL))objc_msgSend)(ds, @selector(numberOfSections)) : -1;
        result = [NSString stringWithFormat:@"manager=%@ ds=%@ sections=%ld", NSStringFromClass([manager class]), NSStringFromClass([ds class]), (long)sections];
    });
    return result;
}

+ (NSArray<StockSection *> *)sectionsForZoomLevel:(NSInteger)zoomLevel timeout:(NSTimeInterval)timeout {
    __block id ds = nil;
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while ([until timeIntervalSinceNow] > 0) {
        dispatch_sync(dispatch_get_main_queue(), ^{
            id manager = managerFor(zoomLevel);
            if ([manager respondsToSelector:@selector(forceAccurateAllSectionsIfNeeded)]) ((BOOL (*)(id, SEL))objc_msgSend)(manager, @selector(forceAccurateAllSectionsIfNeeded));
            if ([manager respondsToSelector:@selector(startBackgroundFetchIfNeeded)]) ((void (*)(id, SEL))objc_msgSend)(manager, @selector(startBackgroundFetchIfNeeded));
            id candidate = [manager valueForKey:@"dataSource"];
            NSInteger n = candidate ? ((NSInteger (*)(id, SEL))objc_msgSend)(candidate, @selector(numberOfSections)) : 0;
            // 섹션 안 항목까지 다 받아졌을 때 (뒤에서 받는 중이면 기다림)
            BOOL fetching = [[manager valueForKey:@"isBackgroundFetching"] boolValue];
            BOOL accurate = candidate && [candidate respondsToSelector:@selector(areAllSectionsConsideredAccurate)] ? ((BOOL (*)(id, SEL))objc_msgSend)(candidate, @selector(areAllSectionsConsideredAccurate)) : YES;
            if (n > 0 && !fetching && accurate) ds = candidate;
        });
        if (ds) break;
        [NSThread sleepForTimeInterval:0.1];
    }
    if (!ds) return nil;
    __block NSInteger sections = ((NSInteger (*)(id, SEL))objc_msgSend)(ds, @selector(numberOfSections));
    dispatch_sync(dispatch_get_main_queue(), ^{
        id manager = managerFor(zoomLevel);
        SEL forceSel = NSSelectorFromString(@"forceAccurateSection:andSectionsBeforeAndAfter:");
        if ([manager respondsToSelector:forceSel]) ((BOOL (*)(id, SEL, long, long))objc_msgSend)(manager, forceSel, sections - 1, sections);
        id fresh = [manager valueForKey:@"dataSource"];
        if (fresh) ds = fresh;
        sections = ((NSInteger (*)(id, SEL))objc_msgSend)(ds, @selector(numberOfSections));
    });
    NSUInteger identifier = ((NSUInteger (*)(id, SEL))objc_msgSend)(ds, NSSelectorFromString(@"identifier"));
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:sections];
    SEL keysSel = NSSelectorFromString(@"keyAssetsInSectionIndexPath:");
    SEL collSel = NSSelectorFromString(@"assetCollectionAtSectionIndexPath:");
    SEL curatedSel = NSSelectorFromString(@"curatedAssetsInSectionIndexPath:");
    for (NSInteger s = 0; s < sections; s++) {
        StockSection *section = [StockSection new];
        PXSimpleIndexPath path = { identifier, s, NSNotFound, NSNotFound };
        id keys = [ds respondsToSelector:keysSel] ? ((id (*)(id, SEL, PXSimpleIndexPath))objc_msgSend)(ds, keysSel, path) : nil;
        NSMutableArray *assets = [NSMutableArray array];
        if ([keys isKindOfClass:[PHFetchResult class]]) {
            for (id a in (PHFetchResult *)keys) if ([a isKindOfClass:[PHAsset class]]) [assets addObject:a];
        } else if ([keys isKindOfClass:[NSArray class]]) {
            for (id a in (NSArray *)keys) if ([a isKindOfClass:[PHAsset class]]) [assets addObject:a];
        }
        section.keyAssets = assets;
        section.itemCount = ((NSInteger (*)(id, SEL, long))objc_msgSend)(ds, @selector(numberOfItemsInSection:), s);
        if ([ds respondsToSelector:collSel]) {
            id c = ((id (*)(id, SEL, PXSimpleIndexPath))objc_msgSend)(ds, collSel, path);
            if ([c isKindOfClass:[PHAssetCollection class]]) section.collection = c;
        }
        if (assets.count == 0 && section.collection && [ds respondsToSelector:NSSelectorFromString(@"keyAssetsForAssetCollection:")]) {
            id k2 = ((id (*)(id, SEL, id))objc_msgSend)(ds, NSSelectorFromString(@"keyAssetsForAssetCollection:"), section.collection);
            if ([k2 isKindOfClass:[PHFetchResult class]] && [(PHFetchResult *)k2 count] > 0) section.keyAssets = @[[(PHFetchResult *)k2 firstObject]];
        }
        // 해 묶음: 순정 PHPhotosHighlight 가 종류(해·달·날)와 필터에 맞춰 고르는 대표 사진
        if (section.keyAssets.count == 0 && section.collection) {
            Class hl = NSClassFromString(@"PHPhotosHighlight");
            SEL kSel = NSSelectorFromString(@"_keyAssetObjectIDForHighlight:filter:");
            for (unsigned short filter = 0; filter < 4 && section.keyAssets.count == 0; filter++) {
                id oid = [hl respondsToSelector:kSel] ? ((id (*)(id, SEL, id, unsigned short))objc_msgSend)(hl, kSel, section.collection, filter) : nil;
                if (!oid) continue;
                SEL byOID = NSSelectorFromString(@"fetchAssetsWithObjectIDs:options:");
                id r = [PHAsset respondsToSelector:byOID] ? ((id (*)(id, SEL, id, id))objc_msgSend)([PHAsset class], byOID, @[oid], nil) : nil;
                if ([r isKindOfClass:[PHFetchResult class]] && [(PHFetchResult *)r count] > 0) section.keyAssets = @[[(PHFetchResult *)r firstObject]];
            }
        }
        if (section.keyAssets.count == 0 && [ds respondsToSelector:curatedSel]) {
            id cur = ((id (*)(id, SEL, PXSimpleIndexPath))objc_msgSend)(ds, curatedSel, path);
            if ([cur isKindOfClass:[PHFetchResult class]] && [(PHFetchResult *)cur count] > 0) {
                id a = [(PHFetchResult *)cur firstObject];
                if ([a isKindOfClass:[PHAsset class]]) section.keyAssets = @[a];
            }
        }
        [out addObject:section];
    }
    return out;
}
@end


