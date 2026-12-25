#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// v0.1.30（D2）：设置页（默认目标 / 默认打开形态 / 自动吸附与手势开关 / 收藏管理）
/// 独立窗口（StatusBar+2，与选择器同层级），可从选择器右上角「设置」或外部通知
/// com.yxh41.slip.settings 进入。
@interface SLAppSettings : NSObject
+ (instancetype)shared;
- (void)show;
- (void)hide;
@end
