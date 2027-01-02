#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "SLSceneHost.h"

/// v0.1.92：浮窗控制区类型（横条把手/左右下角圆弧/收纳细条）——App 前台时主屏 window 收不到触摸，
/// 由 _UISystemGestureManager 全局通道驱动同一套拖动/点按/拉伸逻辑。
typedef NS_ENUM(NSInteger, SLControlKind) {
    SLControlKindNone = 0,
    SLControlKindGrabber = 1,      ///< 横条把手（拖动移动 / 单击切形态 / 双击关闭 / 快滑关闭或全屏）
    SLControlKindCornerRight = 2,  ///< 右下角圆弧（拉伸缩放）
    SLControlKindCornerLeft = 3,   ///< 左下角圆弧（拉伸缩放）
    SLControlKindStow = 4,         ///< 右侧收纳细条（点按恢复 / 上滑交还全屏）
    // v0.1.149：撤掉 SLControlKindExitLandscape（原来 = 5 的「退出横屏」按钮；退出全屏交给 App 自己的按钮）
    SLControlKindRotateCanvas = 6, ///< v0.1.136：横屏浮窗的「画面转 90°」手动兜底按钮
    SLControlKindSplitSeam = 7,    ///< v0.1.150：双窗上下分屏的接缝把手（上下拖改比例 / 点按回 0.5）
};

@interface SLWindow : UIWindow <SLSceneHostDelegate, UIGestureRecognizerDelegate>
/// v0.1.35 D4：最多 2 个窗口槽（slot 0 = 旧 shared）。
+ (instancetype)shared;
+ (instancetype)windowForSlot:(NSInteger)slot;
/// 双窗口统一入口：同目标已开 ⇒ 聚焦该窗口并恢复（细条/挂靠态拉回浮卡）；否则找空闲槽；
/// 两槽都占 ⇒ 关最早打开的那个再开新目标。
+ (void)openOrFocusBundleId:(NSString *)bundleId;
/// v0.1.123：底角手势打开（真横屏下初始浮卡贴左不居中）。
+ (void)openOrFocusBundleId:(NSString *)bundleId fromCornerGesture:(BOOL)fromCorner;
/// v0.1.176：外部按钮入口（QuickPanel「Slip 浮窗」）—— 开成**浮卡**且**不自动吸附右下角**，
/// 不受 openMode 设置影响（按钮语义就是「打开成浮窗」，不是「开完再吸到右下角」）。
+ (void)openFloatCardFromExternal:(NSString *)bundleId;
/// v0.1.127：设置下一次开窗的入场弹出起点（逻辑屏坐标；底角扇形选中格心 / 弹窗选中行）
/// v0.1.128：diameter>0 表示起点是圆形 App 图标（浮窗从图标内部按图标直径弹出再放大）
+ (void)setNextOpenOrigin:(CGPoint)point diameter:(CGFloat)diameter hasOrigin:(BOOL)hasOrigin;
/// v0.1.36（P0-4）：下角上滑手势专用入口——0 窗开 target；1 窗命中聚焦/不命中开第二窗；
/// 两窗已满时命中聚焦，不命中则只聚焦最近活跃窗（不踢窗、不换目标）。
+ (void)triggerOpenWithBundleId:(NSString *)bundleId;
/// 关闭所有已开窗口（外部 close 通知用）。
+ (void)closeAllWindows;
/// v0.1.48：SpringBoard 全局触摸入口（UIApplication sendEvent:）分发前的悬挂卡点按兜底
+ (BOOL)handleGlobalDockedTouchAtPoint:(CGPoint)point;
/// v0.1.75：悬挂卡触摸状态机（系统手势仲裁层统一驱动：点按恢复浮卡 / 四向滑动切角）
+ (void)handleGlobalDockedTouchBeganAtPoint:(CGPoint)point;
+ (void)handleGlobalDockedTouchMovedToPoint:(CGPoint)point;
+ (void)handleGlobalDockedTouchEndedAtPoint:(CGPoint)point cancelled:(BOOL)cancelled;
/// v0.1.54：只判断不触发——供 _UISystemGestureManager 识别器决定是否接管本根手指
+ (BOOL)hasDockedTapAtPoint:(CGPoint)point;
/// v0.1.64：浮卡把手/圆弧/收纳细条命中区——供系统手势仲裁层抢在主屏手势之前放行，不吞触摸
+ (BOOL)hasSlipControlAtPoint:(CGPoint)point;
/// v0.1.88：底角手势触发区（等价 Free 抢流）——同上但不并进 hasSlipControlAtPoint:（要保留悬挂卡吞串语义）
+ (BOOL)hasRadialCornerAtPoint:(CGPoint)point;
/// 命中判定：点落在哪个浮窗控制区（只认浮卡/收纳态；悬挂态走悬挂交互盾）
+ (SLControlKind)controlKindAtPoint:(CGPoint)point;
/// 全局通道驱动：按下 / 拖动 / 松手（屏幕坐标；内部按全局触点换算 translation 与速度）
+ (void)globalControlBeganAtPoint:(CGPoint)point;
+ (void)globalControlMovedToPoint:(CGPoint)point;
+ (void)globalControlEndedAtPoint:(CGPoint)point cancelled:(BOOL)cancelled;
/// v0.1.55：当前全屏前台 App 上滑到一定高度 ⇒ 收成 Slip 小窗，关闭自动吸附并显示右上角悬挂提示
+ (void)openFullscreenAppAsSmallWindow:(NSString *)bundleId;
/// v0.1.60：dockedTopRight=YES ⇒ 松手于右上角占位框时直接悬挂右上角（跳过浮卡 + 提示常驻）
+ (void)openFullscreenAppAsSmallWindow:(NSString *)bundleId dockedTopRight:(BOOL)dockTopRight;
/// v0.1.73：从系统卡片矩形 startRect 开始弹簧缩小到右上角悬挂（零矩形 ⇒ 直接落位，原行为）
+ (void)openFullscreenAppAsSmallWindow:(NSString *)bundleId dockedTopRight:(BOOL)dockTopRight fromCardRect:(CGRect)startRect;
/// v0.1.169：外部按钮（QuickPanel「Slip 右上悬挂」）把当前全屏 App 挂到右上角 ——
/// 先模拟 Home 退回桌面并等全屏真正离开（系统手势路径不需要这一步，否则底下黑屏）；
/// 目标已由 Slip 窗口托管时直接把该窗切到右上角，不重开。
+ (void)dockTopRightFrontmostApp:(NSString *)bundleId;
/// v0.1.73：设置页改「卡片圆角」后立即刷新已打开窗口
+ (void)refreshCardCornerRadius;
/// v0.1.93：设置页改「浮窗阴影」后立即刷新已打开窗口
+ (void)refreshCardShadow;
/// v0.1.150：双窗上下分屏（V1）—— 两窗都开着且设置 splitLayout=1 时把两窗排成上下两卡 + 中间缝把手；
/// 关窗 / 关分屏 / 进横屏宽条 / 键盘全屏 时自动退出并还原两窗原几何。
+ (void)sl_refreshSplitLayout:(BOOL)animated;
/// v0.1.150：接缝拖动实时比例（屏幕坐标 y）
+ (void)sl_splitDragToY:(CGFloat)y;
/// v0.1.150：接缝松手存盘
+ (void)sl_splitDragEnded;
/// v0.1.150：接缝点按 ⇒ 比例回 0.50
+ (void)sl_splitResetRatio;
/// v0.1.152：分屏开关（上滑停顿触发分屏的总闸；给系统手势观察流判断用）
+ (BOOL)splitLayoutEnabled;
/// v0.1.194：分屏接管中（等分/混合布局已落位且未被键盘/横屏让位）⇒ 底角扇形手势暂停。
/// 下半屏是 App 画面，整块角区被扇形抢会误触；扇形选中还会挤掉分屏里的一扇。
+ (BOOL)splitGestureActiveForRadial;
/// v0.1.152：上滑停顿（全屏 App 底部中段上滑并停住）⇒ 触发分屏 —— 该 App 收进上半屏占位，
/// 下方弹 App 选择面板选第 2 个 App；选中后它开在下半屏并进入上下分屏。
+ (void)openFullscreenAppAsSplit:(NSString *)bundleId;
/// v0.1.152：取消分屏占位（选择面板被关掉/没选中）⇒ 收回上半屏那扇窗
+ (void)cancelSplitPendingAndCloseWindow;
/// v0.1.168：分屏会话中弹 App 选择器，选中后替换「上分屏」App（下分屏/比例/换位状态不变）
+ (void)promptReplaceTopSplitApp;
/// v0.1.168：原地把上分屏窗口的托管 App 换成 bundleId（复用同一条会话，不关窗、不打断分屏）
+ (void)replaceTopSplitAppWithBundleId:(NSString *)bundleId;
/// v0.1.196：长按接缝把手弹选择器 —— 选中后原位替换指定半区（0 上半 / 1 下半）的分屏 App
+ (void)sl_splitPromptReplaceAppAtHalf:(NSInteger)half;
/// v0.1.196：原地把指定半区（0 上半 / 1 下半）分屏窗口的托管 App 换成 bundleId
+ (void)replaceSplitAppWithBundleId:(NSString *)bundleId half:(NSInteger)half;
/// v0.1.60：系统原生上滑悬停时的右上角占位提示框（纯视觉、全穿透，不截系统手势）
+ (void)showTopRightDockHint:(BOOL)show hot:(BOOL)hot;
/// v0.1.60：手指是否进入右上角占位提示框投放区（外扩 24pt）
+ (BOOL)pointInTopRightDockHint:(CGPoint)point;
/// v0.1.67：右上角占位提示框在屏幕坐标系的 frame（未显示返回 CGRectZero）
+ (CGRect)topRightDockHintFrameInScreen;
/// v0.1.67：系统上滑缩出来的当前 App 卡片（屏幕坐标矩形）是否接触到右上角占位框 ⇒ 就绪，松手才悬挂
+ (BOOL)cardRectTouchesTopRightDockHint:(CGRect)cardRect;
/// v0.1.153：左上角分屏占位提示框（与右上角悬挂提示共存：同一上滑停顿手势，两个框同时画出来）
+ (void)showSplitDockHint:(BOOL)show hot:(BOOL)hot;
+ (BOOL)pointInSplitDockHint:(CGPoint)point;
+ (CGRect)splitDockHintFrameInScreen;
+ (BOOL)cardRectTouchesSplitDockHint:(CGRect)cardRect;
/// v0.1.55：是否已有打开的 Slip 窗口（全屏上滑手势闸门）
+ (BOOL)hasOpenWindow;
/// v0.1.51：悬挂卡点按屏蔽期——恢复浮卡动画会同步把 _state 切回 Float 并重新打开托管 scene 交互，
/// 抬起手指前必须继续按住，否则剩余触摸事件会漏进抖音等托管 App。
+ (void)setDockedTapHostTouchBlocked:(BOOL)blocked;
/// 悬挂态交互盾按下即回浮卡（全局入口与窗口事件共用）
- (void)handleDockShieldTouchDown;
- (void)openWithBundleId:(NSString *)bundleId;
- (void)close;
@end

/// 挂在 SpringBoard 主屏上的透明触发层：不参与 hitTest（不吞图标点击），识别器挂在主屏 window 上。
@interface SLTriggerView : UIView
- (void)attachRecognizerToHostView:(UIView *)hostView;
@end
