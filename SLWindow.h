#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "SLSceneHost.h"

@interface SLWindow : UIWindow <SLSceneHostDelegate, UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)openWithBundleId:(NSString *)bundleId;
- (void)close;
@end

/// 挂在 SpringBoard 主屏上的透明触发层：不参与 hitTest（不吞图标点击），识别器挂在主屏 window 上。
@interface SLTriggerView : UIView
- (void)attachRecognizerToHostView:(UIView *)hostView;
@end
