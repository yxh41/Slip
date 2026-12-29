#import <UIKit/UIKit.h>

/// v0.1.83（Flyme 式）：左右下角同心弧带起手呼出的扇形应用菜单。
/// 起手即展开，手指沿扇形滑选，松手以小窗打开选中应用。
@interface SLFanMenu : NSObject

+ (instancetype)shared;

/// 展开扇形菜单。left=YES 为左下角，center 为该角屏幕物理圆角圆心（屏幕坐标）。
- (void)showLeftCorner:(BOOL)left center:(CGPoint)center;
/// 手指移动（屏幕坐标），更新高亮扇区，返回当前选中的 bundleID（可为 nil）。
- (NSString *)updateWithPoint:(CGPoint)point;
/// 当前高亮项；未选中为 nil。
@property (nonatomic, strong, readonly) NSString *selectedBundleId;
/// v0.1.85：当前高亮的是否为「更多」入口（三点圆盘）。
@property (nonatomic, assign, readonly) BOOL selectedIsMore;
/// 收起菜单（不打开应用）。
- (void)dismiss;

@end
