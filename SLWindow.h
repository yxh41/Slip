#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "SLSceneHost.h"

@interface SLWindow : UIWindow <SLSceneHostDelegate, UIGestureRecognizerDelegate>
/// v0.1.35 D4：最多 2 个窗口槽（slot 0 = 旧 shared）。
+ (instancetype)shared;
+ (instancetype)windowForSlot:(NSInteger)slot;
/// 双窗口统一入口：同目标已开 ⇒ 聚焦该窗口并恢复（细条/挂靠态拉回浮卡）；否则找空闲槽；
/// 两槽都占 ⇒ 关最早打开的那个再开新目标。
+ (void)openOrFocusBundleId:(NSString *)bundleId;
/// 关闭所有已开窗口（外部 close 通知用）。
+ (void)closeAllWindows;
- (void)openWithBundleId:(NSString *)bundleId;
- (void)close;
@end

/// 挂在 SpringBoard 主屏上的透明触发层：不参与 hitTest（不吞图标点击），识别器挂在主屏 window 上。
@interface SLTriggerView : UIView
- (void)attachRecognizerToHostView:(UIView *)hostView;
@end
