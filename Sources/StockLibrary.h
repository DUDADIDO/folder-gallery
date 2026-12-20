#import <Foundation/Foundation.h>
#import <Photos/Photos.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
/// 순정 년·월 화면(PXCuratedLibrary)이 쓰는 자료 매니저를 그대로 불러 씀
@interface StockSection : NSObject
@property (nonatomic, strong, nullable) PHAssetCollection *collection;
@property (nonatomic, copy) NSArray<PHAsset *> *keyAssets;
@property (nonatomic, assign) NSInteger itemCount;
/// 그 묶음의 중요도 (하이라이트 promotionScore). 달 안에서 가장 높은 날이 큰 카드가 됨
@property (nonatomic, assign) double weight;
@end

@interface StockLibrary : NSObject
/// zoomLevel: 1 해, 2 달, 3 날. 다 모일 때까지 기다렸다 돌려줌 (메인 스레드 아닌 곳에서)
+ (nullable NSArray<StockSection *> *)sectionsForZoomLevel:(NSInteger)zoomLevel timeout:(NSTimeInterval)timeout;
+ (NSString *)probe:(NSInteger)zoomLevel;
/// 해마다 순정이 고른 대표 사진 (못 찾으면 빈 배열)
+ (NSArray<PHAsset *> *)yearKeyAssets;
/// 순정 달 화면 배치 (PXMonthsLayoutGenerator). weights 는 달마다 날 카드의 중요도.
/// 돌려주는 값은 달마다 카드 자리 (그 달 첫 줄 위가 0, 양옆 여백 포함). 못 쓰면 nil
+ (nullable NSArray<NSArray<NSValue *> *> *)monthCardRectsForWeights:(NSArray<NSArray<NSNumber *> *> *)weights size:(CGSize)size inset:(CGFloat)inset gap:(CGFloat)gap regular:(BOOL)regular;
@end
NS_ASSUME_NONNULL_END
