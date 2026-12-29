#import <UIKit/UIKit.h>

/// v0.1.89：底角手势「识别范围」可视化预览。
/// 同一套绘制用在三处：
///   ① 设置页表头缩略示意图（随滑条实时重绘）；
///   ② 点表头弹的整屏 1:1 预览（暗底 + 文案，点任意处关闭）；
///   ③ v0.1.90 真实屏幕角落叠加层（1:1、不压暗、不挡触摸，左右两侧按设置一起画）。
@interface SLRadialRangePreviewView : UIView

/// YES = 整屏模式（1:1 实际尺寸）；NO = 设置页表头缩略示意图（等比缩放到视图内）
@property (nonatomic, assign) BOOL fullScreen;

/// 整屏模式下是否压一层暗底（默认 YES；真实角落叠加层用 NO）
@property (nonatomic, assign) BOOL dimBackdrop;

/// 整屏模式下是否按「触发位置」把启用的左右两侧都画出来（默认 NO＝只画一侧）
@property (nonatomic, assign) BOOL drawEnabledSides;

/// 表头模式下点按视图 ⇒ 调这个 block（设置页用它弹全屏实际尺寸预览）
@property (nonatomic, copy) void (^tapHandler)(void);

/// 设置改了 ⇒ 让示意图重画（滑条回调里调用）
- (void)refresh;

@end
