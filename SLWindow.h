#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "SLSceneHost.h"

@interface SLWindow : UIWindow <SLSceneHostDelegate>
+ (instancetype)shared;
- (void)openWithBundleId:(NSString *)bundleId;
- (void)close;
@end

/// 挂在 SpringBoard 主屏上的透明触发层：仅左右下角 58×65pt 认领触摸，其余全穿透。
@interface SLTriggerView : UIView
@end
