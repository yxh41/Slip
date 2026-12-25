#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// v0.1.24（C 批）：应用选择器（收藏 + 搜索 + 记住上次目标）
@interface SLAppPicker : NSObject
+ (instancetype)shared;
- (void)show;
- (void)hide;
@end
