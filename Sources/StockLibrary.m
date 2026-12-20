#import "StockLibrary.h"
#import <dlfcn.h>
#import <objc/message.h>

typedef struct { NSUInteger dataSourceIdentifier; NSInteger section; NSInteger item; NSInteger subitem; } PXSimpleIndexPath;

@implementation StockSection
@end

/// 순정 배치 계산기에 넘기는 칸 정보. 중요도 -1 은 달 제목
@interface StockLayoutItem : NSObject
@property (nonatomic, assign) double weight;
@property (nonatomic, assign) CGSize size;
@end
@implementation StockLayoutItem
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
        @try { section.weight = [[section.collection valueForKey:@"promotionScore"] doubleValue]; } @catch (NSException *e) { section.weight = 0; }
        [out addObject:section];
    }
    return out;
}

+ (NSArray<PHAsset *> *)yearKeyAssets {
    // 해 묶음의 속성은 앱에서 못 읽지만, 사진 쪽에서 "어느 해의 대표"인지로는 찾을 수 있음
    NSMutableArray *out = [NSMutableArray array];
    @try {
        PHFetchOptions *options = [PHFetchOptions new];
        if (![options respondsToSelector:NSSelectorFromString(@"setInternalPredicate:")]) return out;
        [options setValue:[NSPredicate predicateWithFormat:@"yearHighlightBeingKeyAssetPrivate != nil"] forKey:@"internalPredicate"];
        for (PHAsset *asset in [PHAsset fetchAssetsWithOptions:options]) [out addObject:asset];
    } @catch (NSException *e) { [out removeAllObjects]; }
    return out;
}

+ (NSArray<NSArray<NSValue *> *> *)monthCardRectsForWeights:(NSArray<NSArray<NSNumber *> *> *)weights size:(CGSize)size inset:(CGFloat)inset gap:(CGFloat)gap regular:(BOOL)regular {
    dlopen("/System/Library/PrivateFrameworks/PhotosUICore.framework/PhotosUICore", RTLD_NOW);
    Class generatorClass = NSClassFromString(@"PXMonthsLayoutGenerator"), metricsClass = NSClassFromString(@"PXMonthsLayoutMetrics");
    SEL update = NSSelectorFromString(@"updateContentSize:itemRects:itemKinds:zPositions:");
    if (![generatorClass instancesRespondToSelector:update] || !metricsClass) return nil;
    NSMutableArray<StockLayoutItem *> *items = [NSMutableArray array];
    for (NSArray<NSNumber *> *month in weights) {
        StockLayoutItem *header = [StockLayoutItem new];
        header.weight = -1;
        [items addObject:header];
        for (NSNumber *w in month) {
            StockLayoutItem *item = [StockLayoutItem new];
            item.weight = MAX(0, w.doubleValue);
            item.size = CGSizeMake(1, 1);
            [items addObject:item];
        }
    }
    NSInteger count = items.count;
    if (count == 0) return nil;
    CGRect *rects = calloc(count, sizeof(CGRect));
    long *kinds = calloc(count, sizeof(long));
    float *z = calloc(count, sizeof(float));
    NSMutableArray *out = nil;
    @try {
        id metrics = [metricsClass new];
        [metrics setValue:[NSValue valueWithCGSize:size] forKey:@"referenceSize"];
        // 1 = 좁음·세로, 2 = 넓음·가로. 배치 방식 1 이라야 세로 iPhone 에서도 크고 작은 카드로 나뉨
        [metrics setValue:regular ? @2 : @1 forKey:@"sizeClass"];
        [metrics setValue:size.width > size.height ? @2 : @1 forKey:@"orientation"];
        [metrics setValue:@1 forKey:@"layoutStyle"];
        [metrics setValue:@(gap) forKey:@"interitemSpacing"];
        // 하루뿐인 달의 카드: 3:2. 아이패드 가로는 16:9
        [metrics setValue:@(regular && size.width > size.height ? 16.0 / 9.0 : 1.5) forKey:@"defaultSectionAspectRatio"];
        [metrics setValue:[NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(0, inset, 0, inset)] forKey:@"padding"];
        [metrics setValue:@26 forKey:@"chapterHeaderHeight"];
        id generator = ((id (*)(id, SEL, id))objc_msgSend)([generatorClass alloc], NSSelectorFromString(@"initWithMetrics:"), metrics);
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(generator, NSSelectorFromString(@"setItemCount:"), count);
        id (^info)(NSInteger) = ^id(NSInteger i) { return i >= 0 && i < count ? items[i] : nil; };
        ((void (*)(id, SEL, id))objc_msgSend)(generator, NSSelectorFromString(@"setItemLayoutInfoBlock:"), info);
        CGSize content = CGSizeZero;
        ((void (*)(id, SEL, CGSize *, CGRect *, long *, float *))objc_msgSend)(generator, update, &content, rects, kinds, z);
        out = [NSMutableArray array];
        NSInteger i = 0;
        for (NSArray *month in weights) {
            i++;
            CGFloat top = CGFLOAT_MAX;
            for (NSUInteger k = 0; k < month.count; k++) top = MIN(top, CGRectGetMinY(rects[i + k]));
            NSMutableArray *cards = [NSMutableArray array];
            for (NSUInteger k = 0; k < month.count; k++, i++) {
                // 자리를 못 받은 칸이 있으면 통째로 안 씀
                if (CGRectGetWidth(rects[i]) < 1 || CGRectGetHeight(rects[i]) < 1) { out = nil; break; }
                [cards addObject:[NSValue valueWithCGRect:CGRectOffset(rects[i], 0, -top)]];
            }
            if (!out) break;
            [out addObject:cards];
        }
    } @catch (NSException *e) { out = nil; }
    free(rects); free(kinds); free(z);
    return out;
}
@end
