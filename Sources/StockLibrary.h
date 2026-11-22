#import <Foundation/Foundation.h>
#import <Photos/Photos.h>
NS_ASSUME_NONNULL_BEGIN
/// 순정 년·월 화면(PXCuratedLibrary)이 쓰는 자료 매니저를 그대로 불러 씀
@interface StockSection : NSObject
@property (nonatomic, strong, nullable) PHAssetCollection *collection;
@property (nonatomic, copy) NSArray<PHAsset *> *keyAssets;
@property (nonatomic, assign) NSInteger itemCount;
@end

@interface StockLibrary : NSObject
/// zoomLevel: 1 해, 2 달, 3 날. 다 모일 때까지 기다렸다 돌려줌 (메인 스레드 아닌 곳에서)
+ (nullable NSArray<StockSection *> *)sectionsForZoomLevel:(NSInteger)zoomLevel timeout:(NSTimeInterval)timeout;
+ (NSString *)probe:(NSInteger)zoomLevel;
@end
NS_ASSUME_NONNULL_END
