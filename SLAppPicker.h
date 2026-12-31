#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// v0.1.24（C 批）：应用选择器（收藏 + 搜索 + 记住上次目标）
/// v0.1.125：改成居中弹窗选择（底角手势「更多」槽），点遮罩/取消关闭，选中按手势触发打开浮窗
@interface SLAppPicker : NSObject
+ (instancetype)shared;
/// v0.1.125：弹窗是否正在显示（系统手势通道在弹窗期间让位，避免抢走弹窗内点按）
@property (nonatomic, readonly) BOOL isShowing;
- (void)show;
- (void)hide;
@end
