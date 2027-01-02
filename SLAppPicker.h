#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// v0.1.24（C 批）：应用选择器（收藏 + 搜索 + 记住上次目标）
/// v0.1.125：改成居中弹窗选择（底角手势「更多」槽），点遮罩/取消关闭，选中按手势触发打开浮窗
@interface SLAppPicker : NSObject
+ (instancetype)shared;
/// v0.1.125：弹窗是否正在显示（系统手势通道在弹窗期间让位，避免抢走弹窗内点按）
@property (nonatomic, readonly) BOOL isShowing;
- (void)show;
/// v0.1.152：分屏占位用 —— 面板只铺在 frame 这个矩形里（逻辑屏坐标 390x844 系），
/// 外面不加遮罩/压暗（上半屏那个 App 照常可见）；点面板外 / ✕ / 下滑 = 取消。
- (void)showInFrame:(CGRect)frame;
/// v0.1.168：替换上分屏 App —— 居中弹窗 + 标题「替换上分屏 App」，选中走 onPickApp 而不是默认开窗
- (void)showForReplacingTopSplit;
/// v0.1.196：长按接缝把手替换分屏 —— 标题「替换分屏 App」+ 上半/下半分段（默认预选 half：0 上 / 1 下），
/// 选中走 onPickSplitApp（带当前所选的半区）
- (void)showForReplacingSplitHalf:(NSInteger)half;
/// v0.1.196：长按替换分屏选中回调（bid, name, 半区 0 上 / 1 下）
@property (nonatomic, copy) void (^onPickSplitApp)(NSString *bid, NSString *name, NSInteger half);
/// v0.1.152：面板没选中 App 就关掉（取消 / 点面板外 / ✕ / 下滑）时回调
@property (nonatomic, copy) void (^onCancel)(void);
/// v0.1.168：通用「选中了某个 App」回调（非空时优先，调用方自行决定开到哪；选中后 _picked=YES）
@property (nonatomic, copy) void (^onPickApp)(NSString *bid, NSString *name);
- (void)hide;
@end
