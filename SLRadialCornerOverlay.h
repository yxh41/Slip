#import <UIKit/UIKit.h>

/// v0.1.90：把「识别范围」画在**真实屏幕角落**上（1:1、贴屏幕边、随设置实时变化）。
/// 用在设置 → 底角手势 → 识别范围 页：进页面自动显示，离开自动撤掉；
/// 叠加窗口 `userInteractionEnabled = NO`，所以完全不挡下面设置页的滑条/返回操作。
@interface SLRadialCornerOverlay : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL showing;

/// 显示（已在显示则只是重画）
- (void)show;
/// 设置变了 ⇒ 重画（滑条回调里调用）
- (void)refresh;
/// 撤掉
- (void)hide;

@end
