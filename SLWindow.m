#import "SLWindow.h"
#import "SLConfig.h"
#import "SLSceneHost.h"
#import "SLAppPicker.h"
#import "SLFanMenu.h"
#import "SLRadial.h"
#import "SLRadialGesture.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <stdlib.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

typedef NS_ENUM(NSInteger, SLWindowState) {
    SLWindowStateFloat = 0,
    SLWindowStateDockedRight,
    SLWindowStateDockedLeft,
    SLWindowStateStowed,   // v0.1.28 D1：收纳到右侧细条，保留托管会话
    SLWindowStateDockedTopRight,   // v0.1.39：悬挂到屏幕右上角
    SLWindowStateDockedTopLeft,    // v0.1.39：悬挂到屏幕左上角
};

/// v0.1.39：挂靠四角统一判定（右下 / 左下 / 右上 / 左上）。
static BOOL SLWindowStateIsDocked(SLWindowState st) {
    return st == SLWindowStateDockedRight || st == SLWindowStateDockedLeft ||
           st == SLWindowStateDockedTopRight || st == SLWindowStateDockedTopLeft;
}
static BOOL SLWindowStateIsTopDocked(SLWindowState st) {
    return st == SLWindowStateDockedTopRight || st == SLWindowStateDockedTopLeft;
}

/// v0.1.72：关窗退场动画风格（把手快滑用；普通关闭仍为淡出）。
typedef NS_ENUM(NSInteger, SLCloseStyle) {
    SLCloseStyleFade = 0,   // 旧版普通关闭：0.22s 缩小淡出
    SLCloseStyleFlyUp,      // v0.1.73：把手上滑关闭（OPPO 小窗式）
    SLCloseStyleExpand,     // v0.1.73：把手下滑全屏（OPPO 小窗式）——卡片等比放大到整屏、圆角归零、交还系统全屏
    SLCloseStyleDissolve,   // v0.1.80：细沙尘粒子消散（上滑关闭 + 悬挂窗关闭统一使用）
};

// v0.1.26：回归卡外悬浮胶囊。
// v0.1.27：毛玻璃 + 柔影 + 细高光。
// v0.1.28：小巧精致——56x20、距顶 6pt、22x3 白线，命中容差 10pt。
// v0.1.29：去掉胶囊底/描边/阴影，只留一根白线把手；卡片贴顶时把手自动翻到卡片底部。
// v0.1.32：翻转阈值 30→60pt（卡片顶到刘海/状态栏附近就翻到底部）。
// 容器 56x20 仅作布局基准，命中区 76x40；拖动/点按/双击关闭/上滑收起/下扫收纳不变。
// v0.1.37：把手加粗加长（白线 22x3 → 32x4.5、容器 56x20 → 64x24、命中外扩 10 → 12 ⇒ 88x48），
// 并改为「智能选侧」：比较卡片上方/下方可用空间，卡片偏上就翻到卡片底部（朝屏幕中心），居中浮卡默认顶部。
// v0.1.71：再靠近、再拉长——间距 6→2pt，白线 32→44×4.5，容器同步加宽 64→76（命中 108x56）。
// v0.1.72：再贴近卡片——间距 2→-4pt（白线视觉距卡片约 6pt，几乎贴在卡片边缘）。
// v0.1.73：白线 44→60pt 更长；把手默认放卡片下方，只有卡片靠屏幕底部不好操作时才翻到上方。
static const CGFloat SLHandleWidth = 76.0;
static const CGFloat SLHandleHeight = 24.0;
static const CGFloat SLHandleGap = -4.0;
static const CGFloat SLHandleHitPad = 16.0;   // v0.1.63：12→16，把手命中区 108x56
static const CGFloat SLHandleLineWidth = 60.0;
static const CGFloat SLHandleLineHeight = 4.5;
// v0.1.124：真横屏键盘弹出时浮窗整体放大到能同时看到键盘与输入框——只显示卡片画布底部这一块
static const CGFloat SLKbLandscapeFocusHeight = 480.0;   // 画布坐标（390x844）下可视高度：输入框 + 键盘
static const CGFloat SLKbLandscapeMargin = 6.0;          // 放大后浮窗距逻辑屏边的最小留白
static const CGFloat SLHandleFlipBottomMargin = 36.0;   // v0.1.74：96→36，只有卡片底边距屏底 <36pt（几乎贴底）才翻到卡片上方
// v0.1.80：上滑关闭保持利落快滑，下滑全屏改为「明显下拖即可」——放宽入口/完成门槛，且交还不再依赖动画 completion
static const CGFloat SLSwipeMorphMinTranslation = 56.0;          // 上滑入口最小位移
static const CGFloat SLSwipeMorphMaxEntryTranslation = 180.0;    // 上滑入口最大位移
static const CGFloat SLSwipeMorphMinVelocity = 900.0;            // 上滑入口最小速度
static const CGFloat SLSwipeMorphMinRatio = 2.0;
static const CGFloat SLSwipeMorphUpDistance = 130.0;
static const NSTimeInterval SLSwipeMorphEntryWindow = 0.30;
static const NSTimeInterval SLSwipeMorphMaxDuration = 0.70;
// 下滑全屏（v0.1.80 放宽）
static const CGFloat SLSwipeMorphDownMinTranslation = 32.0;
static const CGFloat SLSwipeMorphDownMaxEntryTranslation = 260.0;
static const CGFloat SLSwipeMorphDownMinVelocity = 360.0;
static const CGFloat SLSwipeMorphDownMinRatio = 1.35;
static const NSTimeInterval SLSwipeMorphDownEntryWindow = 0.60;
static const NSTimeInterval SLSwipeMorphDownMaxDuration = 1.00;
// v0.1.173：下滑展开全屏必须有足够向下速度 —— 慢速挪动 / 慢慢拉到临界松手不再触发全屏
// v0.1.175：650 → 480（用户反馈 650 太硬：想下拉全屏时得甩得很用力）。三处判定同用此值：
//           ① 进入跟手（sl_swipeMorphBeginIfNeeded）② 松手完成（sl_swipeMorphFinish）③ 兜底快滑。
static const CGFloat SLSwipeMorphDownCompleteVelocity = 480.0;
// v0.1.175：全屏退场（模拟 Home）结束后的落位等待 —— 系统「App 缩回桌面」转场约 0.3s，
// 紧接着就开窗会把 Slip 自己的入场动画整段压在系统转场里 ⇒ 看起来「没有动画、直接出现」。
// 等系统转场收尾再开窗，入场动画才完整可见（QuickPanel 两个按钮都走这条路）。
static const NSTimeInterval SLDismissSettleDelay = 0.32;
// v0.1.89：悬挂触发条件从「缝隙阈值（侧<=42 / 上下<=88）」改成「卡片真的有两边贴到屏幕边缘」。
// 例：要挂左上角 ⇒ 必须同时贴左边缘 + 贴顶边缘；只贴一边（靠左边停在屏幕中段）按自由停留处理。
// 拖动时卡片中心被夹在屏幕内（handleGrabberPan: 里夹取），缝隙能到 0；这里留 1pt 容差吃掉缩放/浮点误差。
static const CGFloat SLCornerDockTouchSlop = 1.0;
// v0.1.75：悬挂卡主体四向滑动切角门槛
static const CGFloat SLDockSlideMinDistance = 36.0;
// v0.1.37：角落拉伸手柄 ⇒ 移到卡片外侧、左右两个底角都有、L 形改圆弧（90° 圆弧包住卡片角）
// v0.1.34：弧线加粗更圆润（粗 2.5→3.5、半径 18→20），挂靠态不显示手柄，出现/按压缩放弹性（Q 弹）
// v0.1.38：再粗再圆润（粗 3.5→5.0、半径 20→24）；浮卡自由移动接近屏幕左右边缘一定距离时只显示远离边缘那一枚。
// v0.1.72：圆弧随浮窗缩放等比变小（比例 = 当前可视卡片宽 / 逻辑基准宽，夹 0.55~1.15），半径/线粗/间隙/命中区同步缩放。
static const CGFloat SLCornerGripOuterGap = 5.0; // v0.1.77：弧线相对卡片圆角外缘的恒定外偏移
static const CGFloat SLCornerGripArcHalfSpanDeg = 30.0; // v0.1.79：弧总跨度 90°→60°（以 45° 对角线为中心短弧）
/// v0.1.76：卡片视觉圆角半径（逻辑圆角 × 浮窗缩放比）
static inline CGFloat SLCornerGripVisualCardRadius(CGFloat cardRadius, CGFloat scale) {
    return MAX(0.0, MIN(60.0, cardRadius)) * scale;
}
/// v0.1.76：圆弧半径 = 卡片视觉圆角 + 外偏移；圆心与卡片圆角圆心重合 ⇒ 曲率与设置圆角 100% 对齐
static inline CGFloat SLCornerGripArcRadius(CGFloat cardRadius, CGFloat scale) {
    return MAX(7.0, SLCornerGripVisualCardRadius(cardRadius, scale) + SLCornerGripOuterGap * scale);
}
/// v0.1.79：60° 短弧角度范围 [15°,75°]；lo=cos75°=sin15°、hi=cos15°=sin75°、hi-lo=0.7071
static inline CGFloat SLCornerGripArcLo(void) {
    return cos((45.0 + SLCornerGripArcHalfSpanDeg) * M_PI / 180.0);
}
static inline CGFloat SLCornerGripArcHi(void) {
    return cos((45.0 - SLCornerGripArcHalfSpanDeg) * M_PI / 180.0);
}
static const CGFloat SLCornerGripThick = 5.0;    // 弧线线粗（更粗更 Q）
static const CGFloat SLCornerGripHitIn = 12.0;   // 命中区向卡片内延伸 12pt
static const CGFloat SLCornerGripHitOut = 28.0;  // 命中区向卡片外延伸 28pt ⇒ 命中 40x40
static const CGFloat SLCornerGripEdgeDist = 20.0; // v0.1.70：44→20，贴得更近才隐藏（近侧隐藏/近底两弧隐藏）
// v0.1.90：圆弧改成「碰到才显示」——平时不显示，手指按到圆弧命中区才亮出来；
// 松手后这么久淡出收回（v0.1.70 的「静置 3s 自动隐藏 + 任意触摸唤醒」已撤）
static const NSTimeInterval SLCornerGripIdleHide = 0.6;
// v0.1.39：挂靠顶部两角的纵向起点（状态栏/刘海下方）+ 贴底时两枚圆弧都隐藏
static const CGFloat SLDockTopInset = 52.0;
// v0.1.40：挂靠（悬挂）更小的固定尺寸比例：156 × 0.46 ≈ 72 宽、72 × 844/390 ≈ 156 高（只作缩略图，不操作内容）
static const CGFloat SLDockedScale = 0.46;
// v0.1.44：实拍测量点按落点总在卡顶上方 5~10pt（卡顶 655pt、点按 645pt）⇒ 卡片四周 10pt 手指容差
// （v0.1.41/42 的 20pt 外扩过大已撤；只留 10pt，卡外更远仍不响应）
static const CGFloat SLDockedTapPad = 12.0;
// v0.1.123：真横屏下悬挂窗更贴角落（竖屏仍用 侧 10 / 顶 52 / 底 34）
static const CGFloat SLDockLandscapeSide = 6.0;
static const CGFloat SLDockLandscapeTop = 6.0;
static const CGFloat SLDockLandscapeBottom = 6.0;
static CGFloat SLDockSideMargin(void) { return SLDisplayRotationMode() != 0 ? SLDockLandscapeSide : 10.0; }
static CGFloat SLDockTopGap(void) { return SLDisplayRotationMode() != 0 ? SLDockLandscapeTop : SLDockTopInset; }
static CGFloat SLDockBottomGap(void) { return SLDisplayRotationMode() != 0 ? SLDockLandscapeBottom : 34.0; }
// v0.1.123：底角手势触发打开（真横屏浮卡贴左）
static BOOL sSLOpenFromCornerGesture = NO;
// v0.1.127：下一次开窗的入场起点（逻辑屏坐标；底角扇形选中格心 / 弹窗选中行）
// v0.1.128：sSLNextOpenDiameter>0 ⇒ 起点为圆形 App 图标（浮窗从图标内部弹出再放大）
static CGPoint sSLNextOpenOrigin = { 0.0, 0.0 };
static CGFloat sSLNextOpenDiameter = 0.0;
static BOOL sSLHasNextOpenOrigin = NO;
// v0.1.176：下一次开窗只做「浮卡」—— 外部按钮（QuickPanel「Slip 浮窗」）入口用。
// 开窗时被 openWithBundleId: 消费进 `_floatOnlyOpen`：强制浮卡起步 + 不自动吸附右下角。
static BOOL sSLNextOpenFloatOnly = NO;
// v0.1.177：下一次开窗用「经典丝滑缩放」入场（0.88→1.0，0.28s，damping 0.82，无位移偏移）。
// 快捷面板的「Slip 浮窗」/「Slip 右上悬挂」都置位 —— 之前它们走的是「全屏逆放大」/「整屏缩角」，
// 起点是一块接近整屏的黑卡，观感是「一大块缩小」而不是用户熟悉的「卡片弹一下出现」。
static BOOL sSLNextOpenClassicZoom = NO;
// v0.1.178：下一次开窗按「整屏缩成小窗」入场（目标 App 刚才是全屏前台）。
// QuickPanel「右上悬挂」自己把全屏退了桌面（走 openFullscreenAppAsSmallWindow:dockedTopRight:YES，
// 那条路 `_dockHintWanted=YES` 会跳过 openWithBundleId: 里的退场闸门）⇒ 闸门里设的
// `_openFromFullscreen` 不会置位，这里用一次性标记补上，让悬挂也能从整屏缩进右上角。
static BOOL sSLNextOpenShrinkFromFullscreen = NO;
// v0.1.183：下一次开窗走 live-cover 原地缩 —— 卡片先整屏盖住，退桌面藏在盖住之后，
// 首帧就绪再从整屏缩成浮窗/右上角。由 openWithBundleId: 全屏闸门 / dockTopRightFrontmostApp: 置位。
static BOOL sSLNextOpenLiveCover = NO;
// D1 收纳条：贴右侧边缘的细长条，点按恢复，保留毛玻璃材质
static const CGFloat SLStowBarWidth = 8.0;
static const CGFloat SLStowBarHeight = 96.0;
// v0.1.35（D4 双窗口）：同时最多 2 个窗口实例（槽 0 / 槽 1），各自 holds 一条 SLSceneSession 会话。
static const NSInteger SLMaxWindows = 2;
// v0.1.36（P0 打磨）：双窗错位（槽 1 浮卡向右/下错开，露出两窗把手与边缘）、收纳细条错位、聚焦层级。
static const CGFloat SLDualSpawnOffsetX = 38.0;
static const CGFloat SLDualSpawnOffsetY = 52.0;
static const CGFloat SLStowBarSlotOffset = 120.0;   // 槽 1 收纳条下移 120pt（96 高 + 命中外扩 12 互不重叠）
static const CGFloat SLWindowLevelActive = 1.2;      // 活跃窗：StatusBar + 1.2
static const CGFloat SLWindowLevelIdle = 1.0;        // 非活跃窗：StatusBar + 1.0（均低于控制中心 1080）

// v0.1.36（P0-3）：当前活跃槽（最近打开 / 被触摸 / 被聚焦的窗）。
static NSInteger sSLActiveSlot = -1;

@class SLWindow;
@interface SLWindow (SLP0Private)
+ (void)refreshWindowLevels;
+ (SLWindow *)peerOccupyingDockState:(SLWindowState)state excluding:(SLWindow *)excl;
+ (void)focusWindow:(SLWindow *)w restoreBundle:(NSString *)bundleId;
+ (void)relayoutDockedWindows;
/// v0.1.70：同 App 去重 —— 前台监控（参考 flyme 0.35s 轮询 frontmostApplication），绝不在场景降级钩子里同步关窗。
+ (void)startDedupeMonitorIfNeeded;
+ (void)dedupeMonitorTick:(NSTimer *)timer;
/// v0.1.169：外部按钮右上悬挂的退桌面轮询（等全屏布局真正离开再落右上角）
+ (void)sl_waitFullscreenExitForDockTopRight:(NSString *)bundleId
                                        seq:(NSUInteger)seq
                                    retries:(NSInteger)retries
                                    elapsed:(NSTimeInterval)elapsed;
- (void)closeKeepingApplicationForeground;
- (void)closeHandingBack:(BOOL)handBack keepApplicationForeground:(BOOL)keep;
- (void)closeHandingBack:(BOOL)handBack keepApplicationForeground:(BOOL)keep style:(SLCloseStyle)style;
- (void)sl_revealGripsAtPoint:(CGPoint)p;
- (void)sl_hideGripsForMove;
- (void)sl_noteGripsRelease;
- (void)sl_armGripsIdleTimer;
- (void)sl_gripsIdleTick;
- (void)sl_fadeOutGrips;
// v0.1.73：OPPO 小窗式动画（快照包装、如图手滑跟手变形、展开交还轮询）
- (UIView *)sl_makeCardGhostAtFrame:(CGRect)frame cornerRadius:(CGFloat)radius;
// v0.1.160：等比快照 —— 内容始终保持自身宽高比（宽度对齐、顶部对齐、底部裁切），过渡中绝不 scaleToFill 压扁/拉长
- (UIView *)sl_makeAspectGhostAtFrame:(CGRect)frame contentSize:(CGSize)contentSize cornerRadius:(CGFloat)radius;
- (void)sl_swipeMorphBeginIfNeeded:(CGPoint)t velocity:(CGPoint)v;
- (void)sl_swipeMorphUpdate:(CGPoint)t;
- (void)sl_swipeMorphApplyProgress:(CGFloat)p;
- (void)sl_swipeMorphFinish:(CGPoint)t velocity:(CGPoint)v cancelled:(BOOL)cancelled;
- (void)sl_bounceBackSwipeMorphWithReason:(NSString *)reason progress:(CGFloat)p;
/// v0.1.178：把「整屏 → 小窗」的丝滑缩小真正播出来（首帧就绪 / 0.22s 兜底各调一次，幂等）
- (void)sl_startPendingFullscreenShrinkIfNeeded;
/// v0.1.183：live-cover reveal —— 盖着整屏卡退桌面，落位后开始缩（首帧就绪 / 0.6s 兜底各调一次，幂等）
- (void)sl_liveCoverRevealIfNeeded;
- (void)sl_waitFullscreenHandoffBundle:(NSString *)bundle ghost:(UIView *)ghost
                                finish:(void (^)(BOOL finished))finish attempts:(NSInteger)attempts;
- (void)sl_dustDissolveTarget:(UIView *)target frame:(CGRect)frame
                       reason:(NSString *)reason finish:(void (^)(BOOL finished))finish;
/// v0.1.92：浮窗控制区全局驱动（系统手势通道 → 与本地 pan/tap 同一套处理体）
+ (SLWindow *)sl_controlWindowForPoint:(CGPoint)point kind:(SLControlKind *)outKind;
- (void)sl_handleGrabberPanPhase:(UIGestureRecognizerState)state translation:(CGPoint)t
                        velocity:(CGPoint)v location:(CGPoint)p;
- (void)sl_handleGrabberTapAtPoint:(CGPoint)p;
- (void)sl_handleCornerPanPhase:(UIGestureRecognizerState)state translation:(CGPoint)t
                       location:(CGPoint)p;
/// v0.1.92：全局控制会话期间暂停/恢复本窗本地 pan/tap，杜绝与系统通道双驱动
- (void)sl_suspendLocalControls;
- (void)sl_resumeLocalControls;
/// v0.1.150：双窗上下分屏（V1）—— 分屏几何求解 + 接缝把手
+ (void)sl_refreshSplitLayout:(BOOL)animated;
+ (void)sl_splitDragToY:(CGFloat)y;
+ (void)sl_splitDragEnded;
+ (void)sl_splitDragCancelled;   // v0.1.194：手势被系统取消 ⇒ 放弃拖动（不关窗、比例还原）
+ (void)sl_splitResetRatio;
+ (void)sl_splitSwipeSwap;
+ (void)sl_splitMixedOffsetEnded;
+ (void)sl_splitMixedExitKeepingBig;
- (BOOL)sl_splitIsLandscape;
- (SLWindow *)sl_splitPeerWindow;
+ (void)sl_splitSeamPan:(UIPanGestureRecognizer *)g;   // v0.1.195（S8）：target 改绑类
+ (void)sl_splitSeamTap:(UITapGestureRecognizer *)g;   // v0.1.195（S8）：target 改绑类
+ (void)sl_splitSeamLongPress:(UILongPressGestureRecognizer *)g;   // v0.1.196：长按接缝把手换 App
+ (NSInteger)sl_splitActiveHalfForReplace;   // v0.1.196：最近活跃分屏窗所在半区（0 上 / 1 下）
+ (SLWindow *)sl_splitWindowAtHalf:(NSInteger)half;   // v0.1.196：按视觉半区找分屏窗
+ (void)sl_splitPromptReplaceAppAtHalf:(NSInteger)half;   // v0.1.196：弹选择器替换指定半区 App
- (void)sl_splitPrepareFloatForLayout;
@end

#pragma mark - 卡片（整屏画布等比缩放呈现面）

/// 🔴 v0.1.4：旧版把 sceneStack 直接塞进卡片 bounds（156x338），宿主视图被压扁/裁切，
/// 内容与可见窗口对不上、点按坐标也错位 ⇒ 「内容不按小窗来、不好操作」。
/// 现在卡片内保留一块与场景同尺寸（390x844）的逻辑画布，App 按整屏布局；
/// 画布整体等比缩放到卡片（float ~0.72、dock ~0.40），内容完整可见，
/// 触摸坐标经 UIKit 变换自动映射回逻辑坐标。
/// v0.1.124：SLCardView 支持「焦点裁切」——focusRect 非空时只显示画布内该矩形（等比放大铺满卡片），
/// 真横屏键盘弹出时用：卡片变成更大的一块，只看画布底部的输入框 + 键盘。
@interface SLCardView : UIView
@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *loadingLabel;
- (instancetype)initWithFrame:(CGRect)frame canvasSize:(CGSize)canvasSize;
- (void)setLoading:(BOOL)loading;
- (void)sl_syncCardLayer;
- (CGSize)canvasSize;
- (void)sl_setCanvasSize:(CGSize)size;
- (void)setFocusRect:(CGRect)rect;
@end

/// v0.1.93b：一圈柔和但不抢眼的浮窗阴影（强度 0~100%，0 = 无；默认 30% 极淡）
static void SLApplyCardShadowLevelToLayer(CALayer *layer, CGFloat level) {
    if (!layer) return;
    if (level <= SLCardShadowLevelMin) {
        layer.shadowOpacity = 0.0;
        layer.shadowRadius = 0.0;
        layer.shadowOffset = CGSizeZero;
        return;
    }
    CGFloat k = MAX(0.0, MIN(1.0, level / SLCardShadowLevelMax));
    layer.shadowColor = [UIColor blackColor].CGColor;
    layer.shadowOpacity = 0.70 * k;
    layer.shadowRadius = 10.0 + 24.0 * k;
    layer.shadowOffset = CGSizeMake(0.0, 2.0 * k);
}

/// v0.1.160：等比布局 —— 内容视图按「宽度对齐、顶部对齐」放进 bounds，高度按内容宽高比等比延伸，
/// 超出部分由父层 clipsToBounds 裁掉。内容宽高比恒定，因此任何动画帧都不变形。
static void SL_LayoutAspectContent(UIView *content, CGSize contentSize, CGRect bounds) {
    if (!content) return;
    if (contentSize.width < 1.0 || contentSize.height < 1.0 || bounds.size.width < 1.0) {
        content.frame = bounds;
        return;
    }
    CGFloat s = bounds.size.width / contentSize.width;
    content.frame = CGRectMake(0.0, 0.0, contentSize.width * s, contentSize.height * s);
}

/// v0.1.160：动画中同步设置等比快照 —— 改 wrapper 的 frame/圆角/shadowPath，并重排内部等比内容视图。
static void SL_SetAspectGhost(UIView *ghost, CGRect frame, CGSize contentSize, CGFloat radius) {
    if (!ghost) return;
    ghost.frame = frame;
    CGFloat r = MAX(0.0, radius);
    ghost.layer.cornerRadius = r;
    ghost.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:ghost.bounds cornerRadius:r].CGPath;
    UIView *clip = ghost.subviews.firstObject;
    if (clip) {
        clip.layer.cornerRadius = r;
        UIView *content = clip.subviews.firstObject;
        SL_LayoutAspectContent(content, contentSize, clip.bounds);
    }
}

/// v0.1.93b：卡片层不再 masksToBounds（会裁掉同层外阴影）；圆角裁切交给内部画布层，
/// 本层只负责背景/描边/外阴影，并在 cornerRadius/bounds 变化时同步 shadowPath 与画布圆角。
@interface SLCardLayer : CALayer
@property (nonatomic, weak) UIView *sl_contentClipView;
- (void)sl_syncRoundedClipAndShadow;
@end

/// v0.1.100：固定「4 段直线 + 4 段三次曲线」结构的圆角矩形路径（半径 0 也走同样段数），
/// 这样圆角 0 ↔ 24 之间改变 shadowPath 时新旧路径元素数量一致，CA 可以做平滑插值而不跳变。
static CGPathRef SLCreateRoundedRectPath(CGRect rect, CGFloat radius) {
    CGFloat w = CGRectGetWidth(rect);
    CGFloat h = CGRectGetHeight(rect);
    if (w < 0.0) w = 0.0;
    if (h < 0.0) h = 0.0;
    CGFloat r = MAX(0.0, MIN(radius, MIN(w, h) / 2.0));
    CGFloat k = r * 0.5522847498307936;   // 四分之一圆贝塞尔控制点系数
    CGFloat x0 = CGRectGetMinX(rect), x1 = CGRectGetMaxX(rect);
    CGFloat y0 = CGRectGetMinY(rect), y1 = CGRectGetMaxY(rect);
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, x0 + r, y0);
    CGPathAddLineToPoint(p, NULL, x1 - r, y0);
    CGPathAddCurveToPoint(p, NULL, x1 - r + k, y0, x1, y0 + r - k, x1, y0 + r);
    CGPathAddLineToPoint(p, NULL, x1, y1 - r);
    CGPathAddCurveToPoint(p, NULL, x1, y1 - r + k, x1 - r + k, y1, x1 - r, y1);
    CGPathAddLineToPoint(p, NULL, x0 + r, y1);
    CGPathAddCurveToPoint(p, NULL, x0 + r - k, y1, x0, y1 - r + k, x0, y1 - r);
    CGPathAddLineToPoint(p, NULL, x0, y0 + r);
    CGPathAddCurveToPoint(p, NULL, x0, y0 + r - k, x0 + r - k, y0, x0 + r, y0);
    CGPathCloseSubpath(p);
    return p;
}

@implementation SLCardLayer
- (void)setCornerRadius:(CGFloat)cornerRadius {
    [super setCornerRadius:cornerRadius];
    [self sl_syncRoundedClipAndShadow];
}
- (void)setBounds:(CGRect)bounds {
    [super setBounds:bounds];
    [self sl_syncRoundedClipAndShadow];
}
- (void)sl_syncRoundedClipAndShadow {
    CGRect b = self.bounds;
    CGFloat r = MAX(0.0, MIN(self.cornerRadius, MIN(CGRectGetWidth(b), CGRectGetHeight(b)) / 2.0));
    CGPathRef path = SLCreateRoundedRectPath(b, r);
    self.shadowPath = path;
    CGPathRelease(path);
    UIView *clip = self.sl_contentClipView;
    if (clip) {
        CGFloat s = (CGRectGetWidth(b) > 1.0 && clip.bounds.size.width > 1.0)
            ? CGRectGetWidth(b) / clip.bounds.size.width : 1.0;
        clip.layer.cornerRadius = r / MAX(0.01, s);   // 画布自身被等比缩放，反算逻辑圆角
        clip.layer.cornerCurve = kCACornerCurveContinuous;
    }
}
@end

@implementation SLCardView {
    BOOL _loading;
    CGSize _canvasSize;
    CGRect _focusRect;
}

+ (Class)layerClass {
    return [SLCardLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame canvasSize:(CGSize)canvasSize {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.98];
        // v0.1.93b：绝不设 clipsToBounds=YES —— 会把本层外阴影裁掉（这就是之前看不到阴影的根因）
        self.clipsToBounds = NO;
        self.layer.cornerRadius = SLCardCornerRadius();   // v0.1.73：0~60 可调（默认 24）
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        // v0.1.93：柔和阴影可在设置里调节（默认 30%，比原先 0.35/18/6 更淡更均匀）
        SLApplyCardShadowLevelToLayer(self.layer, SLCardShadowLevel());

        _canvasSize = canvasSize;
        _focusRect = CGRectZero;
        _sceneContainer = [[UIView alloc] initWithFrame:(CGRect){ CGPointZero, canvasSize }];
        _sceneContainer.backgroundColor = [UIColor blackColor];
        _sceneContainer.clipsToBounds = YES;   // 真正裁切圆角内容的内层
        [self addSubview:_sceneContainer];
        [self sl_syncCardLayer];

        // v0.1.5：冷启动等首批 layer 时给明确「正在打开」反馈，不再是一张黑卡让人以为坏了。
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.color = [UIColor colorWithWhite:1.0 alpha:0.85];
        _spinner.hidesWhenStopped = YES;
        _spinner.userInteractionEnabled = NO;
        [self addSubview:_spinner];

        _loadingLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _loadingLabel.text = @"正在打开…";
        _loadingLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        _loadingLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.78];
        _loadingLabel.textAlignment = NSTextAlignmentCenter;
        _loadingLabel.hidden = YES;
        _loadingLabel.userInteractionEnabled = NO;
        [self addSubview:_loadingLabel];

        [self layoutCanvas];
        [self layoutLoading];
    }
    return self;
}

- (void)setLoading:(BOOL)loading {
    _loading = loading;
    if (loading) {
        [_spinner startAnimating];
        [self bringSubviewToFront:_spinner];
        [self bringSubviewToFront:_loadingLabel];
    } else {
        [_spinner stopAnimating];
    }
    _loadingLabel.hidden = !loading;
}

- (void)sl_syncCardLayer {
    SLCardLayer *cl = (SLCardLayer *)self.layer;
    if ([cl isKindOfClass:[SLCardLayer class]]) {
        cl.sl_contentClipView = _sceneContainer;
        [cl sl_syncRoundedClipAndShadow];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutCanvas];
    [self layoutLoading];
    [self sl_syncCardLayer];
}

- (void)layoutLoading {
    CGSize card = self.bounds.size;
    if (card.width < 1.0 || card.height < 1.0) return;
    CGFloat cx = card.width / 2.0;
    CGFloat cy = card.height / 2.0;
    _spinner.center = CGPointMake(cx, cy - 12.0);
    CGSize fit = [_loadingLabel sizeThatFits:CGSizeMake(MAX(40.0, card.width - 24.0), 40.0)];
    _loadingLabel.bounds = CGRectMake(0, 0, fit.width, fit.height);
    _loadingLabel.center = CGPointMake(cx, cy + 14.0);
}

- (CGSize)canvasSize {
    return _canvasSize;
}

- (void)sl_setCanvasSize:(CGSize)size {
    if (size.width < 1.0 || size.height < 1.0) return;
    if (CGSizeEqualToSize(_canvasSize, size)) return;
    _canvasSize = size;
    [self setNeedsLayout];
}

- (void)setFocusRect:(CGRect)rect {
    _focusRect = rect;
    [self setNeedsLayout];
}

- (void)layoutCanvas {
    if (!_sceneContainer) return;
    CGSize canvas = _canvasSize;
    if (canvas.width < 1.0 || canvas.height < 1.0) {
        canvas = _sceneContainer.bounds.size;
        _canvasSize = canvas;
    }
    CGSize card = self.bounds.size;
    if (canvas.width < 1.0 || canvas.height < 1.0 || card.width < 1.0 || card.height < 1.0) return;
    _sceneContainer.transform = CGAffineTransformIdentity;
    CGRect focus = _focusRect;
    BOOL zoom = focus.size.width > 1.0 && focus.size.height > 1.0 &&
                focus.origin.x >= -0.5 && focus.origin.y >= -0.5 &&
                CGRectGetMaxX(focus) <= canvas.width + 0.5 && CGRectGetMaxY(focus) <= canvas.height + 0.5;
    if (zoom) {
        // v0.1.124：只暴露画布里的焦点区（container.bounds.origin = 焦点原点 ⇒ 子视图按画布坐标自动错位）
        _sceneContainer.bounds = focus;
        _sceneContainer.center = CGPointMake(card.width / 2.0, card.height / 2.0);
        _sceneContainer.transform = CGAffineTransformMakeScale(card.width / focus.size.width,
                                                               card.height / focus.size.height);
    } else {
        _sceneContainer.bounds = (CGRect){ CGPointZero, canvas };
        _sceneContainer.center = CGPointMake(card.width / 2.0, card.height / 2.0);
        _sceneContainer.transform = CGAffineTransformMakeScale(card.width / canvas.width,
                                                               card.height / canvas.height);
    }
}
@end

#pragma mark - 卡外把手 + D1 收纳细条（v0.1.29：去掉胶囊底，只留一根白线把手）

/// 通用玻璃条绘制（D1 收纳细条用）：外层柔影/描边不裁切，内层毛玻璃/圆角裁切，中央一条圆角白线。
/// 纯视觉层：userInteractionEnabled=NO，不参与命中；手势仍挂在 rootViewController.view 上。
@interface SLGlassBarView : UIView
- (instancetype)initWithFrame:(CGRect)frame cornerRadius:(CGFloat)radius
                    lineSize:(CGSize)lineSize vertical:(BOOL)vertical;
@end

@implementation SLGlassBarView {
    CGSize _lineSize;
    BOOL _vertical;
}
- (instancetype)initWithFrame:(CGRect)frame cornerRadius:(CGFloat)radius
                    lineSize:(CGSize)lineSize vertical:(BOOL)vertical {
    self = [super initWithFrame:frame];
    if (self) {
        _lineSize = lineSize;
        _vertical = vertical;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.layer.cornerRadius = radius;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.22;
        self.layer.shadowRadius = 6.0;
        self.layer.shadowOffset = CGSizeMake(0, 1);

        UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:blur];
        glass.frame = self.bounds;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glass.layer.cornerRadius = radius;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.layer.masksToBounds = YES;
        glass.userInteractionEnabled = NO;
        glass.tag = 2;
        [self addSubview:glass];

        UIView *tint = [[UIView alloc] initWithFrame:CGRectZero];
        tint.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.22];
        tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        tint.userInteractionEnabled = NO;
        [glass.contentView addSubview:tint];

        CAGradientLayer *sheen = [CAGradientLayer layer];
        sheen.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.12].CGColor,
                         (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
        sheen.locations = @[@0.0, @0.65];
        sheen.frame = glass.contentView.bounds;
        [glass.contentView.layer addSublayer:sheen];

        UIView *pill = [[UIView alloc] initWithFrame:CGRectZero];
        pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.92];
        pill.layer.cornerRadius = MIN(lineSize.width, lineSize.height) / 2.0;
        pill.userInteractionEnabled = NO;
        pill.tag = vertical ? 3 : 1;
        [self addSubview:pill];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    if (s.width < 1.0 || s.height < 1.0) return;
    UIVisualEffectView *glass = [self viewWithTag:2];
    for (CALayer *layer in glass.contentView.layer.sublayers) {
        if ([layer isKindOfClass:[CAGradientLayer class]]) layer.frame = glass.contentView.bounds;
    }
    UIView *line = [self viewWithTag:_vertical ? 3 : 1];
    if (line) line.frame = CGRectMake(round((s.width - _lineSize.width) / 2.0),
                                      round((s.height - _lineSize.height) / 2.0),
                                      _lineSize.width, _lineSize.height);
}
@end

/// v0.1.29：把手不再有胶囊底/描边/阴影，只有一根圆角白线（极淡投影保可见性）。
/// v0.1.37：加粗加长（32x4.5）+ 三组动画：出现/翻面时从卡片边缘「探出来」（位移+压扁回弹+淡入）、
/// 拖动抓取时略微放大提亮（lifted），松手弹回。
@interface SLGrabberView : UIView
- (void)playRevealFromSide:(BOOL)below;
- (void)playRevealFromSide:(BOOL)below vertical:(BOOL)vertical;
- (void)setLifted:(BOOL)lifted;
@end

@implementation SLGrabberView {
    UIView *_line;
    BOOL _vertical;   // v0.1.124：真横屏把手在卡片左右侧边 ⇒ 竖条
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        UIView *line = [[UIView alloc] initWithFrame:CGRectZero];
        line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.94];
        line.layer.cornerRadius = SLHandleLineHeight / 2.0;
        line.layer.shadowColor = [UIColor blackColor].CGColor;
        line.layer.shadowOpacity = 0.32;
        line.layer.shadowRadius = 2.0;
        line.layer.shadowOffset = CGSizeMake(0, 0.6);
        line.userInteractionEnabled = NO;
        line.tag = 1;
        [self addSubview:line];
        _line = line;
    }
    return self;
}

/// v0.1.37：从卡片边缘探出——below=YES 说明把手在卡片底部，从上方（卡片侧）向下弹出。
- (void)playRevealFromSide:(BOOL)below {
    [self playRevealFromSide:below vertical:NO];
}

/// v0.1.124：按方向播放探出动画（vertical=YES 时沿 x 轴位移、竖条粗细方向压扁）。
- (void)playRevealFromSide:(BOOL)below vertical:(BOOL)vertical {
    if (!_line) return;
    CGFloat d = below ? -8.0 : 8.0;
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.duration = 0.36;
    g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    CAKeyframeAnimation *tt = [CAKeyframeAnimation animationWithKeyPath:vertical
                               ? @"transform.translation.x" : @"transform.translation.y"];
    tt.values = @[@(d), @(-d * 0.12), @0.0];
    tt.keyTimes = @[@0.0, @0.62, @1.0];
    CAKeyframeAnimation *sThin = [CAKeyframeAnimation animationWithKeyPath:vertical
                                 ? @"transform.scale.x" : @"transform.scale.y"];
    sThin.values = @[@0.20, @1.30, @0.92, @1.0];
    sThin.keyTimes = @[@0.0, @0.46, @0.76, @1.0];
    CAKeyframeAnimation *sLong = [CAKeyframeAnimation animationWithKeyPath:vertical
                                 ? @"transform.scale.y" : @"transform.scale.x"];
    sLong.values = @[@0.62, @1.08, @1.0];
    sLong.keyTimes = @[@0.0, @0.55, @1.0];
    CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    op.values = @[@0.0, @1.0, @1.0];
    op.keyTimes = @[@0.0, @0.30, @1.0];
    g.animations = @[tt, sThin, sLong, op];
    [_line.layer addAnimation:g forKey:@"slReveal"];
}

/// v0.1.37：拖动卡片时把手轻微放大提亮（lifted=YES），松手弹回。
- (void)setLifted:(BOOL)lifted {
    if (!_line) return;
    CGFloat thin = lifted ? 1.14 : 1.0;
    CGFloat longSide = lifted ? 1.30 : 1.0;
    CGAffineTransform tf = _vertical ? CGAffineTransformMakeScale(longSide, thin)
                                     : CGAffineTransformMakeScale(thin, longSide);
    if (!lifted) tf = CGAffineTransformIdentity;
    [UIView animateWithDuration:lifted ? 0.14 : 0.26
                          delay:0
         usingSpringWithDamping:lifted ? 1.0 : 0.55
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_line.transform = tf;
        self->_line.layer.shadowOpacity = lifted ? 0.46 : 0.32;
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    if (s.width < 1.0 || s.height < 1.0) return;
    _vertical = (s.height > s.width);
    CGSize lineSize = _vertical ? CGSizeMake(SLHandleLineHeight, SLHandleLineWidth)
                                : CGSizeMake(SLHandleLineWidth, SLHandleLineHeight);
    UIView *line = _line ?: [self viewWithTag:1];
    line.frame = CGRectMake(round((s.width - lineSize.width) / 2.0),
                            round((s.height - lineSize.height) / 2.0),
                            lineSize.width, lineSize.height);
}
@end

/// v0.1.33：卡片外侧角落拉伸手柄（纯视觉层）。圆角弧线（90° 圆弧）贴在卡片左右下角外侧，
/// 不参与命中；拖动由挂载在 rootViewController.view 上的 _cornerPan 处理。
@interface SLCornerGripView : UIView
@property (nonatomic, assign) BOOL leftCorner;   // YES=左下角，NO=右下角
@property (nonatomic, assign) CGFloat gripScale; // v0.1.72：随浮窗缩放比例（0.55~1.15）
@property (nonatomic, assign) CGFloat cardCornerRadius; // v0.1.75：跟随浮窗圆角（0~60）
- (instancetype)initWithLeftCorner:(BOOL)left;
@end

@implementation SLCornerGripView {
    CAShapeLayer *_arc;
    BOOL _pressed;   // v0.1.40：按压/松手状态（重复调用不重播；没被按的那侧松手不播动画）
}

- (instancetype)initWithLeftCorner:(BOOL)left {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _leftCorner = left;
        _gripScale = 1.0;
        _cardCornerRadius = 24.0;
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        _arc = [CAShapeLayer layer];
        _arc.fillColor = [UIColor clearColor].CGColor;
        _arc.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.96].CGColor;
        _arc.lineWidth = SLCornerGripThick;
        _arc.lineCap = kCALineCapRound;
        _arc.shadowColor = [UIColor blackColor].CGColor;
        _arc.shadowOpacity = 0.38;
        _arc.shadowRadius = 1.8;
        _arc.shadowOffset = CGSizeMake(0, 0.6);
        [self.layer addSublayer:_arc];
    }
    return self;
}

/// v0.1.34：出现时的 Q 弹；v0.1.37：做得更明显——0.30 → 1.36 过冲 + 从卡片角转出来（旋转摆动）
/// + 弧线自带描边画出（strokeEnd 0.05→1）+ 淡入，只加 presentation 动画不动 model。
- (void)popScale {
    if (!_arc) return;
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    a.values = @[@0.30, @1.36, @0.90, @1.10, @1.0];
    a.keyTimes = @[@0.0, @0.40, @0.64, @0.84, @1.0];
    a.duration = 0.64;
    a.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
    ];
    [_arc removeAnimationForKey:@"slPress"];
    [_arc addAnimation:a forKey:@"slPop"];

    // 弧线从起笔处画出来（很像"长"出一枚圆柄）
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    draw.fromValue = @0.05;
    draw.toValue = @1.0;
    draw.duration = 0.44;
    draw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [_arc addAnimation:draw forKey:@"slDraw"];

    // 从卡片角转出来（左右镜像方向，看起来从角里甩出来）
    CGFloat swing = _leftCorner ? 0.55 : -0.55;
    CAKeyframeAnimation *rot = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
    rot.values = @[@(swing), @(-swing * 0.18), @(swing * 0.06), @0.0];
    rot.keyTimes = @[@0.0, @0.50, @0.80, @1.0];
    rot.duration = 0.60;
    rot.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [_arc addAnimation:rot forKey:@"slRot"];

    CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fade.values = @[@0.0, @1.0, @1.0];
    fade.keyTimes = @[@0.0, @0.35, @1.0];
    fade.duration = 0.30;
    [_arc addAnimation:fade forKey:@"slFadeIn"];
}

/// v0.1.34：按住/拖动时鼓起；v0.1.37：更明显——1.0 → 1.30 保持 + 投影加深拉大，松手 1.30 → 1.0 带弹性过冲。
- (void)setPressed:(BOOL)pressed {
    if (!_arc || _arc.hidden) return;
    // v0.1.40：没按着的那一侧（或重复同状态）直接忽略，避免拉伸松手时两边一起播回弹动画
    if (pressed == _pressed) return;
    _pressed = pressed;
    if (pressed) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        a.fromValue = @1.0;
        a.toValue = @1.30;
        a.duration = 0.18;
        a.fillMode = kCAFillModeForwards;
        a.removedOnCompletion = NO;
        a.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.30 :1.45 :0.70 :1.0];
        [_arc addAnimation:a forKey:@"slPress"];
        CABasicAnimation *glow = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
        glow.fromValue = @0.38;
        glow.toValue = @0.58;
        glow.duration = 0.18;
        glow.fillMode = kCAFillModeForwards;
        glow.removedOnCompletion = NO;
        [_arc addAnimation:glow forKey:@"slGlow"];
        CABasicAnimation *rad = [CABasicAnimation animationWithKeyPath:@"shadowRadius"];
        rad.fromValue = @1.8;
        rad.toValue = @4.5;
        rad.duration = 0.18;
        rad.fillMode = kCAFillModeForwards;
        rad.removedOnCompletion = NO;
        [_arc addAnimation:rad forKey:@"slGlowR"];
    } else {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        a.fromValue = @1.30;
        a.toValue = @1.0;
        a.duration = 0.40;
        a.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.30 :1.56 :0.62 :1.0];
        [_arc removeAnimationForKey:@"slPress"];
        [_arc addAnimation:a forKey:@"slRelease"];
        [_arc removeAnimationForKey:@"slGlow"];
        [_arc removeAnimationForKey:@"slGlowR"];
        CABasicAnimation *unglow = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
        unglow.fromValue = @0.58;
        unglow.toValue = @0.38;
        unglow.duration = 0.30;
        unglow.fillMode = kCAFillModeForwards;
        unglow.removedOnCompletion = NO;
        [_arc addAnimation:unglow forKey:@"slGlow"];
        CABasicAnimation *unrad = [CABasicAnimation animationWithKeyPath:@"shadowRadius"];
        unrad.fromValue = @4.5;
        unrad.toValue = @1.8;
        unrad.duration = 0.30;
        unrad.fillMode = kCAFillModeForwards;
        unrad.removedOnCompletion = NO;
        [_arc addAnimation:unrad forKey:@"slGlowR"];
    }
}

/// 隐藏时清掉残留弹性动画，避免下次出现时停在放大状态。
- (void)resetAnimation {
    _pressed = NO;
    [_arc removeAnimationForKey:@"slPop"];
    [_arc removeAnimationForKey:@"slPress"];
    [_arc removeAnimationForKey:@"slRelease"];
    [_arc removeAnimationForKey:@"slDraw"];
    [_arc removeAnimationForKey:@"slRot"];
    [_arc removeAnimationForKey:@"slFadeIn"];
    [_arc removeAnimationForKey:@"slGlow"];
    [_arc removeAnimationForKey:@"slGlowR"];
}

/// v0.1.72：浮窗缩放时圆弧按比例变小/变大（浮窗缩到 60% ⇒ 半径/线粗约 0.6 倍）。
- (void)setGripScale:(CGFloat)gripScale {
    CGFloat g = MAX(0.55, MIN(1.15, gripScale));
    if (fabs(g - _gripScale) < 0.001) return;
    _gripScale = g;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    if (s.width < 1.0 || s.height < 1.0) return;
    CGFloat sc = _gripScale > 0.01 ? _gripScale : 1.0;
    CGFloat thick = MAX(2.6, SLCornerGripThick * sc);   // v0.1.72：线粗随缩放变细，最小 2.6pt 保持可见
    CGFloat pad = thick + 3.0;                          // 容器四周留出线宽与阴影余量
    CGFloat lo = SLCornerGripArcLo(), hi = SLCornerGripArcHi();
    CGFloat a1 = (45.0 - SLCornerGripArcHalfSpanDeg) * M_PI / 180.0;
    CGFloat a2 = (45.0 + SLCornerGripArcHalfSpanDeg) * M_PI / 180.0;
    CGFloat r = MAX(2.0, (s.width - 2.0 * pad) / (hi - lo)); // v0.1.79：短弧包围盒边长 = (hi-lo)×r
    _arc.lineWidth = thick;
    _arc.shadowRadius = 1.8 * MAX(0.7, MIN(1.2, sc));
    UIBezierPath *path;
    if (!_leftCorner) {
        // 右下角：15°→75° 短弧，圆心 = (pad - lo*r, pad - lo*r)
        path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(pad - lo * r, pad - lo * r) radius:r
                                           startAngle:a1 endAngle:a2 clockwise:YES];
    } else {
        // 左下角：105°→165° 短弧，圆心 = (pad + hi*r, pad - lo*r)
        path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(pad + hi * r, pad - lo * r) radius:r
                                           startAngle:(M_PI - a2) endAngle:(M_PI - a1) clockwise:YES];
    }
    _arc.frame = self.bounds;
    _arc.path = path.CGPath;
}
@end

@interface SLStowBarView : SLGlassBarView
@end

@implementation SLStowBarView
- (instancetype)initWithFrame:(CGRect)frame {
    return [super initWithFrame:frame cornerRadius:SLStowBarWidth / 2.0
                      lineSize:CGSizeMake(2.0, 28.0) vertical:YES];
}
@end

#pragma mark - SLWindow

/// v0.1.21：顶部拉条可拖动/点按/双击关闭/上滑收起，手势挂在 rootViewController.view
/// 并由 UIGestureRecognizerDelegate 按顶部区坐标过滤，卡片主体仍归托管 App。

static NSString *SLWindowStateName(SLWindowState st) {
    switch (st) {
        case SLWindowStateDockedRight: return @"右下挂靠";
        case SLWindowStateDockedLeft: return @"左下挂靠";
        case SLWindowStateDockedTopRight: return @"右上挂靠";
        case SLWindowStateDockedTopLeft: return @"左上挂靠";
        case SLWindowStateStowed: return @"收纳细条";
        default: return @"居中浮卡";
    }
}

/// v0.1.126：上次悬挂位置（四角）持久化字符串互转 + 进程内缓存（未记录默认右下挂靠）
static NSString *SLDockStateKey(SLWindowState st) {
    switch (st) {
        case SLWindowStateDockedLeft: return @"dockedLeft";
        case SLWindowStateDockedTopRight: return @"dockedTopRight";
        case SLWindowStateDockedTopLeft: return @"dockedTopLeft";
        default: return @"dockedRight";
    }
}
static SLWindowState SLDockStateFromKey(NSString *key, SLWindowState fallback) {
    if ([key isEqualToString:@"dockedRight"]) return SLWindowStateDockedRight;
    if ([key isEqualToString:@"dockedLeft"]) return SLWindowStateDockedLeft;
    if ([key isEqualToString:@"dockedTopRight"]) return SLWindowStateDockedTopRight;
    if ([key isEqualToString:@"dockedTopLeft"]) return SLWindowStateDockedTopLeft;
    return fallback;
}
static SLWindowState sSLLastDockState = (SLWindowState)-1;
static SLWindowState SLLastDockStateCached(void) {
    if ((NSInteger)sSLLastDockState < 0) {
        sSLLastDockState = SLDockStateFromKey(SLLastDockState(), SLWindowStateDockedRight);
    }
    return sSLLastDockState;
}
/// 任一入口进入悬挂（拖动吸附四角 / 点按把手 / 自动吸附 / 四向滑动）都记住该角
static void SLRememberLastDockState(SLWindowState st) {
    if (!SLWindowStateIsDocked(st)) return;
    if (SLLastDockStateCached() == st) return;
    sSLLastDockState = st;
    SLRememberDockState(SLDockStateKey(st));
    SLLog(@"[window] 记住悬挂位置 ⇒ %@", SLWindowStateName(st));
}

/// 判定两个矩形是否基本重合（transform 换算有亚像素误差，用容差避免 relayout 反复动画）。
static BOOL SLFramesNearlyEqual(CGRect a, CGRect b) {
    return fabs(a.origin.x - b.origin.x) < 1.5 && fabs(a.origin.y - b.origin.y) < 1.5 &&
           fabs(a.size.width - b.size.width) < 1.5 && fabs(a.size.height - b.size.height) < 1.5;
}

/// v0.1.46：悬挂态交互盾视图——自己接管 touch-down（不靠 UITapGestureRecognizer，也不靠 superHit 层级）。
/// 只要 hitTest 把悬挂态触摸判给这层盾，按下瞬间就回调窗口回浮卡。
@interface SLDockShieldView : UIView
@property (nonatomic, copy) void (^onTouchDown)(void);
@end

@implementation SLDockShieldView
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchDown) self.onTouchDown();
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {}
@end

/// v0.1.55：右上角悬挂提示块（对齐 OPPO 小窗引导：半透明灰底圆角块 + 小窗图标 +「拖至此处小窗」）。
/// 纯视觉层（userInteractionEnabled=NO），位置与目标挂靠位完全重合 ⇒ 拖进提示块松手即悬挂右上角。
@interface SLDockHintView : UIView
- (instancetype)initWithFrame:(CGRect)frame forSplit:(BOOL)forSplit;
- (void)setHot:(BOOL)hot;
- (BOOL)expanded;
- (void)setExpanded:(BOOL)expanded;   // v0.1.155：分屏占位「小角标 → 上半屏大槽」两态
@end

@implementation SLDockHintView {
    UIImageView *_iconView;
    UILabel *_titleLabel;
    CAShapeLayer *_dashLayer;
    BOOL _hot;
    BOOL _forSplit;
    BOOL _expanded;
}

- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame forSplit:NO];
}

- (instancetype)initWithFrame:(CGRect)frame forSplit:(BOOL)forSplit {
    self = [super initWithFrame:frame];
    if (self) {
        _forSplit = forSplit;
        self.userInteractionEnabled = NO;
        // v0.1.155：初始与右上角悬挂同款小角标；向左碰到后才展开成上半屏大槽样式
        self.backgroundColor = forSplit ? [UIColor colorWithWhite:0.32 alpha:0.48]
                                        : [UIColor colorWithWhite:0.42 alpha:0.55];
        self.layer.cornerRadius = 18.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.masksToBounds = YES;
        // 虚线描边（拖入目标区的视觉暗示）
        _dashLayer = [CAShapeLayer layer];
        _dashLayer.fillColor = [UIColor clearColor].CGColor;
        _dashLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
        _dashLayer.lineWidth = 1.5;
        _dashLayer.lineDashPattern = @[ @5, @4 ];
        [self.layer addSublayer:_dashLayer];

        // v0.1.153：左上角分屏占位用分屏图标 + 蓝紫高亮，右上角悬挂仍是 pip 图标
        NSString *iconName = forSplit ? @"rectangle.split.1x2" : @"pip.enter";
        if (forSplit) iconName = @"square.split.2x1";
        UIImage *icon = [UIImage systemImageNamed:iconName];
        if (!icon) icon = [UIImage systemImageNamed:forSplit ? @"rectangle.split.1x2" : @"rectangle.portrait"];
        UIColor *iconTint = forSplit ? [UIColor colorWithRed:0.78 green:0.85 blue:1.0 alpha:0.95]
                                     : [UIColor colorWithWhite:1.0 alpha:0.88];
        _iconView = [[UIImageView alloc] initWithImage:[icon imageWithTintColor:iconTint
                                                              renderingMode:UIImageRenderingModeAlwaysOriginal]];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = forSplit ? @"向左分屏" : @"拖至此处小窗";
        _titleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
        _titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 3;
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    BOOL big = _forSplit && _expanded;   // v0.1.155：展开态才用大卡片样式
    _dashLayer.frame = self.bounds;
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds, 2.0, 2.0)
                                                   cornerRadius:(big ? 28.0 : 16.0)];
    _dashLayer.path = path.CGPath;
    self.layer.cornerRadius = big ? 30.0 : 18.0;
    CGFloat iconSide = big ? 34.0 : 22.0;
    _titleLabel.font = [UIFont systemFontOfSize:(big ? 15.0 : 11.0) weight:UIFontWeightMedium];
    if (big) {
        _iconView.frame = CGRectMake(round((w - iconSide) / 2.0), round(h * 0.36), iconSide, iconSide);
        _titleLabel.frame = CGRectMake(12.0, CGRectGetMaxY(_iconView.frame) + 12.0, w - 24.0, 32.0);
    } else {
        _iconView.frame = CGRectMake(round((w - iconSide) / 2.0), round(h * 0.26), iconSide, iconSide);
        _titleLabel.frame = CGRectMake(4.0, CGRectGetMaxY(_iconView.frame) + 8.0, w - 8.0, 44.0);
    }
}

- (void)sl_applyHintStyle {
    BOOL big = _forSplit && _expanded;
    if (!_forSplit) {
        self.backgroundColor = _hot ? [UIColor colorWithWhite:0.56 alpha:0.78] : [UIColor colorWithWhite:0.42 alpha:0.55];
        _dashLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:(_hot ? 0.85 : 0.42)].CGColor;
        _titleLabel.text = _hot ? @"松手悬挂" : @"拖至此处小窗";
        return;
    }
    if (big) {
        // v0.1.155：展开成上半屏大槽预览 —— 蓝紫半透明高亮 +「松手分屏」
        self.backgroundColor = _hot ? [UIColor colorWithRed:0.30 green:0.44 blue:0.90 alpha:0.44]
                                    : [UIColor colorWithWhite:0.30 alpha:0.22];
        _dashLayer.strokeColor = _hot ? [UIColor colorWithRed:0.78 green:0.86 blue:1.0 alpha:0.95].CGColor
                                     : [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
        _titleLabel.text = _hot ? @"松手分屏" : @"拖至此处分屏";
    } else {
        // v0.1.155：与右上角悬挂同款小角标，蓝紫点缀提示这是分屏入口
        self.backgroundColor = _hot ? [UIColor colorWithRed:0.30 green:0.44 blue:0.90 alpha:0.66]
                                    : [UIColor colorWithWhite:0.32 alpha:0.48];
        _dashLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:(_hot ? 0.90 : 0.42)].CGColor;
        _titleLabel.text = _hot ? @"松手分屏" : @"向左分屏";
    }
}

- (BOOL)expanded { return _expanded; }

- (void)setExpanded:(BOOL)expanded {
    if (_expanded == expanded) return;
    _expanded = expanded;
    [self sl_applyHintStyle];
    [self setNeedsLayout];
}

- (void)setHot:(BOOL)hot {
    if (_hot == hot) return;
    _hot = hot;
    [self sl_applyHintStyle];
    [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.transform = hot ? CGAffineTransformMakeScale(1.06, 1.06) : CGAffineTransformIdentity;
    } completion:nil];
}
@end

/// v0.1.60：系统原生上滑悬停时的独立提示窗——纯视觉、hitTest 恒 nil 全穿透，绝不抢系统手势。
@interface SLDockHintWindow : UIWindow
@end
@implementation SLDockHintWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point; (void)event;
    return nil;
}
@end

static SLDockHintWindow *sSLTopRightHintWindow = nil;
static SLDockHintView *sSLTopRightHintView = nil;
static BOOL sSLTopRightHintShown = NO;

// 分屏占位要用「上半屏槽位」的几何，下面两个函数在本文件后面定义，先声明
static CGFloat SLSplitTopInsetForScreen(CGSize screen);
static void SLSplitSolveLayout(CGSize screen, CGFloat ratio, CGRect *outTop, CGRect *outBottom, CGRect *outSeam);

static CGRect SLTopRightHintFrameForBounds(CGRect bounds) {
    CGFloat dw = round(SLDockedWidth() * SLDockedScale);
    CGFloat dh = round(dw * (844.0 / 390.0));
    CGRect d = CGRectMake(CGRectGetWidth(bounds) - SLDockSideMargin() - dw, SLDockTopGap(), dw, dh);
    return CGRectInset(d, -6.0, -6.0);
}

static void SLEnsureTopRightHintWindow(void) {
    if (sSLTopRightHintWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    CGRect b = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    if (CGRectGetWidth(b) < 100.0 || CGRectGetHeight(b) < 100.0) b = [UIScreen mainScreen].bounds;
    SLDockHintWindow *w = scene ? [[SLDockHintWindow alloc] initWithWindowScene:scene]
                                : [[SLDockHintWindow alloc] initWithFrame:b];
    w.frame = b;
    w.windowLevel = UIWindowLevelAlert + 91.0;
    w.backgroundColor = [UIColor clearColor];
    w.userInteractionEnabled = NO;
    UIViewController *vc = SLCreateStageViewController();   // v0.1.122：逻辑画布控制器（真横屏自动旋转校正）
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.userInteractionEnabled = NO;
    w.rootViewController = vc;
    // v0.1.122：真横屏时提示窗按逻辑画布旋转，提示框贴逻辑屏右上角
    SLApplyDisplayLogicalOrientation(vc.view, b.size);
    SLDockHintView *hint = [[SLDockHintView alloc] initWithFrame:SLTopRightHintFrameForBounds(vc.view.bounds)];
    [vc.view addSubview:hint];
    w.hidden = YES;
    sSLTopRightHintWindow = w;
    sSLTopRightHintView = hint;
}

// ===== v0.1.153：左上角分屏占位提示框（与右上角悬挂提示共存，同一套上滑停顿手势） =====
static SLDockHintWindow *sSLSplitHintWindow = nil;
static SLDockHintView *sSLSplitHintView = nil;
static BOOL sSLSplitHintShown = NO;

static CGRect SLSplitHintSmallFrameForBounds(CGRect bounds) {
    // v0.1.155：默认与右上角悬挂占位同尺寸、同边距的小角标（左上角镜像）
    CGFloat dw = round(SLDockedWidth() * SLDockedScale);
    CGFloat dh = round(dw * (844.0 / 390.0));
    CGRect d = CGRectMake(SLDockSideMargin(), SLDockTopGap(), dw, dh);
    return CGRectInset(d, -6.0, -6.0);
}

static CGRect SLSplitHintExpandedFrameForBounds(CGRect bounds) {
    // v0.1.154/155：向左碰到小角标后展开成「比例 0.50 的上半屏槽位」预览
    CGRect top = CGRectZero, bot = CGRectZero, seam = CGRectZero;
    SLSplitSolveLayout(bounds.size, 0.5, &top, &bot, &seam);
    return top;
}

static CGRect SLSplitHintFrameForBounds(CGRect bounds) {
    return SLSplitHintSmallFrameForBounds(bounds);
}

static void SLEnsureSplitHintWindow(void) {
    if (sSLSplitHintWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    CGRect b = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    if (CGRectGetWidth(b) < 100.0 || CGRectGetHeight(b) < 100.0) b = [UIScreen mainScreen].bounds;
    SLDockHintWindow *w = scene ? [[SLDockHintWindow alloc] initWithWindowScene:scene]
                                : [[SLDockHintWindow alloc] initWithFrame:b];
    w.frame = b;
    // v0.1.154：大分屏占位在下半层（Alert+90），右上角小悬挂占位（Alert+91）始终清晰可见
    w.windowLevel = UIWindowLevelAlert + 90.0;
    w.backgroundColor = [UIColor clearColor];
    w.userInteractionEnabled = NO;
    UIViewController *vc = SLCreateStageViewController();
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.userInteractionEnabled = NO;
    w.rootViewController = vc;
    SLApplyDisplayLogicalOrientation(vc.view, b.size);
    SLDockHintView *hint = [[SLDockHintView alloc] initWithFrame:SLSplitHintFrameForBounds(vc.view.bounds) forSplit:YES];
    [vc.view addSubview:hint];
    w.hidden = YES;
    sSLSplitHintWindow = w;
    sSLSplitHintView = hint;
}

/// v0.1.81：细腻沙尘粒子场——羽状簇分布的软点纹理细粒，双频湍流慢速上浮飘散。
typedef struct {
    CGFloat x, y;
    CGFloat vx, vy;
    CGFloat size;
    CGFloat delay;
    CGFloat life;
    CGFloat turbAmp;
    CGFloat turbFreq;
    CGFloat phase;
    CGFloat alpha;
    int tint;
} SLDustParticle;

static CGImageRef SLDustMakeSoftDot(CGFloat r, CGFloat g, CGFloat b) {
    const int dim = 12;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, dim, dim, 8, dim * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (!ctx) { CGColorSpaceRelease(cs); return NULL; }
    CGFloat comps[8] = { r, g, b, 0.95, r, g, b, 0.0 };
    CGFloat locs[2] = { 0.0, 1.0 };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    if (grad) {
        CGContextDrawRadialGradient(ctx, grad, CGPointMake(dim / 2.0, dim / 2.0), 0.0,
                                    CGPointMake(dim / 2.0, dim / 2.0), dim / 2.0, 0);
        CGGradientRelease(grad);
    }
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return img;
}

@interface SLDustField : UIView {
@public
    CGImageRef dots[4];
}
@property (nonatomic, assign) NSInteger count;
@property (nonatomic, assign) SLDustParticle *particles;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, assign) CFAbsoluteTime beganAt;
@property (nonatomic, assign) CFAbsoluteTime total;
@property (nonatomic, copy) void (^finish)(BOOL finished);
- (void)start;
@end

@implementation SLDustField
- (void)dealloc {
    [_link invalidate];
    if (_particles) free(_particles);
    for (int i = 0; i < 4; i++) if (dots[i]) CGImageRelease(dots[i]);
}
- (void)start {
    _beganAt = CFAbsoluteTimeGetCurrent();
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(slTick)];
    [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)slTick {
    CFAbsoluteTime t = CFAbsoluteTimeGetCurrent() - _beganAt;
    if (t >= _total || !self.window) {
        [_link invalidate];
        _link = nil;
        void (^cb)(BOOL) = _finish;
        _finish = nil;
        [self removeFromSuperview];
        if (cb) cb(YES);
        return;
    }
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
    (void)rect;
    CFAbsoluteTime t = CFAbsoluteTimeGetCurrent() - _beganAt;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    for (NSInteger i = 0; i < _count; i++) {
        const SLDustParticle *p = &_particles[i];
        CGFloat lt = t - p->delay;
        if (lt < 0.0 || lt > p->life) continue;
        CGFloat u = lt / p->life;
        CGFloat w = lt * p->turbFreq + p->phase;
        CGFloat x = p->x + p->vx * lt
                  + sinf((float)w) * p->turbAmp * u
                  + cosf((float)(w * 2.1 + p->phase)) * p->turbAmp * 0.35 * u;
        CGFloat y = p->y + p->vy * lt + 14.0 * lt * lt
                  + cosf((float)(w * 0.85)) * p->turbAmp * 0.75 * u;
        CGFloat a = p->alpha * powf((float)(1.0 - u), 1.55f) * MIN(1.0, lt / 0.08);
        if (a <= 0.004) continue;
        CGImageRef dot = dots[p->tint];
        CGFloat sz = p->size * (1.0 - 0.20 * u);
        if (dot) {
            CGContextSetAlpha(ctx, a);
            CGContextDrawImage(ctx, CGRectMake(x - sz / 2.0, y - sz / 2.0, sz, sz), dot);
        } else {
            CGContextSetRGBFillColor(ctx, 0.93, 0.97, 1.0, a);
            CGContextFillEllipseInRect(ctx, CGRectMake(x - sz / 2.0, y - sz / 2.0, sz, sz));
        }
    }
    CGContextSetAlpha(ctx, 1.0);
}
@end

/// v0.1.92：浮窗控制区全局驱动状态（_UISystemGestureManager 通道调用）
static SLWindow *sSLGlobalCtlWindow = nil;
static SLControlKind sSLGlobalCtlKind = SLControlKindNone;
static CGPoint sSLGlobalCtlDown = {0, 0};
static CGPoint sSLGlobalCtlLast = {0, 0};
static CFTimeInterval sSLGlobalCtlDownTime = 0;
static CFTimeInterval sSLGlobalCtlLastTime = 0;
static CGPoint sSLGlobalCtlVelocity = {0, 0};
static BOOL sSLGlobalCtlDriving = NO;   // 已越过起手阈值 ⇒ 开始驱动拖动/拉伸
static BOOL sSLGlobalCtlEnded = NO;
static NSUInteger sSLGlobalCtlLogCount = 0;
/// v0.1.96：全屏退场等待序列（新触发废掉旧等待链，避免重复开窗）
static NSUInteger sSLOpenWaitSeq = 0;

static NSString *SLControlKindName(SLControlKind kind) {
    switch (kind) {
        case SLControlKindGrabber: return @"横条把手";
        case SLControlKindCornerRight: return @"右下圆弧";
        case SLControlKindCornerLeft: return @"左下圆弧";
        case SLControlKindStow: return @"收纳细条";
        case SLControlKindRotateCanvas: return @"画面转90°";
        case SLControlKindSplitSeam: return @"分屏接缝";
        default: return @"无";
    }
}

#pragma mark - v0.1.150 双窗上下分屏（V1：对半上下 + 接缝把手拖比例）

/// 形态（V1 只做形态 1 对半上下）：左右各 8pt、顶部让开灵动岛/状态栏、底部 10pt、缝 10pt；
/// 卡片仍按「整屏画布等比缩放」放进各自槽位（槽位比画布窄时居中留边，绝不改场景尺寸）。
static const CGFloat SLSplitSideMargin = 8.0;
static const CGFloat SLSplitBottomMargin = 10.0;
static const CGFloat SLSplitSeamGap = 10.0;
static const CGFloat SLSplitRatioMin = 0.30;
static const CGFloat SLSplitRatioMax = 0.70;
static const CGFloat SLSplitSeamBarW = 44.0;
static const CGFloat SLSplitSeamBarH = 5.0;
static const CGFloat SLSplitSeamHitPad = 16.0;

static BOOL sSLSplitApplied = NO;        // 分屏布局当前生效中
static BOOL sSLSplitSuspended = NO;      // 因横屏宽条 / 键盘全屏 暂时让位（几何交给它们，不还原）
static CGFloat sSLSplitRatioCache = -1.0;   // >=0 时优先于设置（拖动中的实时比例）
static UIView *sSLSplitSeamView = nil;   // 接缝把手命中视图（挂在槽 0 窗口根视图上）
static UIView *sSLSplitSeamBar = nil;    // 接缝把手可见白条
static BOOL sSLSplitSeamDragged = NO;    // 本次全局通道触摸是否真的拖过（点了才算点按）
static NSUInteger sSLSplitLogCount = 0;
static NSUInteger sSLSplitLayoutLogCount = 0;   // 「分屏布局」日志封顶
static NSUInteger sSLSplitDragLogCount = 0;     // 「接缝拖动」日志封顶
static NSUInteger sSLSplitRestoreLogCount = 0;  // 「退出分屏」日志封顶
static CGFloat sSLSplitAppliedRatio = -1.0;     // 上次已套用的比例
static CGSize sSLSplitAppliedScreen = { 0.0, 0.0 };   // 上次已套用的逻辑屏尺寸
static CGRect sSLSplitAppliedTop = { { 0.0, 0.0 }, { 0.0, 0.0 } };      // 上次已套用的上槽
static CGRect sSLSplitAppliedBottom = { { 0.0, 0.0 }, { 0.0, 0.0 } };   // 上次已套用的下槽
// ===== v0.1.152：拖动不换画布（流畅）+ 上滑停顿触发分屏占位 + 拖到顶/底关窗 =====
static BOOL sSLSplitCanvasStale = NO;        // 拖动中没换画布 ⇒ 松手后要补一次画布再等比落位
static NSInteger sSLSplitCloseIntent = 0;    // 拖动中的关闭意图：0 无 / 1 关上面那扇 / 2 关下面那扇
static BOOL sSLSplitSeamBarHot = NO;         // 白条当前是否处于「变红＝松手关窗」态
// v0.1.155：关窗门槛从 0.22/0.78 收得更远（超出 0.30~0.70 正常区后还要再滑约 150pt），防误关
static const CGFloat SLSplitCloseGateTop = 0.10;      // 比例拖到比这个还小 ⇒ 进入「关上面那扇」区
static const CGFloat SLSplitCloseGateBottom = 0.90;   // 比例拖到比这个还大 ⇒ 进入「关下面那扇」区
static BOOL sSLSplitCloseToFullscreen = NO;    // v0.1.156：关窗后另一扇丝滑铺满全屏
static BOOL sSLSplitPending = NO;            // 分屏占位中（上半屏已放 App，下方等选第 2 个）
static NSInteger sSLSplitPendingSlot = -1;   // 占位那扇窗的槽位
static BOOL sSLSplitSession = NO;            // 本次分屏由上滑停顿发起（只有它才允许进两窗上下分屏）
static BOOL sSLSplitPendingApplied = NO;     // 占位几何已套用
static CGSize sSLSplitPendingScreen = { 0.0, 0.0 };
static CGRect sSLSplitPendingTop = { { 0.0, 0.0 }, { 0.0, 0.0 } };
// ===== v0.1.166：接缝左右轻扫交换上下 + 白条拖动拉长弹性 =====
static BOOL sSLSplitSwapped = NO;            // 上下互换（窗口槽位 1 在上、槽位 0 在下）
static BOOL sSLSplitSeamSwiped = NO;         // 本次接缝拖动已判为横向轻扫（不再改比例/关闭区）
static CGFloat sSLSplitSeamStretch = 0.0;    // 白条拉长/加粗弹性量 0~1（拖动中随位移增长，松手回弹）
static BOOL sSLSplitSeamSnapBar = NO;        // 白条尺寸变化用回弹动画（松手/轻扫收尾）
static const CGFloat SLSplitSeamStretchW = 18.0;   // 白条最大拉长增量（44 → 62）
static const CGFloat SLSplitSeamStretchH = 2.6;    // 白条最大加粗增量（5 → 7.6）
static BOOL sSLSplitSwapInProgress = NO;           // v0.1.166b：接缝轻扫换位进行中（换画布不补 0.3s 重排踢）
static const NSTimeInterval SLSplitSwapDuration = 0.34;   // v0.1.166c：两窗卡片移动互换动画时长（秒）
// ===== v0.1.167：混合双窗（横屏视频窗 374×173 + 竖屏大卡 374×598） =====
static BOOL sSLSplitMixed = NO;                    // 当前生效布局=混合（一横一竖）
static BOOL sSLSplitAppliedMixed = NO;             // 上次已套用的布局是否混合
static CGFloat sSLSplitMixedOffset = 0.0;          // 混合态上下拖的 ±8pt 弹性偏移（不改比例）
static const CGFloat SLSplitMixedElasticMax = 8.0; // 弹性偏移上限（pt）
static CGRect sSLSplitSeamHitRectCache = { { 0.0, 0.0 }, { 0.0, 0.0 } };   // 当前接缝命中区（等分/混合统一缓存）
// ===== v0.1.196：长按接缝把手 ⇒ 弹选择器原位替换上半/下半 App =====
static NSUInteger sSLSplitLongPressSeq = 0;       // 定时器代次（拖走/松手/新手势 ⇒ 递增作废）
static BOOL sSLSplitLongPressFired = NO;          // 本次全局通道触摸已触发长按（松手不再按点按改比例）
static NSInteger sSLSplitLongPressHalf = 0;       // 本次长按默认预选的半区（0 上 / 1 下）
static const NSTimeInterval SLSplitLongPressDuration = 0.45;
static NSUInteger sSLSplitReplaceLogCount = 0;

/// v0.1.166：上下互换后位于上槽的窗口槽位（0/1）
static NSInteger SLSplitTopWindowSlot(void) {
    return sSLSplitSwapped ? 1 : 0;
}

/// v0.1.166：窗口槽位在上/下槽中的位置（0 = 上卡 / 1 = 下卡）
static NSInteger SLSplitPositionForWindowSlot(NSInteger windowSlot) {
    return (windowSlot == SLSplitTopWindowSlot()) ? 0 : 1;
}

static BOOL SLSplitEnabledSetting(void) {
    return [SLSettingString(@"splitLayout", @"0") isEqualToString:@"1"];
}

static CGFloat SLSplitSavedRatio(void) {
    NSString *s = SLSettingString(@"splitRatio", @"0.5");
    CGFloat r = s ? (CGFloat)[s doubleValue] : 0.5;
    if (!(r > 0.0)) r = 0.5;
    if (r < SLSplitRatioMin) r = SLSplitRatioMin;
    if (r > SLSplitRatioMax) r = SLSplitRatioMax;
    return r;
}

static void SLSplitSaveRatio(CGFloat r) {
    if (r < SLSplitRatioMin) r = SLSplitRatioMin;
    if (r > SLSplitRatioMax) r = SLSplitRatioMax;
    SLSetSettingString(@"splitRatio", [NSString stringWithFormat:@"%.3f", (double)r]);
}

static CGFloat SLSplitCurrentRatio(void) {
    if (sSLSplitRatioCache >= 0.0) return sSLSplitRatioCache;
    return SLSplitSavedRatio();
}

static void SLSplitSetRatio(CGFloat r) {
    if (r < SLSplitRatioMin) r = SLSplitRatioMin;
    if (r > SLSplitRatioMax) r = SLSplitRatioMax;
    sSLSplitRatioCache = r;
}

/// 顶部让位：竖屏取状态栏/灵动岛底 + 6pt（取不到用 54pt）；逻辑横屏（844x390）只留 8pt。
/// v0.1.154：按逻辑屏尺寸缓存 —— 接缝拖动每帧都会调求解器，不再每次遍历 connectedScenes 读 statusBarFrame。
/// v0.1.195（S6）：缓存加 5s TTL —— 状态栏高度会话中途变化（如刘海 App 进出）时 5s 内自愈，
/// 拖动每帧仍走缓存，不回退 v0.1.154 的性能收益（过期重算只是每 5s 一次 connectedScenes 遍历）。
static CGSize sSLSplitTopInsetScreen = { 0.0, 0.0 };
static CGFloat sSLSplitTopInsetCache = -1.0;
static CFTimeInterval sSLSplitTopInsetAt = 0.0;
static CGFloat SLSplitTopInsetForScreen(CGSize screen) {
    if (screen.width > screen.height + 1.0) return 8.0;
    if (sSLSplitTopInsetCache >= 0.0 && CGSizeEqualToSize(sSLSplitTopInsetScreen, screen) &&
        CACurrentMediaTime() - sSLSplitTopInsetAt < 5.0) {
        return sSLSplitTopInsetCache;
    }
    CGFloat top = 54.0;
    @try {
        UIWindowScene *fallback = nil;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)sc;
            if (!fallback) fallback = ws;
            if (ws.activationState == UISceneActivationStateForegroundActive) { fallback = ws; break; }
        }
        CGRect sb = fallback ? fallback.statusBarManager.statusBarFrame : CGRectZero;
        if (!CGRectIsNull(sb) && !CGRectIsEmpty(sb)) {
            CGFloat h = MIN(CGRectGetMaxY(sb), sb.size.height);
            if (h >= 20.0 && h <= 120.0) top = h + 6.0;
        }
    } @catch (NSException *e) {}
    sSLSplitTopInsetScreen = screen;
    sSLSplitTopInsetCache = top;
    sSLSplitTopInsetAt = CACurrentMediaTime();
    return top;
}

/// 求解：给定逻辑屏尺寸与上下比例 ⇒ 上槽 / 下槽 / 接缝条矩形（都在逻辑屏坐标）
static void SLSplitSolveLayout(CGSize screen, CGFloat ratio, CGRect *outTop, CGRect *outBottom, CGRect *outSeam) {
    CGFloat side = SLSplitSideMargin;
    CGFloat top = SLSplitTopInsetForScreen(screen);
    CGFloat bottom = SLSplitBottomMargin;
    CGFloat availH = screen.height - top - bottom - SLSplitSeamGap;
    if (availH < 80.0) availH = MAX(80.0, screen.height - SLSplitSeamGap);
    CGFloat w = screen.width - side * 2.0;
    CGFloat hTop = round(availH * ratio);
    CGFloat hBot = availH - hTop;
    if (outTop) *outTop = CGRectMake(side, top, w, hTop);
    if (outBottom) *outBottom = CGRectMake(side, top + hTop + SLSplitSeamGap, w, hBot);
    if (outSeam) {
        CGFloat seamY = top + hTop + SLSplitSeamGap * 0.5;
        *outSeam = CGRectMake(round(screen.width * 0.5 - SLSplitSeamBarW * 0.5),
                              round(seamY - SLSplitSeamBarH * 0.5), SLSplitSeamBarW, SLSplitSeamBarH);
    }
}

/// v0.1.151：槽位对应的「自适应画布」尺寸 —— 宽恒取规范宽度（390），高按槽位宽高比缩放，
/// 这样画布与槽位同比例：卡片可以铺满整个槽位宽度而画面不拉伸、不裁剪（App 自己按短屏视口重排）。
static CGSize SLSplitCanvasForSlot(CGRect slot, CGSize canonical) {
    CGFloat w = canonical.width > 1.0 ? canonical.width : 390.0;
    CGFloat h = round(w * slot.size.height / MAX(slot.size.width, 1.0));
    if (h < 200.0) h = 200.0;
    if (h > canonical.height - 1.0) h = canonical.height - 1.0;
    return CGSizeMake(w, h);
}

/// v0.1.167：混合双窗几何 —— 一横一竖：视频卡（横屏窗，画布保持 844×390）高度按 16:9 等比算，
/// 大卡（竖屏窗）吃掉剩余高度；默认视频在上 / 大卡在下，videoTop=NO 则大卡在上 / 视频在下；
/// offset 为拖动中的 ±8pt 弹性偏移（只改两卡交界，不改比例）。
static CGFloat SLSplitMixedVideoBaseH(CGSize screen) {
    CGFloat w = screen.width - SLSplitSideMargin * 2.0;
    CGSize vc = SLVideoLandscapeCanvasSize();
    return round(w * vc.height / MAX(1.0, vc.width));
}

static void SLSplitSolveMixedLayout(CGSize screen, BOOL videoTop, CGFloat offset,
                                    CGRect *outVideo, CGRect *outBig, CGRect *outSeam) {
    CGFloat side = SLSplitSideMargin;
    CGFloat top = SLSplitTopInsetForScreen(screen);
    CGFloat bottom = SLSplitBottomMargin;
    CGFloat gap = SLSplitSeamGap;
    CGFloat avail = screen.height - top - bottom - gap;
    if (avail < 120.0) avail = MAX(120.0, screen.height - gap);
    // v0.1.195（S4）：防御性保底 —— avail 必须 ≥ 90+120=210，否则下面「avail-vh<120 ⇒ vh=avail-120」
    // 会算出 vh<90 甚至负值（视频窗高度为 0、大卡越界）。正常 390x844 时 avail≈741 触发不了，纯兜底。
    avail = MAX(avail, 210.0);
    CGFloat w = screen.width - side * 2.0;
    CGFloat vh = SLSplitMixedVideoBaseH(screen) + offset;
    vh = MAX(90.0, MIN(vh, avail - 120.0));
    CGFloat bh = avail - vh;
    CGRect videoR, bigR;
    if (videoTop) {
        videoR = CGRectMake(side, top, w, vh);
        bigR = CGRectMake(side, top + vh + gap, w, bh);
    } else {
        bigR = CGRectMake(side, top, w, bh);
        videoR = CGRectMake(side, top + bh + gap, w, vh);
    }
    if (outVideo) *outVideo = videoR;
    if (outBig) *outBig = bigR;
    if (outSeam) {
        CGFloat seamY = top + (videoTop ? vh : bh) + gap * 0.5;
        *outSeam = CGRectMake(round(screen.width * 0.5 - SLSplitSeamBarW * 0.5),
                              round(seamY - SLSplitSeamBarH * 0.5), SLSplitSeamBarW, SLSplitSeamBarH);
    }
}

/// 接缝把手视图（透明命中层 + 中间 44x5 白条）懒建，挂在槽 0 窗根视图上（逻辑屏坐标，
/// 与卡片/把手同一坐标系）。两窗逻辑屏尺寸一致，缝正好落在两张卡之间。
static UIView *SLSplitSeamHostView(SLWindow *host) {
    if (!host) return nil;
    UIView *root = host.rootViewController.view;
    if (!root) return nil;
    if (!sSLSplitSeamView) {
        UIView *box = [[UIView alloc] initWithFrame:CGRectZero];
        box.backgroundColor = [UIColor clearColor];
        box.opaque = NO;
        box.userInteractionEnabled = YES;
        box.hidden = YES;
        UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
        bar.userInteractionEnabled = NO;
        bar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.62];
        bar.layer.cornerRadius = SLSplitSeamBarH * 0.5;
        bar.layer.shadowColor = [UIColor blackColor].CGColor;
        bar.layer.shadowOpacity = 0.25;
        bar.layer.shadowRadius = 3.0;
        bar.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        [box addSubview:bar];
        // v0.1.195（S8）：target 绑类而不是宿主实例 —— 接缝视图是静态单例，跨会话复用时
        // 首个宿主实例可能已关闭；类方法内部每次从槽 0 现取宿主，不持有旧对象。
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[SLWindow class]
                                                                              action:@selector(sl_splitSeamPan:)];
        pan.minimumNumberOfTouches = 1;
        pan.maximumNumberOfTouches = 1;
        pan.cancelsTouchesInView = NO;
        [box addGestureRecognizer:pan];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:[SLWindow class]
                                                                              action:@selector(sl_splitSeamTap:)];
        tap.numberOfTapsRequired = 1;
        tap.cancelsTouchesInView = NO;
        [tap requireGestureRecognizerToFail:pan];
        [box addGestureRecognizer:tap];
        // v0.1.196：长按接缝把手 ⇒ 替换上半/下半分屏 App（桌面/本地触摸路径）
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:[SLWindow class]
                                                                                         action:@selector(sl_splitSeamLongPress:)];
        lp.minimumPressDuration = 0.45;
        lp.allowableMovement = 12.0;
        lp.cancelsTouchesInView = NO;
        [box addGestureRecognizer:lp];
        [tap requireGestureRecognizerToFail:lp];
        sSLSplitSeamView = box;
        sSLSplitSeamBar = bar;
    }
    if (sSLSplitSeamView.superview != root) {
        [sSLSplitSeamView removeFromSuperview];
        [root addSubview:sSLSplitSeamView];
    }
    return sSLSplitSeamView;
}

/// 速度平滑：每帧瞬时速度 (Δp/Δt) 与上帧平滑值 35/65 混合，贴近 UIPan 的速度手感
static void SLGlobalCtlSamplePoint(CGPoint p) {
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = now - sSLGlobalCtlLastTime;
    if (dt > 0.0008) {
        CGFloat instX = (p.x - sSLGlobalCtlLast.x) / dt;
        CGFloat instY = (p.y - sSLGlobalCtlLast.y) / dt;
        sSLGlobalCtlVelocity.x = sSLGlobalCtlVelocity.x * 0.35 + instX * 0.65;
        sSLGlobalCtlVelocity.y = sSLGlobalCtlVelocity.y * 0.35 + instY * 0.65;
    }
    sSLGlobalCtlLast = p;
    sSLGlobalCtlLastTime = now;
}

/// v0.1.92：当前这扇窗是否正由全局控制会话驱动（本地 pan/tap 此时必须让位）
static BOOL SLGlobalControlOwnsWindow(SLWindow *w) {
    return w != nil && sSLGlobalCtlWindow == w && sSLGlobalCtlDownTime > 0.0 && !sSLGlobalCtlEnded;
}

/// v0.1.95：判断目标 App 此刻是否正占着系统全屏前台（桌面布局/前台轮询双判据）
static BOOL SLTargetIsFullscreenForeground(NSString *bundleId) {
    if (bundleId.length == 0 || [bundleId isEqualToString:@"com.apple.springboard"]) return NO;
    if (SLFrontLayoutHasBundleId(bundleId)) return YES;
    return [SLFrontmostAppBundleId() isEqualToString:bundleId];
}

/// v0.1.97：模拟一次物理 Home 键按下（IOHID keyboard usagePage=0x0C usage=0x40）。
/// 走 SpringBoard 的 _menuButtonDown:/_menuButtonUp:，Face ID 机型同样消费该事件源。
typedef void *(*SLHIDKeyboardEventCreator)(CFAllocatorRef, uint64_t, uint16_t, uint16_t, Boolean, uint32_t);
static BOOL SLSimulateHomeButtonHID(UIApplication *sb) {
    SEL downSel = NSSelectorFromString(@"_menuButtonDown:");
    SEL upSel = NSSelectorFromString(@"_menuButtonUp:");
    if (![sb respondsToSelector:downSel] || ![sb respondsToSelector:upSel]) return NO;
    void *handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
    if (!handle) return NO;
    SLHIDKeyboardEventCreator create = (SLHIDKeyboardEventCreator)dlsym(handle, "IOHIDEventCreateKeyboardEvent");
    if (!create) return NO;
    @try {
        void *evDown = create(kCFAllocatorDefault, mach_absolute_time(), 0x0C, 0x40, YES, 0);
        if (!evDown) return NO;
        ((void (*)(id, SEL, void *))objc_msgSend)(sb, downSel, evDown);
        CFRelease((CFTypeRef)evDown);
        void *evUp = create(kCFAllocatorDefault, mach_absolute_time(), 0x0C, 0x40, NO, 0);
        if (!evUp) return NO;
        ((void (*)(id, SEL, void *))objc_msgSend)(sb, upSel, evUp);
        CFRelease((CFTypeRef)evUp);
        return YES;
    } @catch (NSException *e) {
        SLLog(@"[window] 模拟 Home HID 异常: %@", e.reason);
        return NO;
    }
}

/// v0.1.97：所有退桌面入口都失败时，一次性打印真机 SpringBoard 上与 home/menu/deactivate 相关的方法名，
/// 下一次按真实 selector 精确接入，避免继续盲试。
static BOOL sSLHomeProbeLogged = NO;
static void SLProbeHomeSelectorsOnce(void) {
    if (sSLHomeProbeLogged) return;
    sSLHomeProbeLogged = YES;
    NSArray<NSString *> *keys = @[ @"home", @"Home", @"menu", @"Menu", @"deactivate", @"Deactivate",
                                   @"ReturnToHome", @"background", @"Background", @"transitionRequest" ];
    for (NSString *cn in @[ @"SpringBoard", @"SBMainWorkspace", @"SBUIController", @"SBSceneManagerCoordinator" ]) {
        Class c = NSClassFromString(cn);
        id obj = nil;
        if ([cn isEqualToString:@"SpringBoard"]) {
            obj = [UIApplication sharedApplication];
        } else if (c && [c respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
            obj = ((id (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"sharedInstance"));
        } else if (c && [c respondsToSelector:NSSelectorFromString(@"sharedInstanceIfExists")]) {
            obj = ((id (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"sharedInstanceIfExists"));
        }
        if (!obj) continue;
        NSMutableArray<NSString *> *hits = [NSMutableArray array];
        for (Class cur = [obj class]; cur && cur != [NSObject class]; cur = class_getSuperclass(cur)) {
            unsigned int count = 0;
            Method *ms = class_copyMethodList(cur, &count);
            for (unsigned int i = 0; i < count; i++) {
                NSString *nm = NSStringFromSelector(method_getName(ms[i]));
                for (NSString *k in keys) {
                    if ([nm containsString:k]) { [hits addObject:nm]; break; }
                }
            }
            if (ms) free(ms);
        }
        NSArray<NSString *> *shown = [hits count] > 36 ? [hits subarrayWithRange:NSMakeRange(0, 36)] : hits;
        SLLog(@"[window] 退桌面探针 %@（%lu 个）⇒ %@", cn, (unsigned long)[hits count],
              [shown count] > 0 ? [shown componentsJoinedByString:@", "] : @"无匹配方法");
    }
}

/// ===== v0.1.183：live-cover 原地缩（设置键 liveCover，默认开）=====
/// 开全屏前台 App 时不再「先退桌面再开窗」：卡片先以整屏几何盖上屏幕（真内容/占位），
/// openSessionForBundleId: 抓走 scene 层那一瞬间屏幕上就是整屏卡 ⇒ 不露黑；
/// 「退桌面」被完全藏在盖住之后（sl_liveCoverRevealIfNeeded），首帧就绪再从整屏缩成浮窗
/// ⇒ 视觉上就是原地缩，不再出现「缩回桌面 → 再冒出来」的两段感。
static BOOL SLLiveCoverEnabled(void) { return SLSettingBool(@"liveCover", YES); }

/// ===== v0.1.179：全屏「原地缩成浮窗」用的整屏虚像 =====
/// 问题：目标就是当前全屏 App 时，Slip 必须先把 App 退回桌面（否则系统全屏宿主与卡片会同时显示同一 App），
/// 于是用户看到的是「App 缩回桌面 → 停顿 → 又冒出一张浮窗再缩」。
/// 方案：退桌面之前先抓一张整屏快照（虚像）盖在最上层 —— 用户在虚像后面看不到系统退桌面转场；
/// 等卡片内容就绪（或 0.22s 兜底）后，让**虚像从整屏原地缩到目标位置**，缩到位再把真卡片换上（同一几何位置）。
/// 观感就是「全屏 App 原地缩成浮窗」，桌面只在虚像缩小过程中从后面露出来。
static UIWindow *sSLGhostWindow = nil;
static UIView *sSLGhostView = nil;

/// 抓整屏快照视图：优先 UIScreen 私有 snapshotViewAfterScreenUpdates:，兜底 _UICreateScreenUIImage()
static UIView *SLCaptureScreenGhostView(void) {
    UIView *v = nil;
    @try {
        UIScreen *scr = [UIScreen mainScreen];
        SEL sel = NSSelectorFromString(@"snapshotViewAfterScreenUpdates:");
        if ([scr respondsToSelector:sel]) {
            v = ((id (*)(id, SEL, BOOL))objc_msgSend)(scr, sel, NO);
        }
    } @catch (NSException *e) {
        SLLog(@"[window] 整屏虚像 UIScreen 快照异常: %@", e.reason);
    }
    if (v) return v;
    @try {
        void *h = dlopen("/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore", RTLD_NOW);
        UIImage *(*create)(void) = h ? (UIImage *(*)(void))dlsym(h, "_UICreateScreenUIImage") : NULL;
        if (create) {
            UIImage *img = create();
            if (img) return [[UIImageView alloc] initWithImage:img];
        }
    } @catch (NSException *e) {
        SLLog(@"[window] 整屏虚像兜底快照异常: %@", e.reason);
    }
    return nil;
}

static BOOL SLGhostActive(void) {
    return sSLGhostView != nil && sSLGhostWindow != nil;
}

/// 显示整屏虚像（盖在 Slip 卡片窗之上、系统转场之上）。失败返回 NO（老逻辑照常兜底）。
static NSUInteger sSLGhostWatchdogSeq = 0;
static void SLGhostRemove(void);   // v0.1.180：前向声明（看门狗块里要用）

static BOOL SLGhostShow(void) {
    // v0.1.181：整屏虚像默认关闭（设置键 fsGhost，默认 0）—— 用户反馈快照的「冻结画面再缩」
    // 不如原来自然。关掉后回到 v0.1.178 的自然路径：系统自己把 App 缩回桌面（真实动画），
    // 卡片在落位等待后再从整屏缩成小窗（真内容、无淡入、无过冲）。画中画抑制等其余修复全部保留。
    // 快照代码与看门狗都保留，改设置键 fsGhost=1 可随时重新启用。
    if (!SLSettingBool(@"fsGhost", NO)) {
        SLLog(@"[window] 整屏虚像 已关闭（fsGhost=0）⇒ 走自然路径：系统退桌面 + 卡片整屏缩入");
        return NO;
    }
    if (SLGhostActive()) return YES;
    // v0.1.180：抓快照前先把 Slip 自己还在屏上的浮层即时收掉 —— 否则它们会被冻进快照里
    // （扇形菜单收起动画 / 右上占位框），跟着虚像一起缩，看起来就是「手势残留」。
    [[SLFanMenu shared] dismissNow];
    [SLWindow showTopRightDockHint:NO hot:NO];
    [SLWindow showSplitDockHint:NO hot:NO];
    UIView *snap = SLCaptureScreenGhostView();
    if (!snap) {
        SLLog(@"[window] 整屏虚像 抓取失败 ⇒ 退回原「退桌面再开窗」动画");
        return NO;
    }
    CGSize ls = SLDisplayLogicalSize();
    CGSize winSize = [UIScreen mainScreen].bounds.size;
    UIWindowScene *ws = nil;
    CGRect wsBounds = CGRectZero;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        ws = (UIWindowScene *)sc;
        if (ws.activationState == UISceneActivationStateForegroundActive) break;
    }
    if (!ws) {
        SLLog(@"[window] 整屏虚像 无可用 windowScene ⇒ 放弃");
        return NO;
    }
    wsBounds = ws.coordinateSpace.bounds;
    if (wsBounds.size.width > 1.0 && wsBounds.size.height > 1.0) winSize = wsBounds.size;
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:ws];
    w.frame = (CGRect){ CGPointZero, winSize };
    w.windowLevel = UIWindowLevelStatusBar + 3.0;   // 高于 Slip 卡片窗（+1.x）与选择器/设置（+2）
    w.backgroundColor = [UIColor clearColor];
    w.userInteractionEnabled = NO;   // 纯展示：万一来不及撤也不挡任何触摸
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.frame = (CGRect){ CGPointZero, winSize };
    w.rootViewController = vc;
    SLApplyDisplayLogicalOrientation(vc.view, winSize);   // 与卡片同一套逻辑画布坐标
    snap.frame = (CGRect){ CGPointZero, ls };
    snap.layer.cornerRadius = 0.0;
    snap.layer.masksToBounds = YES;
    [vc.view addSubview:snap];
    w.hidden = NO;
    sSLGhostWindow = w;
    sSLGhostView = snap;
    SLLog(@"[window] 整屏虚像 已盖上 逻辑屏=%.0fx%.0f 快照类=%@（退桌面转场被它盖住，后面再原地缩成浮窗）",
          ls.width, ls.height, NSStringFromClass([snap class]));
    // v0.1.180：看门狗 —— 无论后面哪条路忘了撤（开窗被同目标早退/会话失败/定时器竞态），
    // 2.0s 后虚像必须从屏幕上消失，绝不允许「整屏冻在快照那一帧」。
    NSUInteger seq = ++sSLGhostWatchdogSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (seq == sSLGhostWatchdogSeq && SLGhostActive()) {
            SLLog(@"[window] 整屏虚像 看门狗超时 ⇒ 强制撤下（2.0s 内没等到缩放接管）");
            SLGhostRemove();
        }
    });
    return YES;
}

static void SLGhostRemove(void) {
    sSLGhostWatchdogSeq++;   // v0.1.180：正常撤下 ⇒ 作废尚未触发的看门狗
    UIView *v = sSLGhostView;
    UIWindow *w = sSLGhostWindow;
    sSLGhostView = nil;
    sSLGhostWindow = nil;
    if (v) [v removeFromSuperview];
    if (w) { w.hidden = YES; w.rootViewController = nil; }
    if (v || w) SLLog(@"[window] 整屏虚像 已撤下");
}

/// v0.1.95 ~ v0.1.98：把当前全屏前台的目标 App 退回桌面，避免「全屏 + 浮窗」同时存在。
/// 按可用私有入口依次降级，全部 respondsToSelector + @try 包裹；返回实际使用的入口名。
static NSString *SLDismissFullscreenForSmallWindow(NSString *bundleId) {
    // v0.1.179：退桌面这一下会让抖音/哔哩哔哩等全屏视频请求「自动启动画中画」，
    // 与 Slip 自己的小窗撞车（快捷面板两个按钮、全屏 App 手势开窗都经过这里）。
    // 临时把 SBAllowAutoPIP 关掉，2.5s 后恢复原值 —— 手动点 App 内画中画按钮不受影响。
    SLSlSuppressAutoPiPForDismiss();
    UIApplication *sb = [UIApplication sharedApplication];
    NSMutableArray<NSString *> *tried = [NSMutableArray array];

    // 0) v0.1.98：参考 gracesplit gsSimulateHomePress —— iOS 16 真机可用的 Home 入口是
    //    _simulateHomeButtonPressWithCompletion:（带 completion block，不是旧的 _simulateHomeButtonPress）。
    //    同 gsScheduleHomePress 先切全局队列再回主线程，避开当前手势提交/SpringBoard 事务重入。
    SEL homePressSel = NSSelectorFromString(@"_simulateHomeButtonPressWithCompletion:");
    if ([sb respondsToSelector:homePressSel]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                @try {
                    ((void (*)(id, SEL, void (^)(void)))objc_msgSend)(sb, homePressSel, ^{
                        SLLog(@"[window] 模拟 Home 回调完成");
                    });
                } @catch (NSException *e) {
                    SLLog(@"[window] 模拟 Home 异常: %@", e.reason);
                }
            });
        });
        return @"SpringBoard._simulateHomeButtonPressWithCompletion:";
    }

    // 1) SBUIController：iOS 16 上仍可能保留单击 Home 事件入口
    Class uiCls = NSClassFromString(@"SBUIController");
    id ui = nil;
    if (uiCls && [uiCls respondsToSelector:NSSelectorFromString(@"sharedInstanceIfExists")]) {
        ui = ((id (*)(id, SEL))objc_msgSend)(uiCls, NSSelectorFromString(@"sharedInstanceIfExists"));
    }
    if (!ui && uiCls && [uiCls respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
        ui = ((id (*)(id, SEL))objc_msgSend)(uiCls, NSSelectorFromString(@"sharedInstance"));
    }
    for (NSString *nm in @[ @"handleHomeButtonSinglePressUp", @"clickedMenuButton" ]) {
        SEL sel = NSSelectorFromString(nm);
        if (ui && [ui respondsToSelector:sel]) {
            @try {
                ((void (*)(id, SEL))objc_msgSend)(ui, sel);
                return [@"SBUIController." stringByAppendingString:nm];
            } @catch (NSException *e) {
                [tried addObject:[NSString stringWithFormat:@"UIController %@异常:%@", nm, e.reason]];
            }
        }
    }

    // 2) 物理 Home 键 HID 事件（_menuButtonDown:/Up: + IOHIDEvent）
    if (SLSimulateHomeButtonHID(sb)) return @"SpringBoard._menuButtonDown:/_menuButtonUp:(HID)";

    SEL deactSel = NSSelectorFromString(@"deactivateApplication:");
    Class wsCls = NSClassFromString(@"SBMainWorkspace");
    id ws = (wsCls && [wsCls respondsToSelector:NSSelectorFromString(@"sharedInstance")])
        ? ((id (*)(id, SEL))objc_msgSend)(wsCls, NSSelectorFromString(@"sharedInstance")) : nil;
    Class ctrlCls = NSClassFromString(@"SBApplicationController");
    id ctrl = (ctrlCls && [ctrlCls respondsToSelector:NSSelectorFromString(@"sharedInstance")])
        ? ((id (*)(id, SEL))objc_msgSend)(ctrlCls, NSSelectorFromString(@"sharedInstance")) : nil;
    id sbApp = nil;
    SEL appSel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
    if (ctrl && [ctrl respondsToSelector:appSel]) {
        @try { sbApp = ((id (*)(id, SEL, id))objc_msgSend)(ctrl, appSel, bundleId); }
        @catch (NSException *e) { [tried addObject:@"SBApplicationController异常"]; }
    }
    if (ws && sbApp && [ws respondsToSelector:deactSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(ws, deactSel, sbApp);
            return @"SBMainWorkspace.deactivateApplication:";
        } @catch (NSException *e) {
            [tried addObject:[NSString stringWithFormat:@"deactivateApplication异常:%@", e.reason]];
        }
    }

    // 3) SBMainWorkspace 回主屏转场请求
    SEL reqSel = NSSelectorFromString(@"transitionRequestForActivationReturnToHome");
    SEL execSel = NSSelectorFromString(@"executeTransitionRequest:");
    if (ws && [ws respondsToSelector:reqSel] && [ws respondsToSelector:execSel]) {
        @try {
            id req = ((id (*)(id, SEL))objc_msgSend)(ws, reqSel);
            if (req) {
                ((void (*)(id, SEL, id))objc_msgSend)(ws, execSel, req);
                return @"SBMainWorkspace.transitionRequestForActivationReturnToHome";
            }
        } @catch (NSException *e) {
            [tried addObject:[NSString stringWithFormat:@"transitionRequest异常:%@", e.reason]];
        }
    }
    // v0.1.96：iOS 16 上 handleGotoHomeScreenShortcut: 挂在 SBMainWorkspace 而非 UIApplication
    SEL wsHomeShortcut = NSSelectorFromString(@"handleGotoHomeScreenShortcut:");
    if (ws && [ws respondsToSelector:wsHomeShortcut]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(ws, wsHomeShortcut, nil);
            return @"SBMainWorkspace.handleGotoHomeScreenShortcut:";
        } @catch (NSException *e) {
            [tried addObject:[NSString stringWithFormat:@"ws homeShortcut异常:%@", e.reason]];
        }
    }
    SEL homeShortcut = NSSelectorFromString(@"handleGotoHomeScreenShortcut:");
    if ([sb respondsToSelector:homeShortcut]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(sb, homeShortcut, nil);
            return @"SpringBoard.handleGotoHomeScreenShortcut:";
        } @catch (NSException *e) {
            [tried addObject:[NSString stringWithFormat:@"homeShortcut异常:%@", e.reason]];
        }
    }
    SEL simHome = NSSelectorFromString(@"_simulateHomeButtonPress");
    if ([sb respondsToSelector:simHome]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(sb, simHome);
            return @"UIApplication._simulateHomeButtonPress";
        } @catch (NSException *e) {
            [tried addObject:[NSString stringWithFormat:@"simulateHome异常:%@", e.reason]];
        }
    }
    SEL launchSel = @selector(launchApplicationWithIdentifier:suspended:);
    if ([sb respondsToSelector:launchSel]) {
        @try {
            ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(sb, launchSel, @"com.apple.springboard", NO);
            return @"launchApplicationWithIdentifier:com.apple.springboard";
        } @catch (NSException *e) {
            [tried addObject:[NSString stringWithFormat:@"launchSpringBoard异常:%@", e.reason]];
        }
    }
    SLProbeHomeSelectorsOnce();
    return [NSString stringWithFormat:@"无可用入口(%@)", [tried componentsJoinedByString:@"|"]];
}

@implementation SLWindow {
    SLCardView *_card;
    SLGrabberView *_chrome;
    SLStowBarView *_stowBar;   // v0.1.28 D1：右侧收纳细条
    SLWindowState _stowedPrevState;
    BOOL _handleAtBottom;      // v0.1.29：卡片贴顶时把手翻到卡片底部
    UIPanGestureRecognizer *_topPan;
    UITapGestureRecognizer *_topTap;
    // v0.1.33（D3 改版）：卡片外侧左右下角圆弧拉伸手柄缩放
    SLCornerGripView *_cornerGripR;
    SLCornerGripView *_cornerGripL;
    BOOL _gripsShown;          // v0.1.34：上帧手柄是否可见（用于出现时 Q 弹）
    BOOL _gripShownR;          // v0.1.38：上帧右侧圆弧是否显示（浮卡贴右边缘时只显左弧）
    BOOL _gripShownL;          // v0.1.38：上帧左侧圆弧是否显示
    UIPanGestureRecognizer *_cornerPan;
    // v0.1.45：悬挂态透明交互盾（参考 flyme 的 floatingDockInteractionShield：点按识别器直接挂在盾上，
    // UIKit 原生命中卡片/容差区，直接点悬挂卡即回浮卡，不依赖根视图手势坐标判定）
    SLDockShieldView *_dockShield;
    UITapGestureRecognizer *_dockTap;
    UIPanGestureRecognizer *_dockSlidePan;   // v0.1.75：悬挂卡主体四向滑动兜底
    CGPoint _dockSlideStart;                 // v0.1.75：悬挂手势起点（屏幕坐标）
    BOOL _dockSlideActive;
    NSInteger _dockSlideDir;                 // 1=左 2=右 3=上 4=下
    BOOL _resizeActive;
    BOOL _resizeRightCorner;   // 本次拉伸抓的是右下角（NO=左下角）
    CGRect _resizeStartFrame;
    CGFloat _resizeStartScale;
    CGFloat _scalePreview;     // 拉伸过程中的预览比例；0 表示用设置值
    NSTimeInterval _lastTopTapTime;
    NSUInteger _singleTapSeq;
    // v0.1.35（D4 双窗口）：本窗口占的槽位、本次打开时刻（满了踢最早开的）、自己的托管会话
    NSInteger _slot;
    NSTimeInterval _openStamp;
    SLSceneSession *_session;
    // v0.1.19：开窗前的 keyWindow，关窗后恢复（对齐 flyme-multitasking-ios）
    UIWindow *_previousKeyWindow;
    SLWindowState _state;
    NSString *_bundleId;
    BOOL _open;
    BOOL _closing;
    BOOL _autoDockPending;
    NSUInteger _autoDockSeq;
    BOOL _loggedContentScale;
    CGPoint _dragStartCenter;
    CGSize _dragVisualSize;
    // v0.1.8：当前已挂载的主画面栈 / 键盘栈（主栈指针没变就原地复用，不再摘掉重挂）
    UIView *_mountedSceneStack;
    UIView *_mountedKeyboardStack;
    BOOL _keyboardFullscreen;      // v0.1.99：键盘弹出时顺滑铺满全屏，收起后缩回浮窗
    NSUInteger _keyboardSeq;
    BOOL _keyboardSeen;            // v0.1.100：最近一次场景发布里的键盘层存在状态（只处理变化）
    BOOL _keyboardDesired;         // v0.1.100：最近一次键盘过渡的目标（YES=铺满全屏 / NO=缩回浮卡）
    BOOL _kbEarlyCanvasSwitch;     // v0.1.165：收键盘起手提前下发短屏契约期间，禁止 didPublishSceneStack 改卡片几何
    BOOL _kbReturning;             // v0.1.166c：收键盘回分屏的弹簧过渡期间，禁止 didPublishSceneStack 改卡片几何（直到收尾换短画布）
    // v0.1.123：真横屏｜底角手势浮卡贴左（v0.1.124：避开灵动岛/刘海安全区）
    BOOL _openFromGesture;
    // v0.1.127：开窗入场动画（①手势起点弹出 / ②全屏缩回逆放大 / ③通用弹性入场 + ④内容淡入）
    CGPoint _openOrigin;
    CGFloat _openDiameter;   // v0.1.128：>0 = 从该直径的圆形 App 图标内部弹出
    BOOL _openHasOrigin;
    BOOL _openFromFullscreen;
    BOOL _floatOnlyOpen;            // v0.1.176：外部「Slip 浮窗」按钮 ⇒ 强制浮卡起步 + 关掉自动吸附右下角
    BOOL _classicZoomOpen;          // v0.1.177：外部按钮开窗 ⇒ 用经典 0.88→1.0 丝滑缩放入场
    // v0.1.178：全屏缩成小窗 —— 卡片先停在「正好整屏」等首帧就绪，再一次性丝滑缩到目标位
    BOOL _pendingFullscreenShrink;
    BOOL _pendingFullscreenShrinkHasGhost;   // v0.1.179：这次有整屏虚像（虚像缩，卡片在目标位等着接管）
    CGRect _pendingFullscreenShrinkFrame;
    CGFloat _pendingFullscreenShrinkScale;
    BOOL _liveCoverFlow;       // v0.1.183：live-cover 原地缩流程（卡片先整屏盖住，退桌面藏在盖住之后）
    BOOL _liveCoverRevealed;   // v0.1.183：已经盖着退桌面（reveal 幂等门）
    UIView *_liveCoverSnap;    // v0.1.185：盖屏用的整屏快照占位（逐像素复刻刚才的屏幕，杜绝「正在打开…」闪黑）
    // v0.1.124：真横屏
    BOOL _handleOnLeft;            // 把手竖条在卡片左侧（默认右侧）
    CGRect _preDockFloatFrame;     // 挂靠前浮卡原位置（挂靠点按恢复时回这里，不再强制居中）
    BOOL _hasPreDockFloatFrame;
    BOOL _kbLandscapeZoom;         // 真横屏键盘放大态（浮窗整体放大只显示输入框+键盘）
    CGRect _kbPrevVisualFrame;     // 放大前浮卡可视矩形
    CGSize _kbPrevBoundsSize;      // 放大前卡片逻辑 bounds（浮卡尺寸）
    BOOL _kbHasPrevFrame;
    // v0.1.102：竖屏下托管 App 进入横屏（视频全屏播放）⇒ 只让浮窗变横屏宽条
    BOOL _videoLandscape;
    UIInterfaceOrientation _videoLandscapeOrientation;
    NSUInteger _videoLandscapeSeq;
    UIButton *_rotateCanvasButton;   // v0.1.136：手动「画面转 90°」兜底（App 没跟着转时自己按）
    // v0.1.139：旋转按钮被两条路各调一次（全局控制通道 + UIButton target-action）⇒ 一次点击跳两档；
    // 在方法里加冷却，只认第一次，第二条路直接丢弃（日志可证）。
    CFAbsoluteTime _lastRotateTapTime;
    NSUInteger _rotateTapLogCount;
    // v0.1.149：撤掉「退出横屏」按钮（以及它背后的竖屏强转 / HID 注入点击两条路）。
    // 原因：实测无论写竖屏契约还是注入点击 App 自己的控件，抖音/哔哩哔哩都退不干净；退出全屏一律交给
    // App 自己的按钮（唯一被验证正常的路径），Slip 不再提供这个按钮。
    // v0.1.150：双窗上下分屏（V1 形态：对半上下 + 接缝把手拖比例）
    BOOL _splitActive;                  // 本窗正被分屏布局接管（位置/尺寸由求解器给）
    NSInteger _splitSlot;               // 0 = 上卡 / 1 = 下卡；未参与分屏 = -1
    CGRect _splitCardFrame;             // 当前分屏卡框（视觉矩形）
    UIVisualEffectView *_splitVeil;     // v0.1.156：拖动时的模糊遮瑕层
    UIView *_collapseSnap;              // v0.1.159：收键盘「快照缩入」的临时快照层
    BOOL _splitExpandToFullscreen;      // v0.1.157：关掉另一扇后本窗直接铺满全屏
    NSUInteger _splitExpandSeq;         // v0.1.157：铺满弹簧会话号（防兜底定时器与 republish 双触发）
    CGRect _preSplitVisualFrame;        // 进分屏前的视觉卡框（退出分屏时还原）
    BOOL _preSplitVisualValid;
    SLWindowState _preSplitState;       // 进分屏前的形态（浮卡/挂靠/收纳，退出分屏时还原）
    // v0.1.103 连续几何弹簧：切画布前抓旧视觉几何，过渡期隐藏操作件，弹簧收尾后恢复
    BOOL _videoChromeHidden;
    CGPoint _videoFromCenter;
    CGSize _videoFromVisualSize;
    CGSize _videoFromLogicalSize;
    // v0.1.14：触摸认领诊断（前 2 次打日志，证明卡片内触摸没穿透）
    NSUInteger _hitLogCount;
    // v0.1.17：顶部区触摸诊断（前 2 次打日志，确认透明区手势确实命中）
    NSUInteger _topHitLogCount;
    NSUInteger _topGestureLogCount;
    // v0.1.18：hitTest 入口诊断（每次开窗重置，前 4 次打日志，直接观测窗口是否收到触摸）
    NSUInteger _entryLogCount;
    NSUInteger _dockNearLogCount;   // v0.1.44：悬挂卡 10pt 容差命中日志（前 8 次）
    NSUInteger _dockHitLogCount;    // v0.1.46：悬挂态 hitTest 判给交互盾日志（前 6 次）
    // v0.1.47：窗口 sendEvent: 直接捕获悬挂态触摸（不依赖 hitTest/手势/层级）
    NSUInteger _dockEventLogCount;
    NSUInteger _dockGlobalLogCount;   // v0.1.48：全局触摸拦截日志（前 8 次）
    // v0.1.52：对齐 flyme transitionFloatingWindowToCentered → setFloatingApplicationInputBlocked:YES，
    // 恢复浮卡动画期间保持输入屏蔽（盾盖住整卡 + 宿主视图禁用交互），动画 completion 才解除
    BOOL _dockRestoreBlocking;
    // v0.1.55：对齐 flyme homeDockGesture + OPPO 小窗 —「全屏 App 底部中段停驻上滑 ⇒ 收成小窗」
    BOOL _dockHintActive;    // 本窗由上滑停驻进入 ⇒ 浮卡态常驻右上角悬挂提示，拖入即挂右上角
    BOOL _dockHintWanted;    // 类方法开窗前一次性置位，openWithBundleId: 消费
    BOOL _dockHintDockTopRight; // v0.1.60：松手于右上角占位框 ⇒ 直接右上挂靠（不先出浮卡）
    BOOL _dockHintHot;       // 拖动中卡片进入提示区 ⇒ 提示高亮「松手悬挂」
    BOOL _dockHintShown;     // 上一帧提示是否可见（只打变化日志）
    SLDockHintView *_dockHint;
    // v0.1.70：同 App 全屏去重监控（先观察到前台不是目标 App，之后目标 App 再成为前台 ⇒ 关小窗保留全屏）
    BOOL _dedupeArmed;
    BOOL _dedupeArmLogged;   // v0.1.71：就绪日志只打一次（目标离开系统全屏布局）
    NSUInteger _dedupeHitCount; // v0.1.96：连续命中系统全屏布局 2 次才判定真实全屏重开，防止刚退桌面后瞬态抖动误关
    // v0.1.70：圆弧手柄隐藏状态；v0.1.90 起语义改成「没碰到圆弧就隐藏」（默认 YES）
    BOOL _gripsIdleHidden;
    BOOL _gripsIdleTimerArmed;
    NSTimeInterval _gripsLastActivity;
    BOOL _gripsTouching;        // v0.1.90：手指正按在圆弧命中区里（松手后 0.6s 淡出）
    CGFloat _gripScaleLogged;   // v0.1.72：上次打印的圆弧缩放比例（变化 ≥4% 才打日志）
    CGFloat _gripRadiusLogged;  // v0.1.75：上次打印的卡片圆角（变化时同步日志）
    // v0.1.73：把手竖向快滑跟手变形（1=上滑收拢关闭 / 2=下滑展开全屏）与展开黑垫
    NSInteger _swipeMorphMode;
    CGFloat _swipeMorphProgress;
    CGFloat _swipeTriggerY;
    // v0.1.74：快滑识别窗口 / 方向一致性 / 横向漂移中断
    CFAbsoluteTime _grabPanBeganAt;
    CFAbsoluteTime _swipeMorphBeganAt;
    CGFloat _swipeMorphTriggerX;
    CGFloat _swipeMorphDir;   // -1 上滑、+1 下滑（translation 坐标）
    BOOL _swipeMorphUsedInPan; // v0.1.77：本 pan 已进入并弹回/完成 ⇒ 禁止兜底快滑再次触发
    CGRect _swipeMorphBaseFrame;
    CGFloat _swipeMorphBaseRadius;
    UIView *_morphBackdrop;
    BOOL _expandHandoffSent;  // v0.1.80：交还全屏只发一次（定时器与动画 completion 共用守卫）
    CFAbsoluteTime _expandCloseAt; // v0.1.82：展开起点，确保系统激活动画结束后才撤快照
    // v0.1.73：上滑停驻松手于右上角占位框 ⇒ 开窗时从系统卡片矩形弹簧缩到悬挂位
    CGRect _dockAnimStartRect;
}

/// v0.1.51：悬挂卡点按屏蔽期开关。animateCardToFrame: 会在 Began 当帧同步把 _state 切回 Float
/// 并在 animations block 里立刻调 syncChromeFrame，若不加这道屏蔽，托管 scene 交互会在手指尚未抬起时
/// 就被重新打开，抖音仍可识别这次点击。抬手（或兜底超时）后解除。
static BOOL sSlDockedTapHostTouchBlocked = NO;

+ (void)setDockedTapHostTouchBlocked:(BOOL)blocked {
    if (sSlDockedTapHostTouchBlocked == blocked) return;
    sSlDockedTapHostTouchBlocked = blocked;
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (w->_open && !w->_closing) [w syncChromeFrame];
    }
}

/// v0.1.48/75：SpringBoard UIApplication sendEvent: / 系统手势仲裁入口调用——
/// 悬挂卡命中只登记起点并保持宿主持久禁用，不立刻回浮卡；由 Began/Moved/Ended 状态机
/// 统一判定「点按恢复浮卡」或「主体四向滑动切角」，整串触摸期间远程 scene 收不到任何输入。
+ (BOOL)handleGlobalDockedTouchAtPoint:(CGPoint)point {
    if (![self hasDockedTapAtPoint:point]) return NO;
    [self handleGlobalDockedTouchBeganAtPoint:point];
    return YES;
}

+ (void)handleGlobalDockedTouchBeganAtPoint:(CGPoint)point {
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w->_open || w->_closing || !SLWindowStateIsDocked(w->_state)) continue;
        CGRect card = [w visualCardFrame];
        if (!CGRectContainsPoint([w dockedTapFrameForCardFrame:card], point)) continue;
        [self setDockedTapHostTouchBlocked:YES];
        w->_dockSlideStart = point;
        w->_dockSlideActive = YES;
        w->_dockSlideDir = 0;
        if (w->_dockGlobalLogCount < 8) {
            w->_dockGlobalLogCount++;
            SLLog(@"[window] 全局触摸拦截 悬挂卡 于=(%.0f,%.0f) 卡=(%.0f,%.0f;%.0fx%.0f) 卡内=%@ 槽=%ld",
                  point.x, point.y, CGRectGetMinX(card), CGRectGetMinY(card), card.size.width, card.size.height,
                  CGRectContainsPoint(card, point) ? @"是" : @"否", (long)slot);
        }
        return;
    }
}

+ (void)handleGlobalDockedTouchMovedToPoint:(CGPoint)point {
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w->_open || w->_closing || !w->_dockSlideActive || !SLWindowStateIsDocked(w->_state)) continue;
        CGFloat dx = point.x - w->_dockSlideStart.x;
        CGFloat dy = point.y - w->_dockSlideStart.y;
        if (hypot(dx, dy) < SLDockSlideMinDistance) return;
        if (fabs(dx) > fabs(dy) * 1.3) w->_dockSlideDir = (dx < 0.0) ? 1 : 2;     // 1=左 2=右
        else if (fabs(dy) > fabs(dx) * 1.3) w->_dockSlideDir = (dy < 0.0) ? 3 : 4; // 3=上 4=下
        return;
    }
}

+ (void)handleGlobalDockedTouchEndedAtPoint:(CGPoint)point cancelled:(BOOL)cancelled {
    (void)point;
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w->_open || w->_closing || !w->_dockSlideActive) continue;
        w->_dockSlideActive = NO;
        NSInteger dir = w->_dockSlideDir;
        w->_dockSlideDir = 0;
        if (!SLWindowStateIsDocked(w->_state)) return;
        if (cancelled || dir == 0) {
            [w handleDockShieldTouchDown];   // 点按（或取消）⇒ 恢复居中浮卡
        } else {
            [w sl_dockSlideToDirection:dir]; // 四向滑动 ⇒ 滑到对应角落悬挂
        }
        return;
    }
}

/// v0.1.54：系统手势管理器抢占前只判定，不改形态、不记日志。
+ (BOOL)hasDockedTapAtPoint:(CGPoint)point {
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w->_open || w->_closing || !SLWindowStateIsDocked(w->_state)) continue;
        if (CGRectContainsPoint([w dockedTapFrameForCardFrame:[w visualCardFrame]], point)) return YES;
    }
    return NO;
}

/// 找点所在的浮窗控制区（只认浮卡/收纳态；悬挂态交给悬挂交互盾/吞串路径）
+ (SLWindow *)sl_controlWindowForPoint:(CGPoint)point kind:(SLControlKind *)outKind {
    if (outKind) *outKind = SLControlKindNone;
    // v0.1.150：分屏接缝把手优先（命中区在上下两卡之间，接缝视图挂在槽 0 窗）
    if (sSLSplitApplied && !sSLSplitSuspended && sSLSplitSeamView && !sSLSplitSeamView.hidden) {
        SLWindow *host = [self windowForSlot:0];
        if (host && host->_open && !host->_closing) {
            if (CGRectContainsPoint(sSLSplitSeamHitRectCache, point)) {
                if (outKind) *outKind = SLControlKindSplitSeam;
                return host;
            }
        }
    }
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w->_open || w->_closing || w.hidden) continue;
        CGPoint p = point;   // v0.1.122：调用方已转逻辑屏坐标
        SLControlKind kind = SLControlKindNone;
        if (w->_state == SLWindowStateStowed) {
            if (CGRectContainsPoint([w stowBarHitFrame], p)) kind = SLControlKindStow;
        } else if (w->_videoChromeHidden) {
            continue;   // v0.1.103：横竖过渡全程让位给宿主视频，不认领把手/退出按钮
        } else if (w->_splitActive) {
            // v0.1.194：分屏接管期间只认接缝把手（循环前已拦截）——其余命中区全关。
            // cornerGripsVisible 的 !_splitActive 门只挡普通浮卡分支，混合分屏的横屏视频窗
            // 原本会从 _videoLandscape 分支漏过：顶部把手能被拖出槽位、隐藏的转屏按钮照样能中
            continue;
        } else if (w->_videoLandscape && !w->_keyboardFullscreen) {
            // v0.1.102：横屏宽条收起圆弧/悬挂；v0.1.114：保留顶部把手（可拖动）
            // v0.1.136：再加一个「画面转 90°」手动兜底按钮
            // v0.1.149：撤掉「退出横屏」按钮（退出全屏交给 App 自己的按钮）
            if (CGRectContainsPoint([w rotateCanvasHitFrame], p)) {
                kind = SLControlKindRotateCanvas;
            } else if (CGRectContainsPoint([w topHandleHitFrameForCardFrame:[w visualCardFrame]], p)) {
                kind = SLControlKindGrabber;
            }
        } else if (w->_state == SLWindowStateFloat && !w->_keyboardFullscreen && w.cornerGripsVisible) {
            // v0.1.150：分屏接管期间把手/圆弧都不认领（只有接缝把手能动）
            if (CGRectContainsPoint([w topHandleHitFrameForCardFrame:[w visualCardFrame]], p)) {
                kind = SLControlKindGrabber;
            } else if (SLSettingBool(@"cornerResize", YES)) {
                CGRect cf = [w visualCardFrame];
                if ([w cornerGripRightVisibleForCardFrame:cf] &&
                    CGRectContainsPoint([w cornerHitFrameForCardFrame:cf right:YES], p)) {
                    kind = SLControlKindCornerRight;
                } else if ([w cornerGripLeftVisibleForCardFrame:cf] &&
                           CGRectContainsPoint([w cornerHitFrameForCardFrame:cf right:NO], p)) {
                    kind = SLControlKindCornerLeft;
                }
            }
        }
        if (kind != SLControlKindNone) {
            if (outKind) *outKind = kind;
            return w;
        }
    }
    return nil;
}

/// v0.1.92：全局通道接管期间暂停本地 pan/tap，避免同一根手指被两套状态机各算一遍
- (void)sl_suspendLocalControls {
    _topPan.enabled = NO;
    _topTap.enabled = NO;
    _cornerPan.enabled = NO;
}

- (void)sl_resumeLocalControls {
    _topPan.enabled = YES;
    _topTap.enabled = YES;
    _cornerPan.enabled = YES;
}

+ (SLControlKind)controlKindAtPoint:(CGPoint)point {
    SLControlKind kind = SLControlKindNone;
    [self sl_controlWindowForPoint:point kind:&kind];
    return kind;
}

+ (void)globalControlBeganAtPoint:(CGPoint)point {
    sSLGlobalCtlWindow = nil;
    sSLGlobalCtlKind = SLControlKindNone;
    sSLGlobalCtlDriving = NO;
    sSLGlobalCtlEnded = NO;
    sSLGlobalCtlVelocity = CGPointZero;
    sSLSplitLongPressSeq++;     // v0.1.196：新手势 ⇒ 作废上一次长按定时器
    sSLSplitLongPressFired = NO;
    sSLSplitSeamDragged = NO;   // v0.1.150：新的一根手指，接缝拖动标记先清零
    sSLSplitSeamSwiped = NO;    // v0.1.166：横向轻扫判定也清零
    sSLSplitMixedOffset = 0.0;  // v0.1.167：混合态弹性偏移复位
    SLControlKind kind = SLControlKindNone;
    SLWindow *w = [self sl_controlWindowForPoint:point kind:&kind];
    if (!w) return;
    // v0.1.196：长按默认预选「最近活跃那半」—— 必须在 activateWindowSlot 之前取（接缝宿主是槽 0 窗）
    NSInteger lpHalf = (kind == SLControlKindSplitSeam) ? [self sl_splitActiveHalfForReplace] : 0;
    sSLGlobalCtlWindow = w;
    sSLGlobalCtlKind = kind;
    sSLGlobalCtlDown = point;
    sSLGlobalCtlLast = point;
    sSLGlobalCtlDownTime = sSLGlobalCtlLastTime = CACurrentMediaTime();
    [w activateWindowSlot];
    // v0.1.92：全局通道成为本根手指的唯一驱动；本地 pan/tap 暂停，避免双倍位移
    [w sl_suspendLocalControls];
    if (kind == SLControlKindSplitSeam) {
        // v0.1.196：长按接缝把手（0.45s 未拖动）⇒ 弹选择器替换上半/下半分屏 App
        sSLSplitLongPressHalf = lpHalf;
        NSUInteger seq = ++sSLSplitLongPressSeq;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SLSplitLongPressDuration * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (seq != sSLSplitLongPressSeq || sSLSplitLongPressFired) return;
            if (sSLGlobalCtlKind != SLControlKindSplitSeam) return;
            if (sSLGlobalCtlWindow == nil || sSLGlobalCtlDownTime <= 0.0 || sSLGlobalCtlEnded) return;
            if (sSLGlobalCtlDriving || sSLSplitSeamDragged) return;
            sSLSplitLongPressFired = YES;
            [SLWindow sl_splitPromptReplaceAppAtHalf:sSLSplitLongPressHalf];
        });
    }
    if (kind == SLControlKindCornerRight || kind == SLControlKindCornerLeft) {
        // v0.1.90 圆弧默认隐藏、碰到才显示；App 前台 sendEvent 可能收不到 ⇒ 全局通道按下即亮出
        CGPoint lp = point;
        [w sl_revealGripsAtPoint:lp];
    }
    if (sSLGlobalCtlLogCount < 12) {
        sSLGlobalCtlLogCount++;
        SLLog(@"[window] 全局控制按下 %@ 于=(%.0f,%.0f) 槽=%ld",
              SLControlKindName(kind), point.x, point.y, (long)w->_slot);
    }
}

+ (void)globalControlMovedToPoint:(CGPoint)point {
    SLWindow *w = sSLGlobalCtlWindow;
    if (!w || sSLGlobalCtlEnded) return;
    if (!w->_open || w->_closing) return;
    if (sSLGlobalCtlKind == SLControlKindRotateCanvas) return;
    // v0.1.150：分屏接缝把手——按手指逻辑 y 直接重排两窗（绝对映射，重复调用不叠加位移）
    if (sSLGlobalCtlKind == SLControlKindSplitSeam) {
        SLGlobalCtlSamplePoint(point);
        CGPoint seamT = CGPointMake(point.x - sSLGlobalCtlDown.x, point.y - sSLGlobalCtlDown.y);
        CGFloat dSeam = hypot(seamT.x, seamT.y);
        if (!sSLGlobalCtlDriving && dSeam < 3.0) return;
        if (!sSLGlobalCtlDriving) {
            sSLGlobalCtlDriving = YES;
            sSLSplitSeamDragged = YES;
            sSLSplitSeamSwiped = NO;
            sSLSplitLongPressSeq++;   // v0.1.196：开始拖动 ⇒ 作废长按定时器
            SLLog(@"[split] 接缝开始拖动 于=(%.0f,%.0f)", point.x, point.y);
        }
        // v0.1.166：横向占优 ⇒ 判定为「左右轻扫换位」：只拉长白条，不改比例、不进关闭区
        if (!sSLSplitSeamSwiped && fabs(seamT.x) > 8.0 && fabs(seamT.x) > fabs(seamT.y) * 1.25) {
            sSLSplitSeamSwiped = YES;
        }
        if (sSLSplitSeamSwiped) {
            sSLSplitSeamStretch = MIN(1.0, fabs(seamT.x) / 90.0);
            [self sl_refreshSplitLayout:NO];
            return;
        }
        if (sSLSplitMixed) {
            // v0.1.167：混合态上下拖不改比例，只给 ±8pt 弹性偏移（松手按方向决定换位 / 退出 / 回弹）
            sSLSplitMixedOffset = SLSplitMixedElasticMax * (seamT.y / (fabs(seamT.y) + 48.0));
            sSLSplitSeamStretch = MIN(1.0, fabs(seamT.y) / 140.0);
            [self sl_refreshSplitLayout:NO];
            return;
        }
        sSLSplitSeamStretch = MIN(1.0, dSeam / 140.0);
        [self sl_splitDragToY:point.y];
        return;
    }
    SLGlobalCtlSamplePoint(point);
    CGFloat dist = hypot(point.x - sSLGlobalCtlDown.x, point.y - sSLGlobalCtlDown.y);
    CGPoint viewP = point;
    CGPoint downView = sSLGlobalCtlDown;
    CGPoint t = CGPointMake(viewP.x - downView.x, viewP.y - downView.y);
    BOOL isCorner = (sSLGlobalCtlKind == SLControlKindCornerRight || sSLGlobalCtlKind == SLControlKindCornerLeft);
    if (!sSLGlobalCtlDriving) {
        CGFloat threshold = isCorner ? 3.0 : 5.0;
        if (dist < threshold) return;
        sSLGlobalCtlDriving = YES;
        if (isCorner) {
            [w sl_handleCornerPanPhase:UIGestureRecognizerStateBegan translation:CGPointZero location:downView];
        } else {
            [w sl_handleGrabberPanPhase:UIGestureRecognizerStateBegan translation:CGPointZero
                               velocity:CGPointZero location:downView];
        }
    }
    if (isCorner) {
        [w sl_handleCornerPanPhase:UIGestureRecognizerStateChanged translation:t location:viewP];
    } else {
        [w sl_handleGrabberPanPhase:UIGestureRecognizerStateChanged translation:t
                           velocity:sSLGlobalCtlVelocity location:viewP];
    }
}

+ (void)globalControlEndedAtPoint:(CGPoint)point cancelled:(BOOL)cancelled {
    SLWindow *w = sSLGlobalCtlWindow;
    SLControlKind kind = sSLGlobalCtlKind;
    BOOL driving = sSLGlobalCtlDriving;
    if (!w || sSLGlobalCtlEnded) {
        if (w) [w sl_resumeLocalControls];
        sSLSplitLongPressSeq++;
        sSLSplitLongPressFired = NO;
        sSLGlobalCtlWindow = nil; sSLGlobalCtlKind = SLControlKindNone;
        sSLGlobalCtlDriving = NO; sSLGlobalCtlEnded = NO;
        sSLGlobalCtlDownTime = 0.0;
        return;
    }
    sSLGlobalCtlEnded = YES;
    BOOL alive = (w->_open && !w->_closing);
    if (alive) {
        CGPoint viewP = point;
        CGPoint downView = sSLGlobalCtlDown;
        CGPoint t = CGPointMake(viewP.x - downView.x, viewP.y - downView.y);
        BOOL isCorner = (kind == SLControlKindCornerRight || kind == SLControlKindCornerLeft);
        if (kind == SLControlKindSplitSeam) {
            sSLSplitLongPressSeq++;   // v0.1.196：松手/取消 ⇒ 作废长按定时器
            BOOL lpFired = sSLSplitLongPressFired;
            sSLSplitLongPressFired = NO;
            // v0.1.150：接缝把手——真拖过 ⇒ 存盘；只是点按 ⇒ 比例回 0.50
            // v0.1.166：未进关闭区且横向轻扫（位移或速度门限，横向占优）⇒ 交换上下两窗（不改比例）
            // v0.1.167：混合态左右 / 下滑 = 视频卡与大卡换位；上滑 = 退出双窗保留大卡；否则弹性回弹
            BOOL seamSwipe = NO;
            if (sSLSplitSeamDragged && !cancelled && sSLSplitCloseIntent == 0) {
                if ((fabs(t.x) > 22.0 || (fabs(sSLGlobalCtlVelocity.x) > 240.0 && fabs(t.x) > 5.0)) &&
                    fabs(t.x) > fabs(t.y)) {
                    seamSwipe = YES;
                }
            }
            if (sSLSplitMixed) {
                BOOL wasDragged = sSLSplitSeamDragged;
                sSLSplitSeamDragged = NO;
                sSLSplitSeamSwiped = NO;
                BOOL vSwipe = NO;
                if (wasDragged && !cancelled &&
                    (fabs(t.y) > 22.0 || (fabs(sSLGlobalCtlVelocity.y) > 240.0 && fabs(t.y) > 5.0)) &&
                    fabs(t.y) > fabs(t.x)) {
                    vSwipe = YES;
                }
                if (wasDragged && seamSwipe) [SLWindow sl_splitSwipeSwap];
                else if (wasDragged && vSwipe && t.y < 0.0) [SLWindow sl_splitMixedExitKeepingBig];
                else if (wasDragged && vSwipe) [SLWindow sl_splitSwipeSwap];
                else if (wasDragged || cancelled || fabs(sSLSplitMixedOffset) > 0.01) {
                    [SLWindow sl_splitMixedOffsetEnded];
                }
            } else if (sSLSplitSeamDragged && seamSwipe) [SLWindow sl_splitSwipeSwap];
            else if (sSLSplitSeamDragged && cancelled) [SLWindow sl_splitDragCancelled];   // v0.1.194：来电/控制中心取消 ⇒ 放弃，不按松手提交
            else if (sSLSplitSeamDragged) [SLWindow sl_splitDragEnded];
            else if (!cancelled && !lpFired) [SLWindow sl_splitResetRatio];   // v0.1.196：长按换 App 后松手不改比例
            sSLSplitSeamDragged = NO;
            sSLSplitSeamSwiped = NO;
        } else if (driving) {
            SLGlobalCtlSamplePoint(point);
            UIGestureRecognizerState st = cancelled ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateEnded;
            if (isCorner) {
                [w sl_handleCornerPanPhase:st translation:t location:viewP];
            } else {
                [w sl_handleGrabberPanPhase:st translation:t velocity:sSLGlobalCtlVelocity location:viewP];
            }
        } else if (!cancelled) {
            // 没越过拖动阈值 ⇒ 视为点按（把手单击切形态/双击关闭；收纳细条单击恢复）
            CFTimeInterval dur = CACurrentMediaTime() - sSLGlobalCtlDownTime;
            // v0.1.149：撤掉「退出横屏」按钮（退出全屏用 App 自己的按钮）
            if (kind == SLControlKindRotateCanvas) {
                [w sl_rotateCanvasTapped];
            } else if (hypot(t.x, t.y) < 12.0 && dur < 0.60 &&
                       (kind == SLControlKindGrabber || kind == SLControlKindStow)) {
                [w sl_handleGrabberTapAtPoint:viewP];
            }
        }
        if (isCorner) [w sl_noteGripsRelease];
    }
    if (w) [w sl_resumeLocalControls];
    sSLGlobalCtlWindow = nil;
    sSLGlobalCtlKind = SLControlKindNone;
    sSLGlobalCtlDriving = NO;
    sSLGlobalCtlEnded = NO;
    sSLGlobalCtlDownTime = 0.0;
}

/// v0.1.64：浮卡把手/角落圆弧/细条命中区。前台 App 时系统主屏手势仲裁会把底部圆弧的触摸
/// 抢走（桌面时主屏手势不生效，所以只有桌面圆弧好使）；让 _UISystemGestureManager 的
/// 保护识别器先认领这一根手指，压住系统主屏手势，同时 cancelsTouchesInView=NO 不吞触摸，
/// 把完整 Moved/Ended 交给我们自己的 _cornerPan / _topPan。
+ (BOOL)hasSlipControlAtPoint:(CGPoint)point {
    // v0.1.150：分屏接缝把手（上下两卡之间，系统手势通道按逻辑屏坐标认领）
    if (sSLSplitApplied && !sSLSplitSuspended && sSLSplitSeamView && !sSLSplitSeamView.hidden) {
        SLWindow *host = [self windowForSlot:0];
        if (host) {
            if (CGRectContainsPoint(sSLSplitSeamHitRectCache, point)) return YES;
        }
    }
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w->_open || w->_closing || w.hidden) continue;
        CGPoint p = point;   // v0.1.122：调用方已转逻辑屏坐标
        if (w->_state == SLWindowStateStowed) {
            // v0.1.92：收纳细条不属于浮卡态（cornerGripsVisible=NO），先判细条再判圆弧可见性
            if (CGRectContainsPoint([w stowBarHitFrame], p)) return YES;
            continue;
        }
        if (w->_videoChromeHidden) continue;   // v0.1.103：横竖过渡全程让位给宿主视频
        if (w->_splitActive) continue;   // v0.1.194：分屏接管期间只认接缝把手（横屏窗此前从 _videoLandscape 分支漏过 !_splitActive 门）
        if (w->_videoLandscape && !w->_keyboardFullscreen) {
            // v0.1.114：横屏宽条——顶部把手命中框（全屏 App 前台时系统手势通道认领拖动）
            // v0.1.149：撤掉「退出横屏」按钮
            if (CGRectContainsPoint([w rotateCanvasHitFrame], p)) return YES;   // v0.1.136
            if (CGRectContainsPoint([w topHandleHitFrameForCardFrame:[w visualCardFrame]], p)) return YES;
            continue;
        }
        if (!w.cornerGripsVisible) continue;
        if (CGRectContainsPoint([w topHandleHitFrameForCardFrame:[w visualCardFrame]], p)) return YES;
        if (!SLSettingBool(@"cornerResize", YES)) continue;
        CGRect cf = [w visualCardFrame];
        if (([w cornerGripRightVisibleForCardFrame:cf] &&
             CGRectContainsPoint([w cornerHitFrameForCardFrame:cf right:YES], p)) ||
            ([w cornerGripLeftVisibleForCardFrame:cf] &&
             CGRectContainsPoint([w cornerHitFrameForCardFrame:cf right:NO], p))) return YES;
    }
    return NO;
}

/// v0.1.88：底角手势触发区（等价 Free 的抢流）。前台 App 的底角起手时，系统主屏上滑手势会先一步
/// 吃掉这根手指，表现为「底角不好拉」；这里让 _UISystemGestureManager 的保护识别器在底角按下时就
/// 认领这根手指，压住系统主屏手势（控制区 cancelsTouchesInView 恒 NO，不吞自己的识别器）。
/// 注意：**不能**并进 hasSlipControlAtPoint: —— 底角正挂着悬挂卡时那条路径要保留「吞整串触摸」
/// 的语义（dock && !ctrl ⇒ cancelsTouchesInView=YES），并进去会把悬挂卡点按放给卡内 App。
+ (BOOL)hasRadialCornerAtPoint:(CGPoint)point {
    if (!SLRadialEnabled()) return NO;
    if (SLCornerGesturePaused(NULL, NULL)) return NO;
    return SLRadialHitCorner(point, SLDisplayLogicalSize(), NULL);
}

/// v0.1.55：是否已有打开的 Slip 窗口（后台上滑停驻手势的门闩：有小窗时让系统主屏手势照常走）。
+ (BOOL)hasOpenWindow {
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (w->_open && !w->_closing) return YES;
    }
    return NO;
}

/// v0.1.60：系统原生上滑悬停时的右上角占位提示框（纯视觉、全穿透，不截系统手势）。
+ (void)showTopRightDockHint:(BOOL)show hot:(BOOL)hot {
    if (show) SLEnsureTopRightHintWindow();
    if (!sSLTopRightHintWindow) return;
    sSLTopRightHintWindow.hidden = !show;
    sSLTopRightHintView.hidden = !show;
    if (show) {
        [sSLTopRightHintView setHot:hot];
        if (!sSLTopRightHintShown) {
            sSLTopRightHintShown = YES;
            CGRect hf = sSLTopRightHintView.frame;
            SLLog(@"[window] 上滑停驻 右上角占位框 显示 区=(%.0f,%.0f;%.0fx%.0f) 上滑卡片碰到即就绪，松手悬挂右上角",
                  hf.origin.x, hf.origin.y, hf.size.width, hf.size.height);
        }
    } else {
        [sSLTopRightHintView setHot:NO];
        if (sSLTopRightHintShown) {
            sSLTopRightHintShown = NO;
            SLLog(@"[window] 上滑停驻 右上角占位框 隐藏");
        }
    }
}

+ (BOOL)pointInTopRightDockHint:(CGPoint)point {
    if (!sSLTopRightHintView || sSLTopRightHintView.hidden) return NO;
    return CGRectContainsPoint(CGRectInset(sSLTopRightHintView.frame, -24.0, -24.0), point);
}

/// v0.1.67：占位提示框的屏幕矩形（未显示返回零矩形）。
+ (CGRect)topRightDockHintFrameInScreen {
    if (!sSLTopRightHintView || sSLTopRightHintView.hidden) return CGRectZero;
    return sSLTopRightHintView.frame;
}

/// v0.1.67 / v0.1.73：上滑后缩小跟手的系统 App 卡片碰到右上角占位框 ⇒ 就绪（提示高亮「松手悬挂」）。
/// 🔴 v0.1.72 仅看矩形相交：悬停确认时卡片还是 78% 整屏（49,33;339x734），天然与右上角提示框相交 ⇒
///    刚出占位框就立刻高亮「松手悬挂」，没拖到右上角也能松手悬挂。v0.1.73 增加缩小门槛：
///    卡片宽度已缩到 ≤ 整屏 60%（拖向右上角/上滑到一定高度后系统卡片明显变小）且与占位框（外扩 8pt）相交。
+ (BOOL)cardRectTouchesTopRightDockHint:(CGRect)cardRect {
    if (CGRectIsEmpty(cardRect) || CGRectIsNull(cardRect)) return NO;
    CGRect hint = [self topRightDockHintFrameInScreen];
    if (CGRectIsEmpty(hint) || CGRectIsNull(hint)) return NO;
    CGSize screen = [UIScreen mainScreen].bounds.size;
    if (screen.width < 1.0) return NO;
    if (CGRectGetWidth(cardRect) > screen.width * 0.60) return NO;
    return CGRectIntersectsRect(cardRect, CGRectInset(hint, -8.0, -8.0));
}

/// v0.1.153：左上角「分屏占位框」——与右上角悬挂提示同时显示、独立高亮，松手按碰到哪个分流。
+ (void)showSplitDockHint:(BOOL)show hot:(BOOL)hot {
    if (show && !SLSplitEnabledSetting()) show = NO;
    if (show) SLEnsureSplitHintWindow();
    if (!sSLSplitHintWindow) {
        sSLSplitHintShown = NO;
        return;
    }
    sSLSplitHintWindow.hidden = !show;
    sSLSplitHintView.hidden = !show;
    if (show) {
        // v0.1.155：初始小角标，卡片向左碰到后才弹性展开成上半屏大槽预览
        BOOL wasExpanded = sSLSplitHintView.expanded;
        [sSLSplitHintView setExpanded:hot];
        [sSLSplitHintView setHot:hot];
        CGRect hostBounds = sSLSplitHintView.superview
            ? sSLSplitHintView.superview.bounds : [UIScreen mainScreen].bounds;
        CGRect want = hot ? SLSplitHintExpandedFrameForBounds(hostBounds)
                          : SLSplitHintSmallFrameForBounds(hostBounds);
        if (!CGRectEqualToRect(sSLSplitHintView.frame, want)) {
            [UIView animateWithDuration:0.26 delay:0.0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                             animations:^{ sSLSplitHintView.frame = want; } completion:nil];
        }
        if (wasExpanded != hot) {
            SLLog(@"[window] 上滑停驻 左上角分屏占位框 %@ 区=(%.0f,%.0f;%.0fx%.0f)",
                  hot ? @"向左碰到 ⇒ 展开上半屏槽位预览" : @"离开 ⇒ 收回小角标",
                  want.origin.x, want.origin.y, want.size.width, want.size.height);
        }
        if (!sSLSplitHintShown) {
            sSLSplitHintShown = YES;
            CGRect hf = SLSplitHintSmallFrameForBounds(hostBounds);
            SLLog(@"[window] 上滑停驻 左上角分屏占位框 显示 区=(%.0f,%.0f;%.0fx%.0f) 向左碰到后展开上半屏槽位",
                  hf.origin.x, hf.origin.y, hf.size.width, hf.size.height);
        }
    } else {
        [sSLSplitHintView setHot:NO];
        [sSLSplitHintView setExpanded:NO];
        sSLSplitHintView.frame = SLSplitHintSmallFrameForBounds(
            sSLSplitHintView.superview ? sSLSplitHintView.superview.bounds : [UIScreen mainScreen].bounds);
        if (sSLSplitHintShown) {
            sSLSplitHintShown = NO;
            SLLog(@"[window] 上滑停驻 左上角分屏占位框 隐藏");
        }
    }
}

+ (BOOL)pointInSplitDockHint:(CGPoint)point {
    if (!sSLSplitHintView || sSLSplitHintView.hidden) return NO;
    return CGRectContainsPoint(CGRectInset(sSLSplitHintView.frame, -24.0, -24.0), point);
}

+ (CGRect)splitDockHintFrameInScreen {
    if (!sSLSplitHintView || sSLSplitHintView.hidden) return CGRectZero;
    return sSLSplitHintView.frame;
}

/// 卡片向左碰到小角标（或已展开的上半屏槽）⇒ 就绪（高亮「松手分屏」）。
/// v0.1.155：加「卡片中心偏左 <46% 屏宽 且高 ≤80% 屏高」门槛 —— 悬停确认时卡片天然压住左上角
/// 小角标，但中心仍居中、高度约 84%，只有真正向左拖才展开。
+ (BOOL)cardRectTouchesSplitDockHint:(CGRect)cardRect {
    if (CGRectIsEmpty(cardRect) || CGRectIsNull(cardRect)) return NO;
    CGRect hint = [self splitDockHintFrameInScreen];
    if (CGRectIsEmpty(hint) || CGRectIsNull(hint)) return NO;
    CGSize screen = [UIScreen mainScreen].bounds.size;
    if (screen.width < 1.0 || screen.height < 1.0) return NO;
    if (CGRectGetMidX(cardRect) > screen.width * 0.46) return NO;
    if (CGRectGetHeight(cardRect) > screen.height * 0.80) return NO;
    return CGRectIntersectsRect(cardRect, CGRectInset(hint, -8.0, -8.0));
}

/// v0.1.175：外部按钮（QuickPanel「Slip 右上悬挂」）触发的悬挂过渡起点矩形。
/// 系统手势那条路有系统卡片松手时的真实矩形（`_dockAnimStartRect`）⇒ dockMorph 0.42s 弹簧缩到右上角；
/// 按钮触发没有这个矩形 ⇒ dockMorph 直接判 NO，只剩 0.34s 的通用弹性入场（几乎看不出动画）。
/// 这里用整块逻辑屏当作「App 还在全屏」的起点，让按钮触发也能看到卡片缩进右上角的过程。
static CGRect SLDockMorphStartRect(void) {
    CGSize s = SLDisplayLogicalSize();
    if (s.width < 100.0 || s.height < 100.0) return CGRectZero;
    return (CGRect){ CGPointZero, s };
}

/// v0.1.55：底部中段停驻上滑触发 —— 把当前全屏前台 App 收成居中浮卡小窗：
/// ① 不受 openMode 设置影响，强制居中浮卡起步；② 不再 0.45s 自动吸附右下角；
/// ③ 浮卡态常驻右上角悬挂提示（`_dockHintActive`），拖入提示区松手即挂靠右上角。
/// v0.1.60：dockedTopRight=YES ⇒ 同一次上滑悬停手指移入右上角占位框松手，直接悬挂右上角。
+ (void)openFullscreenAppAsSmallWindow:(NSString *)bundleId {
    [self openFullscreenAppAsSmallWindow:bundleId dockedTopRight:NO];
}

+ (void)openFullscreenAppAsSmallWindow:(NSString *)bundleId dockedTopRight:(BOOL)dockTopRight {
    [self openFullscreenAppAsSmallWindow:bundleId dockedTopRight:dockTopRight fromCardRect:CGRectZero];
}

+ (void)openFullscreenAppAsSmallWindow:(NSString *)bundleId dockedTopRight:(BOOL)dockTopRight fromCardRect:(CGRect)startRect {
    if (bundleId.length == 0) return;
    if (dockTopRight) {
        // v0.1.168：QuickPanel「Slip 右上悬挂」直接落右上角 —— 先收掉分屏会话/占位，
        // 免得 sl_openWithBundleId: 走 splitDirect 把本窗塞进上/下分屏槽位。
        sSLSplitPending = NO;
        sSLSplitPendingSlot = -1;
        sSLSplitPendingApplied = NO;
        sSLSplitSession = NO;
        sSLSplitCloseToFullscreen = NO;
        [self sl_refreshSplitLayout:NO];
        if ([SLAppPicker shared].isShowing) [[SLAppPicker shared] hide];
    }
    SLWindow *target = nil;
    NSInteger slot = 0;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) { target = w; slot = i; break; }
    }
    if (!target) {
        SLWindow *oldest = [self windowForSlot:0];
        for (NSInteger i = 1; i < SLMaxWindows; i++) {
            SLWindow *w = [self windowForSlot:i];
            if (w->_openStamp < oldest->_openStamp) oldest = w;
        }
        slot = oldest->_slot;
        target = oldest;
        SLLog(@"[window] 多窗口 双窗口已满 ⇒ 关闭最早窗口 槽=%ld 腾位开 %@", (long)slot, bundleId);
    }
    target->_dockHintWanted = YES;
    target->_dockHintDockTopRight = dockTopRight;
    target->_dockAnimStartRect = (dockTopRight && !CGRectIsEmpty(startRect) && !CGRectIsNull(startRect))
        ? startRect : CGRectZero;
    SLLog(@"[window] 上滑停驻 收成小窗 槽=%ld 目标=%@（%@）",
          (long)slot, bundleId,
          dockTopRight ? @"松手于右上角占位框 ⇒ 直接右上挂靠（带悬挂过渡动画）" : @"强制居中浮卡 + 右上角悬挂提示 + 关闭自动吸附");
    [target openWithBundleId:bundleId];
    target->_dockAnimStartRect = CGRectZero;
}

/// v0.1.169：外部按钮入口（QuickPanel「Slip 右上悬挂」）。
/// `openFullscreenAppAsSmallWindow:dockedTopRight:YES` 会置 `_dockHintWanted=YES`，
/// 隐含「系统手势已把全屏收起」的前提，openWithBundleId: 因此跳过了退桌面闸门；
/// 从按钮触发时系统并未收起，直接抓托管 scene 会让底层既没桌面也没全屏 ⇒ 黑屏。
/// 这里显式先模拟 Home 退回桌面并等布局离开，再落右上角；已托管的 App 直接切角，不重开。
+ (void)dockTopRightFrontmostApp:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w || !w->_open || w->_closing || ![w->_bundleId isEqualToString:bundleId]) continue;
        [w activateWindowSlot];
        [w sl_clearCollapseSnap];
        [w sl_setSplitVeil:0.0 frame:CGRectZero];
        if (w->_splitActive) {
            sSLSplitPending = NO;
            sSLSplitPendingSlot = -1;
            sSLSplitPendingApplied = NO;
            sSLSplitSession = NO;
            sSLSplitCloseToFullscreen = NO;
            [self sl_refreshSplitLayout:NO];
        }
        [w animateCardToFrame:[w dockFrame:SLWindowStateDockedTopRight]
                        state:SLWindowStateDockedTopRight];
        SLLog(@"[window] 右上悬挂 已有窗口直接切右上角 槽=%ld 目标=%@", (long)w->_slot, bundleId);
        return;
    }
    if (SLTargetIsFullscreenForeground(bundleId)) {
        if (SLLiveCoverEnabled()) {
            // v0.1.183：live-cover —— 卡片先整屏盖住（开窗即抓层不露黑），首帧就绪后盖着退桌面，
            // 再从整屏缩进右上角（原地缩，看不到退桌面）。hintOpen 路径跳过闸门 ⇒
            // 用 sSLNextOpenShrinkFromFullscreen 补上 ② 分支标记。
            sSLNextOpenLiveCover = YES;
            sSLNextOpenShrinkFromFullscreen = YES;
            SLLog(@"[window] 右上悬挂 live-cover ⇒ 卡片先整屏盖住，退桌面藏在盖住之后 目标=%@", bundleId);
            [self openFullscreenAppAsSmallWindow:bundleId dockedTopRight:YES fromCardRect:SLDockMorphStartRect()];
            return;
        }
        SLGhostShow();   // v0.1.179：先盖整屏虚像，退桌面转场看不见
        NSString *via = SLDismissFullscreenForSmallWindow(bundleId);
        NSUInteger seq = ++sSLOpenWaitSeq;
        SLLog(@"[window] 右上悬挂 当前全屏 ⇒ 先退回桌面再落右上角 目标=%@ 入口=%@", bundleId, via);
        [self sl_waitFullscreenExitForDockTopRight:bundleId seq:seq retries:0 elapsed:0.0];
        return;
    }
    // v0.1.175：不在全屏（例如本来就在桌面）⇒ 直接用整屏当起点，一样能看到缩进右上角的悬挂动画
    // v0.1.177：按钮触发改走经典丝滑缩放（卡片在右上角 0.88→1.0 弹出），不再用整屏当起点
    sSLNextOpenClassicZoom = YES;
    sSLNextOpenShrinkFromFullscreen = YES;   // v0.1.178：整屏缩进右上角
    [self openFullscreenAppAsSmallWindow:bundleId dockedTopRight:YES fromCardRect:SLDockMorphStartRect()];
}

+ (void)sl_waitFullscreenExitForDockTopRight:(NSString *)bundleId
                                        seq:(NSUInteger)seq
                                    retries:(NSInteger)retries
                                    elapsed:(NSTimeInterval)elapsed {
    if (seq != sSLOpenWaitSeq || bundleId.length == 0) return;
    const NSTimeInterval step = 0.05;
    NSTimeInterval next = elapsed + step;
    if (!SLTargetIsFullscreenForeground(bundleId)) {
        NSTimeInterval settle = SLGhostActive() ? 0.08 : SLDismissSettleDelay;   // v0.1.179：有虚像就立刻落位
        SLLog(@"[window] 右上悬挂 全屏退场完成 ⇒ 落右上角 目标=%@ 等待=%.2fs（再等 %.2fs %@）",
              bundleId, next, settle, SLGhostActive() ? @"整屏虚像盖着，直接落位" : @"让系统退桌面转场收尾，悬挂动画才看得见");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(settle * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (seq != sSLOpenWaitSeq) return;
            sSLNextOpenClassicZoom = YES;   // v0.1.177：按钮触发 ⇒ 经典丝滑缩放
            sSLNextOpenShrinkFromFullscreen = YES;   // v0.1.178：整屏缩进右上角
            [self openFullscreenAppAsSmallWindow:bundleId dockedTopRight:YES fromCardRect:SLDockMorphStartRect()];
        });
        return;
    }
    if (next >= 6.0) {
        SLLog(@"[window] 右上悬挂 全屏退场超时 ⇒ 放弃 目标=%@ 等待=%.2fs", bundleId, next);
        SLGhostRemove();   // v0.1.179：放弃开窗必须撤掉整屏虚像
        SLProbeHomeSelectorsOnce();
        return;
    }
    if (retries == 0 && next >= 3.0) {
        NSString *via = SLDismissFullscreenForSmallWindow(bundleId);
        SLLog(@"[window] 右上悬挂 全屏退场重试 目标=%@ 入口=%@ 等待=%.2fs", bundleId, via, next);
        retries = 1;
    }
    // 类方法里 self 是 Class 对象（不会释放），block 直接捕获即可，不需要 weak
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(step * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self sl_waitFullscreenExitForDockTopRight:bundleId seq:seq retries:retries elapsed:next];
    });
}

+ (void)refreshCardCornerRadius {
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) continue;
        w->_card.layer.cornerRadius = SLCardCornerRadius();
        [w syncChromeFrame];   // v0.1.75：圆角变化时圆弧手柄半径/位置同步刷新
    }
}

+ (void)refreshCardShadow {
    CGFloat level = SLCardShadowLevel();
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) continue;
        SLApplyCardShadowLevelToLayer(w->_card.layer, level);
        [w->_card sl_syncCardLayer];
    }
    SLLog(@"[window] 浮窗阴影 刷新 ⇒ %.0f%%", level);
}

+ (instancetype)shared {
    return [self windowForSlot:0];
}

+ (instancetype)windowForSlot:(NSInteger)slot {
    static SLWindow *slots[SLMaxWindows];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSInteger i = 0; i < SLMaxWindows; i++) {
            slots[i] = [[SLWindow alloc] initWithSlot:i];
        }
    });
    if (slot < 0 || slot >= SLMaxWindows) slot = 0;
    return slots[slot];
}

/// v0.1.35（D4 双窗口）：统一开窗入口。
/// ① 已有窗口正展示该 App ⇒ 聚焦它并走「同目标再触发」逻辑（细条恢复 / 挂靠拉回浮卡）；
/// ② 有空闲槽（未开或正在关）⇒ 用空闲槽；
/// ③ 两槽都开着 ⇒ 关掉最早打开的那个，复用它的槽。
+ (void)openOrFocusBundleId:(NSString *)bundleId {
    [self openOrFocusBundleId:bundleId fromCornerGesture:NO];
}

/// v0.1.176：外部按钮（QuickPanel「Slip 浮窗」）入口 —— 打开就是浮卡、不自动吸附右下角。
/// 与 `openOrFocusBundleId:` 的唯一差别就是 `sSLNextOpenFloatOnly`，其余（全屏退桌面闸门、
/// 同目标聚焦、双窗口腾位）完全共用。
+ (void)openFloatCardFromExternal:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    sSLNextOpenFloatOnly = YES;
    sSLNextOpenClassicZoom = YES;      // v0.1.177：按钮触发一律走经典丝滑缩放
    [self openOrFocusBundleId:bundleId];
}

+ (void)setNextOpenOrigin:(CGPoint)point diameter:(CGFloat)diameter hasOrigin:(BOOL)hasOrigin {
    sSLNextOpenOrigin = point;
    sSLNextOpenDiameter = diameter;
    sSLHasNextOpenOrigin = hasOrigin;
}

+ (void)openOrFocusBundleId:(NSString *)bundleId fromCornerGesture:(BOOL)fromCorner {
    if (bundleId.length == 0) return;
    sSLOpenFromCornerGesture = fromCorner;
    if (fromCorner && !sSLHasNextOpenOrigin) {
        // v0.1.127：扇形选中后没有显式起点 ⇒ 用最近选中的格心（逻辑屏坐标）
        SLFanMenu *fan = [SLFanMenu shared];
        if (fan.hasLastSlotCenter) {
            sSLNextOpenOrigin = fan.lastSlotCenter;
            sSLNextOpenDiameter = fan.lastSlotDiameter;
            sSLHasNextOpenOrigin = YES;
        }
    }
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (w->_open && !w->_closing && [w->_bundleId isEqualToString:bundleId]) {
            SLLog(@"[window] 多窗口 聚焦已有窗口 槽=%ld 目标=%@", (long)i, bundleId);
            [self focusWindow:w restoreBundle:bundleId];
            return;
        }
    }
    SLWindow *target = nil;
    NSInteger slot = 0;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) { target = w; slot = i; break; }
    }
    if (!target) {
        SLWindow *oldest = [self windowForSlot:0];
        for (NSInteger i = 1; i < SLMaxWindows; i++) {
            SLWindow *w = [self windowForSlot:i];
            if (w->_openStamp < oldest->_openStamp) oldest = w;
        }
        slot = oldest->_slot;
        target = oldest;
        SLLog(@"[window] 多窗口 双窗口已满 ⇒ 关闭最早窗口 槽=%ld 腾位开 %@", (long)slot, bundleId);
    }
    SLLog(@"[window] 多窗口 打开 槽=%ld 目标=%@", (long)slot, bundleId);
    [target openWithBundleId:bundleId];
}

/// v0.1.36（P0-3）：按活跃槽刷两窗层级（活跃 1001.2 > 非活跃 1001.0；选择器/设置页 1002 仍在上面）。
/// v0.1.154：正在「全屏输入」的窗固定提到 1001.3（仍低于选择器 1002）——分屏里某扇弹键盘时，
/// 另一扇（尤其下面那扇）即使被点到、成了活跃槽，也绝不能盖在键盘全屏窗上面。
+ (void)refreshWindowLevels {
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        CGFloat lv = UIWindowLevelStatusBar + ((i == sSLActiveSlot) ? SLWindowLevelActive : SLWindowLevelIdle);
        if (w && w->_open && !w->_closing && w->_keyboardFullscreen) {
            lv = UIWindowLevelStatusBar + SLWindowLevelActive + 1.0;
        }
        w.windowLevel = lv;
    }
}

/// v0.1.36（P0-1）：另一窗是否正占着同一挂靠侧（避免两卡挂靠完全重合）。
+ (SLWindow *)peerOccupyingDockState:(SLWindowState)state excluding:(SLWindow *)excl {
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (w == excl) continue;
        if (w->_open && !w->_closing && w->_state == state) return w;
    }
    return nil;
}

/// v0.1.36（P0-3/P0-4）：聚焦某窗——置活跃 + 置顶；restoreBundle 非空时走「同目标再触发」恢复（细条/挂靠→浮卡）。
+ (void)focusWindow:(SLWindow *)w restoreBundle:(NSString *)bundleId {
    if (!w) return;
    [w activateWindowSlot];
    [w makeKeyAndVisible];
    if (bundleId.length > 0) [w openWithBundleId:bundleId];
}

/// v0.1.36（P0-1）：重排挂靠避让——两窗挂同侧时把槽 1 挪到槽 0 上方；槽 0 关掉后槽 1 回到底部。
/// 幂等：目标 frame 与当前几乎一致就跳过，靠 completion 再调一次也不会递归。
+ (void)relayoutDockedWindows {
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) continue;
        if (w->_state != SLWindowStateDockedLeft && w->_state != SLWindowStateDockedRight &&
            w->_state != SLWindowStateDockedTopLeft && w->_state != SLWindowStateDockedTopRight) continue;
        CGRect want = [w dockFrame:w->_state];
        if (CGRectGetWidth(want) < 1.0) continue;
        if (SLFramesNearlyEqual(want, [w visualCardFrame])) continue;
        SLLog(@"[window] 多窗口 挂靠避让 槽=%ld ⇒ 挪到 (%.0f,%.0f)", (long)i, want.origin.x, want.origin.y);
        [w animateCardToFrame:want state:w->_state];
    }
}

/// v0.1.36（P0-4）：下角上滑手势的触发语义。
/// 0 窗 ⇒ 开 target；1 窗 ⇒ target 在窗内聚焦/恢复，否则开第二窗；2 窗 ⇒ 命中聚焦，未命中只聚焦最近活跃窗。
+ (void)triggerOpenWithBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    NSInteger openCount = 0;
    SLWindow *hit = nil, *recent = nil, *active = nil;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) continue;
        openCount++;
        if ([w->_bundleId isEqualToString:bundleId]) hit = w;
        if (!recent || w->_openStamp > recent->_openStamp) recent = w;
        if (i == sSLActiveSlot) active = w;
    }
    if (hit) {
        SLLog(@"[window] 多窗口 触发聚焦 槽=%ld 目标=%@", (long)hit->_slot, bundleId);
        [self focusWindow:hit restoreBundle:bundleId];
        return;
    }
    if (openCount >= SLMaxWindows) {
        SLWindow *pick = active ?: recent;
        SLLog(@"[window] 多窗口 触发 双窗已满 ⇒ 聚焦最近窗口 槽=%ld（目标=%@）", (long)pick->_slot, bundleId);
        [self focusWindow:pick restoreBundle:nil];
        return;
    }
    SLLog(@"[window] 多窗口 触发 开新目标 %@（已开=%ld）", bundleId, (long)openCount);
    [self openOrFocusBundleId:bundleId];
}

+ (void)closeAllWindows {
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (w->_open && !w->_closing) {
            SLLog(@"[window] 多窗口 全部关闭 槽=%ld", (long)i);
            [w close];
        }
    }
}

/// v0.1.70：同 App 只留一个 —— 参考 flyme checkLockState: 的 0.35s 前台轮询：
/// 只有先观察到「前台不是目标 App」（=armed，比如回到桌面/打开别的 App），之后目标 App 再次成为前台
/// ⇒ 判定用户从图标/多任务全屏重开了同名 App ⇒ 关掉小窗，但只释放我们的宿主、不把 scene 改回后台。
/// 🔴 v0.1.69 曾把关窗放在 UIApplicationSceneDeactivationManager 降级钩子里同步做：
///    关闭会话会调 SLUpdateSceneSettings(scene, NO) → updateSettings → 重入降级管理器，
///    把 SpringBoard 带进安全模式；参考 flyme/gracesplit 都在钩子里只改 settings，重活异步到主队列。
static NSTimer *sSLDedupeTimer = nil;

+ (void)startDedupeMonitorIfNeeded {
    if (sSLDedupeTimer && sSLDedupeTimer.valid) return;
    sSLDedupeTimer = [NSTimer timerWithTimeInterval:0.35
                                            target:self
                                          selector:@selector(dedupeMonitorTick:)
                                          userInfo:nil
                                           repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:sSLDedupeTimer forMode:NSRunLoopCommonModes];
}

+ (void)dedupeMonitorTick:(NSTimer *)timer {
    (void)timer;
    // v0.1.150：0.35s 一次的分屏布局守护（开窗数/开关/让位条件变化 ⇒ 自动进出分屏）
    [self sl_refreshSplitLayout:NO];
    BOOL anyOpen = NO;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // v0.1.71：主判据改为 SpringBoard 显示布局（系统全屏前台元素）是否包含目标 App：
    // 🔴 旧版看 frontmostApplication 在真机永远命中不了——小窗由我们的 presenter 叠在 SpringBoard 之上，
    //    不改系统显示布局，但 launchApplicationWithIdentifier 后「前台 App」就已经是目标 App，
    //    所以 armed 永远不成立。用户从图标/多任务真正全屏重开时，系统布局元素才会切到目标 App。
    NSString *layoutSummary = SLFrontLayoutSummary();   // nil ⇒ 取不到布局，退回旧前台轮询
    BOOL layoutAvailable = (layoutSummary != nil);
    NSString *front = SLFrontmostAppBundleId();
    static NSUInteger sTickLogs = 0;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) continue;
        anyOpen = YES;
        if (w->_bundleId.length == 0) continue;
        BOOL layoutHas = layoutAvailable && SLFrontLayoutHasBundleId(w->_bundleId);
        BOOL frontIsTarget = (front.length > 0 && [front isEqualToString:w->_bundleId]);
        if (sTickLogs < 16) {
            sTickLogs++;
            SLLog(@"[window] 去重 tick 槽=%ld 目标=%@ 布局=%@ 前台=%@ 命中布局=%d armed=%d",
                  (long)i, w->_bundleId, layoutSummary ?: @"<nil>", front ?: @"<nil>",
                  (int)layoutHas, (int)w->_dedupeArmed);
        }
        BOOL targetInForeground = layoutAvailable ? layoutHas : frontIsTarget;
        if (!targetInForeground) {
            w->_dedupeHitCount = 0;
            if (!w->_dedupeArmed) {
                w->_dedupeArmed = YES;
                if (!w->_dedupeArmLogged) {
                    w->_dedupeArmLogged = YES;
                    SLLog(@"[window] 去重 已就绪（目标当前不在系统全屏前台） 槽=%ld 目标=%@ 依据=%@",
                          (long)i, w->_bundleId, layoutAvailable ? @"系统显示布局" : @"前台轮询");
                }
            }
            continue;
        }
        if (!w->_dedupeArmed) continue;                 // 开窗时目标就在全屏前台（如上滑停驻直接悬挂）⇒ 不算重开
        if (now - w->_openStamp < 1.5) continue;        // 刚开窗过渡期忽略（含刚从全屏退桌面后的 scene 激活抖动）
        w->_dedupeHitCount++;
        if (w->_dedupeHitCount < 2) continue;           // v0.1.96：连续 2 次命中才确认真实全屏重开
        w->_dedupeArmed = NO;
        w->_dedupeHitCount = 0;
        SLLog(@"[window] 去重 同名 App 全屏重开 ⇒ 展开动画交还全屏 槽=%ld 目标=%@ 布局=%@ 前台=%@",
              (long)i, w->_bundleId, layoutSummary ?: @"<nil>", front ?: @"<nil>");
        [w closeHandingBack:NO keepApplicationForeground:YES style:SLCloseStyleExpand];
    }
    if (!anyOpen && sSLDedupeTimer) {
        [sSLDedupeTimer invalidate];
        sSLDedupeTimer = nil;
        sTickLogs = 0;
        SLLog(@"[window] 去重 监控停止（无打开窗口）");
    }
}

/// v0.1.122：真屏幕横屏（系统显示方向 3/4）逻辑画布适配。
/// rootViewController.view 在真横屏时变成 844×390 逻辑屏并旋转 ±90° 铺满竖屏窗口，
/// Slip 的卡片/挂靠/细条/命中全部用「逻辑屏坐标」计算（[self slScreenSize] / [self slScreenBounds]）。
- (void)sl_applyDisplayOrientation {
    UIView *root = self.rootViewController.view;
    if (!root) return;
    CGSize win = self.bounds.size;
    if (win.width < 100.0 || win.height < 100.0) win = SLDisplayPortraitSize();
    SLApplyDisplayLogicalOrientation(root, win);
}

- (CGSize)slScreenSize {
    UIView *root = self.rootViewController.view;
    CGSize s = root ? root.bounds.size : CGSizeZero;
    if (s.width < 100.0 || s.height < 100.0) s = SLDisplayLogicalSize();
    return s;
}

- (CGRect)slScreenBounds {
    return (CGRect){ CGPointZero, [self slScreenSize] };
}

/// 方向切换后重新套用逻辑画布并重排卡片（挂靠 → 重新落位；浮卡 → 夹回逻辑屏并重新适配缩放）。
- (void)sl_displayOrientationDidChange {
    [self sl_applyDisplayOrientation];
    // v0.1.124：真横屏键盘放大态遇方向切换 ⇒ 先缩回浮卡，避免画布坐标错位
    if (_kbLandscapeZoom) [self sl_animateKeyboardLandscapeZoom:NO];
    CGSize s = [self slScreenSize];
    // v0.1.150：分屏接管期间方向切换 ⇒ 立刻按新逻辑屏重算分屏几何（不走浮卡/挂靠落位）
    if (_splitActive) {
        [self syncChromeFrame];
        [SLWindow sl_refreshSplitLayout:NO];
        SLLog(@"[window] 真横屏重排（分屏） 逻辑屏=%.0fx%.0f 槽=%ld", s.width, s.height, (long)_slot);
        return;
    }
    if (SLWindowStateIsDocked(_state)) {
        [self applyCardVisualFrame:[self dockFrame:_state]];
    } else if (_state == SLWindowStateFloat && !_videoLandscape && !_keyboardFullscreen) {
        CGRect vis = [self visualCardFrame];
        CGPoint c = CGPointMake(CGRectGetMidX(vis), CGRectGetMidY(vis));
        c.x = MAX(0.0, MIN(s.width, c.x));
        c.y = MAX(0.0, MIN(s.height, c.y));
        [self applyCardVisualFrame:[self floatFrameAtCenter:c]];
    } else {
        [self syncChromeFrame];
    }
    SLLog(@"[window] 真横屏重排 逻辑屏=%.0fx%.0f 状态=%ld 卡=%@ 槽=%ld",
          s.width, s.height, (long)_state, NSStringFromCGRect([self visualCardFrame]), (long)_slot);
}

+ (void)sl_startDisplayOrientationWatch {
    static BOOL sStarted = NO;
    if (sStarted) return;
    sStarted = YES;
    static NSInteger sLastMode = 0;
    sLastMode = SLDisplayRotationMode();
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.30 repeats:YES block:^(NSTimer *t) {
        NSInteger m = SLDisplayRotationMode();
        if (m == sLastMode) return;
        NSInteger old = sLastMode;
        sLastMode = m;
        CGSize ls = SLDisplayLogicalSize();
        SLLog(@"[window] 真横屏切换 mode=%ld⇒%ld 逻辑屏=%.0fx%.0f", (long)old, (long)m, ls.width, ls.height);
        for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
            SLWindow *w = [SLWindow windowForSlot:slot];
            if (!w) continue;
            if (w->_open && !w->_closing) [w sl_displayOrientationDidChange];
            else [w sl_applyDisplayOrientation];   // 关闭中的窗也同步画布，下次开窗尺寸才正确
        }
    }];
    (void)timer;
}

- (instancetype)initWithSlot:(NSInteger)slot {
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    // iOS 13+ UIWindow 必须用 initWithWindowScene: 初始化，initWithFrame: 会触发断言。
    self = [super initWithWindowScene:scene];
    if (self) {
        self.frame = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
        // v0.1.20：0.1.19 提到 Alert+92(2092) 后，卡片区触摸仍没进 hitTest（日志 6 次落点全在卡片外）。
        // 再提到 Alert+1000(3001)，保证压过 SpringBoard 宿主窗口与其它插件窗口；
        // 本窗口透明且 hitTest 在卡片外恒 nil，不会阻挡系统 UI。
        // v0.1.26：降到状态栏上方 1 点（1001），低于控制中心 SBControlCenterWindow=1080，避免挡住快捷面板
        // v0.1.35 D4：槽 1 比槽 0 高 0.1，聚焦时 makeKeyAndVisible 即压到上面；两张卡外仍全穿透。
        _slot = slot;
        // v0.1.36（P0-3）：初始都按非活跃 1001.0，激活时由 refreshWindowLevels 抬到 1001.2
        self.windowLevel = UIWindowLevelStatusBar + SLWindowLevelIdle;
        self.backgroundColor = [UIColor clearColor];
        self.hidden = YES;
        self.userInteractionEnabled = YES;

        UIViewController *vc = SLCreateStageViewController();   // v0.1.122：逻辑画布控制器（真横屏自动旋转校正）
        vc.view.backgroundColor = [UIColor clearColor];
        vc.view.userInteractionEnabled = YES;
        self.rootViewController = vc;
        [self sl_applyDisplayOrientation];   // v0.1.122：真横屏时 rootView = 844×390 逻辑画布
        [SLWindow sl_startDisplayOrientationWatch];

        CGSize canvas = SLSceneCanvasSize();
        CGSize floatSize = SLCardFloatSize();
        _card = [[SLCardView alloc] initWithFrame:(CGRect){ CGPointZero, floatSize } canvasSize:canvas];
        _card.center = CGPointMake([self slScreenSize].width / 2.0, [self slScreenSize].height / 2.0);
        [vc.view addSubview:_card];

        // v0.1.21：极简可见拉条（纯视觉、不参与命中），几何由 syncChromeFrame 贴到卡片顶内侧。
        _chrome = [[SLGrabberView alloc] initWithFrame:CGRectZero];
        [vc.view addSubview:_chrome];
        // v0.1.149：撤掉 v0.1.102 的「退出横屏」按钮 —— 退出全屏交给 App 自己的按钮
        // （v0.1.143 写竖屏契约、v0.1.148 注入点击都没能让抖音/哔哩哔哩干净退出全屏）
        // v0.1.136：手动「画面转 90°」兜底按钮（横屏时显示在卡片右上外侧；App 自己没跟着转时按）
        _rotateCanvasButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_rotateCanvasButton setTitle:@"画面转90°" forState:UIControlStateNormal];
        _rotateCanvasButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
        [_rotateCanvasButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _rotateCanvasButton.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.72];
        _rotateCanvasButton.layer.cornerRadius = 11.0;
        _rotateCanvasButton.layer.borderWidth = 0.5;
        _rotateCanvasButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
        _rotateCanvasButton.hidden = YES;
        [_rotateCanvasButton addTarget:self action:@selector(sl_rotateCanvasTapped)
                      forControlEvents:UIControlEventTouchUpInside];
        [vc.view addSubview:_rotateCanvasButton];
        _stowBar = [[SLStowBarView alloc] initWithFrame:CGRectZero];
        _stowBar.hidden = YES;
        [vc.view addSubview:_stowBar];

        // v0.1.22：pan/tap 直挂 rootViewController.view，去掉 requireGestureRecognizerToFail 链
        // （双击识别器 0.3s 超时会拖慢拖动与单击）；单击/双击改在 handleGrabberTap: 用时间戳自判。
        _topPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberPan:)];
        _topPan.delegate = self;
        _topPan.delaysTouchesBegan = NO;
        _topPan.delaysTouchesEnded = NO;
        [vc.view addGestureRecognizer:_topPan];
        _topTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberTap:)];
        _topTap.delegate = self;
        _topTap.delaysTouchesBegan = NO;
        // v0.1.23：只让 tap 等 pan 失败（pan 零延迟，杜绝拖动手抖误切形态）；不再等任何双击识别器。
        [_topTap requireGestureRecognizerToFail:_topPan];
        [vc.view addGestureRecognizer:_topTap];

        // v0.1.33：卡片外侧左右下角圆弧拉伸手柄（拖动等比缩放 60%~135%）。
        // 视觉层纯显示，pan 挂 rootViewController.view 上由 delegate 过滤到两个角落命中框。
        _cornerGripR = [[SLCornerGripView alloc] initWithLeftCorner:NO];
        _cornerGripR.hidden = YES;
        [vc.view addSubview:_cornerGripR];
        _cornerGripL = [[SLCornerGripView alloc] initWithLeftCorner:YES];
        _cornerGripL.hidden = YES;
        [vc.view addSubview:_cornerGripL];

        _cornerPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleCornerPan:)];
        _cornerPan.maximumNumberOfTouches = 1;
        _cornerPan.delegate = self;
        _cornerPan.cancelsTouchesInView = YES;
        _cornerPan.delaysTouchesBegan = NO;
        [vc.view addGestureRecognizer:_cornerPan];

        // v0.1.45：悬挂态交互盾（透明、盖在卡片上方；非悬挂态隐藏+不接收触摸）
        _dockShield = [[SLDockShieldView alloc] initWithFrame:CGRectZero];
        _dockShield.backgroundColor = [UIColor clearColor];
        _dockShield.hidden = YES;
        _dockShield.userInteractionEnabled = NO;
        __weak SLWindow *weakShieldOwner = self;
        _dockShield.onTouchDown = ^{
            // v0.1.75：按下只锁宿主输入；点击/滑动由系统手势状态机在抬手时统一判定
            (void)weakShieldOwner;
            [SLWindow setDockedTapHostTouchBlocked:YES];
        };
        [vc.view addSubview:_dockShield];
        _dockTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockShieldTap:)];
        _dockTap.cancelsTouchesInView = YES;
        _dockTap.delaysTouchesBegan = NO;
        [_dockShield addGestureRecognizer:_dockTap];
        _dockSlidePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockSlidePan:)];
        _dockSlidePan.delegate = self;
        _dockSlidePan.cancelsTouchesInView = YES;
        _dockSlidePan.delaysTouchesBegan = NO;
        [_dockShield addGestureRecognizer:_dockSlidePan];

        // v0.1.55：右上角悬挂提示块（默认隐藏；仅上滑停驻进入的小窗在浮卡态常驻显示）
        _dockHint = [[SLDockHintView alloc] initWithFrame:CGRectZero];
        _dockHint.hidden = YES;
        [vc.view addSubview:_dockHint];

        // v0.1.101：监听系统键盘起收通知（SpringBoard 进程同样会收到远程键盘的通知），
        // 收键盘开始时立刻与键盘同步缩回浮窗，而不是等键盘层撤除后才开始收缩。
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(sl_keyboardWillChangeFrame:)
                   name:UIKeyboardWillChangeFrameNotification object:nil];
        [nc addObserver:self selector:@selector(sl_keyboardWillHide:)
                   name:UIKeyboardWillHideNotification object:nil];
    }
    return self;
}

#pragma mark - 视觉几何

/// 卡片在 root view 坐标里的实际可视矩形（卡片本身只做等比 transform，bounds 恒为浮卡逻辑尺寸）。
- (CGRect)visualCardFrame {
    CGSize b = _card.bounds.size;
    CGFloat sx = hypot(_card.transform.a, _card.transform.c);
    CGFloat sy = hypot(_card.transform.b, _card.transform.d);
    if (sx < 0.01) sx = 1.0;
    if (sy < 0.01) sy = 1.0;
    CGSize v = CGSizeMake(b.width * sx, b.height * sy);
    CGPoint c = _card.center;
    return CGRectMake(c.x - v.width / 2.0, c.y - v.height / 2.0, v.width, v.height);
}

/// v0.1.74：把手默认放卡片下方。只有卡片几乎贴底（底缝 <36pt）不好操作才翻到上方；
/// 加 16pt 滞回，避免贴底边缘来回抖动反复翻面。
/// 上方也放不下（卡片顶贴刘海/状态栏）时仍保底放下方（handleHostFrame 会夹回屏内）。
- (BOOL)handleGoesBelowForCardFrame:(CGRect)cf {
    CGFloat top = CGRectGetMinY(cf);
    CGFloat bottom = [self slScreenSize].height - CGRectGetMaxY(cf);
    CGFloat need = SLHandleHeight + SLHandleGap;
    // 当前在下方 ⇒ 底缝 <36pt 才翻上；当前在上方 ⇒ 底缝 >=52pt 才回到下方
    CGFloat margin = _handleAtBottom ? SLHandleFlipBottomMargin : (SLHandleFlipBottomMargin + 16.0);
    if (bottom >= margin) return YES;
    return top < need;
}

/// v0.1.124：真横屏把手放在卡片左右侧边（竖条）。默认右侧，右侧贴边没空间才翻到左侧（带 16pt 滞回）。
- (BOOL)handleGoesLeftForCardFrame:(CGRect)cf {
    CGFloat left = CGRectGetMinX(cf);
    CGFloat right = [self slScreenSize].width - CGRectGetMaxX(cf);
    CGFloat need = SLHandleHeight + SLHandleGap;
    CGFloat margin = _handleOnLeft ? (SLHandleFlipBottomMargin + 16.0) : SLHandleFlipBottomMargin;
    if (right >= margin) return NO;
    return left < need;
}

- (CGRect)handleHostFrameForCardFrame:(CGRect)cf {
    CGSize scr = [self slScreenSize];
    // v0.1.124：真横屏（非视频横屏）⇒ 卡片左/右侧边的竖条容器（宽高对调：24x76）
    if (SLDisplayRotationMode() != 0 && !_videoLandscape) {
        BOOL left = [self handleGoesLeftForCardFrame:cf];
        CGFloat x = left ? (CGRectGetMinX(cf) - SLHandleGap - SLHandleHeight)
                         : (CGRectGetMaxX(cf) + SLHandleGap);
        CGFloat maxX = scr.width - SLHandleHeight;
        if (maxX > 0.0) x = MAX(0.0, MIN(maxX, x));
        CGFloat y = CGRectGetMidY(cf) - SLHandleWidth / 2.0;
        CGFloat maxY = scr.height - SLHandleWidth;
        if (maxY > 0.0) y = MAX(0.0, MIN(maxY, y));
        return CGRectMake(round(x), round(y), SLHandleHeight, SLHandleWidth);
    }
    BOOL below = [self handleGoesBelowForCardFrame:cf];
    CGFloat y = below ? (CGRectGetMaxY(cf) + SLHandleGap)
                      : (CGRectGetMinY(cf) - SLHandleGap - SLHandleHeight);
    // v0.1.32：翻到底部后若卡片太大顶出屏幕，夹回屏内保证把手始终可抓
    CGFloat maxY = scr.height - SLHandleHeight;
    if (maxY > 0.0) y = MAX(0.0, MIN(maxY, y));
    return CGRectMake(round(CGRectGetMidX(cf) - SLHandleWidth / 2.0), round(y),
                      SLHandleWidth, SLHandleHeight);
}

/// v0.1.90：圆弧「碰到才显示」——手指按下必须落在圆弧命中框里（左右两侧按贴边规则）才亮出来。
/// 平时（开窗、静置、点卡片内容、拖把手移动）都不显示，只有真的要拉大小才出现。
- (void)sl_revealGripsAtPoint:(CGPoint)p {
    if (!_open || _closing || ![self cornerGripsVisible]) return;
    // 用横条把手拖动/移动卡片时一律不显示圆弧
    if (_topPan.state == UIGestureRecognizerStateBegan || _topPan.state == UIGestureRecognizerStateChanged) return;
    CGRect cf = [self visualCardFrame];
    BOOL inR = [self cornerGripRightVisibleForCardFrame:cf] &&
               CGRectContainsPoint([self cornerHitFrameForCardFrame:cf right:YES], p);
    BOOL inL = [self cornerGripLeftVisibleForCardFrame:cf] &&
               CGRectContainsPoint([self cornerHitFrameForCardFrame:cf right:NO], p);
    if (!inR && !inL) return;
    _gripsTouching = YES;
    _gripsLastActivity = [NSDate timeIntervalSinceReferenceDate];
    if (_gripsIdleHidden) {
        _gripsIdleHidden = NO;
        _gripsIdleTimerArmed = NO;
        // v0.1.71：打断淡出并重置视图状态，接回 syncChromeFrame 的弹入动画
        _gripsShown = NO;
        _gripShownR = NO;
        _gripShownL = NO;
        _cornerGripR.alpha = 1.0;
        _cornerGripL.alpha = 1.0;
        _cornerGripR.transform = CGAffineTransformIdentity;
        _cornerGripL.transform = CGAffineTransformIdentity;
        _cornerGripR.hidden = NO;
        _cornerGripL.hidden = NO;
        [self syncChromeFrame];
        SLLog(@"[window] 角落手柄 碰到圆弧 ⇒ 显示（侧=%@） 槽=%ld",
              inR && inL ? @"双" : (inR ? @"右" : @"左"), (long)_slot);
    }
    [self sl_armGripsIdleTimer];
}

/// v0.1.90：用横条把手拖动/移动卡片时把两枚圆弧收起来（哪怕刚碰过还没淡出）
- (void)sl_hideGripsForMove {
    if (!_open || _closing || ![self cornerGripsVisible]) return;
    _gripsTouching = NO;
    if (_gripsIdleHidden) return;
    _gripsIdleHidden = YES;
    _gripsIdleTimerArmed = NO;
    [self sl_fadeOutGrips];
    SLLog(@"[window] 角落手柄 把手移动中 ⇒ 收起不显示 槽=%ld", (long)_slot);
}

/// v0.1.90：松开圆弧上的手指 ⇒ 0.6s 后淡出（手指还按着时一直显示）
- (void)sl_noteGripsRelease {
    _gripsTouching = NO;
    _gripsLastActivity = [NSDate timeIntervalSinceReferenceDate];
    if (_open && !_closing && !_gripsIdleHidden) [self sl_armGripsIdleTimer];
}

- (void)sl_armGripsIdleTimer {
    if (_gripsIdleTimerArmed) return;
    _gripsIdleTimerArmed = YES;
    [self sl_gripsIdleTick];
}

- (void)sl_gripsIdleTick {
    if (!_gripsIdleTimerArmed) return;
    if (!_open || _closing || ![self cornerGripsVisible]) {
        _gripsIdleTimerArmed = NO;
        return;
    }
    NSTimeInterval elapsed = [NSDate timeIntervalSinceReferenceDate] - _gripsLastActivity;
    if (elapsed < SLCornerGripIdleHide) {
        NSTimeInterval remain = SLCornerGripIdleHide - elapsed;
        __weak SLWindow *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(remain * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SLWindow *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_gripsIdleTimerArmed) return;
            [strongSelf sl_gripsIdleTick];
        });
        return;
    }
    if (_gripsTouching || _resizeActive ||
        _topPan.state == UIGestureRecognizerStateBegan || _topPan.state == UIGestureRecognizerStateChanged ||
        _cornerPan.state == UIGestureRecognizerStateBegan || _cornerPan.state == UIGestureRecognizerStateChanged) {
        _gripsLastActivity = [NSDate timeIntervalSinceReferenceDate];
        [self sl_gripsIdleTick];
        return;
    }
    _gripsIdleTimerArmed = NO;
    if (_gripsIdleHidden) return;
    _gripsIdleHidden = YES;
    [self sl_fadeOutGrips];   // v0.1.71：先淡出+缩小过渡，完成后再 hidden（不再瞬间消失）
    SLLog(@"[window] 角落手柄 松手 %.1fs 后淡出隐藏（碰圆弧再出现） 槽=%ld",
          SLCornerGripIdleHide, (long)_slot);
}

/// v0.1.71：隐藏过渡——0.28s 淡出并缩到 0.72，完成后才 hidden；期间碰到圆弧会打断并复位（见 sl_revealGripsAtPoint）。
- (void)sl_fadeOutGrips {
    if (_cornerGripR.hidden && _cornerGripL.hidden) return;
    _gripsShown = NO;
    _gripShownR = NO;
    _gripShownL = NO;
    __weak SLWindow *weakSelf = self;
    [UIView animateWithDuration:0.28
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        SLWindow *s = weakSelf;
        if (!s) return;
        s->_cornerGripR.alpha = 0.0;
        s->_cornerGripL.alpha = 0.0;
        s->_cornerGripR.transform = CGAffineTransformMakeScale(0.72, 0.72);
        s->_cornerGripL.transform = CGAffineTransformMakeScale(0.72, 0.72);
    } completion:^(BOOL finished) {
        SLWindow *s = weakSelf;
        if (!s || !s->_gripsIdleHidden) return;   // 已被触摸唤醒
        s->_cornerGripR.hidden = YES;
        s->_cornerGripL.hidden = YES;
        s->_cornerGripR.frame = CGRectZero;
        s->_cornerGripL.frame = CGRectZero;
        s->_cornerGripR.transform = CGAffineTransformIdentity;
        s->_cornerGripL.transform = CGAffineTransformIdentity;
    }];
}

/// v0.1.72：圆弧缩放比例 = 当前可视卡片宽 / 卡片逻辑基准宽（默认档位 1.0 = 100%），夹在 0.55~1.15。
/// 浮窗缩小 ⇒ 圆弧半径/线粗/间隙/命中区一起等比变小；拉大 ⇒ 一起变大（挂靠态不显示，无影响）。
- (CGFloat)cornerGripScaleForCardFrame:(CGRect)cf {
    CGFloat baseW = _card.bounds.size.width;
    if (baseW < 1.0 || CGRectGetWidth(cf) < 1.0) return 1.0;
    return MAX(0.55, MIN(1.15, CGRectGetWidth(cf) / baseW));
}

/// v0.1.79：圆弧与卡片圆角**同心**——圆心 = 卡片圆角圆心 (maxX-R, maxY-R) / (minX+R, maxY-R)，
/// 弧半径 = R + 5.0pt 恒定外偏移，跨度 60° 短弧（15°~75° / 105°~165°），曲率与设置圆角完全一致。
- (CGRect)cornerGripFrameForCardFrame:(CGRect)cf right:(BOOL)right {
    CGFloat sc = [self cornerGripScaleForCardFrame:cf];
    CGFloat R = SLCornerGripVisualCardRadius(SLCardCornerRadius(), sc);
    CGFloat r = SLCornerGripArcRadius(SLCardCornerRadius(), sc);
    CGFloat thick = MAX(2.6, SLCornerGripThick * sc);
    CGFloat pad = thick + 3.0;
    CGFloat lo = SLCornerGripArcLo(), hi = SLCornerGripArcHi();
    CGFloat cx = right ? (CGRectGetMaxX(cf) - R) : (CGRectGetMinX(cf) + R);
    CGFloat cy = CGRectGetMaxY(cf) - R;
    CGFloat bx = right ? (cx + lo * r - pad) : (cx - hi * r - pad);
    return CGRectMake(bx, cy + lo * r - pad, (hi - lo) * r + pad * 2.0, (hi - lo) * r + pad * 2.0);
}

/// v0.1.79：命中区按 60° 短弧包围盒扩张（内 12pt、外 28pt×缩放），整条短弧连两端点都在命中区内，
/// 不再像 90° 长弧那样占掉卡片整个下角区域。
- (CGRect)cornerHitFrameForCardFrame:(CGRect)cf right:(BOOL)right {
    CGFloat sc = [self cornerGripScaleForCardFrame:cf];
    CGFloat hk = MAX(0.70, MIN(1.20, sc));
    CGFloat R = SLCornerGripVisualCardRadius(SLCardCornerRadius(), sc);
    CGFloat r = SLCornerGripArcRadius(SLCardCornerRadius(), sc);
    CGFloat lo = SLCornerGripArcLo(), hi = SLCornerGripArcHi();
    CGFloat inD = SLCornerGripHitIn * hk;
    CGFloat outD = SLCornerGripHitOut * hk;
    CGFloat side = (hi - lo) * r + inD + outD;
    CGFloat cx = right ? (CGRectGetMaxX(cf) - R) : (CGRectGetMinX(cf) + R);
    CGFloat cy = CGRectGetMaxY(cf) - R;
    if (right) {
        return CGRectMake(cx + lo * r - inD, cy + lo * r - inD, side, side);
    }
    return CGRectMake(cx - hi * r - outD, cy + lo * r - inD, side, side);
}

/// 命中区四周 10pt 容差 ⇒ 76x40；翻到底部时命中区跟着走。
- (CGRect)topHandleHitFrameForCardFrame:(CGRect)cf {
    return CGRectInset([self handleHostFrameForCardFrame:cf], -SLHandleHitPad, -SLHandleHitPad);
}

/// D1：右侧收纳细条，贴边居中（8x96）；v0.1.36（P0-2）槽 1 下移 120pt，两窗同时收纳时两条完全分开。
- (CGRect)stowBarFrame {
    CGSize s = [self slScreenSize];
    CGFloat y = round((s.height - SLStowBarHeight) / 2.0) + (_slot == 1 ? SLStowBarSlotOffset : 0.0);
    return CGRectMake(round(s.width - SLStowBarWidth - 2.0), y, SLStowBarWidth, SLStowBarHeight);
}

- (CGRect)stowBarHitFrame {
    return CGRectInset([self stowBarFrame], -12.0, -12.0);
}

/// v0.1.34：角落圆弧手柄只在浮卡态显示（收纳细条、左右挂靠都不显示）。
/// v0.1.150：分屏接管期间也不显示（槽位已由分屏布局占满，拉伸改由接缝把手管）。
- (BOOL)cornerGripsVisible {
    if (!_open || _closing || self.hidden) return NO;
    return _state == SLWindowStateFloat && !_keyboardFullscreen && !_videoLandscape && !_videoChromeHidden && !_splitActive;
}

/// v0.1.38：浮卡接近左/右边缘（<=44pt）⇒ 只显示远离边缘那一侧圆弧，避免贴边时弧线顶到屏外/挤在一起。
/// nearLeft && nearRight（卡片宽到两边都贴）⇒ 两侧都显示，至少留一个能拉。
- (BOOL)nearLeftScreenEdgeForCardFrame:(CGRect)cf {
    return CGRectGetMinX(cf) <= SLCornerGripEdgeDist;
}
- (BOOL)nearRightScreenEdgeForCardFrame:(CGRect)cf {
    return ([self slScreenSize].width - CGRectGetMaxX(cf)) <= SLCornerGripEdgeDist;
}
/// v0.1.39：卡片快贴到底部（<=44pt）时两枚圆弧都不显示（底角弧会挤到 Home 条/屏边）。
- (BOOL)nearBottomScreenEdgeForCardFrame:(CGRect)cf {
    return ([self slScreenSize].height - CGRectGetMaxY(cf)) <= SLCornerGripEdgeDist;
}
- (BOOL)cornerGripRightVisibleForCardFrame:(CGRect)cf {
    if (![self cornerGripsVisible]) return NO;
    if ([self nearBottomScreenEdgeForCardFrame:cf]) return NO;
    return !([self nearRightScreenEdgeForCardFrame:cf] && ![self nearLeftScreenEdgeForCardFrame:cf]);
}
- (BOOL)cornerGripLeftVisibleForCardFrame:(CGRect)cf {
    if (![self cornerGripsVisible]) return NO;
    if ([self nearBottomScreenEdgeForCardFrame:cf]) return NO;
    return !([self nearLeftScreenEdgeForCardFrame:cf] && ![self nearRightScreenEdgeForCardFrame:cf]);
}
- (NSString *)cornerGripEdgeNoteForCardFrame:(CGRect)cf {
    if ([self nearBottomScreenEdgeForCardFrame:cf]) return @"近底边缘 ⇒ 两弧都不显";
    BOOL l = [self nearLeftScreenEdgeForCardFrame:cf];
    BOOL r = [self nearRightScreenEdgeForCardFrame:cf];
    if (l && !r) return @"近左边缘 ⇒ 只显右弧";
    if (r && !l) return @"近右边缘 ⇒ 只显左弧";
    if (l && r) return @"两侧都贴边 ⇒ 两弧都显";
    return @"两侧留白 ⇒ 两弧都显";
}

- (void)syncChromeFrame {
    // v0.1.150：分屏接管期间 —— 把手上移/圆弧/细条/旋转按钮全收，卡片位置由分屏求解器给
    if (_splitActive) {
        _chrome.frame = CGRectZero;
        _chrome.hidden = YES;
        _stowBar.frame = CGRectZero;
        _stowBar.hidden = YES;
        _cornerGripR.frame = CGRectZero;
        _cornerGripL.frame = CGRectZero;
        _cornerGripR.hidden = YES;
        _cornerGripL.hidden = YES;
        _rotateCanvasButton.hidden = YES;
        _gripsShown = NO;
        _gripShownR = NO;
        _gripShownL = NO;
        _handleAtBottom = NO;
        _handleOnLeft = NO;
        _dockHint.hidden = YES;
        _dockShield.hidden = YES;
        _dockShield.userInteractionEnabled = NO;
        return;
    }
    // v0.1.102/0.1.103：横屏宽条与横竖过渡全程收起把手/圆弧/悬挂（v0.1.149 起只剩「画面转 90°」按钮）
    if (_videoLandscape || _videoChromeHidden) {
        _chrome.frame = CGRectZero;
        _chrome.hidden = YES;
        _stowBar.frame = CGRectZero;
        _stowBar.hidden = YES;
        _cornerGripR.frame = CGRectZero;
        _cornerGripL.frame = CGRectZero;
        _cornerGripR.hidden = YES;
        _cornerGripL.hidden = YES;
        _gripsShown = NO;
        _gripShownR = NO;
        _gripShownL = NO;
        _handleAtBottom = NO;
        _handleOnLeft = NO;
        _dockHint.hidden = YES;
        _dockShield.hidden = YES;
        _dockShield.userInteractionEnabled = NO;
        _card.sceneContainer.userInteractionEnabled = YES;
        _mountedSceneStack.userInteractionEnabled = YES;
        _mountedKeyboardStack.userInteractionEnabled = YES;
        // v0.1.149：横屏宽条只剩「画面转 90°」按钮（退出横屏按钮已撤）
        // v0.1.136：横屏态同时显示「画面转 90°」手动兜底按钮
        _rotateCanvasButton.hidden = !_videoLandscape;
        if (_videoLandscape) _rotateCanvasButton.frame = [self rotateCanvasHitFrame];
        return;
    }
    _rotateCanvasButton.hidden = YES;    // v0.1.99：键盘铺满全屏期间隐藏所有操作件，放开宿主与键盘层交互以便正常输入
    if (_keyboardFullscreen) {
        _chrome.frame = CGRectZero;
        _chrome.hidden = YES;
        _stowBar.frame = CGRectZero;
        _stowBar.hidden = YES;
        _cornerGripR.frame = CGRectZero;
        _cornerGripL.frame = CGRectZero;
        _cornerGripR.hidden = YES;
        _cornerGripL.hidden = YES;
        _gripsShown = NO;
        _gripShownR = NO;
        _gripShownL = NO;
        _handleAtBottom = NO;
        _handleOnLeft = NO;
        _dockHint.hidden = YES;
        _dockShield.hidden = YES;
        _dockShield.userInteractionEnabled = NO;
        _card.sceneContainer.userInteractionEnabled = YES;
        _mountedSceneStack.userInteractionEnabled = YES;
        _mountedKeyboardStack.userInteractionEnabled = YES;
        return;
    }
    if (_state == SLWindowStateStowed) {
        _chrome.frame = CGRectZero;
        _chrome.hidden = YES;
        _stowBar.frame = [self stowBarFrame];
        _cornerGripR.frame = CGRectZero;
        _cornerGripL.frame = CGRectZero;
        _handleAtBottom = NO;
        _handleOnLeft = NO;
    } else if (SLWindowStateIsDocked(_state)) {
        // v0.1.40：悬挂（挂靠）态不操作卡片内 App，把手也不显示——卡片本身就是「点一下回浮卡」的按钮
        _stowBar.frame = CGRectZero;
        _chrome.frame = CGRectZero;
        _chrome.hidden = YES;
        _handleAtBottom = NO;
        _handleOnLeft = NO;
    } else {
        _stowBar.frame = CGRectZero;
        _chrome.hidden = NO;
        CGRect cf = [self visualCardFrame];
        _chrome.frame = [self handleHostFrameForCardFrame:cf];
        if (SLDisplayRotationMode() != 0 && !_videoLandscape) {
            // v0.1.124：真横屏 ⇒ 把手竖条贴卡片左/右侧边
            BOOL leftSide = [self handleGoesLeftForCardFrame:cf];
            if (leftSide != _handleOnLeft) {
                _handleOnLeft = leftSide;
                if (_open && !_closing && !self.hidden) {
                    SLLog(@"[window] 把手位置 ⇒ 卡片%@侧（真横屏竖条） 槽=%ld", leftSide ? @"左" : @"右", (long)_slot);
                    [_chrome playRevealFromSide:!leftSide vertical:YES];
                }
            }
        } else {
            BOOL below = [self handleGoesBelowForCardFrame:cf];
            if (below != _handleAtBottom) {
                _handleAtBottom = below;
                // v0.1.73：窗口关闭/隐藏后的复位 sync（close finish 里 _card.transform 还原后 center 仍在角落）
                // 不再当成一次真正的翻面打「把手位置 上=-174」噪声日志
                if (_open && !_closing && !self.hidden) {
                    CGFloat top = CGRectGetMinY(cf);
                    CGFloat bottom = [self slScreenSize].height - CGRectGetMaxY(cf);
                    SLLog(@"[window] 把手位置 ⇒ %@ 槽=%ld 上=%.0f 下=%.0f",
                          below ? @"卡片下方（默认）" : @"卡片上方（靠底自动翻转）",
                          (long)_slot, top, bottom);
                    // v0.1.37：翻面时从卡片边缘"探出来"（位移+压扁回弹+淡入）
                    [_chrome playRevealFromSide:below];
                }
            }
        }
    }
    // v0.1.34：角落手柄显隐统一在这里管——挂靠/收纳隐藏，回到浮卡时重新出现并 Q 弹一下
    // v0.1.38：浮卡贴左/右边缘时只显远离边缘那一侧（单侧显隐切换时补一次弹入并打日志）
    BOOL gripsBase = [self cornerGripsVisible];
    // v0.1.90：默认不显示两枚圆弧；只有「手指碰到圆弧命中框」才把 _gripsIdleHidden 清掉亮出来
    BOOL showGrips = gripsBase && !_gripsIdleHidden;
    if (showGrips) {
        if (!_gripsIdleTimerArmed) {
            _gripsLastActivity = [NSDate timeIntervalSinceReferenceDate];
            [self sl_armGripsIdleTimer];
        }
        CGRect cf = [self visualCardFrame];
        BOOL visR = [self cornerGripRightVisibleForCardFrame:cf];
        BOOL visL = [self cornerGripLeftVisibleForCardFrame:cf];
        // v0.1.71：淡出被打断后复显时 alpha/transform 必须复位（否则会停在 0 / 0.72 状态看不见）
        _cornerGripR.alpha = 1.0;
        _cornerGripL.alpha = 1.0;
        _cornerGripR.transform = CGAffineTransformIdentity;
        _cornerGripL.transform = CGAffineTransformIdentity;
        // v0.1.72：圆弧手柄随浮窗缩放变小/变大（先设比例再设 frame，layoutSubviews 按比例重画弧）
        CGFloat gripScale = [self cornerGripScaleForCardFrame:cf];
        CGFloat cardRadius = SLCardCornerRadius();
        _cornerGripR.gripScale = gripScale;
        _cornerGripL.gripScale = gripScale;
        _cornerGripR.cardCornerRadius = cardRadius;
        _cornerGripL.cardCornerRadius = cardRadius;
        _cornerGripR.frame = visR ? [self cornerGripFrameForCardFrame:cf right:YES] : CGRectZero;
        _cornerGripL.frame = visL ? [self cornerGripFrameForCardFrame:cf right:NO] : CGRectZero;
        if (fabs(gripScale - _gripScaleLogged) >= 0.04 || cardRadius != _gripRadiusLogged) {
            _gripScaleLogged = gripScale;
            _gripRadiusLogged = cardRadius;
            CGFloat RNow = SLCornerGripVisualCardRadius(cardRadius, gripScale);
            CGFloat rNow = SLCornerGripArcRadius(cardRadius, gripScale);
            CGFloat thickNow = MAX(2.6, SLCornerGripThick * gripScale);
            CGRect hitNow = [self cornerHitFrameForCardFrame:cf right:YES];
            SLLog(@"[window] 角落手柄 随卡片圆角+缩放 圆角=%.0f° 卡片宽=%.0f 比例=%.0f%% ⇒ 视觉圆角=%.1f 同心圆弧 r=%.1f 线粗=%.1f 命中=%.0fx%.0f 槽=%ld",
                  cardRadius, CGRectGetWidth(cf), gripScale * 100.0, RNow, rNow, thickNow,
                  hitNow.size.width, hitNow.size.height, (long)_slot);
        }
        _cornerGripR.hidden = !visR;
        _cornerGripL.hidden = !visL;
        if (!_gripsShown) {
            _gripsShown = YES;
            _gripShownR = visR;
            _gripShownL = visL;
            if (visR) [_cornerGripR popScale];
            if (visL) [_cornerGripL popScale];
            SLLog(@"[window] 角落手柄 显示（浮卡） 槽=%ld %@", (long)_slot, [self cornerGripEdgeNoteForCardFrame:cf]);
        } else if (visR != _gripShownR || visL != _gripShownL) {
            _gripShownR = visR;
            _gripShownL = visL;
            if (visR) { [_cornerGripR resetAnimation]; [_cornerGripR popScale]; } else { [_cornerGripR resetAnimation]; }
            if (visL) { [_cornerGripL resetAnimation]; [_cornerGripL popScale]; } else { [_cornerGripL resetAnimation]; }
            SLLog(@"[window] 角落手柄 侧显隐 右=%@ 左=%@（%@）槽=%ld", visR ? @"显" : @"隐", visL ? @"显" : @"隐",
                  [self cornerGripEdgeNoteForCardFrame:cf], (long)_slot);
        }
    } else if (gripsBase && _gripsIdleHidden && !(_cornerGripR.hidden && _cornerGripL.hidden)) {
        // v0.1.71：淡出动画进行中——保留当前 frame/alpha，交给 sl_fadeOutGrips 的完成回调隐藏
    } else {
        _cornerGripR.alpha = 1.0;
        _cornerGripL.alpha = 1.0;
        _cornerGripR.transform = CGAffineTransformIdentity;
        _cornerGripL.transform = CGAffineTransformIdentity;
        _cornerGripR.frame = CGRectZero;
        _cornerGripL.frame = CGRectZero;
        _cornerGripR.hidden = YES;
        _cornerGripL.hidden = YES;
        if (!gripsBase) {
            // v0.1.90：离开浮卡态（挂靠/收纳/关闭）⇒ 复位成「没碰到就不显示」
            _gripsIdleHidden = YES;
            _gripsIdleTimerArmed = NO;
        }
        if (_gripsShown) {
            _gripsShown = NO;
            _gripShownR = NO;
            _gripShownL = NO;
            [_cornerGripR resetAnimation];
            [_cornerGripL resetAnimation];
            if (_open && !_closing && !(gripsBase && _gripsIdleHidden))
                SLLog(@"[window] 角落手柄 隐藏（%@） 槽=%ld", SLWindowStateName(_state), (long)_slot);
        }
    }
    // v0.1.48/52：对齐 flyme 挂靠态 floatingHostView.userInteractionEnabled=NO 与
    // 恢复居中期间 setFloatingApplicationInputBlocked:YES；hostTouchAllowed 为 NO 时连
    // _UIContextLayerHostView 本身也一并禁用（只设外层容器挡不住远程视图）。
    BOOL hostTouchAllowed = !SLWindowStateIsDocked(_state) &&
                            !sSlDockedTapHostTouchBlocked && !_dockRestoreBlocking;
    _card.sceneContainer.userInteractionEnabled = hostTouchAllowed;
    _mountedSceneStack.userInteractionEnabled = hostTouchAllowed;
    _mountedKeyboardStack.userInteractionEnabled = hostTouchAllowed;
    for (UIView *v in _mountedSceneStack.subviews) v.userInteractionEnabled = hostTouchAllowed;
    for (UIView *v in _mountedKeyboardStack.subviews) v.userInteractionEnabled = hostTouchAllowed;
    // v0.1.52：恢复浮卡动画期间盾仍盖住整张卡（flyme 同款），completion 才撤下并放开宿主交互
    BOOL dockShieldOn = _open && !_closing && (SLWindowStateIsDocked(_state) || _dockRestoreBlocking);
    _dockShield.hidden = !dockShieldOn;
    _dockShield.userInteractionEnabled = dockShieldOn;
    if (dockShieldOn) {
        CGRect cardFrame = [self visualCardFrame];
        _dockShield.frame = _dockRestoreBlocking ? cardFrame : [self dockedTapFrameForCardFrame:cardFrame];
        [self.rootViewController.view bringSubviewToFront:_dockShield];
    } else {
        _dockShield.frame = CGRectZero;
    }
    // v0.1.55：右上角悬挂提示——仅上滑停驻进入（_dockHintActive）且停在浮卡态时常驻显示，
    // 位置与右上角挂靠位重合（外扩 6pt 更像投放区）；挂靠/收纳/关窗自动隐藏，拖入时高亮。
    BOOL hintOn = _open && !_closing && _dockHintActive && _state == SLWindowStateFloat;
    _dockHint.hidden = !hintOn;
    if (hintOn) {
        CGRect hf = [self dockHintFrame];
        if (!CGRectEqualToRect(_dockHint.frame, hf)) _dockHint.frame = hf;
        [_dockHint setHot:_dockHintHot];
        [self.rootViewController.view bringSubviewToFront:_dockHint];
    } else {
        [_dockHint setHot:NO];
    }
    if (hintOn != _dockHintShown) {
        _dockHintShown = hintOn;
        if (hintOn) {
            CGRect hf = [self dockHintFrame];
            SLLog(@"[window] 右上角悬挂提示 显示 区=(%.0f,%.0f;%.0fx%.0f) 拖入松手即挂右上角 槽=%ld",
                  hf.origin.x, hf.origin.y, hf.size.width, hf.size.height, (long)_slot);
        } else if (_open && !_closing) {
            SLLog(@"[window] 右上角悬挂提示 隐藏（%@） 槽=%ld", SLWindowStateName(_state), (long)_slot);
        }
    }
}

/// v0.1.55：右上角悬挂提示块矩形 —— 与右上角挂靠位重合、外扩 6pt 作投放区视觉。
- (CGRect)dockHintFrame {
    return CGRectInset([self dockFrame:SLWindowStateDockedTopRight], -6.0, -6.0);
}

/// v0.1.44：悬挂态点按认领区——卡片本体 + 四周 10pt 手指容差；底边最多到 屏高-34（不压 Home 条）。
- (CGRect)dockedTapFrameForCardFrame:(CGRect)card {
    CGFloat padTop = card.origin.y - SLDockedTapPad;
    CGFloat maxBottom = MAX(CGRectGetMaxY(card), [self slScreenSize].height - SLDockBottomGap());
    CGFloat bottom = MIN(CGRectGetMaxY(card) + SLDockedTapPad, maxBottom);
    return CGRectMake(card.origin.x - SLDockedTapPad, padTop,
                      card.size.width + SLDockedTapPad * 2.0, bottom - padTop);
}

// v0.1.47：悬挂态点按在窗口事件入口直接接住——任何触摸（含卡片本体/托管画面子视图上的）
// 只要进来先看坐标，容差区内按下即回浮卡并吞掉整串触摸；不再依赖 hitTest 返回值、手势识别器与层级。
- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches && _open && !_closing) {
        if (SLWindowStateIsDocked(_state)) {
            for (UITouch *t in event.allTouches) {
                if (t.phase != UITouchPhaseBegan) continue;
                CGPoint p = [t locationInView:self.rootViewController.view];
                CGRect card = [self visualCardFrame];
                BOOL inBody = CGRectContainsPoint(card, p);
                BOOL inPad = CGRectContainsPoint([self dockedTapFrameForCardFrame:card], p);
                if (_dockEventLogCount < 10) {
                    _dockEventLogCount++;
                    SLLog(@"[window] 悬挂窗口事件 于=(%.0f,%.0f) 卡=(%.0f,%.0f;%.0fx%.0f) 卡内=%@ 容差内=%@ 槽=%ld",
                          p.x, p.y, CGRectGetMinX(card), CGRectGetMinY(card), card.size.width, card.size.height,
                          inBody ? @"是" : @"否", inPad ? @"是" : @"否", (long)_slot);
                }
                if (inPad) {
                    // v0.1.76：不 return、不吞串；让事件到达系统手势仲裁层，
                    // 由 cancelsTouchesInView=YES 在远程 scene 之前取消整串 IOHID
                    [SLWindow handleGlobalDockedTouchBeganAtPoint:p];
                }
            }
        } else {
            // v0.1.90：圆弧不再被任意触摸唤醒——只有手指**按下**且落点就在圆弧命中框里才显示；
            // 松手后再按 0.6s 的淡出计时收起（v0.1.70 的「任意触摸唤醒 + 静置 3s 自动隐藏」已撤）
            for (UITouch *t in event.allTouches) {
                if (t.phase == UITouchPhaseBegan) {
                    [self sl_revealGripsAtPoint:[t locationInView:self.rootViewController.view]];
                } else if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) {
                    [self sl_noteGripsRelease];
                }
            }
        }
    }
    [super sendEvent:event];
}

// 窗口铺满整屏但只在卡片可视矩形内认领触摸，其余区域以及关闭动画期间一律穿透。
// 🔴 v0.1.20：不再先用手工算出的 visualCardFrame 把触摸挡掉——先问 UIKit 真实命中（superHit），
// 并用 _card.frame（含 transform 的权威矩形）兜底；顶部区返回 rootViewController.view（pan/tap 挂在这里）。
// 入口日志打印 raw/converted 坐标与真实命中视图类名，便于一次定位坐标或遮挡问题。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!_open || _closing || self.hidden || !self.userInteractionEnabled) return nil;
    UIView *superHit = [super hitTest:point withEvent:event];
    BOOL hitInCard = (superHit == _card || [superHit isDescendantOfView:_card]);
    CGPoint local = [self convertPoint:point toView:self.rootViewController.view];
    CGRect card = _card.frame;
    BOOL geomInCard = CGRectContainsPoint(card, local);
    BOOL stowed = (_state == SLWindowStateStowed);
    BOOL dockedNow = SLWindowStateIsDocked(_state);
    // v0.1.150：分屏接缝把手优先认领（接缝视图挂在槽 0 窗根视图上；槽 1 让位让触摸落到槽 0）
    if (sSLSplitApplied && !sSLSplitSuspended && sSLSplitSeamView && !sSLSplitSeamView.hidden) {
        if (CGRectContainsPoint(sSLSplitSeamHitRectCache, local)) {
            if (_slot == 0 && sSLSplitSeamView.superview == self.rootViewController.view) return sSLSplitSeamView;
            return nil;
        }
    }
    // v0.1.44：悬挂态 = 卡片本体 + 10pt 手指容差（卡外更远仍穿透）
    BOOL landscapeOnly = _videoLandscape || _videoChromeHidden;
    BOOL inDockNear = !landscapeOnly && dockedNow && !geomInCard &&
                      CGRectContainsPoint([self dockedTapFrameForCardFrame:card], local);
    if (inDockNear && _dockNearLogCount < 8) {
        _dockNearLogCount++;
        SLLog(@"[window] 悬挂点按容差命中 p=(%.0f,%.0f) 卡=(%.0f,%.0f;%.0fx%.0f) 容差=%.0fpt 槽=%ld",
              local.x, local.y, CGRectGetMinX(card), CGRectGetMinY(card), card.size.width, card.size.height,
              SLDockedTapPad, (long)_slot);
    }
    BOOL inCard = hitInCard || geomInCard || inDockNear;
    BOOL inCorner = !landscapeOnly &&
                    (([self cornerGripRightVisibleForCardFrame:card] &&
                      CGRectContainsPoint([self cornerHitFrameForCardFrame:card right:YES], local)) ||
                     ([self cornerGripLeftVisibleForCardFrame:card] &&
                      CGRectContainsPoint([self cornerHitFrameForCardFrame:card right:NO], local)));
    // v0.1.40：悬挂态没有把手（不显示），整张缩略卡都是「点按回浮卡」的认领区
    // v0.1.124：键盘输入放大期间把手隐藏，命中区不再认领（否则放大卡片右侧/上方会出现死角挡住输入）
    BOOL inTop = !landscapeOnly && !dockedNow && !_keyboardFullscreen && !_splitActive &&
                 CGRectContainsPoint([self topHandleHitFrameForCardFrame:card], local);
    // v0.1.149：撤掉「退出横屏」按钮（inExit），横屏宽条只剩「画面转 90°」按钮
    BOOL inRotate = _videoLandscape && !_keyboardFullscreen &&
                    CGRectContainsPoint([self rotateCanvasHitFrame], local);   // v0.1.136
    BOOL inStow = !landscapeOnly && stowed && CGRectContainsPoint([self stowBarHitFrame], local);
    if (_entryLogCount < 60) {
        _entryLogCount++;
        SLLog(@"[window] hitTest 入口 于=%@ raw=(%.0f,%.0f) p=(%.0f,%.0f) card=(%.0f,%.0f;%.0fx%.0f) hit=%@ state=%ld 槽=%ld",
              inStow ? @"细条" : (inCorner ? @"角落" : (inTop ? @"顶部" : (inCard ? @"卡片" : @"外"))),
              point.x, point.y, local.x, local.y,
              CGRectGetMinX(card), CGRectGetMinY(card), card.size.width, card.size.height,
              superHit ? NSStringFromClass([superHit class]) : @"nil", (long)_state, (long)_slot);
    }
    // v0.1.36（P0-3）：触摸落在本窗认领区（卡片/把手/角落/细条）⇒ 下一轮 runloop 把本窗置活跃并抬层级，
    // 不在此处直接改 windowLevel，避免事件派发中被系统重排。
    BOOL claimed = stowed ? inStow : (inCard || inTop || inCorner || inRotate);
    if (claimed && sSLActiveSlot != _slot) {
        __weak SLWindow *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf activateWindowSlot]; });
    }
    if (stowed) return inStow ? self.rootViewController.view : nil;
    if (!inCard && !inTop && !inCorner && !inRotate) return nil;
    if (inRotate) return superHit ?: _rotateCanvasButton;   // v0.1.136
    if (inCorner) return self.rootViewController.view;
    if (inTop) {
        if (_topHitLogCount < 8) {
            _topHitLogCount++;
            SLLog(@"[window] 顶部区触摸 hit=操作区");
        }
        return self.rootViewController.view;
    }
    if (_hitLogCount < 2) {
        _hitLogCount++;
        SLLog(@"[window] 触摸认领 于=卡片");
    }
    // v0.1.46：悬挂态一律判给交互盾自己——不管 superHit 是什么（卡片内容 / 托管 scene 层 / 根视图），
    // 由 SLDockShieldView 的 touchesBegan 在按下瞬间回浮卡，彻底摆脱层级与坐标判定
    if (dockedNow) {
        if (_dockHitLogCount < 6) {
            _dockHitLogCount++;
            SLLog(@"[window] 悬挂拦截 ⇒ 交交互盾 superHit=%@ 于=(%.0f,%.0f) 槽=%ld",
                  superHit ? NSStringFromClass([superHit class]) : @"nil", local.x, local.y, (long)_slot);
        }
        if (_dockShield.hidden || !_dockShield.userInteractionEnabled) {
            _dockShield.hidden = NO;
            _dockShield.userInteractionEnabled = YES;
        }
        if (CGRectIsEmpty(_dockShield.frame)) {
            _dockShield.frame = [self dockedTapFrameForCardFrame:card];
        }
        return _dockShield;
    }
    return superHit ?: _card;
}

#pragma mark - 尺寸

/// v0.1.31（D3）：当前生效的缩放比例（拉伸预览优先，否则读设置 cardScale）。
/// v0.1.36（P0-5）：本窗独立比例（cardScale0/cardScale1）优先，没有则跟随默认档位 cardScale。
- (CGFloat)effectiveCardScale {
    if (_scalePreview > 0.0) return _scalePreview;
    CGFloat slotScale = SLCardScaleForSlot(_slot);
    return slotScale > 0.0 ? slotScale : SLCardScale();
}

/// 浮卡按缩放比例等比后的尺寸（卡片逻辑 bounds 恒为基准浮卡尺寸，只改 transform）。
- (CGSize)scaledFloatSize {
    CGSize base = _card.bounds.size;
    CGFloat s = [self effectiveCardScale];
    CGSize sz = CGSizeMake(round(base.width * s), round(base.height * s));
    // v0.1.122：真横屏逻辑屏（844×390）下浮卡高度会超出屏幕 ⇒ 按逻辑屏等比收进来
    CGSize scr = [self slScreenSize];
    if (scr.width > 10.0 && scr.height > 10.0 && sz.width > 0.0 && sz.height > 0.0) {
        CGFloat fit = MIN((scr.width - 16.0) / sz.width, (scr.height - 16.0) / sz.height);
        if (fit < 1.0) sz = CGSizeMake(round(sz.width * fit), round(sz.height * fit));
    }
    return sz;
}

/// v0.1.36（P0-1）：槽 1 的开局/回浮卡位置相对居中向右下错开，避免与槽 0 完全叠死。
- (CGPoint)slotSpawnOffset {
    return _slot == 1 ? CGPointMake(SLDualSpawnOffsetX, SLDualSpawnOffsetY) : CGPointZero;
}

/// v0.1.136：横屏宽条「画面转 90°」手动兜底按钮命中区（卡片右上外侧）
/// v0.1.149：原来贴在「退出横屏」按钮左边，那个按钮撤了 ⇒ 现在自己占那块位置（卡片右上/右下外侧）
- (CGRect)rotateCanvasHitFrame {
    CGRect cf = [self visualCardFrame];
    CGFloat w = 86.0, h = 24.0;
    CGFloat x = CGRectGetMaxX(cf) - w;
    CGFloat y = CGRectGetMinY(cf) - h - 6.0;
    if (y < 4.0) y = CGRectGetMaxY(cf) + 6.0;
    x = MAX(4.0, MIN([self slScreenSize].width - w - 4.0, x));
    y = MAX(4.0, MIN([self slScreenSize].height - h - 4.0, y));
    return CGRectMake(round(x), round(y), w, h);
}

/// v0.1.124：真横屏逻辑屏左侧需避开的刘海/灵动岛宽度（thickness）。
/// mode 3（画布 +90°）= 逻辑左边对应窗口顶部（物理顶部/灵动岛）⇒ 左侧有安全区；
/// mode 4（画布 -90°）= 灵动岛在逻辑右侧 ⇒ 左侧无需避让。若状态栏矩形能明确映射成逻辑屏上的竖条，则以其所在侧为准。
static CGFloat SLLandscapeLeftSafeInset(void) {
    NSInteger mode = SLDisplayRotationMode();
    if (mode == 0) return 0.0;
    CGFloat thickness = 54.0;
    BOOL islandLeft = (mode == 3);
    @try {
        UIWindowScene *scene = nil;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)sc;
            if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
            if (!scene) scene = ws;
        }
        CGRect sb = scene ? scene.statusBarManager.statusBarFrame : CGRectZero;
        if (!CGRectIsNull(sb) && !CGRectIsEmpty(sb) && sb.size.width > 1.0 && sb.size.height > 1.0) {
            CGFloat t = MIN(sb.size.width, sb.size.height);
            if (t >= 20.0 && t <= 80.0) thickness = t;
            CGSize scr = SLDisplayLogicalSize();
            CGPoint p1 = SLDisplayLogicalPointFromWindowPoint(CGPointMake(CGRectGetMinX(sb), CGRectGetMinY(sb)));
            CGPoint p2 = SLDisplayLogicalPointFromWindowPoint(CGPointMake(CGRectGetMaxX(sb), CGRectGetMaxY(sb)));
            CGFloat minX = MIN(p1.x, p2.x), maxX = MAX(p1.x, p2.x);
            CGFloat minY = MIN(p1.y, p2.y), maxY = MAX(p1.y, p2.y);
            CGFloat bw = maxX - minX, bh = maxY - minY;
            if (bw > 1.0 && bh > scr.height * 0.7 && bh > bw + 40.0) {
                islandLeft = (minX + maxX) / 2.0 < scr.width / 2.0;
            }
        }
    } @catch (NSException *e) {}
    return islandLeft ? thickness : 0.0;
}

/// v0.1.123：真横屏下底角手势触发的浮卡贴左摆放（不居中）；v0.1.124：贴左时避开刘海/灵动岛安全区
- (CGRect)cornerGestureFloatFrame {
    CGSize s = [self slScreenSize];
    CGSize f = [self scaledFloatSize];
    CGFloat safeLeft = SLLandscapeLeftSafeInset();
    CGFloat x = safeLeft + 8.0;
    CGFloat maxX = MAX(0.0, s.width - f.width - 8.0);
    if (x > maxX) x = maxX;
    CGFloat y = round((s.height - f.height) / 2.0 + [self slotSpawnOffset].y);
    CGFloat maxY = MAX(0.0, s.height - f.height);
    y = MAX(0.0, MIN(maxY, y));
    return CGRectMake(round(x), y, f.width, f.height);
}

- (CGRect)initialFloatFrameForGesture {
    if (_openFromGesture && SLDisplayRotationMode() != 0) return [self cornerGestureFloatFrame];
    return [self floatFrame];
}

/// v0.1.124：从悬挂/挂靠点按恢复浮卡时回到「挂靠之前浮窗所在的原位置」（不再一律回居中）；
/// 没有记录（如挂靠开局）才退回默认浮卡位置。
- (CGRect)dockRestoreFloatFrame {
    if (_hasPreDockFloatFrame && _preDockFloatFrame.size.width > 10.0 && _preDockFloatFrame.size.height > 10.0) {
        CGPoint c = CGPointMake(CGRectGetMidX(_preDockFloatFrame), CGRectGetMidY(_preDockFloatFrame));
        return [self floatFrameAtCenter:c];
    }
    return [self initialFloatFrameForGesture];
}

- (CGRect)floatFrame {
    CGSize s = [self slScreenSize];
    CGSize f = [self scaledFloatSize];
    CGPoint off = [self slotSpawnOffset];
    CGFloat x = round((s.width - f.width) / 2.0 + off.x);
    CGFloat y = round((s.height - f.height) / 2.0 + off.y);
    CGFloat maxX = MAX(0.0, s.width - f.width);
    CGFloat maxY = MAX(0.0, s.height - f.height);
    x = MAX(0.0, MIN(maxX, x));
    y = MAX(0.0, MIN(maxY, y));
    return CGRectMake(x, y, f.width, f.height);
}

/// v0.1.23：以当前中心摆放浮卡尺寸并夹回屏内，松手不再强制弹回屏幕正中。
- (CGRect)floatFrameAtCenter:(CGPoint)center {
    CGSize s = [self slScreenSize];
    CGSize f = [self scaledFloatSize];
    CGFloat x = MAX(f.width / 2.0, MIN(s.width - f.width / 2.0, center.x));
    CGFloat y = MAX(f.height / 2.0, MIN(s.height - f.height / 2.0, center.y));
    return CGRectMake(round(x - f.width / 2.0), round(y - f.height / 2.0), f.width, f.height);
}

- (CGRect)dockFrame:(SLWindowState)side {
    CGSize s = [self slScreenSize];
    CGSize canvas = SLSceneCanvasSize();
    // v0.1.38：挂靠（悬挂在角落）固定最小尺寸，不随 cardScale / 拉伸变化。
    // v0.1.40：再缩小到 SLDockedScale=0.46 ⇒ 72×156（悬挂态只看不操作，点一下回浮卡）
    CGFloat w = round(SLDockedWidth() * SLDockedScale);
    // 与场景画布同比例：72pt 宽 ⇒ 高 72 * 844/390 ≈ 156，整屏内容铺满不裁切。
    CGFloat h = round(w * canvas.height / canvas.width);
    // v0.1.123：真横屏贴角更紧（侧/顶/底都 6pt；竖屏保持 10 / 52 / 34）
    CGFloat margin = SLDockSideMargin();
    // v0.1.39：四个角都能悬挂——右下 / 左下（Home 条上方）、右上 / 左上（状态栏/刘海下方 SLDockTopInset）
    BOOL top = SLWindowStateIsTopDocked(side);
    BOOL left = (side == SLWindowStateDockedLeft || side == SLWindowStateDockedTopLeft);
    CGFloat x = left ? margin : (s.width - w - margin);
    CGFloat y = top ? SLDockTopGap() : (s.height - SLDockBottomGap() - h);
    // v0.1.36（P0-1）：两窗挂同侧时槽 0 永远贴边、槽 1 叠到它内侧一个卡高 + 8pt（确定性避让，不互踢）
    // v0.1.39：顶部挂靠往下方叠，底部挂靠往上方叠
    SLWindow *peer = [SLWindow peerOccupyingDockState:side excluding:self];
    if (peer && _slot == 1) {
        if (top) {
            y += (h + 8.0);
            if (y > s.height - h) y = s.height - h;
        } else {
            y -= (h + 8.0);
            if (y < 8.0) y = 8.0;
        }
    }
    return CGRectMake(x, round(y), w, h);
}

/// 把卡片摆到目标视觉矩形：卡片逻辑 bounds 不变，只改 center + 等比 transform（内容随之缩放）。
- (void)applyCardVisualFrame:(CGRect)frame {
    if (_card.layer.mask) _card.layer.mask = nil;   // v0.1.155：退出拖动裁剪
    CGSize b = _card.bounds.size;
    CGFloat scale = b.width > 0 ? frame.size.width / b.width : 1.0;
    _card.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    _card.transform = CGAffineTransformMakeScale(scale, scale);
    [self syncChromeFrame];
}

/// v0.1.152/155：分屏拖动中的「铺满槽位」——不换画布（换画布＝两份 App 全量重排，是 v0.1.151 拖动卡顿根因）。
/// v0.1.155：**不再非等比拉伸内容**；改为等比 cover 缩放 + 圆角矩形 mask 把可见区域裁到槽位，
/// 拖动时 App 内容始终不缩放变形、顶部对齐，只有可见取景框在动；松手后补一次画布重排到精确尺寸。
- (void)applyCardVisualFrameStretch:(CGRect)frame {
    CGSize b = _card.bounds.size;
    if (b.width < 1.0 || b.height < 1.0 || frame.size.width < 1.0 || frame.size.height < 1.0) return;
    CGFloat s = MAX(frame.size.width / b.width, frame.size.height / b.height);
    // 顶部对齐 + 水平居中：App 顶栏始终贴着槽位顶部
    _card.center = CGPointMake(CGRectGetMidX(frame),
                               frame.origin.y + b.height * s / 2.0);
    _card.transform = CGAffineTransformMakeScale(s, s);
    CAShapeLayer *mask = (CAShapeLayer *)_card.layer.mask;
    if (![mask isKindOfClass:[CAShapeLayer class]]) {
        mask = [CAShapeLayer layer];
        _card.layer.mask = mask;
    }
    mask.frame = _card.bounds;
    CGFloat radius = _card.layer.cornerRadius / MAX(0.01, s);
    CGRect visible = CGRectMake((b.width - frame.size.width / s) / 2.0, 0.0,
                                frame.size.width / s, frame.size.height / s);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:visible cornerRadius:radius];
    mask.path = path.CGPath;
    [self syncChromeFrame];
}

/// v0.1.156：拖接缝专用 —— 宽度比例恒定（内容完全不缩放变大），只裁可见高度 + 模糊遮瑕。
- (void)applyCardVisualFrameDrag:(CGRect)frame {
    CGSize b = _card.bounds.size;
    if (b.width < 1.0 || b.height < 1.0 || frame.size.width < 1.0 || frame.size.height < 1.0) return;
    CGFloat s = frame.size.width / b.width;
    _card.center = CGPointMake(CGRectGetMidX(frame), frame.origin.y + b.height * s / 2.0);
    _card.transform = CGAffineTransformMakeScale(s, s);
    CAShapeLayer *mask = (CAShapeLayer *)_card.layer.mask;
    if (![mask isKindOfClass:[CAShapeLayer class]]) {
        mask = [CAShapeLayer layer];
        _card.layer.mask = mask;
    }
    mask.frame = _card.bounds;
    CGFloat radius = _card.layer.cornerRadius / MAX(0.01, s);
    CGRect visible = CGRectMake(0.0, 0.0, b.width, frame.size.height / s);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:visible cornerRadius:radius];
    mask.path = path.CGPath;
    [self syncChromeFrame];
}

/// v0.1.156：模糊遮瑕层（拖动分屏 / 键盘过渡），盖在卡片之上、操作件之下。
- (UIVisualEffectView *)sl_splitVeil {
    if (!_splitVeil) {
        UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:
                                 [UIBlurEffect effectWithStyle:UIBlurEffectStyleRegular]];
        v.userInteractionEnabled = NO;
        v.layer.cornerRadius = SLCardCornerRadius();
        v.layer.cornerCurve = kCACornerCurveContinuous;
        v.layer.masksToBounds = YES;
        v.alpha = 0.0;
        v.hidden = YES;
        [self.rootViewController.view insertSubview:v aboveSubview:_card];
        _splitVeil = v;
    }
    return _splitVeil;
}

- (void)sl_setSplitVeil:(CGFloat)alpha frame:(CGRect)frame {
    UIVisualEffectView *v = [self sl_splitVeil];
    if (alpha <= 0.001) {
        [UIView animateWithDuration:0.18 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ v.alpha = 0.0; }
                         completion:^(BOOL finished) { if (finished) v.hidden = YES; }];
        return;
    }
    if (frame.size.width < 1.0 || frame.size.height < 1.0) frame = [self visualCardFrame];
    v.hidden = NO;
    v.frame = frame;
    v.alpha = alpha;
}

/// v0.1.157：关掉另一扇后本窗丝滑铺满全屏 —— 先等宿主画布切回整屏（didPublishSceneStack 的
/// expandToFull 分支会把视觉矩形锁回原槽位），再从槽位弹簧铺满；全程视觉连续、无跳变。
/// 兜底：0.6s 内没等到画布 republish（极端时序）就从当前视觉直接弹簧铺满。
- (void)sl_expandSplitToFullscreen {
    if (!_open || _closing) return;
    // v0.1.159：关掉一扇后，另一扇不再「铺满屏的浮窗」（那种浮窗既不是真全屏、又会盖住后续新开的窗），
    // 而是复用「把手快速下滑交还全屏」的机制：快照弹簧铺满 + 交还真实全屏（closeHandingBack:YES + Expand）。
    [self sl_setSplitVeil:0.0 frame:CGRectZero];
    [self closeHandingBack:YES keepApplicationForeground:NO style:SLCloseStyleExpand];
    SLLog(@"[split] 关闭一扇 ⇒ 另一扇交还全屏 槽=%ld", (long)_slot);
}

/// v0.1.159：收键盘「快照缩入」—— 抓当前内容快照随卡片缩到槽位，底下同步换短画布重排，
/// 快照到位淡出露出正确分屏内容（比模糊遮瑕自然、无压扁变形、无模糊残留）。
- (void)sl_clearCollapseSnap {
    UIView *snap = _collapseSnap;
    _collapseSnap = nil;
    if (snap) [snap removeFromSuperview];
    if (_open && !_closing) _card.sceneContainer.alpha = 1.0;
}

#pragma mark - 开关

/// v0.1.36（P0-3）：把本窗置为活跃窗（层级 1001.2，另一窗回 1001.0）。
- (void)activateWindowSlot {
    // v0.1.154：另一扇正在全屏输入 ⇒ 不切活跃槽、不抢层级，防止把它的键盘挡住
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *o = [SLWindow windowForSlot:i];
        if (o && o != self && o->_open && !o->_closing && o->_keyboardFullscreen) return;
    }
    if (sSLActiveSlot == _slot) return;
    sSLActiveSlot = _slot;
    [SLWindow refreshWindowLevels];
    SLLog(@"[window] 多窗口 活跃切换 槽=%ld", (long)_slot);
}

- (void)openWithBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    _openFromGesture = sSLOpenFromCornerGesture;
    sSLOpenFromCornerGesture = NO;
    // v0.1.176：消费「只做浮卡」标记（外部按钮入口）。这里消费而非 sl_openWithBundleId:，
    // 是因为全屏退桌面要异步等一轮（0.3s+），标记得跟着本窗活到真正开窗那一刻。
    _floatOnlyOpen = sSLNextOpenFloatOnly;
    sSLNextOpenFloatOnly = NO;
    _classicZoomOpen = sSLNextOpenClassicZoom;
    sSLNextOpenClassicZoom = NO;
    // v0.1.127：消费入场起点（仅手势/弹窗选中入口带；其它入口走通用弹性入场）
    _openHasOrigin = NO;
    _openOrigin = CGPointZero;
    _openDiameter = 0.0;
    if (_openFromGesture && sSLHasNextOpenOrigin) {
        _openOrigin = sSLNextOpenOrigin;
        _openDiameter = sSLNextOpenDiameter;
        _openHasOrigin = YES;
    }
    sSLHasNextOpenOrigin = NO;
    sSLNextOpenDiameter = 0.0;
    sSLNextOpenOrigin = CGPointZero;
    _openFromFullscreen = NO;
    NSUInteger seq = ++sSLOpenWaitSeq;
    // v0.1.95 / v0.1.96：目标 App 正全屏前台（角落扇形/应用选择器/默认目标触发）⇒ 先退回桌面再开浮窗，
    // 否则系统全屏宿主与我们的小窗会同时显示同一 App（此前只处理了「悬挂时从别处全屏重开」）。
    // 上滑停驻系统转化路径已把 _dockHintWanted 置位，由系统自己收起全屏，跳过这里。
    if (!_dockHintWanted && SLTargetIsFullscreenForeground(bundleId)) {
        if (SLLiveCoverEnabled()) {
            // v0.1.183：live-cover —— 不先退桌面。卡片先整屏盖住（sl_openWithBundleId: 前段覆盖块），
            // 抓走 scene 层那一瞬间屏幕上就是整屏卡 ⇒ 不露黑；首帧就绪后盖着退桌面再缩（原地缩）。
            _openFromFullscreen = YES;
            sSLNextOpenLiveCover = YES;
            SLLog(@"[window] 全屏前台 live-cover ⇒ 卡片先整屏盖住，退桌面藏在盖住之后 目标=%@", bundleId);
            [self sl_openWithBundleId:bundleId];
            return;
        }
        _openFromFullscreen = YES;   // v0.1.178 ②：全屏前台退回桌面 ⇒ 卡片从整屏缩成小窗
        // v0.1.179：先盖整屏虚像再退桌面 ⇒ 用户看不到「App 缩回桌面」那一下
        SLGhostShow();
        NSString *via = SLDismissFullscreenForSmallWindow(bundleId);
        SLLog(@"[window] 全屏前台同名 App ⇒ 请求退回桌面，等布局离开后再开浮窗 目标=%@ 入口=%@", bundleId, via);
        [self sl_waitFullscreenExitForBundleId:bundleId retryCount:0 elapsed:0.0 seq:seq];
        return;
    }
    // v0.1.178：外部路径已自行退了桌面（QuickPanel 右上悬挂）⇒ 补上「整屏缩成小窗」入场标记
    if (sSLNextOpenShrinkFromFullscreen) {
        sSLNextOpenShrinkFromFullscreen = NO;
        _openFromFullscreen = YES;
    }
    [self sl_openWithBundleId:bundleId];
}

/// v0.1.96：退桌面是异步的（真机日志显示 0.30s 后布局仍含目标 App，双份持续 3.5~4.5s）。
/// 改为 0.05s 定频轮询系统显示布局 + 前台，确认目标真正离开全屏前台才开窗；
/// 3.0s 仍未退场则再发一次退场请求，6.0s 超时放弃开窗，避免全屏+浮窗双份。
- (void)sl_waitFullscreenExitForBundleId:(NSString *)bundleId
                             retryCount:(NSInteger)retries
                                elapsed:(NSTimeInterval)elapsed
                                    seq:(NSUInteger)seq {
    if (seq != sSLOpenWaitSeq || bundleId.length == 0 || _dockHintWanted) return;
    const NSTimeInterval step = 0.05;
    const NSTimeInterval retryAt = 3.0;
    const NSTimeInterval timeout = 6.0;
    NSTimeInterval next = elapsed + step;
    if (!SLTargetIsFullscreenForeground(bundleId)) {
        // v0.1.179：有整屏虚像时不用等转场收尾（虚像把转场盖住了）⇒ 落位等待 0.32 → 0.08，缩动画立刻接上
        NSTimeInterval settle = SLGhostActive() ? 0.08 : SLDismissSettleDelay;
        SLLog(@"[window] 全屏退场完成 ⇒ 开浮窗 目标=%@ 等待=%.2fs（再等 %.2fs %@）",
              bundleId, next, settle, SLGhostActive() ? @"整屏虚像盖着，直接落位" : @"让系统退桌面转场收尾，入场动画才看得见");
        __weak SLWindow *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(settle * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SLWindow *s = weakSelf;
            if (!s || seq != sSLOpenWaitSeq || s->_dockHintWanted) return;
            [s sl_openWithBundleId:bundleId];
        });
        return;
    }
    if (next >= timeout) {
        SLLog(@"[window] 全屏退场超时 ⇒ 放弃开窗避免双份 目标=%@ 等待=%.2fs", bundleId, next);
        SLGhostRemove();   // v0.1.179：放弃开窗必须撤掉整屏虚像，否则一直盖在屏幕上
        SLProbeHomeSelectorsOnce();
        return;
    }
    if (retries == 0 && next >= retryAt) {
        NSString *via = SLDismissFullscreenForSmallWindow(bundleId);
        SLLog(@"[window] 全屏退场重试 目标=%@ 入口=%@ 等待=%.2fs", bundleId, via, next);
        retries = 1;
    }
    __weak SLWindow *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(step * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf sl_waitFullscreenExitForBundleId:bundleId retryCount:retries elapsed:next seq:seq];
    });
}

/// 实际开窗主体（与全屏退场分离，避免延迟路径递归触发退场判断）
- (void)sl_openWithBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    // v0.1.176：外部「Slip 浮窗」按钮打开 ⇒ 只做浮卡（带走 `_floatOnlyOpen` 并立刻清掉，避免污染下次开窗）
    BOOL floatOnly = _floatOnlyOpen;
    _floatOnlyOpen = NO;
    BOOL classicZoom = _classicZoomOpen;
    _classicZoomOpen = NO;
    // v0.1.183：捕获 live-cover 标记（close 会复位 ivar，所以 close 之后才落到 _liveCoverFlow）
    BOOL liveCover = sSLNextOpenLiveCover;
    sSLNextOpenLiveCover = NO;
    // v0.1.178：上一次开窗若还挂着「等首帧再缩」，在这里作废（换动画分支时不能留旧定时器效果）
    _pendingFullscreenShrink = NO;
    _pendingFullscreenShrinkHasGhost = NO;
    // v0.1.179：非「全屏缩成浮窗」分支开窗时，残留的整屏虚像必须撤掉（否则一直盖在屏幕上）
    if (!_openFromFullscreen && !sSLNextOpenShrinkFromFullscreen) SLGhostRemove();
    // v0.1.123：窗口若在竖屏时创建，真横屏下先套用逻辑画布再算几何（否则浮动尺寸按竖屏算出超大卡）
    [self sl_applyDisplayOrientation];
    if (_open && !_closing && [_bundleId isEqualToString:bundleId]) {
        // 同一目标已开着时不再无声返回——收纳态恢复，挂靠态拉回居中浮卡，给出明确反馈。
        _autoDockPending = NO;
        _autoDockSeq++;
        // v0.1.180：这条早退分支不进任何开窗动画 ⇒ 整屏虚像必须在这里撤掉，
        // 否则会一直盖在屏幕上（「冻在快照那一帧」的真凶之一）。
        SLGhostRemove();
        [self activateWindowSlot];
        // v0.1.55：同目标再触发（上滑停驻）⇒ 也重新亮起右上角悬挂提示（提示被上次挂靠消费过）
        if (_dockHintWanted) {
            _dockHintWanted = NO;
            _dockHintActive = YES;
            _dockHintHot = NO;
            [self syncChromeFrame];
            SLLog(@"[window] 上滑停驻 同目标再触发 ⇒ 恢复右上角悬挂提示 槽=%ld", (long)_slot);
        }
        if (_state == SLWindowStateStowed) {
            [self unstow];
            SLLog(@"[window] 同目标再触发 ⇒ 从细条恢复 %@ 槽=%ld", bundleId, (long)_slot);
        } else if (_state != SLWindowStateFloat) {
            BOOL gestureLeft = (_openFromGesture && SLDisplayRotationMode() != 0);
            CGRect rf = gestureLeft ? [self initialFloatFrameForGesture] : [self dockRestoreFloatFrame];
            [self animateCardToFrame:rf state:SLWindowStateFloat];
            SLLog(@"[window] 同目标再触发 ⇒ 浮卡%@ %@ 槽=%ld",
                  gestureLeft ? @"贴左" : (_hasPreDockFloatFrame ? @"回挂靠前原位置" : @"居中"),
                  bundleId, (long)_slot);
        } else {
            SLLog(@"[window] 同目标再触发（已在浮卡）%@ 槽=%ld", bundleId, (long)_slot);
        }
        return;
    }
    if (_open) [self close];

    // v0.1.183：live-cover 标记在 close 之后才落 ivar（closeHandingBack 会复位它们）
    _liveCoverFlow = liveCover;
    _liveCoverRevealed = NO;

    _bundleId = [bundleId copy];
    SLHostedAddBundleId(_bundleId);
    SLRememberTarget(_bundleId);
    SLRememberRecentApp(_bundleId);   // v0.1.130：最近打开（弹窗「最近」分段 + 开窗默认段）
    _openStamp = [NSDate timeIntervalSinceReferenceDate];
    _open = YES;
    _closing = NO;
    _dedupeArmed = NO;   // v0.1.70：新开窗先不 arm（避免开窗瞬间误判同名 App 已全屏）
    _dedupeArmLogged = NO;
    _dedupeHitCount = 0;
    _keyboardFullscreen = NO;
    _keyboardSeen = NO;
    _keyboardDesired = NO;
    _keyboardSeq++;
    // v0.1.124：清掉上一个会话残留的横屏键盘放大/挂靠前浮卡位置记录
    _kbLandscapeZoom = NO;
    _kbHasPrevFrame = NO;
    _kbPrevVisualFrame = CGRectZero;
    _kbPrevBoundsSize = CGSizeZero;
    _hasPreDockFloatFrame = NO;
    _preDockFloatFrame = CGRectZero;
    _handleOnLeft = NO;
    [_card setFocusRect:CGRectZero];
    [_card.layer removeAnimationForKey:@"slKeyboardPosition"];
    [_card.layer removeAnimationForKey:@"slKeyboardTransform"];
    [_card.layer removeAnimationForKey:@"slKeyboardCorner"];
    [_card.layer removeAnimationForKey:@"slKeyboardShadow"];
    [_card.sceneContainer.layer removeAnimationForKey:@"slKeyboardClipCorner"];
    // v0.1.102：新开窗必从竖屏浮卡起步
    _videoLandscape = NO;
    _videoChromeHidden = NO;
    _videoLandscapeOrientation = UIInterfaceOrientationPortrait;
    _videoLandscapeSeq++;
    _rotateCanvasButton.hidden = YES;
    // v0.1.157：分屏会话中开窗直接进入上/下半屏槽位（不再先弹居中浮卡再跳到分屏）
    BOOL splitDirect = NO;
    CGRect splitFrame = CGRectZero;
    CGSize splitCanvas = SLSceneCanvasSize();
    if (sSLSplitSession && SLSplitEnabledSetting()) {
        CGSize openScr = [self slScreenSize];
        CGRect t = CGRectZero, b = CGRectZero, sm = CGRectZero;
        SLSplitSolveLayout(openScr, SLSplitCurrentRatio(), &t, &b, &sm);
        if (sSLSplitPending && sSLSplitPendingSlot == _slot) {
            splitDirect = YES; splitFrame = t;
        } else if (sSLSplitPending && sSLSplitPendingSlot >= 0 && _slot != sSLSplitPendingSlot) {
            // v0.1.167：占位窗已转横屏 ⇒ 第 2 窗直接落混合大卡槽
            SLWindow *pw = (sSLSplitPendingSlot >= 0) ? [SLWindow windowForSlot:sSLSplitPendingSlot] : nil;
            if (pw && [pw sl_splitIsLandscape]) {
                CGRect vR = CGRectZero, bR = CGRectZero, sM = CGRectZero;
                SLSplitSolveMixedLayout(openScr, !sSLSplitSwapped, 0.0, &vR, &bR, &sM);
                splitDirect = YES; splitFrame = bR;
            } else {
                splitDirect = YES; splitFrame = b;
            }
        } else if (!sSLSplitPending) {
            // v0.1.166：按是否上下互换决定本窗位置（上槽窗口槽位随 sSLSplitSwapped 变）
            // v0.1.167：另一窗已横屏（混合）⇒ 新开竖屏窗落大卡槽
            SLWindow *ow = nil;
            for (NSInteger os = 0; os < SLMaxWindows; os++) {
                SLWindow *cand = [SLWindow windowForSlot:os];
                if (cand && cand != self && cand->_open && !cand->_closing) { ow = cand; break; }
            }
            if (ow && [ow sl_splitIsLandscape]) {
                BOOL vTop = !sSLSplitSwapped;
                CGRect vR = CGRectZero, bR = CGRectZero, sM = CGRectZero;
                SLSplitSolveMixedLayout(openScr, vTop, 0.0, &vR, &bR, &sM);
                splitDirect = YES;
                splitFrame = vTop ? bR : vR;
            } else {
                splitDirect = YES;
                splitFrame = (SLSplitPositionForWindowSlot(_slot) == 0) ? t : b;
            }
        }
        if (splitDirect) {
            splitCanvas = SLSplitCanvasForSlot(splitFrame, SLSceneCanvasSize());
            _splitActive = YES;
            _splitSlot = (splitFrame.origin.y <= t.origin.y + 0.5) ? 0 : 1;   // v0.1.166：按落在上/下槽判定
            _splitCardFrame = splitFrame;
            _state = SLWindowStateFloat;
        }
    }
    [UIView performWithoutAnimation:^{
        if (splitDirect) {
            // v0.1.157：分屏直接入场 —— 卡片逻辑 bounds 直接等于短画布（1:1），整体等比缩到槽位
            [_card sl_setCanvasSize:splitCanvas];
            _card.bounds = (CGRect){ CGPointZero, splitCanvas };
            _card.sceneContainer.bounds = (CGRect){ CGPointZero, splitCanvas };
        } else {
            // v0.1.158：非分屏开窗 —— 画布保持整屏 390x844，卡片逻辑 bounds 回到基准浮卡尺寸(281x608)，
            // 由 layoutCanvas 等比缩到卡片；v0.1.157 误把 bounds 设成 390x844 ⇒ 浮卡按整屏基座计算、几乎占满全屏
            [_card sl_setCanvasSize:SLSceneCanvasSize()];
            _card.bounds = (CGRect){ CGPointZero, SLCardFloatSize() };
            _card.sceneContainer.bounds = (CGRect){ CGPointZero, SLSceneCanvasSize() };
            // v0.1.163：分屏/键盘收尾可能残留短画布的 mountedSceneStack，重开浮窗时若主栈复用
            // （didPublishSceneStack 的 mainChanged=NO 不会重设 stack.frame）⇒ 内容只占上半、底部缺一块。
            if (_mountedSceneStack) {
                _mountedSceneStack.frame = (CGRect){ CGPointZero, SLSceneCanvasSize() };
            }
        }
        [_card setNeedsLayout];
        [_card layoutIfNeeded];
    }];
    [SLWindow startDedupeMonitorIfNeeded];
    // v0.1.30 D2：默认打开形态取设置（float / dockedRight / dockedLeft）；
    // 挂靠开局时不再等 0.45s 自动吸附，直接落到对应角落。
    // v0.1.55：上滑停驻进入（hintOpen）⇒ 强制居中浮卡起步 + 关闭自动吸附 + 常驻右上角悬挂提示。
    BOOL hintOpen = _dockHintWanted;
    BOOL hintDockTopRight = _dockHintDockTopRight;
    CGRect dockStartRect = _dockAnimStartRect;
    _dockAnimStartRect = CGRectZero;
    _dockHintWanted = NO;
    _dockHintDockTopRight = NO;
    NSString *openMode = SLSettingString(@"openMode", @"float");
    SLWindowState startState = SLWindowStateFloat;
    if ([openMode isEqualToString:@"dockedRight"]) startState = SLWindowStateDockedRight;
    else if ([openMode isEqualToString:@"dockedLeft"]) startState = SLWindowStateDockedLeft;
    else if ([openMode isEqualToString:@"dockedTopRight"]) startState = SLWindowStateDockedTopRight;
    else if ([openMode isEqualToString:@"dockedTopLeft"]) startState = SLWindowStateDockedTopLeft;
    if (hintOpen) startState = SLWindowStateFloat;
    // v0.1.176：外部「Slip 浮窗」按钮 ⇒ 不受 openMode 影响，强制浮卡起步（按钮语义就是「浮窗」）
    if (floatOnly) {
        startState = SLWindowStateFloat;
        SLLog(@"[window] 外部浮窗按钮 ⇒ 强制浮卡起步（忽略 openMode=%@） 槽=%ld", openMode, (long)_slot);
    }
    // v0.1.60：同一次系统原生上滑悬停、手指移入右上角占位框松手 ⇒ 直接右上挂靠
    if (hintOpen && hintDockTopRight) startState = SLWindowStateDockedTopRight;
    _state = startState;
    _stowedPrevState = startState;
    // v0.1.152：分屏占位触发时不要右上角悬挂提示（那套是给「上滑停驻收成小窗」用的）
    _dockHintActive = hintOpen && !hintDockTopRight && !(sSLSplitPending && sSLSplitPendingSlot == _slot);
    _dockHintHot = NO;
    _dockHintShown = NO;
    _card.hidden = NO;
    _chrome.hidden = NO;
    // v0.1.90：两枚圆弧开窗时默认收起来（碰到圆弧才显示）
    _cornerGripR.hidden = YES;
    _cornerGripL.hidden = YES;
    _stowBar.hidden = YES;
    // v0.1.125：底角手势触发的浮窗停在手势起点（真横屏贴左），不再 0.45s 后自动吸附右下角
    BOOL gestureOpen = _openFromGesture;
    _autoDockPending = (startState == SLWindowStateFloat) && !hintOpen && !gestureOpen && !splitDirect && !floatOnly;
    if (floatOnly) SLLog(@"[window] 外部浮窗按钮 ⇒ 不自动吸附右下角（打开就停在浮卡） 槽=%ld", (long)_slot);
    if (gestureOpen && startState == SLWindowStateFloat && !hintOpen) {
        SLLog(@"[window] 底角手势触发 ⇒ 不自动吸附（停留浮卡 %@） 槽=%ld",
              SLDisplayRotationMode() != 0 ? @"贴左" : @"居中", (long)_slot);
    }
    _autoDockSeq++;
    _loggedContentScale = NO;
    // v0.1.32（D3）：清掉上一次拉伸残留，开窗尺寸按设置 cardScale 生效
    _scalePreview = 0.0;
    _resizeActive = NO;
    // v0.1.36（P0-7）：被踢位/复用时重放角落手柄出现弹性
    _gripsShown = NO;
    // v0.1.90：默认「没碰到 ⇒ 不显示」
    _gripsIdleHidden = YES;
    _gripsIdleTimerArmed = NO;
    _gripsTouching = NO;
    _gripScaleLogged = 0.0;
    _swipeMorphMode = 0;
    _swipeMorphProgress = 0.0;
    _swipeTriggerY = 0.0;
    _card.layer.cornerRadius = SLCardCornerRadius();
    _card.alpha = 1.0;
    _chrome.alpha = 1.0;
    if (_morphBackdrop) { _morphBackdrop.hidden = YES; _morphBackdrop.alpha = 0.0; }
    _cornerGripR.alpha = 1.0;
    _cornerGripL.alpha = 1.0;
    _cornerGripR.transform = CGAffineTransformIdentity;
    _cornerGripL.transform = CGAffineTransformIdentity;
    _cornerGripR.hidden = YES;
    _cornerGripL.hidden = YES;
    [_cornerGripR resetAnimation];
    [_cornerGripL resetAnimation];
    // v0.1.18：每次开窗重置触摸诊断计数，避免只打一次、后续失灵时无日志可查
    _entryLogCount = 0;
    _hitLogCount = 0;
    _topHitLogCount = 0;
    _topGestureLogCount = 0;
    _dockNearLogCount = 0;
    _dockHitLogCount = 0;
    _dockEventLogCount = 0;
    _dockGlobalLogCount = 0;
    for (UIView *v in _card.sceneContainer.subviews) [v removeFromSuperview];
    _mountedSceneStack = nil;
    _mountedKeyboardStack = nil;
    [_card setLoading:YES];

    // v0.1.183：live-cover —— 在抓走 scene 层**之前**先把卡片以整屏几何盖上（alpha 1、圆角 0、
    // loading 占位）。openSessionForBundleId: 抓走系统全屏的 scene 层那一瞬间，屏幕上就是我们的
    // 整屏卡 ⇒ 不露黑；「退桌面」完全藏在盖住之后（sl_liveCoverRevealIfNeeded）⇒ 原地缩。
    if (_liveCoverFlow) {
        CGSize lscr = [self slScreenSize];
        CGSize lcb = _card.bounds.size;
        // 取宽/高比里较大的一个 ⇒ 无论竖横屏都保证整屏被完全盖住（略微出屏无碍，圆角 0 看不出来）
        CGFloat coverScale = 1.0;
        if (lcb.width > 0 && lcb.height > 0) {
            coverScale = MAX(lscr.width / lcb.width, lscr.height / lcb.height);
        }
        // v0.1.185：盖屏占位用「当前屏幕快照」而不是 loading 转圈 —— 真机录屏逐帧定位到
        // 「缩小前闪一下」的真凶是整屏盖上了黑底「正在打开…」占位（内容要 ~0.11s 后才装上）。
        // 快照与刚才的屏幕逐像素一致 ⇒ 盖屏瞬间画面零变化；真内容装好后在首帧钩子里撤掉换真内容。
        [_card setLoading:NO];
        [_liveCoverSnap removeFromSuperview];
        _liveCoverSnap = SLCaptureScreenGhostView();
        if (_liveCoverSnap) {
            _liveCoverSnap.frame = (CGRect){ CGPointZero, _card.sceneContainer.bounds.size };
            _liveCoverSnap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            _liveCoverSnap.userInteractionEnabled = NO;
            [_card.sceneContainer addSubview:_liveCoverSnap];
            SLLog(@"[window] live-cover 快照占位 已盖上 (%.0fx%.0f) 槽=%ld",
                  _liveCoverSnap.bounds.size.width, _liveCoverSnap.bounds.size.height, (long)_slot);
        } else {
            [_card setLoading:YES];   // 抓屏失败退回转圈占位（仅此时才会看到「正在打开…」）
            SLLog(@"[window] live-cover 快照占位 抓取失败 ⇒ 回退转圈 槽=%ld", (long)_slot);
        }
        _card.center = CGPointMake(lscr.width / 2.0, lscr.height / 2.0);
        _card.transform = CGAffineTransformMakeScale(coverScale, coverScale);
        _card.layer.cornerRadius = 0.0;
        UIWindow *lprev = self.isKeyWindow ? nil : (self.windowScene.keyWindow ?: [UIApplication sharedApplication].keyWindow);
        _previousKeyWindow = (lprev && lprev != self) ? lprev : nil;
        [self makeKeyAndVisible];
        [self activateWindowSlot];
        // v0.1.184：盖屏期间把窗口抬到 StatusBar+3（与整屏虚像同层）—— 系统退桌面转场窗在
        // Slip 常规层级(1001.x)之上，不抬的话退桌面动画会从盖子上方「闪一下」再开始缩。
        self.windowLevel = UIWindowLevelStatusBar + 3.0;
        self.alpha = 1.0;
        [self syncChromeFrame];
        SLLog(@"[window] live-cover 整屏覆盖 就绪 缩放=%.2f 覆盖=%.0fx%.0f 槽=%ld",
              coverScale, lscr.width, lscr.height, (long)_slot);
    }

    // v0.1.35 D4：每个窗口一条独立会话（scene / layer / generation 都在会话里）
    _session = [[SLSceneHost shared] openSessionForBundleId:bundleId delegate:self];
    if (splitDirect) [_session setSplitCanvas:splitCanvas];

    CGRect f = splitDirect ? splitFrame
              : ((startState == SLWindowStateFloat) ? [self initialFloatFrameForGesture] : [self dockFrame:startState]);
    if (startState == SLWindowStateFloat && _openFromGesture && SLDisplayRotationMode() != 0) {
        SLLog(@"[window] 真横屏 底角手势浮卡贴左(避开安全区 %.0f) 卡=%@ 槽=%ld",
              SLLandscapeLeftSafeInset(), NSStringFromCGRect(f), (long)_slot);
    }
    // v0.1.19：对齐 flyme/PullOver-X，开窗必须 makeKeyAndVisible，否则浮窗可能不在命中测试顶层。
    UIWindow *prev = self.isKeyWindow ? nil : (self.windowScene.keyWindow ?: [UIApplication sharedApplication].keyWindow);
    _previousKeyWindow = (prev && prev != self) ? prev : nil;
    [self makeKeyAndVisible];
    // v0.1.36（P0-3）：新开的窗成为活跃窗（抬高到 1001.2，旧窗回 1001.0）
    [self activateWindowSlot];
    if (!_liveCoverFlow) self.alpha = 0.0;   // v0.1.183：live-cover 卡片已整屏盖着，不能隐掉
    CGFloat openScale = _card.bounds.size.width > 0 ? f.size.width / _card.bounds.size.width : 1.0;
    _handleAtBottom = NO;   // v0.1.37：重置把手侧，首次 sync 会按卡片位置智能选侧并打日志/播"探出"动画
    _handleOnLeft = NO;
    BOOL dockMorph = (hintOpen && hintDockTopRight && startState == SLWindowStateDockedTopRight &&
                      !CGRectIsEmpty(dockStartRect) && !CGRectIsNull(dockStartRect) &&
                      dockStartRect.size.width >= 60.0 && dockStartRect.size.height >= 60.0);
    // v0.1.175：入场动画诊断 —— QuickPanel 触发「没动画」时靠这行区分「走了哪条」和「系统动画被关」
    SLLog(@"[window] 开窗动画 决策 系统动画=%@ 手势入口=%@ 有起点=%@ 全屏缩回=%@ 停驻=%@ 悬挂=%@ 悬挂起点=%@ 经典缩放=%@ ⇒ %@",
          [UIView areAnimationsEnabled] ? @"开" : @"关",
          _openFromGesture ? @"是" : @"否", _openHasOrigin ? @"是" : @"否",
          _openFromFullscreen ? @"是" : @"否", hintOpen ? @"是" : @"否", hintDockTopRight ? @"是" : @"否",
          NSStringFromCGRect(dockStartRect), classicZoom ? @"是" : @"否",
          splitDirect ? @"分屏直接入场" :
          (_openFromFullscreen ? (_liveCoverFlow ? @"live-cover 原地缩（盖着退桌面）" : @"整屏缩入 0.40s（v0.1.127 手感）") :
           (classicZoom ? @"经典缩放 0.88→1.0 0.28s" :
            (dockMorph ? @"悬挂缩角 0.42s" :
             (_openHasOrigin ? @"起点弹出" : @"通用弹性入场 0.28s")))));
    if (splitDirect) {
        // v0.1.157：直接进入分屏槽位 —— 无居中浮卡弹入、无二次跳变
        self.alpha = 1.0;
        [self applyCardVisualFrame:f];
        [self syncChromeFrame];
        SLLog(@"[split] 分屏直接入场 槽=%ld 卡=(%.0f,%.0f;%.0fx%.0f) 画布=%.0fx%.0f",
              (long)_slot, f.origin.x, f.origin.y, f.size.width, f.size.height,
              splitCanvas.width, splitCanvas.height);
    } else if (dockMorph) {
        // v0.1.73：上滑停驻松手悬挂过程动画——从系统卡片松手时的矩形开始，
        // 0.42s 弹簧缩小 + 圆角收敛到右上角悬挂位（而不是直接 0.88 缩放入场落位）
        CGFloat startScale = _card.bounds.size.width > 0 ? dockStartRect.size.width / _card.bounds.size.width : openScale;
        if (startScale < 0.05) startScale = openScale;
        _card.center = CGPointMake(CGRectGetMidX(dockStartRect), CGRectGetMidY(dockStartRect));
        _card.transform = CGAffineTransformMakeScale(startScale, startScale);
        _card.layer.cornerRadius = MIN(SLCardCornerRadius(), 14.0) / MAX(0.05, startScale);
        self.alpha = 1.0;
        [self syncChromeFrame];
        [UIView animateWithDuration:0.42 delay:0
             usingSpringWithDamping:0.82 initialSpringVelocity:0.15
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
            _card.transform = CGAffineTransformMakeScale(openScale, openScale);
            _card.layer.cornerRadius = SLCardCornerRadius();
            [self syncChromeFrame];
        } completion:^(BOOL finished) {
            (void)finished;
            [self syncChromeFrame];
            SLLog(@"[window] 悬挂过渡动画 完成 卡片(%.0f,%.0f;%.0fx%.0f) ⇒ 右上角(%.0f,%.0f;%.0fx%.0f) 槽=%ld",
                  CGRectGetMinX(dockStartRect), CGRectGetMinY(dockStartRect),
                  dockStartRect.size.width, dockStartRect.size.height,
                  CGRectGetMinX(f), CGRectGetMinY(f), f.size.width, f.size.height, (long)_slot);
        }];
        SLLog(@"[window] 悬挂过渡动画 起始卡片(%.0f,%.0f;%.0fx%.0f) ⇒ 右上角(%.0f,%.0f;%.0fx%.0f) 弹簧缩小 0.42s 槽=%ld",
              CGRectGetMinX(dockStartRect), CGRectGetMinY(dockStartRect),
              dockStartRect.size.width, dockStartRect.size.height,
              CGRectGetMinX(f), CGRectGetMinY(f), f.size.width, f.size.height, (long)_slot);
    } else if (_openFromFullscreen) {
        CGSize scr = [self slScreenSize];
        CGSize cb = _card.bounds.size;
        if (_liveCoverFlow) {
            // v0.1.183：live-cover —— 卡片已经整屏盖住（前段覆盖块，真内容正在装载）。
            // 这里只登记待缩参数 + 排 0.6s 兜底 reveal；首帧就绪 ⇒ 盖着退桌面 → 0.32s 后
            // 从整屏缩到目标位（sl_liveCoverRevealIfNeeded → sl_startPendingFullscreenShrinkIfNeeded）。
            _pendingFullscreenShrink = YES;
            _pendingFullscreenShrinkFrame = f;
            _pendingFullscreenShrinkScale = openScale;
            __weak SLWindow *weakCover = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weakCover sl_liveCoverRevealIfNeeded];
            });
            SLLog(@"[window] 开窗动画 ② live-cover 原地缩 覆盖中 待首帧 reveal 目标=%@ 槽=%ld",
                  NSStringFromCGRect(f), (long)_slot);
        } else {
        // v0.1.178 ②：全屏 App 缩成小窗 —— 三条改动的目的都是让它看起来是「同一个画面在缩」：
        //   ① 起点从 0.94 屏高改成**正好整屏**（scale = 屏高 / 画布高 ⇒ 内容与全屏完全重合）；
        //   ② 圆角 0（整屏无圆角）平滑收到卡片圆角；
        //   ③ 不做整窗淡入（alpha 0→1 会变成「淡入一块新画面」），改成 **等内容首帧就绪那一刻**
        //      直接把卡片亮出来再缩（最多等 0.22s，超时照样开始缩，不会卡在整屏不动）；
        //   ④ 弹簧改 damping 0.88 / 初速 0（无过冲），时长 0.38s ⇒ 顺滑收进浮卡。
        // v0.1.182：起点回到 v0.1.127 的 0.94 倍屏高（用户点名要那版手感）
        CGFloat fullScale = cb.height > 0 ? (scr.height * 0.94) / cb.height : openScale;
        if (fullScale < openScale) fullScale = openScale;
        // v0.1.179：有整屏虚像 ⇒ 虚像继续盖着整屏并负责「缩」；卡片先停在**目标位**隐藏等接管。
        // 没有虚像（抓取失败）⇒ 退回老路：卡片自己在整屏位等首帧再缩。
        BOOL hasGhost = SLGhostActive();
        _pendingFullscreenShrinkHasGhost = hasGhost;
        if (hasGhost) {
            _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
            _card.transform = CGAffineTransformMakeScale(openScale, openScale);
            _card.layer.cornerRadius = SLCardCornerRadius();
            self.alpha = 0.0;
            [self syncChromeFrame];
        } else {
            _card.center = CGPointMake(scr.width / 2.0, scr.height / 2.0);
            _card.transform = CGAffineTransformMakeScale(fullScale, fullScale);
            _card.layer.cornerRadius = 0.0;
            self.alpha = 0.0;
            [self syncChromeFrame];
        }
        _pendingFullscreenShrink = YES;
        _pendingFullscreenShrinkFrame = f;
        _pendingFullscreenShrinkScale = openScale;
        __weak SLWindow *weakShrink = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakShrink sl_startPendingFullscreenShrinkIfNeeded];
        });
        SLLog(@"[window] 开窗动画 ② 整屏缩入 待首帧 起始=%.0f%%屏高 虚像缩=%@ 目标=%@ 槽=%ld",
              cb.height > 0 ? fullScale * cb.height / scr.height * 100.0 : 0.0,
              hasGhost ? @"是" : @"否（卡片自己缩）", NSStringFromCGRect(f), (long)_slot);
        }
    } else if (classicZoom) {
        // v0.1.177：外部按钮（快捷面板「Slip 浮窗」/「Slip 右上悬挂」）⇒ 经典丝滑缩放入场。
        // 就是 v0.1.34 那套手感：卡片在最终位置以 0.88 倍出现、不带位移偏移，0.28s 弹簧
        // 放大到 1.0（damping 0.82、初速 0，轻轻收住不过冲），同时 0→1 淡入。
        _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        _card.transform = CGAffineTransformMakeScale(openScale * 0.88, openScale * 0.88);
        _card.layer.cornerRadius = SLCardCornerRadius();
        self.alpha = 0.0;
        [self syncChromeFrame];
        BOOL vertHandle = (SLDisplayRotationMode() != 0 && !_videoLandscape);
        [_chrome playRevealFromSide:vertHandle ? !_handleOnLeft : _handleAtBottom vertical:vertHandle];
        [UIView animateWithDuration:0.28 delay:0
             usingSpringWithDamping:0.82 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.alpha = 1.0;
            _card.transform = CGAffineTransformMakeScale(openScale, openScale);
            [self syncChromeFrame];
        } completion:^(BOOL finished) {
            (void)finished;
            [self syncChromeFrame];
        }];
        SLLog(@"[window] 开窗动画 ④ 经典丝滑缩放（0.88→1.0，0.28s，damping 0.82） 目标=%@ 槽=%ld",
              NSStringFromCGRect(f), (long)_slot);
    } else if (_openHasOrigin) {
        CGPoint o = _openOrigin;
        CGSize scr = [self slScreenSize];
        o.x = MAX(0.0, MIN(scr.width, o.x));
        o.y = MAX(0.0, MIN(scr.height, o.y));
        CGSize cb = _card.bounds.size;
        BOOL vertHandle = (SLDisplayRotationMode() != 0 && !_videoLandscape);
        [_chrome playRevealFromSide:vertHandle ? !_handleOnLeft : _handleAtBottom vertical:vertHandle];
        if (_openDiameter > 4.0 && cb.height > 1.0) {
            // v0.1.128 ①：从选中的圆形 App 图标里弹出再放大 ——
            // 起始卡片高度 = 图标直径、圆角收成胶囊（宽半圆）、居中在图标圆心，弹开成浮卡并收圆角。
            CGFloat iconD = _openDiameter;
            CGFloat startScale = iconD / cb.height;
            if (startScale > openScale) startScale = openScale;
            if (startScale < openScale * 0.04) startScale = openScale * 0.04;
            _card.center = o;
            _card.transform = CGAffineTransformMakeScale(startScale, startScale);
            _card.layer.cornerRadius = cb.width * 0.5;
            self.alpha = 0.0;
            [self syncChromeFrame];
            [UIView animateWithDuration:0.12 delay:0
                                  options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState)
                               animations:^{
                self.alpha = 1.0;
            } completion:nil];
            [UIView animateWithDuration:0.42 delay:0
                 usingSpringWithDamping:0.74 initialSpringVelocity:0.30
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
                _card.transform = CGAffineTransformMakeScale(openScale, openScale);
                _card.layer.cornerRadius = SLCardCornerRadius();
                [self syncChromeFrame];
            } completion:^(BOOL finished) {
                (void)finished;
                [self syncChromeFrame];
            }];
            SLLog(@"[window] 开窗动画 ① 图标弹出 圆心=(%.0f,%.0f) 图标直径=%.0f 起始=%.0f%% ⇒ 目标=%@ 槽=%ld",
                  o.x, o.y, iconD, startScale / MAX(0.05, openScale) * 100.0, NSStringFromCGRect(f), (long)_slot);
        } else {
            // v0.1.127 ①：从手势起点（弹窗选中行）弹性弹出到浮卡落位
            _card.center = o;
            _card.transform = CGAffineTransformMakeScale(openScale * 0.26, openScale * 0.26);
            self.alpha = 0.0;
            [self syncChromeFrame];
            [UIView animateWithDuration:0.38 delay:0
                 usingSpringWithDamping:0.72 initialSpringVelocity:0.35
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                self.alpha = 1.0;
                _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
                _card.transform = CGAffineTransformMakeScale(openScale, openScale);
                [self syncChromeFrame];
            } completion:^(BOOL finished) {
                (void)finished;
                [self syncChromeFrame];
            }];
            SLLog(@"[window] 开窗动画 ① 手势起点弹出 起点=(%.0f,%.0f) ⇒ 目标=%@ 槽=%ld",
                  o.x, o.y, NSStringFromCGRect(f), (long)_slot);
        }
    } else {
        // v0.1.177：通用入场回到 v0.1.34 的经典手感 —— 0.88 倍在最终位置弹出、0.28s、
        // damping 0.82、初速 0（去掉 v0.1.127 的 14pt 上移与 0.72 过冲，那套会「弹一下」，不够丝滑）
        _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        _card.transform = CGAffineTransformMakeScale(openScale * 0.88, openScale * 0.88);
        [self syncChromeFrame];
        BOOL vertHandle = (SLDisplayRotationMode() != 0 && !_videoLandscape);
        [_chrome playRevealFromSide:vertHandle ? !_handleOnLeft : _handleAtBottom vertical:vertHandle];
        [UIView animateWithDuration:0.28 delay:0
             usingSpringWithDamping:0.82 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.alpha = 1.0;
            _card.transform = CGAffineTransformMakeScale(openScale, openScale);
            [self syncChromeFrame];
        } completion:^(BOOL finished) {
            (void)finished;
            [self syncChromeFrame];
        }];
        SLLog(@"[window] 开窗动画 ③ 通用弹性入场（0.88→1.0，0.28s，damping 0.82） 目标=%@ 槽=%ld",
              NSStringFromCGRect(f), (long)_slot);
    }

    // v0.1.5：自动吸附不再从 open 起算 0.45s（冷启动首批 layer 要约 4s，旧版会把黑卡先吸到右下角）。
    // 改为首个内容帧发布后，再展示 0.45s 浮卡并吸附右下角，见 scheduleAutoDockIfPending。
    SLLog(@"[window] open bundle=%@ 浮卡=%.0fx%.0f 画布=%.0fx%.0f level=%.0f 前key=%@ 槽=%ld 回浮卡偏移=(%.0f,%.0f)",
          bundleId, f.size.width, f.size.height, SLSceneCanvasSize().width, SLSceneCanvasSize().height,
          self.windowLevel, _previousKeyWindow ? NSStringFromClass([_previousKeyWindow class]) : @"无",
          (long)_slot, [self slotSpawnOffset].x, [self slotSpawnOffset].y);
    SLLog(@"[window] 开局形态 %@（设置 openMode=%@）", SLWindowStateName(startState),
          hintOpen ? [openMode stringByAppendingString:(hintDockTopRight
                        ? @" → 上滑停驻松手右上角占位框 ⇒ 直接右上挂靠"
                        : @" → 上滑停驻强制浮卡+右上角悬挂提示")] : openMode);
    SLLog(@"[window] 卡片缩放 %.0f%%（设置 cardScale 槽=%ld）", [self effectiveCardScale] * 100.0, (long)_slot);
    SLLog(@"[window] 卡片圆角 %.0f°（设置 cornerRadius，0~60 最大 60） 槽=%ld", SLCardCornerRadius(), (long)_slot);
    SLLog(@"[window] 卡外把手 %.0fx%.0f 距卡片=%.0fpt 无胶囊底 默认在卡片下方（仅贴底不好操作时翻到上方）", SLHandleLineWidth, SLHandleLineHeight, SLHandleGap);
    SLLog(@"[window] 卡外把手 拖动/点按/双击关闭/快速上滑关闭/快速下滑全屏");
    CGFloat gripR = SLCornerGripArcRadius(SLCardCornerRadius(), 1.0);
    CGFloat gripHit = (SLCornerGripArcHi() - SLCornerGripArcLo()) * gripR + SLCornerGripHitIn + SLCornerGripHitOut;
    SLLog(@"[window] 角落拉伸手柄 左右下角各一 卡外同心圆弧 r=%.1f 弧长=%.0f° 线粗%.1f 外偏移%.1f 命中%.0fx%.0f（仅浮卡显示，挂靠/收纳隐藏，拖角等比缩放 60%%~135%%，圆弧与卡片圆角同心同曲率）",
          gripR, SLCornerGripArcHalfSpanDeg * 2.0, SLCornerGripThick, SLCornerGripOuterGap, gripHit, gripHit);
}

/// v0.1.183：live-cover reveal —— 首帧就绪（或 0.6s 兜底）后执行：
/// 卡片正整屏盖着屏幕（真内容已装好）⇒ 借这个盖子把「退桌面」藏起来：
/// 盖着退桌面（画中画抑制在 dismiss 内部统一做）→ SLDismissSettleDelay 落位 → 从整屏缩到目标位。
/// 幂等：_liveCoverRevealed 置位后重复调用直接返回。
- (void)sl_liveCoverRevealIfNeeded {
    if (!_liveCoverFlow || _liveCoverRevealed) return;
    _liveCoverRevealed = YES;
    NSString *bid = _bundleId;
    SLLog(@"[window] live-cover 盖着整屏退桌面 开始 目标=%@", bid);
    NSString *via = SLDismissFullscreenForSmallWindow(bid);
    SLLog(@"[window] live-cover reveal 已排 落位等待=%.2fs 目标=%@ 入口=%@", SLDismissSettleDelay, bid, via);
    __weak SLWindow *weakReveal = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SLDismissSettleDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakReveal sl_startPendingFullscreenShrinkIfNeeded];
    });
    // v0.1.183：1.2s 兜底 —— 若退桌面请求没生效（目标仍全屏前台），再补一次（盖子还盖着，用户看不见）
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLWindow *s = weakReveal;
        if (!s || !s->_liveCoverFlow || s->_closing || !s->_open) return;
        if (s->_bundleId.length && SLTargetIsFullscreenForeground(s->_bundleId)) {
            SLLog(@"[window] live-cover 兜底 仍全屏前台 ⇒ 补一次退桌面 目标=%@", s->_bundleId);
            SLDismissFullscreenForSmallWindow(s->_bundleId);
        }
    });
}

/// v0.1.178：把「整屏 → 小窗」的丝滑缩小真正播出来。
/// 由两处触发：① 内容首帧就绪（didPublishSceneStack 的首帧块）；② 0.22s 兜底超时。
/// 幂等：`_pendingFullscreenShrink` 置 NO 后重复调用直接返回。
- (void)sl_startPendingFullscreenShrinkIfNeeded {
    if (!_pendingFullscreenShrink) return;
    // v0.1.180：复用槽位时上一扇的 close 动画可能还没走完（_closing=YES 约 0.3s），
    // 此时既不能开始缩、也不能把等待状态/虚像吃掉 ⇒ 0.1s 后重试，直到 close 收尾。
    if (_closing) {
        __weak SLWindow *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf sl_startPendingFullscreenShrinkIfNeeded];
        });
        return;
    }
    if (!_open) {
        // 窗口真的没了（会话失败/被去重关掉）⇒ 放弃并撤虚像
        _pendingFullscreenShrink = NO;
        _pendingFullscreenShrinkHasGhost = NO;
        SLGhostRemove();
        return;
    }
    _pendingFullscreenShrink = NO;
    BOOL hasGhost = _pendingFullscreenShrinkHasGhost;
    _pendingFullscreenShrinkHasGhost = NO;
    // v0.1.184：live-cover 盖屏期间窗口曾被抬到 StatusBar+3，开始缩时恢复常规层级
    // （refreshWindowLevels 按活跃槽回归 1001.x；对非 live-cover 路径只是无害的重刷）
    [SLWindow refreshWindowLevels];
    if (hasGhost && !SLGhostActive()) hasGhost = NO;   // v0.1.180：虚像已被看门狗/关窗撤掉 ⇒ 退回卡片自缩
    CGRect f = _pendingFullscreenShrinkFrame;
    CGFloat openScale = _pendingFullscreenShrinkScale;
    BOOL vertHandle = (SLDisplayRotationMode() != 0 && !_videoLandscape);
    if (hasGhost && SLGhostActive()) {
        // v0.1.179：虚像从整屏原地缩到目标位（0.38s / damping 0.88 / 初速 0 ⇒ 无过冲），
        // 圆角 0 → 卡片圆角；卡片一直在目标位等着，虚像到位那一刻直接换上真内容（同一几何位置，看不出切换）。
        UIView *ghost = sSLGhostView;
        CGSize gb = ghost.bounds.size;
        CGFloat s = gb.width > 1.0 ? f.size.width / gb.width : openScale;
        ghost.layer.cornerRadius = 0.0;
        ghost.layer.masksToBounds = YES;
        [UIView animateWithDuration:0.38 delay:0
             usingSpringWithDamping:0.88 initialSpringVelocity:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            ghost.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
            ghost.transform = CGAffineTransformMakeScale(s, s);
            ghost.layer.cornerRadius = SLCardCornerRadius() / MAX(0.05, s);
        } completion:^(BOOL finished) {
            (void)finished;
            self.alpha = 1.0;              // 真卡片接管（位置/尺寸/圆角与虚像落点一致）
            _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
            _card.transform = CGAffineTransformMakeScale(openScale, openScale);
            _card.layer.cornerRadius = SLCardCornerRadius();
            [self syncChromeFrame];
            [_chrome playRevealFromSide:vertHandle ? !_handleOnLeft : _handleAtBottom vertical:vertHandle];
            SLGhostRemove();
        }];
        SLLog(@"[window] 开窗动画 ② 整屏虚像原地缩成小窗 0.38s damping 0.88 无过冲 缩放=%.2f 目标=%@ 槽=%ld",
              s, NSStringFromCGRect(f), (long)_slot);
        return;
    }
    // v0.1.182：按用户要求回到 v0.1.127 的手感 —— 淡入 + 0.40s；弹簧放软（damping 0.85、初速 0
    // ⇒ 柔和收住无过冲）。内容门控（首帧就绪 / 0.22s 兜底）保留，缩的永远是真内容不是黑占位。
    [_chrome playRevealFromSide:vertHandle ? !_handleOnLeft : _handleAtBottom vertical:vertHandle];
    [UIView animateWithDuration:0.40 delay:0
         usingSpringWithDamping:0.85 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.alpha = 1.0;
        _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        _card.transform = CGAffineTransformMakeScale(openScale, openScale);
        _card.layer.cornerRadius = SLCardCornerRadius();
        [self syncChromeFrame];
    } completion:^(BOOL finished) {
        (void)finished;
        [self syncChromeFrame];
    }];
    SLLog(@"[window] 开窗动画 ② 整屏缩成小窗 开始缩 0.40s damping 0.85 淡入（v0.1.127 手感） 目标=%@ 槽=%ld",
          NSStringFromCGRect(f), (long)_slot);
}

/// 内容首帧就绪后才启动「0.45s 后自动吸附右下角」；若用户此前已点按/拖动胶囊则不再自动吸附。
- (void)scheduleAutoDockIfPending {
    if (!_autoDockPending || !_open || _closing) return;
    _autoDockPending = NO;
    // v0.1.125：底角手势触发的浮窗不自动吸附（兜底守卫，开窗处已不置 pending）
    if (_openFromGesture) {
        SLLog(@"[window] 底角手势触发 ⇒ 跳过自动吸附 槽=%ld", (long)_slot);
        return;
    }
    // v0.1.30 D2：自动吸附可在设置页关闭 ⇒ 开窗后停留在居中浮卡
    if (!SLSettingBool(@"autoDock", YES)) {
        SLLog(@"[window] 自动吸附已关 ⇒ 停留浮卡 槽=%ld", (long)_slot);
        return;
    }
    NSUInteger seq = ++_autoDockSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (seq != _autoDockSeq || !_open || _closing || _state != SLWindowStateFloat) return;
        [self animateCardToFrame:[self dockFrame:SLWindowStateDockedRight] state:SLWindowStateDockedRight];
        SLLog(@"[window] 自动吸附 右下角（内容就绪 0.45s） 槽=%ld", (long)_slot);
    });
}

- (void)close {
    [self closeHandingBack:NO keepApplicationForeground:NO style:SLCloseStyleDissolve];
}

/// v0.1.70：去重关窗 —— 不交还全屏、也不把托管 scene 改回后台（同名 App 已被系统全屏激活）。
- (void)closeKeepingApplicationForeground {
    [self closeHandingBack:NO keepApplicationForeground:YES style:SLCloseStyleDissolve];
}

/// handBack=YES：关窗后把该 App 交还全屏（上滑收起用）。
- (void)closeHandingBack:(BOOL)handBack {
    [self closeHandingBack:handBack keepApplicationForeground:NO style:SLCloseStyleDissolve];
}

- (void)closeHandingBack:(BOOL)handBack keepApplicationForeground:(BOOL)keep {
    [self closeHandingBack:handBack keepApplicationForeground:keep style:SLCloseStyleDissolve];
}

/// v0.1.73：OPPO 小窗式退场动画（把手快滑/跟手变形收尾共用）。
///   SLCloseStyleFade   普通关闭：0.22s 缩小淡出（原行为）
///   SLCloseStyleFlyUp  把手上滑关闭：卡片上移 46pt + 缩小到 0.84 + 淡出（0.26s ease-out，不再旋转上抛）
///   SLCloseStyleExpand 把手下滑全屏：卡片快照等比放大到整屏 + 圆角归零 + 黑垫淡入；
///                      等真实全屏 App 接管后快照/黑垫再淡出，形成无缝交还
- (void)closeHandingBack:(BOOL)handBack keepApplicationForeground:(BOOL)keep style:(SLCloseStyle)style {
    if (!_open || _closing) return;
    _closing = YES;
    // v0.1.150：退出分屏——本窗交还自己的落位（另一半窗由下面的 refresh 立刻还原原几何）
    BOOL wasSplit = _splitActive;
    _splitActive = NO;
    _splitSlot = -1;
    _preSplitVisualValid = NO;
    // 分屏画布不在这里交还：关窗后会话整体释放，下次开窗由 open 路径复位卡片画布/逻辑 bounds
    if (wasSplit) [SLWindow sl_refreshSplitLayout:NO];
    [self sl_clearCollapseSnap];   // v0.1.159：关窗时清掉收键盘残留快照（若有）
    // v0.1.179：撤掉还没落位的整屏虚像（否则关闭动画被盖住、甚至一直留在屏上）
    if (_pendingFullscreenShrink || SLGhostActive()) {
        _pendingFullscreenShrink = NO;
        _pendingFullscreenShrinkHasGhost = NO;
        SLGhostRemove();
    }
    // v0.1.183：清掉 live-cover 状态（关窗时若还没 reveal，覆盖块随窗口一起消失即可）
    _liveCoverFlow = NO;
    _liveCoverRevealed = NO;
    // v0.1.185：撤掉还没被真内容替换的快照占位
    if (_liveCoverSnap) {
        [_liveCoverSnap removeFromSuperview];
        _liveCoverSnap = nil;
    }
    _expandHandoffSent = NO;
    _expandCloseAt = CFAbsoluteTimeGetCurrent();
    _dedupeArmed = NO;
    _dedupeArmLogged = NO;
    _dedupeHitCount = 0;
    _keyboardFullscreen = NO;
    _keyboardSeen = NO;
    _keyboardDesired = NO;
    _kbEarlyCanvasSwitch = NO;
    _kbReturning = NO;
    _keyboardSeq++;
    _kbLandscapeZoom = NO;
    _kbHasPrevFrame = NO;
    [_card setFocusRect:CGRectZero];
    if (_mountedKeyboardStack) {
        _mountedKeyboardStack.transform = CGAffineTransformIdentity;
        _mountedKeyboardStack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _mountedKeyboardStack.frame = _card.sceneContainer.bounds;
        [_card.sceneContainer addSubview:_mountedKeyboardStack];
    }
    [_card.layer removeAnimationForKey:@"slKeyboardPosition"];
    [_card.layer removeAnimationForKey:@"slKeyboardTransform"];
    [_card.layer removeAnimationForKey:@"slKeyboardCorner"];
    [_card.layer removeAnimationForKey:@"slKeyboardShadow"];
    [_card.sceneContainer.layer removeAnimationForKey:@"slKeyboardClipCorner"];
    // v0.1.102：横屏浮窗态与画布复位，避免污染下次开窗
    if (_videoLandscape || _videoChromeHidden) {
        _videoLandscape = NO;
        _videoChromeHidden = NO;
        _videoLandscapeOrientation = UIInterfaceOrientationPortrait;
        _videoLandscapeSeq++;
        [_card.layer removeAnimationForKey:@"slVideoLandscapePosition"];
        [_card.layer removeAnimationForKey:@"slVideoLandscapeTransform"];
        [_card.layer removeAnimationForKey:@"slVideoLandscapeCorner"];
        [_card.layer removeAnimationForKey:@"slVideoLandscapeShadow"];
        [_card.sceneContainer.layer removeAnimationForKey:@"slVideoLandscapeClipCorner"];
        [UIView performWithoutAnimation:^{
            [_card sl_setCanvasSize:SLSceneCanvasSize()];
            [_card setFocusRect:CGRectZero];
            _card.bounds = (CGRect){ CGPointZero, SLCardFloatSize() };
            _card.sceneContainer.bounds = (CGRect){ CGPointZero, SLSceneCanvasSize() };
            [_card setNeedsLayout];
            [_card layoutIfNeeded];
        }];
        _rotateCanvasButton.hidden = YES;
    }
    // v0.1.90：关窗后复位成「没碰到圆弧 ⇒ 不显示」
    _gripsIdleHidden = YES;
    _gripsIdleTimerArmed = NO;
    _gripsTouching = NO;
    _dockRestoreBlocking = NO;
    // v0.1.45：关窗立刻撤下悬挂交互盾
    _dockShield.hidden = YES;
    _dockShield.userInteractionEnabled = NO;
    _dockShield.frame = CGRectZero;
    // v0.1.55：关窗立刻撤下右上角悬挂提示并复位标记（下次上滑停驻重新评估）
    _dockHint.hidden = YES;
    _dockHintActive = NO;
    _dockHintWanted = NO;
    _dockHintHot = NO;
    _dockHintShown = NO;
    [_dockHint setHot:NO];
    _singleTapSeq++;
    _autoDockPending = NO;
    _autoDockSeq++;
    // v0.1.36（P0-7）：被踢位/关闭时立刻复位瞬态手势，避免残留拉伸/按压动画带进新开窗口
    _resizeActive = NO;
    _scalePreview = 0.0;
    // v0.1.40：关窗直接清动画（不再对两枚都播 setPressed:NO 回弹）
    [_cornerGripR resetAnimation];
    [_cornerGripL resetAnimation];
    [_chrome setLifted:NO];
    // v0.1.73：退场前拍当前视觉状态（含把手跟手变形后的尺寸/圆角/透明度）
    CGRect visFrame = [self visualCardFrame];
    CGFloat visScale = hypot(_card.transform.a, _card.transform.c);
    if (visScale < 0.01) visScale = 1.0;
    CGFloat visualRadius = MAX(0.0, _card.layer.cornerRadius * visScale);
    CGFloat ghostStartAlpha = _card.alpha > 0.05 ? _card.alpha : 1.0;
    CGSize ghostContent = CGSizeZero;   // v0.1.160：交还全屏等比快照的内容尺寸（当前画布）
    UIView *ghost = nil;
    if (style != SLCloseStyleFade) {
        if (style == SLCloseStyleExpand) {
            // v0.1.160：交还全屏用等比快照 —— 内容保持宽高比（宽度对齐、顶部对齐、底部裁切），
            // 从分屏槽位(374x378)放大到全屏时不再 scaleToFill 纵向拉长到 844pt 导致内容变形。
            ghostContent = _card.sceneContainer.bounds.size;
            ghost = [self sl_makeAspectGhostAtFrame:visFrame contentSize:ghostContent cornerRadius:visualRadius];
        } else {
            ghost = [self sl_makeCardGhostAtFrame:visFrame cornerRadius:visualRadius];
        }
        if (ghost) {
            ghost.alpha = (style == SLCloseStyleExpand) ? 1.0 : ghostStartAlpha;
            ghost.userInteractionEnabled = NO;
            // v0.1.184：去掉展开全屏的黑垫（用户反馈「下拉全屏的黑色透明去掉一下」）——
            // 展开时直接露出底下的桌面，真实全屏 App 接管后自然顶替，不再垫黑。
            [self.rootViewController.view addSubview:ghost];
            _card.hidden = YES;
            _chrome.hidden = YES;
            _cornerGripR.hidden = YES;
            _cornerGripL.hidden = YES;
            _dockHint.hidden = YES;
            _stowBar.hidden = YES;
        }
    }
    NSString *closingBundle = [_bundleId copy];
    NSString *handBackBundle = handBack ? closingBundle : nil;
    SLLog(@"[window] close 槽=%ld 目标=%@ 动画=%@", (long)_slot, closingBundle ?: @"nil",
          style == SLCloseStyleFlyUp ? @"上滑收拢" :
          (style == SLCloseStyleExpand ? @"展开全屏" :
           (style == SLCloseStyleDissolve ? @"粒子消散" : @"淡出")));
    SLHostedRemoveBundleId(closingBundle);
    // v0.1.79：把手下滑交还全屏时不再把场景设回后台（否则系统二次激活重播动画），
    // 只释放 presenter / 解除保护，保持 foreground=YES 让快照展开与真实全屏无缝衔接
    BOOL keepApp = keep || (style == SLCloseStyleExpand && handBack);
    if (keepApp) [[SLSceneHost shared] closeSessionKeepingApplication:_session];
    else [[SLSceneHost shared] closeSession:_session];
    _session = nil;
    _bundleId = nil;
    // v0.1.76：不再提前交还全屏——先让快照连续 spring 铺满全屏，再由 sl_waitFullscreenHandoffBundle 交还，
    // 避免 0.08s 时真实全屏提前盖住尚未展开完的小窗造成闪断
    CGFloat cur = hypot(_card.transform.a, _card.transform.c);
    if (cur < 0.01) cur = 1.0;
    __block BOOL finishDone = NO;
    void (^finish)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (finishDone) return;
        finishDone = YES;
        if (ghost) [ghost removeFromSuperview];
        if (self->_morphBackdrop) {
            self->_morphBackdrop.hidden = YES;
            self->_morphBackdrop.alpha = 0.0;
        }
        if (!self->_closing) return;
        self->_open = NO;
        self->_closing = NO;
        self->_swipeMorphMode = 0;
        self->_swipeMorphProgress = 0.0;
        self->_swipeTriggerY = 0.0;
        self.hidden = YES;
        UIWindow *prev = self->_previousKeyWindow;
        self->_previousKeyWindow = nil;
        // v0.1.36（P0-7）：只恢复仍可见且不在关闭中的窗口（另一 Slip 窗正在关就跳过，交给活跃槽逻辑）
        BOOL prevUsable = prev && prev != self && !prev.hidden;
        if (prevUsable && [prev isKindOfClass:[SLWindow class]] && ((SLWindow *)prev)->_closing) prevUsable = NO;
        if (prevUsable) [prev makeKeyWindow];
        // v0.1.36（P0-3）：关的是活跃窗 ⇒ 活跃槽让给仍开着的另一窗（没有则清空），并刷新两窗层级
        if (sSLActiveSlot == self->_slot) {
            sSLActiveSlot = -1;
            for (NSInteger i = 0; i < SLMaxWindows; i++) {
                if (i == self->_slot) continue;
                SLWindow *w = [SLWindow windowForSlot:i];
                if (w->_open && !w->_closing) { sSLActiveSlot = i; break; }
            }
        }
        [SLWindow refreshWindowLevels];
        self->_card.transform = CGAffineTransformIdentity;
        self->_card.alpha = 1.0;
        self->_card.layer.cornerRadius = SLCardCornerRadius();
        self->_card.hidden = NO;
        self->_chrome.hidden = NO;
        self->_chrome.alpha = 1.0;
        self->_cornerGripR.hidden = YES;
        self->_cornerGripL.hidden = YES;
        self->_stowBar.hidden = YES;
        self->_state = SLWindowStateFloat;
        self->_scalePreview = 0.0;
        self->_resizeActive = NO;
        self->_gripsShown = NO;
        self->_gripScaleLogged = 0.0;
        self->_cornerGripR.gripScale = 1.0;
        self->_cornerGripL.gripScale = 1.0;
        self->_cornerGripR.alpha = 1.0;
        self->_cornerGripL.alpha = 1.0;
        self->_cornerGripR.transform = CGAffineTransformIdentity;
        self->_cornerGripL.transform = CGAffineTransformIdentity;
        [self->_cornerGripR resetAnimation];
        [self->_cornerGripL resetAnimation];
        [self syncChromeFrame];
        for (UIView *v in self->_card.sceneContainer.subviews) [v removeFromSuperview];
        self->_mountedSceneStack = nil;
        self->_mountedKeyboardStack = nil;
        [self->_card setLoading:NO];
        // v0.1.36（P0-1/P0-7）：本窗关了 ⇒ 另一窗若还挂着同侧，回到底部（避让解除）
        [SLWindow relayoutDockedWindows];
    };
    if (style == SLCloseStyleFlyUp || style == SLCloseStyleDissolve) {
        // v0.1.80：上滑关闭 + 悬挂窗关闭统一细沙尘粒子消散（对齐参考视频）
        [self sl_dustDissolveTarget:(ghost ?: _card) frame:visFrame
                             reason:(style == SLCloseStyleFlyUp ? @"上滑关闭" : @"悬挂窗关闭") finish:finish];
        return;
    }
    if (style == SLCloseStyleExpand) {
        if (keep) {
            // v0.1.77：去重全屏重开（真实全屏已在前台）——无黑垫，快照放大同时淡出，单次动画不闪
            [UIView animateWithDuration:0.34
                                  delay:0
                 usingSpringWithDamping:0.90
                  initialSpringVelocity:0.20
                               options:UIViewAnimationOptionBeginFromCurrentState |
                                       UIViewAnimationOptionAllowUserInteraction
                            animations:^{
                if (ghost) {
                    SL_SetAspectGhost(ghost, [self slScreenBounds], ghostContent, 0.0);
                    ghost.alpha = 0.0;
                } else {
                    _card.center = CGPointMake(CGRectGetMidX([self slScreenBounds]), CGRectGetMidY([self slScreenBounds]));
                    CGFloat fullScale = [self slScreenSize].width / MAX(1.0, _card.bounds.size.width);
                    _card.transform = CGAffineTransformMakeScale(fullScale, fullScale);
                    _card.layer.cornerRadius = 0.0;
                    _card.alpha = 0.0;
                }
                if (self->_morphBackdrop) self->_morphBackdrop.alpha = 0.0;
            } completion:finish];
            return;
        }
        // v0.1.82：0.04s 就提前交还（系统激活动画藏在我们的展开快照下面），
        // 快照保持到 0.48s 后才撤，避免「视觉已全屏 → 系统再播一次全屏动画」。
        NSString *hb = handBackBundle.length > 0 ? handBackBundle : SLFrontmostAppBundleId();
        __weak SLWindow *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SLWindow *ss = weakSelf;
            if (!ss || !ss->_closing) return;
            [ss sl_waitFullscreenHandoffBundle:hb ghost:ghost finish:finish attempts:0];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.90 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SLWindow *ss = weakSelf;
            if (ss && ss->_closing) finish(YES);
        });
        // v0.1.76：单次 0.38s spring 从当前跟手进度连续放大到整屏，frame/圆角/黑垫同一曲线，无分段顿挫
        if (ghost) {
            [UIView animateWithDuration:0.38
                                  delay:0
                 usingSpringWithDamping:0.88
                  initialSpringVelocity:0.22
                               options:UIViewAnimationOptionBeginFromCurrentState |
                                       UIViewAnimationOptionAllowUserInteraction
                            animations:^{
                SL_SetAspectGhost(ghost, [self slScreenBounds], ghostContent, 0.0);
                if (self->_morphBackdrop) self->_morphBackdrop.alpha = 1.0;
            } completion:^(BOOL finished) {
                (void)finished;
                if (!self->_expandHandoffSent) {
                    [self sl_waitFullscreenHandoffBundle:hb ghost:ghost finish:finish attempts:0];
                }
            }];
        } else {
            [UIView animateWithDuration:0.38
                                  delay:0
                 usingSpringWithDamping:0.88
                  initialSpringVelocity:0.22
                               options:UIViewAnimationOptionBeginFromCurrentState |
                                       UIViewAnimationOptionAllowUserInteraction
                            animations:^{
                _card.center = CGPointMake(CGRectGetMidX([self slScreenBounds]), CGRectGetMidY([self slScreenBounds]));
                CGFloat fullScale = [self slScreenSize].width / MAX(1.0, _card.bounds.size.width);
                _card.transform = CGAffineTransformMakeScale(fullScale, fullScale);
                _card.layer.cornerRadius = 0.0;
                if (self->_morphBackdrop) self->_morphBackdrop.alpha = 1.0;
            } completion:^(BOOL finished) {
                (void)finished;
                if (!self->_expandHandoffSent) {
                    [self sl_waitFullscreenHandoffBundle:hb ghost:nil finish:finish attempts:0];
                }
            }];
        }
        return;
    }
    [UIView animateWithDuration:0.22
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.alpha = 0.0;
        _card.transform = CGAffineTransformMakeScale(cur * 0.9, cur * 0.9);
    } completion:finish];
}

#pragma mark - v0.1.73 OPPO 小窗式过渡辅助

/// 拍一张不带圆角裁切的卡片内容快照，包进可调圆角的 wrapper；展开/收拢动画只改 wrapper 的 frame/圆角/透明度。
- (UIView *)sl_makeCardGhostAtFrame:(CGRect)frame cornerRadius:(CGFloat)radius {
    UIView *snap = [_card.sceneContainer snapshotViewAfterScreenUpdates:NO];
    if (!snap) snap = [_card snapshotViewAfterScreenUpdates:NO];
    if (!snap) return nil;
    // v0.1.93b：外层不裁切（承载阴影），内层裁切圆角内容，否则阴影同样会被裁没
    UIView *wrapper = [[UIView alloc] initWithFrame:frame];
    wrapper.backgroundColor = [UIColor clearColor];
    wrapper.userInteractionEnabled = NO;
    wrapper.clipsToBounds = NO;
    wrapper.layer.cornerRadius = MAX(0.0, radius);
    wrapper.layer.cornerCurve = kCACornerCurveContinuous;
    SLApplyCardShadowLevelToLayer(wrapper.layer, SLCardShadowLevel());
    wrapper.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:wrapper.bounds
                                                         cornerRadius:MAX(0.0, radius)].CGPath;
    UIView *clip = [[UIView alloc] initWithFrame:wrapper.bounds];
    clip.backgroundColor = [UIColor blackColor];
    clip.clipsToBounds = YES;
    clip.layer.cornerRadius = MAX(0.0, radius);
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    snap.transform = CGAffineTransformIdentity;
    snap.frame = clip.bounds;
    snap.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    snap.userInteractionEnabled = NO;
    [clip addSubview:snap];
    [wrapper addSubview:clip];
    return wrapper;
}

/// v0.1.160：等比快照 —— 与 sl_makeCardGhostAtFrame 同构，但内部快照按「宽度对齐、顶部对齐、底部裁切」
/// 等比布局（不再 autoresizing 拉伸到 clip 尺寸），过渡动画里内容宽高比恒定、绝不压扁/拉长。
- (UIView *)sl_makeAspectGhostAtFrame:(CGRect)frame contentSize:(CGSize)contentSize cornerRadius:(CGFloat)radius {
    // v0.1.161：afterScreenUpdates:YES —— 收键盘瞬间 scene 的键盘 layer 正在移除/重排，NO 会抓到
    // 未提交的旧 backing（瞬时黑）；YES 强制先渲染一帧，抓到稳定内容，消除「收键盘闪一下黑」。
    UIView *snap = [_card.sceneContainer snapshotViewAfterScreenUpdates:YES];
    if (!snap) snap = [_card snapshotViewAfterScreenUpdates:YES];
    if (!snap) return nil;
    if (contentSize.width < 1.0 || contentSize.height < 1.0) contentSize = snap.bounds.size;
    UIView *wrapper = [[UIView alloc] initWithFrame:frame];
    wrapper.backgroundColor = [UIColor clearColor];
    wrapper.userInteractionEnabled = NO;
    wrapper.clipsToBounds = NO;
    wrapper.layer.cornerRadius = MAX(0.0, radius);
    wrapper.layer.cornerCurve = kCACornerCurveContinuous;
    SLApplyCardShadowLevelToLayer(wrapper.layer, SLCardShadowLevel());
    wrapper.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:wrapper.bounds
                                                         cornerRadius:MAX(0.0, radius)].CGPath;
    UIView *clip = [[UIView alloc] initWithFrame:wrapper.bounds];
    // v0.1.161：clip 用黑底 —— 若快照（remote 内容）在 scene 层重建瞬态下短暂透明，
    // 露出的是统一的黑底（与分屏槽位下方一致），而不是透出窗口背景造成的「半透明黑」闪烁。
    clip.backgroundColor = [UIColor blackColor];
    clip.clipsToBounds = YES;
    clip.layer.cornerRadius = MAX(0.0, radius);
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    snap.transform = CGAffineTransformIdentity;
    snap.userInteractionEnabled = NO;
    SL_LayoutAspectContent(snap, contentSize, clip.bounds);
    [clip addSubview:snap];
    [wrapper addSubview:clip];
    return wrapper;
}

/// v0.1.81：从卡片内容采样 4 档银白/青灰软点纹理，生成羽状簇细沙尘粒，慢速上浮湍流飘散。
/// v0.1.186：粒子数 2800 → 1200（视觉几乎无差，每帧 CGContextDrawImage 少 ~57%，全屏 2.3s 消散更省）。
- (void)sl_dustDissolveTarget:(UIView *)target frame:(CGRect)frame
                       reason:(NSString *)reason finish:(void (^)(BOOL finished))finish {
    UIView *root = self.rootViewController.view;
    SLDustField *field = [[SLDustField alloc] initWithFrame:root.bounds];
    field.userInteractionEnabled = NO;
    field.backgroundColor = [UIColor clearColor];
    [root addSubview:field];

    const int cols = 48, rows = 96;
    const NSInteger count = 1200;   // v0.1.186：2800 → 1200
    CGContextRef sample = NULL;
    BOOL sampled = NO;
    @try {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.opaque = NO;
        fmt.scale = 1.0;
        UIView *sampleView = target ?: _card;
        UIGraphicsImageRenderer *rend = [[UIGraphicsImageRenderer alloc] initWithBounds:sampleView.bounds format:fmt];
        UIImage *shot = [rend imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [sampleView drawViewHierarchyInRect:sampleView.bounds afterScreenUpdates:NO];
        }];
        if (shot.CGImage) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            sample = CGBitmapContextCreate(NULL, cols, rows, 8, cols * 4, cs,
                                           kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
            CGColorSpaceRelease(cs);
            if (sample) {
                CGContextDrawImage(sample, CGRectMake(0, 0, cols, rows), shot.CGImage);
                sampled = YES;
            }
        }
    } @catch (NSException *e) {
        (void)e;
        if (sample) { CGContextRelease(sample); sample = NULL; }
        sampled = NO;
    }

    // 采样卡片内容 4 档代表色，预渲染成中心亮、边缘羽化的软点纹理
    CGFloat avg[3] = {0, 0, 0};
    if (sample) {
        const unsigned char *data = CGBitmapContextGetData(sample);
        long bytesPerRow = CGBitmapContextGetBytesPerRow(sample);
        for (int sy = 0; sy < rows; sy += 2) {
            for (int sx = 0; sx < cols; sx += 2) {
                long off = (long)sy * bytesPerRow + (long)sx * 4;
                avg[0] += data[off] / 255.0;
                avg[1] += data[off + 1] / 255.0;
                avg[2] += data[off + 2] / 255.0;
            }
        }
        CGFloat n = (CGFloat)(((rows + 1) / 2) * ((cols + 1) / 2));
        avg[0] /= n; avg[1] /= n; avg[2] /= n;
    }
    field->dots[0] = SLDustMakeSoftDot(0.98, 0.99, 1.00);
    field->dots[1] = SLDustMakeSoftDot(MIN(1.0, avg[0] * 0.55 + 0.44),
                                       MIN(1.0, avg[1] * 0.55 + 0.46),
                                       MIN(1.0, avg[2] * 0.55 + 0.49));
    field->dots[2] = SLDustMakeSoftDot(MIN(1.0, avg[0] * 0.75 + 0.28),
                                       MIN(1.0, avg[1] * 0.75 + 0.30),
                                       MIN(1.0, avg[2] * 0.75 + 0.34));
    field->dots[3] = SLDustMakeSoftDot(0.80, 0.89, 0.96);

    // 羽状簇中心：72% 粒子聚成 6 团云絮，28% 均匀铺满，避免规则点阵感
    const int plumeCount = 6;
    CGPoint plumes[plumeCount];
    for (int k = 0; k < plumeCount; k++) {
        plumes[k] = CGPointMake(frame.origin.x + (CGFloat)arc4random_uniform(10000) / 10000.0 * frame.size.width,
                                frame.origin.y + (CGFloat)arc4random_uniform(10000) / 10000.0 * frame.size.height);
    }
    SLDustParticle *ps = (SLDustParticle *)calloc((size_t)count, sizeof(SLDustParticle));
    if (!ps) return;   // v0.1.186：分配失败直接放弃消散动画（几乎不会发生，但顺手判空）
    CGFloat cx = CGRectGetMidX(frame), cy = CGRectGetMidY(frame);
    CGFloat hw = MAX(1.0, frame.size.width / 2.0), hh = MAX(1.0, frame.size.height / 2.0);
    for (NSInteger i = 0; i < count; i++) {
        SLDustParticle *p = &ps[i];
        if (arc4random_uniform(100) < 72) {
            CGPoint c = plumes[arc4random_uniform(plumeCount)];
            CGFloat sx = ((CGFloat)arc4random_uniform(1000) / 1000.0
                        + (CGFloat)arc4random_uniform(1000) / 1000.0
                        + (CGFloat)arc4random_uniform(1000) / 1000.0 - 1.5) * frame.size.width * 0.22;
            CGFloat sy = ((CGFloat)arc4random_uniform(1000) / 1000.0
                        + (CGFloat)arc4random_uniform(1000) / 1000.0
                        + (CGFloat)arc4random_uniform(1000) / 1000.0 - 1.5) * frame.size.height * 0.18;
            p->x = MIN(MAX(c.x + sx, frame.origin.x), CGRectGetMaxX(frame));
            p->y = MIN(MAX(c.y + sy, frame.origin.y), CGRectGetMaxY(frame));
        } else {
            p->x = frame.origin.x + (CGFloat)arc4random_uniform(10000) / 10000.0 * frame.size.width;
            p->y = frame.origin.y + (CGFloat)arc4random_uniform(10000) / 10000.0 * frame.size.height;
        }
        CGFloat nx = (p->x - cx) / hw, ny = (p->y - cy) / hh;
        p->vx = nx * 20.0 + ((CGFloat)arc4random_uniform(1000) / 1000.0 - 0.5) * 34.0;
        p->vy = -(20.0 + (CGFloat)arc4random_uniform(60)) + ny * 12.0;
        p->size = 1.3 + (CGFloat)arc4random_uniform(22) / 10.0;  // 羽化软点 1.3~3.5pt，实芯约 0.5~1.5pt
        p->delay = (1.0 - (p->y - frame.origin.y) / MAX(1.0, frame.size.height)) * 0.20
                 + (CGFloat)arc4random_uniform(140) / 1000.0;
        p->life = 0.85 + (CGFloat)arc4random_uniform(105) / 100.0;
        p->turbAmp = 8.0 + (CGFloat)arc4random_uniform(22);
        p->turbFreq = 2.2 + (CGFloat)arc4random_uniform(40) / 10.0;
        p->phase = (CGFloat)arc4random_uniform(1000) / 1000.0 * 6.28318;
        p->alpha = 0.30 + (CGFloat)arc4random_uniform(55) / 100.0;
        p->tint = (int)arc4random_uniform(4);
        if (arc4random_uniform(10) == 0) { p->tint = 0; p->alpha = 0.90; }
        (void)sample;
    }
    if (sample) CGContextRelease(sample);
    field.particles = ps;
    field.count = count;
    field.total = 2.30;

    if (target) {
        [UIView animateWithDuration:0.20
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:^{
            target.alpha = 0.0;
        } completion:nil];
    }
    SLLog(@"[window] %@ 粒子消散 粒子=%ld 色彩采样=%@ 槽=%ld",
          reason ?: @"关闭", (long)count, sampled ? @"已采样" : @"银白", (long)_slot);
    __weak SLDustField *weakField = field;
    field.finish = ^(BOOL finished) {
        [weakField removeFromSuperview];
        if (finish) finish(finished);
    };
    [field start];
}

/// v0.1.80：上滑关闭仍认利落快滑；下滑全屏放宽为「按住把手明显下拖（>=32pt）即可进入跟手」，
/// 普通横向移动窗口不会误触，但不再要求 1000pt/s 的爆发速度。
- (void)sl_swipeMorphBeginIfNeeded:(CGPoint)t velocity:(CGPoint)v {
    if (_swipeMorphMode != 0) return;
    if (!_open || _closing || _dockHintActive) return;
    if (!SLSettingBool(@"stowSwipe", YES)) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL down = (t.y > 0.0);
    CGFloat ay = fabs(t.y), ax = fabs(t.x), vy = fabs(v.y);
    if (down) {
        if (now - _grabPanBeganAt > SLSwipeMorphDownEntryWindow) return;
        if (ay < SLSwipeMorphDownMinTranslation || ay > SLSwipeMorphDownMaxEntryTranslation) return;
        if (ay <= ax * SLSwipeMorphDownMinRatio) return;
        // v0.1.174：向下移动必须先有足够速度才进入「浮窗变大」的跟手展开过程；
        // 慢速向下只是移动浮窗（不再变大再弹回），只有明显快速下甩（v0.1.175 起 >=480pt/s）才进入。
        if (vy < SLSwipeMorphDownCompleteVelocity) return;
        if (v.y <= 0.0) return;                                   // 速度必须向下
        if (fabs(v.x) > MAX(160.0, vy * 0.90)) return;            // 横向甩动不算下拉
    } else {
        if (now - _grabPanBeganAt > SLSwipeMorphEntryWindow) return;
        if (ay < SLSwipeMorphMinTranslation || ay > SLSwipeMorphMaxEntryTranslation) return;
        if (ay <= ax * SLSwipeMorphMinRatio) return;
        if (vy < SLSwipeMorphMinVelocity) return;
        if (t.y * v.y <= 0.0) return;                 // 速度与位移必须同向
        if (fabs(v.x) > vy * 0.60) return;            // 横向甩动不算快滑
    }
    _swipeMorphMode = down ? 2 : 1;
    _swipeMorphDir = (t.y < 0.0) ? -1.0 : 1.0;
    _swipeTriggerY = t.y;
    _swipeMorphTriggerX = t.x;
    _swipeMorphBeganAt = now;
    _swipeMorphProgress = 0.0;
    _swipeMorphBaseFrame = [self visualCardFrame];
    _swipeMorphBaseRadius = _card.layer.cornerRadius;
    // v0.1.184：跟手下滑不再建黑垫（用户要求去掉展开时的黑色透明；桌面直接从卡片四周露出）
    SLLog(@"[window] 把手跟手%@ 起始卡片=(%.0f,%.0f;%.0fx%.0f) 槽=%ld",
          _swipeMorphMode == 1 ? @"上滑缩小（松手关闭）" : @"下滑展开（松手全屏）",
          CGRectGetMinX(_swipeMorphBaseFrame), CGRectGetMinY(_swipeMorphBaseFrame),
          _swipeMorphBaseFrame.size.width, _swipeMorphBaseFrame.size.height, (long)_slot);
}

- (void)sl_swipeMorphUpdate:(CGPoint)t {
    if (_swipeMorphMode == 0) return;
    CGFloat dist = (_swipeMorphMode == 1) ? SLSwipeMorphUpDistance
                  : MAX(180.0, [self slScreenSize].height - CGRectGetMaxY(_swipeMorphBaseFrame));
    // v0.1.74：按快滑方向算有符号进度——反向移动会回退，不再累计绝对值导致误完成
    CGFloat signedDelta = (t.y - _swipeTriggerY) * _swipeMorphDir;
    CGFloat driftX = fabs(t.x - _swipeMorphTriggerX);
    CGFloat p = signedDelta / dist;
    if (driftX > 110.0) {
        [self sl_bounceBackSwipeMorphWithReason:@"横向移动" progress:_swipeMorphProgress];
        return;
    }
    if (signedDelta < -36.0) {
        [self sl_bounceBackSwipeMorphWithReason:@"方向反转" progress:_swipeMorphProgress];
        return;
    }
    if (p < 0.0) p = 0.0;
    if (p > 1.0) p = 1.0;
    NSTimeInterval maxDur = (_swipeMorphMode == 2) ? SLSwipeMorphDownMaxDuration : SLSwipeMorphMaxDuration;
    if (CFAbsoluteTimeGetCurrent() - _swipeMorphBeganAt > maxDur && p < 0.75) {
        [self sl_bounceBackSwipeMorphWithReason:@"非快滑超时" progress:p];
        return;
    }
    _swipeMorphProgress = p;
    [self sl_swipeMorphApplyProgress:p];
}

- (void)sl_swipeMorphApplyProgress:(CGFloat)p {
    if (_swipeMorphMode == 0) return;
    CGRect bf = _swipeMorphBaseFrame;
    CGSize cs = _card.bounds.size;
    if (cs.width < 1.0) return;
    if (_swipeMorphMode == 1) {
        // 上滑：卡片跟手上移 + 略微缩小 + 淡出，把手/圆弧同步隐去
        CGFloat sc = 1.0 - 0.18 * p;
        CGFloat w = bf.size.width * sc;
        CGFloat s = w / cs.width;
        _card.center = CGPointMake(CGRectGetMidX(bf), CGRectGetMidY(bf) - 58.0 * p);
        _card.transform = CGAffineTransformMakeScale(s, s);
        _card.alpha = 1.0 - 0.88 * p;
        _chrome.alpha = MAX(0.0, 1.0 - p * 1.5);
        _cornerGripR.alpha = 0.0;
        _cornerGripL.alpha = 0.0;
    } else {
        // 下滑：卡片四边等比插值到整屏，圆角线性归零，黑垫同步淡入（OPPO 小窗展开同款）
        CGRect scr = [self slScreenBounds];
        CGFloat w = bf.size.width + (scr.size.width - bf.size.width) * p;
        CGFloat h = bf.size.height + (scr.size.height - bf.size.height) * p;
        CGFloat x = bf.origin.x + (scr.origin.x - bf.origin.x) * p;
        CGFloat y = bf.origin.y + (scr.origin.y - bf.origin.y) * p;
        CGFloat s = w / cs.width;
        _card.center = CGPointMake(x + w / 2.0, y + h / 2.0);
        _card.transform = CGAffineTransformMakeScale(s, s);
        _card.layer.cornerRadius = _swipeMorphBaseRadius * (1.0 - p);
        _card.alpha = 1.0;
        _chrome.alpha = MAX(0.0, 1.0 - MAX(0.0, (p - 0.65) / 0.35));
        _cornerGripR.alpha = 0.0;
        _cornerGripL.alpha = 0.0;
        // v0.1.184：跟手下滑不再把黑垫淡入（已去掉展开黑垫）
    }
}

- (void)sl_swipeMorphFinish:(CGPoint)t velocity:(CGPoint)v cancelled:(BOOL)cancelled {
    if (_swipeMorphMode == 0) return;
    NSInteger mode = _swipeMorphMode;
    CGFloat p = _swipeMorphProgress;
    BOOL up = (mode == 1);
    CGFloat dirVel = up ? -v.y : v.y;
    BOOL complete = NO;
    if (!cancelled) {
        if (up) {
            BOOL tooLong = (CFAbsoluteTimeGetCurrent() - _swipeMorphBeganAt) > SLSwipeMorphMaxDuration;
            complete = dirVel >= SLSwipeMorphMinVelocity &&
                       (tooLong ? (p >= 0.65) : (p >= 0.45 || (p >= 0.30 && dirVel >= 1300.0)));
        } else {
            // v0.1.173：慢速移动浮窗 / 慢慢拉到临界再松手不再触发全屏（删掉「总位移 t.y>=96」和
            // 「进度 >=55% 不看速度」两条），必须带明显向下速度（v0.1.175 起 >=480pt/s）且进度 >=22% 才展开。
            complete = (dirVel >= SLSwipeMorphDownCompleteVelocity && p >= 0.22);
        }
    }
    if (complete) _swipeMorphUsedInPan = YES;
    if (complete && up) {
        SLLog(@"[window] 把手跟手上滑 ⇒ 松手关闭小窗 %@ 进度=%.0f%% 槽=%ld",
              _bundleId ?: @"nil", p * 100.0, (long)_slot);
        [self closeHandingBack:NO keepApplicationForeground:NO style:SLCloseStyleFlyUp];
        return;
    }
    if (complete && !up) {
        SLLog(@"[window] 把手跟手下滑 ⇒ 松手展开全屏 %@ 进度=%.0f%% 槽=%ld",
              _bundleId ?: @"nil", p * 100.0, (long)_slot);
        [self closeHandingBack:YES keepApplicationForeground:NO style:SLCloseStyleExpand];
        return;
    }
    [self sl_bounceBackSwipeMorphWithReason:(cancelled ? @"手势取消" : @"未达快滑阈值") progress:p];
}

/// 跟手变形中断/未达阈值 ⇒ 0.30s 弹簧弹回起始 frame/圆角/alpha
- (void)sl_bounceBackSwipeMorphWithReason:(NSString *)reason progress:(CGFloat)p {
    if (_swipeMorphMode == 0) return;
    BOOL up = (_swipeMorphMode == 1);
    _swipeMorphMode = 0;
    _swipeMorphUsedInPan = YES;   // v0.1.77：弹回后本 pan 不再走兜底快滑（避免弹回+展开两次）
    _swipeMorphProgress = 0.0;
    _swipeMorphDir = 0.0;
    CGRect back = _swipeMorphBaseFrame;
    CGSize b = _card.bounds.size;
    CGFloat scale = b.width > 0.0 ? back.size.width / b.width : 1.0;
    [UIView animateWithDuration:0.30
                          delay:0
         usingSpringWithDamping:0.82
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self->_card.center = CGPointMake(CGRectGetMidX(back), CGRectGetMidY(back));
        self->_card.transform = CGAffineTransformMakeScale(scale, scale);
        self->_card.layer.cornerRadius = SLCardCornerRadius();
        self->_card.alpha = 1.0;
        self->_chrome.alpha = 1.0;
        if (self->_morphBackdrop) self->_morphBackdrop.alpha = 0.0;
        [self syncChromeFrame];
    } completion:^(BOOL finished) {
        (void)finished;
        if (self->_morphBackdrop) {
            self->_morphBackdrop.hidden = YES;
            self->_morphBackdrop.alpha = 0.0;
        }
        [self syncChromeFrame];
    }];
    SLLog(@"[window] 把手跟手%@ ⇒ 弹回浮卡 %@ 进度=%.0f%% 槽=%ld",
          up ? @"上滑" : @"下滑", reason, p * 100.0, (long)_slot);
}

/// v0.1.82：交还全屏只发一次 + 真机未激活时重试；至少 0.48s 且真实全屏已接管后才撤快照，
/// 让系统激活动画在快照下面完成，视觉上只有一次连续的展开。
- (void)sl_waitFullscreenHandoffBundle:(NSString *)bundle ghost:(UIView *)ghost
                                finish:(void (^)(BOOL finished))finish attempts:(NSInteger)attempts {
    (void)ghost;
    BOOL frontOk = YES;
    if (bundle.length > 0) {
        if (!_expandHandoffSent) {
            _expandHandoffSent = YES;
            SLLog(@"[window] 展开铺满 ⇒ 交还全屏 %@", bundle);
            SLBringBundleToForeground(bundle);
        } else if (attempts == 4 || attempts == 9) {
            SLLog(@"[window] 展开交还重试 ⇒ 再次激活 %@", bundle);
            SLBringBundleToForeground(bundle);
        }
        NSString *front = SLFrontmostAppBundleId();
        frontOk = (front.length > 0 && [front isEqualToString:bundle]) || SLFrontLayoutHasBundleId(bundle);
    }
    BOOL settled = (CFAbsoluteTimeGetCurrent() - _expandCloseAt) >= 0.48;
    if ((!frontOk || !settled) && attempts < 16) {
        __weak SLWindow *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SLWindow *strongSelf = weakSelf;
            if (!strongSelf) {
                if (finish) finish(YES);
                return;
            }
            [strongSelf sl_waitFullscreenHandoffBundle:bundle ghost:ghost finish:finish attempts:attempts + 1];
        });
        return;
    }
    if (finish) finish(YES);
}

- (void)animateCardToFrame:(CGRect)frame state:(SLWindowState)state {
    // v0.1.100：键盘全屏/过渡期间直接忽略其它形态切换（不再悄悄改 _state，避免状态与几何错位）
    if (_keyboardFullscreen) {
        SLLog(@"[window] 键盘全屏中 忽略形态切换 ⇒ %@ 当前=%@ 槽=%ld",
              SLWindowStateName(state), SLWindowStateName(_state), (long)_slot);
        return;
    }
    // v0.1.102：横屏宽条期间同样锁住形态，退出横屏后由 restore 恢复浮卡
    if (_videoLandscape) {
        SLLog(@"[window] 横屏浮窗中 忽略形态切换 ⇒ %@ 槽=%ld", SLWindowStateName(state), (long)_slot);
        return;
    }
    BOOL changed = (_state != state);
    // v0.1.124：浮卡 ⇒ 挂靠前记住当前浮卡位置，之后从悬挂点按恢复时回到这个原位置
    if (_state == SLWindowStateFloat && SLWindowStateIsDocked(state) && state != _state) {
        CGRect vis = [self visualCardFrame];
        if (vis.size.width > 10.0 && vis.size.height > 10.0) {
            _preDockFloatFrame = vis;
            _hasPreDockFloatFrame = YES;
        }
    }
    _state = state;
    // v0.1.55：落到挂靠（含拖入右上角悬挂提示松手）即消费掉悬挂提示，之后不再显示
    if (SLWindowStateIsDocked(state)) {
        SLRememberLastDockState(state);   // v0.1.126：记住上次悬挂位置（含拖动到边缘吸附）
        if (_dockHintActive) SLLog(@"[window] 悬挂提示 已消费（%@） 槽=%ld", @"挂靠落位", (long)_slot);
        _dockHintActive = NO;
        _dockHintHot = NO;
    }
    CGSize b = _card.bounds.size;
    CGFloat scale = b.width > 0 ? frame.size.width / b.width : 1.0;
    [UIView animateWithDuration:0.30 delay:0
         usingSpringWithDamping:0.84 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        _card.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        _card.transform = CGAffineTransformMakeScale(scale, scale);
        [self syncChromeFrame];
    } completion:^(BOOL finished) {
        // v0.1.52（对齐 flyme）：恢复浮卡动画结束后才解除输入屏蔽并撤下整卡交互盾
        if (_dockRestoreBlocking) {
            _dockRestoreBlocking = NO;
            [self syncChromeFrame];
        }
        if (changed) {
            SLLog(@"[window] 形态 %@ 可视=%.0fx%.0f 内容比例=%.3f 槽=%ld",
                  SLWindowStateName(state), frame.size.width, frame.size.height,
                  frame.size.width / MAX(1.0, SLSceneCanvasSize().width), (long)_slot);
            // v0.1.38：挂靠态固定最小尺寸，落位后明确打一条（不随 cardScale 变）
            if (SLWindowStateIsDocked(state)) {
                SLLog(@"[window] 挂靠固定最小尺寸 %.0fx%.0f 槽=%ld（cardScale 不影响挂靠）", frame.size.width, frame.size.height, (long)_slot);
            }
        }
        // v0.1.36（P0-1）：形态落位后按双窗挂靠避让再排一次（幂等）
        [SLWindow relayoutDockedWindows];
    }];
}

#pragma mark - D1 收纳条

/// 胶囊快速下扫 ⇒ 收纳成右侧细条，保留托管会话与前一次形态（不交还全屏、不关窗）。
- (void)stow {
    if (!_open || _closing || _state == SLWindowStateStowed) return;
    if (_state == SLWindowStateFloat) {
        CGRect vis = [self visualCardFrame];
        if (vis.size.width > 10.0 && vis.size.height > 10.0) {
            _preDockFloatFrame = vis;
            _hasPreDockFloatFrame = YES;
        }
    }
    _stowedPrevState = _state;
    _autoDockPending = NO;
    _autoDockSeq++;
    _singleTapSeq++;
    _state = SLWindowStateStowed;
    _card.hidden = YES;
    _chrome.hidden = YES;
    _cornerGripR.hidden = YES;
    _cornerGripL.hidden = YES;
    _stowBar.hidden = NO;
    [self syncChromeFrame];
    SLLog(@"[window] 收纳 ⇒ 右侧细条 保留会话（原形态=%@） 槽=%ld", SLWindowStateName(_stowedPrevState), (long)_slot);
}

/// 点按右侧细条（或同目标再触发）⇒ 恢复收纳前形态。
- (void)unstow {
    if (!_open || _closing || _state != SLWindowStateStowed) return;
    SLWindowState prev = SLWindowStateIsDocked(_stowedPrevState) ? _stowedPrevState : SLWindowStateFloat;
    _state = prev;
    _card.hidden = NO;
    _chrome.hidden = NO;
    // v0.1.90：圆弧仍按「碰到才显示」，从细条恢复不主动亮出来
    _cornerGripR.hidden = YES;
    _cornerGripL.hidden = YES;
    _stowBar.hidden = YES;
    CGRect f = (prev == SLWindowStateFloat) ? [self dockRestoreFloatFrame] : [self dockFrame:prev];
    [self applyCardVisualFrame:f];
    BOOL vertHandle = (SLDisplayRotationMode() != 0 && !_videoLandscape);
    [_chrome playRevealFromSide:vertHandle ? !_handleOnLeft : _handleAtBottom vertical:vertHandle];   // v0.1.37：从细条恢复时把手探出
    [self animateCardToFrame:f state:prev];
    [self syncChromeFrame];
    SLLog(@"[window] 从细条恢复 ⇒ %@ 槽=%ld", SLWindowStateName(prev), (long)_slot);
}

#pragma mark - 角落拉伸缩放（v0.1.32：替换双指捏合）

/// 拉伸可用上限：60%~135%，同时不超过屏宽（浮卡按基准宽、挂靠按 156pt 基准宽折算，两侧各留 4pt）。
- (CGFloat)maxCardScaleForState:(SLWindowState)state {
    CGFloat baseW = SLWindowStateIsDocked(state)
                    ? SLDockedWidth() : _card.bounds.size.width;
    CGFloat maxByScreen = ([self slScreenSize].width - 8.0) / MAX(1.0, baseW);
    return MIN(SLCardScaleMax, maxByScreen);
}

/// 按比例算目标可视尺寸：浮卡与挂靠都按各自基准等比缩放。
- (CGSize)visualSizeForCardScale:(CGFloat)cardScale state:(SLWindowState)state {
    if (SLWindowStateIsDocked(state)) {
        // v0.1.38：挂靠固定最小尺寸，不受 cardScale 影响；v0.1.40：72×156
        CGSize canvas = SLSceneCanvasSize();
        CGFloat w = round(SLDockedWidth() * SLDockedScale);
        CGFloat h = round(w * canvas.height / canvas.width);
        return CGSizeMake(w, h);
    }
    CGSize base = _card.bounds.size;
    return CGSizeMake(round(base.width * cardScale), round(base.height * cardScale));
}

/// 拖角落：以对角为锚点等比缩放实时预览（右下角拖 ⇒ 锚左上；左下角拖 ⇒ 锚右上）；
/// 超出屏边时整体平移夹回屏内，把手与两枚圆弧手柄随 syncChromeFrame 同步跟随。
- (void)applyCornerPreviewCardScale:(CGFloat)cardScale {
    _scalePreview = cardScale;
    CGSize v = [self visualSizeForCardScale:cardScale state:_state];
    CGRect s = _resizeStartFrame;
    CGFloat sw = [self slScreenSize].width;
    CGFloat sh = [self slScreenSize].height;
    CGRect f;
    if (_resizeRightCorner) {
        f = CGRectMake(s.origin.x, s.origin.y, v.width, v.height);
        if (CGRectGetMaxX(f) > sw) f.origin.x = sw - f.size.width;
        if (CGRectGetMaxY(f) > sh) f.origin.y = sh - f.size.height;
        if (f.origin.x < 0.0) f.origin.x = 0.0;
        if (f.origin.y < 0.0) f.origin.y = 0.0;
    } else {
        f = CGRectMake(CGRectGetMaxX(s) - v.width, s.origin.y, v.width, v.height);
        if (f.origin.x < 0.0) f.origin.x = 0.0;
        if (CGRectGetMaxY(f) > sh) f.origin.y = sh - f.size.height;
        if (CGRectGetMaxX(f) > sw) f.origin.x = sw - f.size.width;
        if (f.origin.y < 0.0) f.origin.y = 0.0;
    }
    [self applyCardVisualFrame:f];
}

- (void)handleCornerPan:(UIPanGestureRecognizer *)pan {
    // v0.1.92：全局控制通道接管中（系统手势层驱动）⇒ 本地 pan 让位
    if (SLGlobalControlOwnsWindow(self)) return;
    [self sl_handleCornerPanPhase:pan.state
                      translation:[pan translationInView:self.rootViewController.view]
                         location:[pan locationInView:self.rootViewController.view]];
}

/// v0.1.92：圆弧拉伸处理体（本地 pan 与 App 前台系统通道共用）
- (void)sl_handleCornerPanPhase:(UIGestureRecognizerState)state translation:(CGPoint)t location:(CGPoint)p {
    if (_state == SLWindowStateStowed) return;
    if (state == UIGestureRecognizerStateBegan) {
        _resizeActive = YES;
        _autoDockPending = NO;
        _autoDockSeq++;
        _resizeStartFrame = [self visualCardFrame];
        _resizeStartScale = [self effectiveCardScale];
        // v0.1.38：按可见手柄判定抓的是哪个角（贴边隐藏的那侧不会起手）
        BOOL hitR = [self cornerGripRightVisibleForCardFrame:_resizeStartFrame] &&
                    CGRectContainsPoint([self cornerHitFrameForCardFrame:_resizeStartFrame right:YES], p);
        BOOL hitL = [self cornerGripLeftVisibleForCardFrame:_resizeStartFrame] &&
                    CGRectContainsPoint([self cornerHitFrameForCardFrame:_resizeStartFrame right:NO], p);
        _resizeRightCorner = hitR || !hitL;
        // v0.1.34：抓住的那个圆弧鼓起一点（Q 弹反馈）
        [(_resizeRightCorner ? _cornerGripR : _cornerGripL) setPressed:YES];
        SLLog(@"[window] 拉伸开始 %@角 缩放=%.0f%% 槽=%ld", _resizeRightCorner ? @"右下" : @"左下",
              _resizeStartScale * 100.0, (long)_slot);
        return;
    }
    if (state == UIGestureRecognizerStateChanged) {
        if (!_resizeActive) return;
        CGSize f = _resizeStartFrame.size;
        // 沿对角线投影：右下角往右下拖放大、左下角往左下拖放大
        CGFloat dx = _resizeRightCorner ? t.x : -t.x;
        CGFloat denom = MAX(1.0, f.width * f.width + f.height * f.height);
        CGFloat factor = ((f.width + dx) * f.width + (f.height + t.y) * f.height) / denom;
        CGFloat want = _resizeStartScale * factor;
        CGFloat hi = [self maxCardScaleForState:_state];
        want = MAX(SLCardScaleMin, MIN(hi, want));
        if (fabs(want - _scalePreview) < 0.004) return;
        [self applyCornerPreviewCardScale:want];
        return;
    }
    if (state != UIGestureRecognizerStateEnded && state != UIGestureRecognizerStateCancelled) return;
    if (!_resizeActive) return;
    _resizeActive = NO;
    BOOL cancelled = (state == UIGestureRecognizerStateCancelled);
    CGFloat finalScale = cancelled ? _resizeStartScale
                              : (_scalePreview > 0.0 ? _scalePreview : _resizeStartScale);
    _scalePreview = 0.0;
    // v0.1.36（P0-5）：拉伸只改本窗独立比例（存 cardScale0/cardScale1），不再写全局默认档位
    if (!cancelled) SLSetCardScaleForSlot(_slot, finalScale);
    // v0.1.40：只让实际拖动的那一侧播松手回弹（另一侧一直没鼓起，不跟着弹）
    if (_resizeRightCorner) [_cornerGripR setPressed:NO];
    else [_cornerGripL setPressed:NO];
    BOOL docked = SLWindowStateIsDocked(_state);
    if (docked) {
        [self animateCardToFrame:[self dockFrame:_state] state:_state];
    } else {
        [self animateCardToFrame:[self floatFrameAtCenter:_card.center] state:SLWindowStateFloat];
    }
    SLLog(@"[window] 拉伸结束 缩放=%.0f%%%@ 槽=%ld", finalScale * 100.0, cancelled ? @"（取消）" : @"", (long)_slot);
}

/// v0.1.18：pan/tap 挂在 rootViewController.view 上，这里按坐标把非把手区触摸全部放行给托管 App。
/// v0.1.28：收纳态把细条命中框作为把手区，复用同一组 pan/tap。
- (BOOL)sl_pointInTopHandle:(CGPoint)p {
    if (!_open || _closing || self.hidden || !self.userInteractionEnabled) return NO;
    if (_keyboardFullscreen || _videoChromeHidden) return NO;   // v0.1.100/103：全屏输入与横竖过渡让位给宿主
    if (_state == SLWindowStateStowed) return CGRectContainsPoint([self stowBarHitFrame], p);
    // v0.1.40：悬挂态无把手，整张卡片都可点；v0.1.44：卡身 + 10pt 手指容差
    if (SLWindowStateIsDocked(_state))
        return CGRectContainsPoint([self dockedTapFrameForCardFrame:[self visualCardFrame]], p);
    return CGRectContainsPoint([self topHandleHitFrameForCardFrame:[self visualCardFrame]], p);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    CGPoint p = [touch locationInView:self.rootViewController.view];
    // v0.1.150：分屏接管期间卡片不能拖动/拉角（只有接缝把手能动）
    if (_splitActive && (g == _topPan || g == _topTap || g == _cornerPan)) return NO;
    // v0.1.33：角落拉伸手柄只在左右下角命中框内起手；收纳/关闭或设置关闭时不响应。
    if (g == _cornerPan) {
        if (![self cornerGripsVisible]) return NO;
        if (!SLSettingBool(@"cornerResize", YES)) return NO;
        CGRect cf = [self visualCardFrame];
        // v0.1.38：贴左/右边缘时被隐藏那一侧不响应
        return ([self cornerGripRightVisibleForCardFrame:cf] &&
                CGRectContainsPoint([self cornerHitFrameForCardFrame:cf right:YES], p)) ||
               ([self cornerGripLeftVisibleForCardFrame:cf] &&
                CGRectContainsPoint([self cornerHitFrameForCardFrame:cf right:NO], p));
    }
    if (g != _topPan && g != _topTap) return YES;
    // v0.1.45：悬挂态交互盾接管点按，根视图手势（pan/tap）都不接管
    if (SLWindowStateIsDocked(_state)) return NO;
    return [self sl_pointInTopHandle:p];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (_splitActive && (g == _topPan || g == _topTap || g == _cornerPan)) return NO;   // v0.1.150
    if (g == _dockSlidePan) return SLWindowStateIsDocked(_state);
    if (g == _cornerPan) {
        if (![self cornerGripsVisible]) return NO;
        if (!SLSettingBool(@"cornerResize", YES)) return NO;
        CGRect cf = [self visualCardFrame];
        CGPoint p = [g locationInView:self.rootViewController.view];
        return ([self cornerGripRightVisibleForCardFrame:cf] &&
                CGRectContainsPoint([self cornerHitFrameForCardFrame:cf right:YES], p)) ||
               ([self cornerGripLeftVisibleForCardFrame:cf] &&
                CGRectContainsPoint([self cornerHitFrameForCardFrame:cf right:NO], p));
    }
    if (g != _topPan && g != _topTap) return YES;
    // v0.1.45：悬挂态交互盾接管点按，根视图手势（pan/tap）都不接管
    if (SLWindowStateIsDocked(_state)) return NO;
    return [self sl_pointInTopHandle:[g locationInView:self.rootViewController.view]];
}

/// v0.1.75：交互盾上的兜底四向滑动（正常路径已被系统手势仲裁层统一吞串驱动）
- (void)handleDockSlidePan:(UIPanGestureRecognizer *)g {
    if (!SLWindowStateIsDocked(_state)) return;
    CGPoint p = [g locationInView:self.rootViewController.view];
    if (g.state == UIGestureRecognizerStateBegan) {
        [SLWindow handleGlobalDockedTouchBeganAtPoint:p];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [SLWindow handleGlobalDockedTouchMovedToPoint:p];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        [SLWindow handleGlobalDockedTouchEndedAtPoint:p cancelled:(g.state == UIGestureRecognizerStateCancelled)];
    }
}

/// v0.1.75：悬挂卡主体四向滑动 ⇒ 按方向滑到对应角落悬挂（右上向左 ⇒ 左上，右下向上 ⇒ 右上 ...）
- (void)sl_dockSlideToDirection:(NSInteger)dir {
    if (!_open || _closing || !SLWindowStateIsDocked(_state)) return;
    SLWindowState cur = _state;
    BOOL top = (cur == SLWindowStateDockedTopRight || cur == SLWindowStateDockedTopLeft);
    BOOL left = (cur == SLWindowStateDockedTopLeft || cur == SLWindowStateDockedLeft);
    SLWindowState target = cur;
    NSString *dname = @"";
    if (dir == 1) { dname = @"左"; target = left ? cur : (top ? SLWindowStateDockedTopLeft : SLWindowStateDockedLeft); }
    else if (dir == 2) { dname = @"右"; target = !left ? cur : (top ? SLWindowStateDockedTopRight : SLWindowStateDockedRight); }
    else if (dir == 3) { dname = @"上"; target = top ? cur : (left ? SLWindowStateDockedTopLeft : SLWindowStateDockedTopRight); }
    else if (dir == 4) { dname = @"下"; target = !top ? cur : (left ? SLWindowStateDockedLeft : SLWindowStateDockedRight); }
    SLLog(@"[window] 悬挂手势 向%@滑 ⇒ %@ → %@ 槽=%ld",
          dname, SLWindowStateName(cur), SLWindowStateName(target), (long)_slot);
    [self animateCardToFrame:[self dockFrame:target] state:target];
}

/// v0.1.46：交互盾按下即回浮卡（点击态状态机 / 兜底通路共用）。
- (void)handleDockShieldTouchDown {
    if (!_open || _closing || !SLWindowStateIsDocked(_state)) return;
    _lastTopTapTime = 0.0;
    _singleTapSeq++;
    _autoDockPending = NO;
    _autoDockSeq++;
    _dockRestoreBlocking = YES;   // v0.1.52：整卡交互盾 + 宿主禁用保持到恢复动画 completion
    CGRect rf = [self dockRestoreFloatFrame];
    [self animateCardToFrame:rf state:SLWindowStateFloat];
    SLLog(@"[window] 交互盾按下 ⇒ 恢复浮卡（%@） 卡=%@ 槽=%ld",
          _hasPreDockFloatFrame ? @"回挂靠前原位置" : @"默认位置", NSStringFromCGRect(rf), (long)_slot);
}

/// v0.1.45：悬挂卡交互盾的原生点按（盾盖在卡片+10pt容差上）⇒ 立即回居中浮卡。
- (void)handleDockShieldTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    _dockSlideActive = NO;
    _dockSlideDir = 0;
    if (!_open || _closing || !SLWindowStateIsDocked(_state)) return;
    _lastTopTapTime = 0.0;
    _singleTapSeq++;
    _autoDockPending = NO;
    _autoDockSeq++;
    _dockRestoreBlocking = YES;
    CGRect rf = [self dockRestoreFloatFrame];
    [self animateCardToFrame:rf state:SLWindowStateFloat];
    SLLog(@"[window] 点按悬挂卡片 ⇒ 恢复浮卡（%@） 卡=%@ 槽=%ld",
          _hasPreDockFloatFrame ? @"回挂靠前原位置" : @"默认位置", NSStringFromCGRect(rf), (long)_slot);
}

/// v0.1.26：单击延迟 0.30s 执行，双击时取消待执行的单击并关闭。
/// 旧版单击立刻切形态 ⇒ 卡片动画移位，第二下永远落不到把手上，双击失效。
- (void)handleGrabberTap:(UITapGestureRecognizer *)g {
    if (SLGlobalControlOwnsWindow(self)) return;
    if (g.state != UIGestureRecognizerStateEnded) return;
    [self sl_handleGrabberTapAtPoint:[g locationInView:self.rootViewController.view]];
}

/// v0.1.92：把手单击/双击/切形态处理体（本地 tap 与系统通道共用）
- (void)sl_handleGrabberTapAtPoint:(CGPoint)gp {
    // v0.1.114：横屏宽条的把手只用于拖动，点按不触发切形态/关闭
    if (_videoLandscape) return;
    if (_topGestureLogCount < 10) {
        _topGestureLogCount++;
        SLLog(@"[window] 把手单击 于=(%.0f,%.0f) 槽=%ld", gp.x, gp.y, (long)_slot);
    }
    // v0.1.40：悬挂态点卡片 ⇒ 立即回到居中浮卡（可操作态）；不做延迟/双击关闭
    if (SLWindowStateIsDocked(_state)) {
        _lastTopTapTime = 0.0;
        _singleTapSeq++;
        _autoDockPending = NO;
        _autoDockSeq++;
        CGRect rf = [self dockRestoreFloatFrame];
        [self animateCardToFrame:rf state:SLWindowStateFloat];
        SLLog(@"[window] 点按悬挂卡片 ⇒ 恢复浮卡（%@） 卡=%@ 槽=%ld",
              _hasPreDockFloatFrame ? @"回挂靠前原位置" : @"默认位置", NSStringFromCGRect(rf), (long)_slot);
        return;
    }
    if (_state == SLWindowStateStowed) {
        _lastTopTapTime = 0.0;
        _singleTapSeq++;
        [self unstow];
        return;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    BOOL isDouble = (_lastTopTapTime > 0.0 && (now - _lastTopTapTime) < 0.40);
    _lastTopTapTime = isDouble ? 0.0 : now;
    if (isDouble) {
        _singleTapSeq++;
        SLLog(@"[window] 双击胶囊 ⇒ 关闭 槽=%ld", (long)_slot);
        [self close];
        return;
    }
    NSUInteger seq = ++_singleTapSeq;
    __weak SLWindow *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLWindow *strongSelf = weakSelf;
        if (!strongSelf || seq != strongSelf->_singleTapSeq || !strongSelf->_open || strongSelf->_closing) return;
        [strongSelf performSingleTapToggle];
    });
}

- (void)performSingleTapToggle {
    // v0.1.30 D2：点按把手切形态可在设置页关闭（双击关闭与拖动不受影响）
    if (!SLSettingBool(@"tapToggle", YES)) {
        SLLog(@"[window] 点按切形态已关 ⇒ 忽略 槽=%ld", (long)_slot);
        return;
    }
    _autoDockPending = NO;
    _autoDockSeq++;
    if (_state == SLWindowStateFloat) {
        // v0.1.126：点按把手触发悬挂 ⇒ 回到上次悬挂位置（默认右下）+ 震动反馈
        SLWindowState target = SLLastDockStateCached();
        [self animateCardToFrame:[self dockFrame:target] state:target];
        SLSlDockTapFeedback();
        SLLog(@"[window] 点按胶囊 浮卡 → %@（上次悬挂位置） 槽=%ld", SLWindowStateName(target), (long)_slot);
    } else {
        CGRect rf = [self dockRestoreFloatFrame];
        [self animateCardToFrame:rf state:SLWindowStateFloat];
        SLLog(@"[window] 点按胶囊 挂靠 → 浮卡（%@） 槽=%ld",
              _hasPreDockFloatFrame ? @"回挂靠前原位置" : @"默认位置", (long)_slot);
    }
}

- (void)handleGrabberPan:(UIPanGestureRecognizer *)pan {
    // v0.1.92：全局控制通道接管中（系统手势层驱动）⇒ 本地 pan 让位
    if (SLGlobalControlOwnsWindow(self)) return;
    CGPoint p = [pan locationInView:self.rootViewController.view];
    [self sl_handleGrabberPanPhase:pan.state
                       translation:[pan translationInView:self.rootViewController.view]
                          velocity:[pan velocityInView:self.rootViewController.view]
                          location:p];
}

/// v0.1.92：把手上/下拖处理体（本地 pan 与系统全局通道共用；t=相对起手位移，v=当前速度，p=当前点）
- (void)sl_handleGrabberPanPhase:(UIGestureRecognizerState)state translation:(CGPoint)t
                        velocity:(CGPoint)v location:(CGPoint)p {
    BOOL stowed = (_state == SLWindowStateStowed);
    if (state == UIGestureRecognizerStateBegan) {
        _autoDockPending = NO;
        _autoDockSeq++;
        _swipeMorphMode = 0;
        _swipeMorphProgress = 0.0;
        _swipeTriggerY = 0.0;
        _swipeMorphTriggerX = 0.0;
        _swipeMorphDir = 0.0;
        _swipeMorphBeganAt = 0.0;
        _grabPanBeganAt = CFAbsoluteTimeGetCurrent();
        _swipeMorphUsedInPan = NO;
        if (!stowed) {
            _dragStartCenter = _card.center;
            _dragVisualSize = [self visualCardFrame].size;
            // v0.1.90：用横条把手拖动/移动卡片时，两枚圆弧不收着碍事 —— 直接收起来
            [self sl_hideGripsForMove];
            // v0.1.37：抓取把手时轻微放大提亮
            [_chrome setLifted:YES];
            if (_topGestureLogCount < 10) {
                _topGestureLogCount++;
                CGPoint gp = p;
                SLLog(@"[window] 把手拖动开始 于=(%.0f,%.0f) 槽=%ld", gp.x, gp.y, (long)_slot);
            }
        }
        return;
    }
    if (state == UIGestureRecognizerStateChanged) {
        if (stowed) return;   // 细条不跟手移动，交给点按恢复 / 上滑交还
        CGPoint vNow = v;
        // v0.1.73：竖向快滑 ⇒ 进入跟手变形（上滑收拢关闭 / 下滑展开全屏），像 OPPO 小窗一样跟手
        // v0.1.114：横屏宽条只做自由移动，不参与竖向快滑收拢/展开全屏的跟手变形
        if (!_videoLandscape && _swipeMorphMode == 0) [self sl_swipeMorphBeginIfNeeded:t velocity:vNow];
        if (_swipeMorphMode != 0) {
            [self sl_swipeMorphUpdate:t];
            return;
        }
        CGPoint c = _dragStartCenter;
        c.x += t.x; c.y += t.y;
        // 不允许拖出屏幕（按当前可视尺寸夹取）
        c.x = MAX(_dragVisualSize.width / 2.0, MIN([self slScreenSize].width - _dragVisualSize.width / 2.0, c.x));
        c.y = MAX(_dragVisualSize.height / 2.0, MIN([self slScreenSize].height - _dragVisualSize.height / 2.0, c.y));
        _card.center = c;
        // v0.1.55：上滑停驻小窗 —— 拖动中卡片进入右上角悬挂提示投放区 ⇒ 提示高亮「松手悬挂」
        if (_dockHintActive) {
            BOOL hot = CGRectContainsPoint(CGRectInset([self dockHintFrame], -24.0, -24.0), c);
            if (hot != _dockHintHot) {
                _dockHintHot = hot;
                SLLog(@"[window] 悬挂提示 %@ 槽=%ld",
                      hot ? @"进入投放区 ⇒ 高亮（松手挂右上角）" : @"离开投放区", (long)_slot);
            }
        }
        [self syncChromeFrame];
        return;
    }
    if (state != UIGestureRecognizerStateEnded && state != UIGestureRecognizerStateCancelled) return;


    if (stowed) {
        if (t.y < -60 && v.y < -300) {
            SLLog(@"[window] 细条上滑 ⇒ 交还全屏 %@ 槽=%ld", _bundleId ?: @"nil", (long)_slot);
            [self closeHandingBack:YES];
        }
        return;
    }
    // v0.1.37：松手/取消把手弹回原尺寸
    [_chrome setLifted:NO];
    // v0.1.114：横屏宽条松手 ⇒ 停在当前中心（不吸附/不收纳/不快滑切形态）
    if (_videoLandscape) {
        CGPoint c = _card.center;
        c.x = MAX(_dragVisualSize.width / 2.0, MIN([self slScreenSize].width - _dragVisualSize.width / 2.0, c.x));
        c.y = MAX(_dragVisualSize.height / 2.0, MIN([self slScreenSize].height - _dragVisualSize.height / 2.0, c.y));
        _card.center = c;
        [self syncChromeFrame];
        SLLog(@"[window] 横屏宽条拖动松手 停在=(%.0f,%.0f) 宽=%.0f 槽=%ld",
              c.x, c.y, _dragVisualSize.width, (long)_slot);
        return;
    }
    // v0.1.125：点按把手横条/竖条 ⇒ 悬挂。真机点按难免 5~10pt 抖动，系统通道一过 5pt 就进拖动，
    // 松手只停原地（看着像点按没反应）。短时、小位移的松手按点按处理（浮卡 ⇒ 右下挂靠/悬挂；
    // 连点两下仍按双击关闭）。
    if (state == UIGestureRecognizerStateEnded && _swipeMorphMode == 0) {
        CFTimeInterval held = CFAbsoluteTimeGetCurrent() - _grabPanBeganAt;
        if (hypot(t.x, t.y) < 12.0 && held < 0.35) {
            if (_dragVisualSize.width > 1.0 && _dragVisualSize.height > 1.0) {
                _card.center = _dragStartCenter;
                [self syncChromeFrame];
            }
            SLLog(@"[window] 把手短按松手 ⇒ 按点按处理 位移=%.1f 时长=%.2fs 槽=%ld",
                  hypot(t.x, t.y), held, (long)_slot);
            [self sl_handleGrabberTapAtPoint:p];
            return;
        }
    }
    // v0.1.73：跟手变形中松手 ⇒ 达阈值完成关闭/全屏，否则弹簧弹回浮卡
    if (_swipeMorphMode != 0) {
        [self sl_swipeMorphFinish:t velocity:v cancelled:(state == UIGestureRecognizerStateCancelled)];
        return;
    }
    // v0.1.55：上滑停驻小窗的右上角悬挂提示 —— 松手时卡片/手指落在提示投放区 ⇒ 吸附悬挂到右上角
    if (state == UIGestureRecognizerStateEnded && _dockHintActive) {
        CGPoint rel = p;
        CGRect zf = CGRectInset([self dockHintFrame], -24.0, -24.0);
        BOOL inZone = CGRectContainsPoint(zf, rel) || CGRectContainsPoint(zf, _card.center);
        _dockHintHot = NO;
        if (inZone) {
            [self animateCardToFrame:[self dockFrame:SLWindowStateDockedTopRight] state:SLWindowStateDockedTopRight];
            // v0.1.124：拖动进角落挂靠 ⇒ 「挂靠前原位置」记拖动开始前的浮卡位置（不是松手瞬间贴着角落的位置）
            if (_hasPreDockFloatFrame && _dragVisualSize.width > 1.0 && _dragVisualSize.height > 1.0) {
                _preDockFloatFrame = CGRectMake(round(_dragStartCenter.x - _dragVisualSize.width / 2.0),
                                                round(_dragStartCenter.y - _dragVisualSize.height / 2.0),
                                                _dragVisualSize.width, _dragVisualSize.height);
            }
            SLLog(@"[window] 拖入悬挂提示 ⇒ 悬挂右上角 槽=%ld", (long)_slot);
            return;
        }
    } else if (state == UIGestureRecognizerStateCancelled && _dockHintHot) {
        _dockHintHot = NO;
        [self syncChromeFrame];
    }
    // v0.1.71：把手上/下滑快滑（受「把手上/下滑快滑」开关 stowSwipe 控制，兼容旧键名）：
    //   快速上滑离手 ⇒ 纯关闭小窗（不交还全屏）；快速下滑离手 ⇒ 交还该 App 全屏。
    if (SLSettingBool(@"stowSwipe", YES) && state == UIGestureRecognizerStateEnded &&
        !_swipeMorphUsedInPan) {
        BOOL upShape = fabs(t.x) < fabs(t.y) / SLSwipeMorphMinRatio && fabs(v.x) < fabs(v.y) * 0.60;
        BOOL downShape = fabs(t.x) < fabs(t.y) / SLSwipeMorphDownMinRatio &&
                         fabs(v.x) < MAX(180.0, fabs(v.y) * 0.90);
        if (upShape && t.y < -60 && v.y < -SLSwipeMorphMinVelocity) {
            SLLog(@"[window] 把手快速上滑 ⇒ 粒子消散关闭小窗 %@ 槽=%ld",
                  _bundleId ?: @"nil", (long)_slot);
            [self closeHandingBack:NO keepApplicationForeground:NO style:SLCloseStyleFlyUp];
            return;
        }
        // v0.1.173：兜底快滑同样要求向下速度门槛（v0.1.175 起 480pt/s），删掉「总位移 t.y>96」旧判据
        if (downShape && t.y > 48 && v.y > SLSwipeMorphDownCompleteVelocity) {
            SLLog(@"[window] 把手快速下滑 ⇒ 展开全屏动画 %@ 槽=%ld（卡片等比放大至全屏+圆角归零 0.38s spring）",
                  _bundleId ?: @"nil", (long)_slot);
            [self closeHandingBack:YES keepApplicationForeground:NO style:SLCloseStyleExpand];
            return;
        }
    }
    CGRect cur = [self visualCardFrame];
    CGFloat sw = [self slScreenSize].width;
    CGFloat sh = [self slScreenSize].height;
    // v0.1.23：放宽吸附缝（左右<=80、底<=100；居中浮卡底缝=118 不会误吸），
    // 非靠角松手不再弹回屏幕正中，而是以当前中心保持浮卡尺寸自由停留。
    CGFloat gapLeft = CGRectGetMinX(cur);
    CGFloat gapRight = sw - CGRectGetMaxX(cur);
    CGFloat gapTop = CGRectGetMinY(cur);
    CGFloat gapBottom = sh - CGRectGetMaxY(cur);
    // v0.1.30 D2：自动吸附可在设置页关闭（靠角松手也按自由停留处理）
    BOOL autoDock = SLSettingBool(@"autoDock", YES);
    // v0.1.89：必须「有两边贴到屏幕边缘」才悬挂 —— 四个角各对应两条边：
    //   右下 = 贴右 + 贴底；左下 = 贴左 + 贴底；右上 = 贴右 + 贴顶；左上 = 贴左 + 贴顶。
    // 只贴一边（例如只靠左边缘停在屏幕中段）不悬挂，照旧按自由停留留在原处。
    BOOL touchLeft   = gapLeft   <= SLCornerDockTouchSlop;
    BOOL touchRight  = gapRight  <= SLCornerDockTouchSlop;
    BOOL touchTop    = gapTop    <= SLCornerDockTouchSlop;
    BOOL touchBottom = gapBottom <= SLCornerDockTouchSlop;
    BOOL nearRight = autoDock && touchRight && touchBottom;
    BOOL nearLeft  = autoDock && touchLeft && touchBottom;
    BOOL nearTopRight = autoDock && touchRight && touchTop;
    BOOL nearTopLeft  = autoDock && touchLeft && touchTop;
    if (nearTopRight || nearTopLeft || nearRight || nearLeft) {
        SLWindowState st;
        NSString *corner;
        if (nearTopRight) { st = SLWindowStateDockedTopRight; corner = @"右上角"; }
        else if (nearTopLeft) { st = SLWindowStateDockedTopLeft; corner = @"左上角"; }
        else if (nearRight) { st = SLWindowStateDockedRight; corner = @"右下角"; }
        else { st = SLWindowStateDockedLeft; corner = @"左下角"; }
        [self animateCardToFrame:[self dockFrame:st] state:st];
        // v0.1.124：拖动吸附挂靠 ⇒ 「挂靠前原位置」记拖动开始前的浮卡位置（不是松手瞬间贴着角落的位置）
        if (_hasPreDockFloatFrame && _dragVisualSize.width > 1.0 && _dragVisualSize.height > 1.0) {
            _preDockFloatFrame = CGRectMake(round(_dragStartCenter.x - _dragVisualSize.width / 2.0),
                                            round(_dragStartCenter.y - _dragVisualSize.height / 2.0),
                                            _dragVisualSize.width, _dragVisualSize.height);
        }
        SLLog(@"[window] 吸附 %@ 缝=(左%.0f 右%.0f 顶%.0f 底%.0f) 槽=%ld",
              corner, gapLeft, gapRight, gapTop, gapBottom, (long)_slot);
    } else {
        CGPoint curMid = CGPointMake(CGRectGetMidX(cur), CGRectGetMidY(cur));
        BOOL moved = hypot(curMid.x - _dragStartCenter.x, curMid.y - _dragStartCenter.y) > 6.0;
        [self animateCardToFrame:[self floatFrameAtCenter:curMid] state:SLWindowStateFloat];
        if (moved) SLLog(@"[window] 松手自由停留 缝=(左%.0f 右%.0f 底%.0f) 槽=%ld",
                         gapLeft, gapRight, gapBottom, (long)_slot);
        if (moved && autoDock && (touchLeft || touchRight || touchTop || touchBottom)) {
            SLLog(@"[window] 只贴一边不悬挂 贴=(左%d 右%d 顶%d 底%d) 需两边同时贴边 槽=%ld",
                  (int)touchLeft, (int)touchRight, (int)touchTop, (int)touchBottom, (long)_slot);
        }
    }
}

#pragma mark - SLSceneHostDelegate

/// v0.1.62：热启动（目标 App 已在后台、scene/layer 已就绪）时，[session openBundleId:]
/// 会在 openSessionForBundleId: 返回前**同步**触发 delegate，此时 _session 尚未被赋值，
/// 旧代码 `host != _session` 把这条回调直接丢弃 ⇒ sceneStack 永远不装入、_card 一直「正在打开…」。
/// 若 _session 为空且 bundleId 与本窗匹配，直接认领这条正在打开的会话。
- (BOOL)slAcceptSession:(id)host bundleId:(NSString *)bundleId {
    if (!_open || ![_bundleId isEqualToString:bundleId]) return NO;
    if (!_session) _session = host;
    return (host == _session);
}

/// v0.1.101：键盘结束帧是否仍与屏幕相交（隐藏时系统给出的结束帧在屏外 / 高度 0）。
- (BOOL)sl_keyboardEndFrameVisible:(CGRect)frame {
    if (CGRectIsNull(frame) || CGRectIsEmpty(frame)) return NO;
    // v0.1.123：键盘通知帧是 SpringBoard 竖屏屏幕坐标（390x844），真横屏下不能拿逻辑屏(844x390)去相交
    CGRect bounds = (CGRect){ CGPointZero, SLDisplayPortraitSize() };
    CGRect inter = CGRectIntersection(bounds, frame);
    if (CGRectIsNull(inter) || CGRectIsEmpty(inter)) return NO;
    return CGRectGetHeight(inter) > 1.0 && CGRectGetWidth(inter) > 1.0;
}

/// v0.1.101：键盘准备收起（WillChangeFrame 结束帧不可见 / WillHide）⇒ 与键盘动画同时开始缩回浮窗，
/// 不再等键盘层从 scene layers 撤除（那通常在系统收键盘动画结束后才发生）。
- (void)sl_keyboardWillChangeFrame:(NSNotification *)note {
    if (!_open || _closing) return;
    NSValue *fv = note.userInfo[UIKeyboardFrameEndUserInfoKey];
    if (![fv isKindOfClass:[NSValue class]]) return;
    CGRect frame = [fv CGRectValue];
    BOOL visible = [self sl_keyboardEndFrameVisible:frame];
    if (visible) {
        // v0.1.124：真横屏已处于放大态 ⇒ 只需保持（不再按键盘帧反复重排面板）
        if (_kbLandscapeZoom) return;
        // 收起动画刚起手又弹回键盘（键盘层还在）⇒ 无缝回到全屏/放大输入
        if ((!_keyboardFullscreen || !_keyboardDesired) && _keyboardSeen &&
            _state == SLWindowStateFloat && !_dockRestoreBlocking) {
            SLLog(@"[window] 键盘重新出现 ⇒ 提前进入输入放大 槽=%ld", (long)_slot);
            [self sl_animateKeyboardFullscreen:YES];
        }
        return;
    }
    if (_keyboardFullscreen && _keyboardDesired) {
        SLLog(@"[window] 键盘开始收起（WillChangeFrame 不可见）⇒ 与键盘同时缩回浮窗 槽=%ld", (long)_slot);
        [self sl_animateKeyboardFullscreen:NO];
    }
}

- (void)sl_keyboardWillHide:(NSNotification *)note {
    if (!_open || _closing) return;
    if (_keyboardFullscreen && _keyboardDesired) {
        SLLog(@"[window] 键盘开始收起（WillHide）⇒ 与键盘同时缩回浮窗 槽=%ld", (long)_slot);
        [self sl_animateKeyboardFullscreen:NO];
    }
}

#pragma mark - v0.1.124 真横屏键盘：浮窗整体放大到能同时看到键盘与输入框

/// 放大时只显示卡片画布底部这一块（输入框 + 键盘都在里面），画布坐标。
- (CGRect)keyboardLandscapeFocusRect {
    CGSize canvas = SLSceneCanvasSize();
    if (canvas.width < 10.0 || canvas.height < 10.0) canvas = CGSizeMake(390.0, 844.0);
    CGFloat fh = MIN(canvas.height, SLKbLandscapeFocusHeight);
    return CGRectMake(0.0, round(canvas.height - fh), canvas.width, fh);
}

/// 放大后的浮窗在逻辑屏上的可视矩形：按焦点区比例尽量占满逻辑屏高，左右居中。
- (CGRect)keyboardLandscapeZoomFrame {
    CGSize s = [self slScreenSize];
    CGSize canvas = SLSceneCanvasSize();
    if (canvas.width < 10.0 || canvas.height < 10.0) canvas = CGSizeMake(390.0, 844.0);
    CGFloat fh = MIN(canvas.height, SLKbLandscapeFocusHeight);
    CGFloat vh = s.height - SLKbLandscapeMargin * 2.0;
    CGFloat vw = round(vh * canvas.width / fh);
    CGFloat maxW = s.width - SLKbLandscapeMargin * 2.0;
    if (vw > maxW) {
        vw = maxW;
        vh = round(vw * fh / canvas.width);
    }
    return CGRectMake(round((s.width - vw) / 2.0), round((s.height - vh) / 2.0), vw, vh);
}

/// 真横屏键盘放大/收缩过渡（UIView 弹簧，同步驱动卡片 bounds / transform / 焦点裁切）。
- (void)sl_animateKeyboardLandscapeZoom:(BOOL)expand {
    if (!_open || _closing) return;
    if (expand) {
        if (_state != SLWindowStateFloat || _dockRestoreBlocking) {
            SLLog(@"[window] 键盘真横屏 放大忽略（当前=%@%@） 槽=%ld", SLWindowStateName(_state),
                  _dockRestoreBlocking ? @" 恢复浮卡中" : @"", (long)_slot);
            return;
        }
        if (_kbLandscapeZoom) return;
    } else if (!_kbLandscapeZoom) {
        return;
    }
    NSUInteger seq = ++_keyboardSeq;
    _autoDockPending = NO;
    _autoDockSeq++;

    if (expand) {
        if (!_keyboardFullscreen) {
            CGRect prevVis = [self visualCardFrame];
            if (prevVis.size.width > 10.0 && prevVis.size.height > 10.0) {
                _kbPrevVisualFrame = prevVis;
                _kbPrevBoundsSize = _card.bounds.size;
                _kbHasPrevFrame = YES;
            }
        }
        _keyboardDesired = YES;
        _keyboardFullscreen = YES;
        _kbLandscapeZoom = YES;
        [self activateWindowSlot];
        [self makeKeyAndVisible];
        [SLWindow refreshWindowLevels];
        [self syncChromeFrame];
        CGRect focus = [self keyboardLandscapeFocusRect];
        CGRect target = [self keyboardLandscapeZoomFrame];
        CGFloat scale = target.size.width / MAX(1.0, focus.size.width);
        SLLog(@"[window] 键盘真横屏 弹出 ⇒ 浮窗整体放大（可见输入框+键盘） 焦点=%@ 目标=%@ 倍率=%.2f 槽=%ld",
              NSStringFromCGRect(focus), NSStringFromCGRect(target), scale, (long)_slot);
        [UIView animateWithDuration:0.34 delay:0
             usingSpringWithDamping:0.86 initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self->_card.bounds = (CGRect){ CGPointZero, focus.size };
            [self->_card setFocusRect:focus];
            [self->_card setNeedsLayout];
            [self->_card layoutIfNeeded];
            self->_card.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
            self->_card.transform = CGAffineTransformMakeScale(scale, scale);
        } completion:^(BOOL finished) {
            if (seq != self->_keyboardSeq || !self->_open || self->_closing) return;
            [self syncChromeFrame];
            SLLog(@"[window] 键盘真横屏 放大完成 可视=%.0fx%.0f 槽=%ld",
                  target.size.width, target.size.height, (long)self->_slot);
        }];
        return;
    }

    _keyboardDesired = NO;
    _kbLandscapeZoom = NO;
    CGSize restoreBounds = (_kbPrevBoundsSize.width > 10.0 && _kbPrevBoundsSize.height > 10.0)
                           ? _kbPrevBoundsSize : SLCardFloatSize();
    CGRect target;
    if (_kbHasPrevFrame && _kbPrevVisualFrame.size.width > 10.0 && _kbPrevVisualFrame.size.height > 10.0) {
        CGSize s = [self slScreenSize];
        CGSize f = _kbPrevVisualFrame.size;
        CGFloat cx = MAX(f.width / 2.0, MIN(s.width - f.width / 2.0, CGRectGetMidX(_kbPrevVisualFrame)));
        CGFloat cy = MAX(f.height / 2.0, MIN(s.height - f.height / 2.0, CGRectGetMidY(_kbPrevVisualFrame)));
        target = CGRectMake(round(cx - f.width / 2.0), round(cy - f.height / 2.0), f.width, f.height);
    } else {
        target = [self floatFrame];
    }
    CGFloat scale = target.size.width / MAX(1.0, restoreBounds.width);
    SLLog(@"[window] 键盘真横屏 收起 ⇒ 浮窗缩回原浮卡 可视=%.0fx%.0f 槽=%ld",
          target.size.width, target.size.height, (long)_slot);
    [UIView animateWithDuration:0.34 delay:0
         usingSpringWithDamping:0.86 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        [self->_card setFocusRect:CGRectZero];
        self->_card.bounds = (CGRect){ CGPointZero, restoreBounds };
        [self->_card setNeedsLayout];
        [self->_card layoutIfNeeded];
        self->_card.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        self->_card.transform = CGAffineTransformMakeScale(scale, scale);
    } completion:^(BOOL finished) {
        if (seq != self->_keyboardSeq || !self->_open || self->_closing) return;
        self->_keyboardFullscreen = NO;
        self->_kbHasPrevFrame = NO;
        [SLWindow refreshWindowLevels];
        [self syncChromeFrame];
        SLLog(@"[window] 键盘过渡完成 ⇒ 真横屏浮卡恢复 可视=%.0fx%.0f 槽=%ld",
              target.size.width, target.size.height, (long)self->_slot);
    }];
}

/// v0.1.100：键盘弹出 ⇒ 居中浮卡丝滑铺满全屏；收起 ⇒ 缩回浮窗。
/// ① 仅浮卡态响应（悬挂/收纳态不进入键盘全屏；悬挂仍靠点一下回浮卡）；
/// ② 过渡期间保持操作件隐藏，到位后才恢复，避免把手/圆弧在旧位置提前弹出；
/// ③ 用同一组弹簧参数显式驱动 center/transform/圆角/阴影路径/画布裁切圆角，四条动画完全同步，
///    中途键盘反复收放也能从当前呈现值无缝续接。
/// v0.1.124：真横屏改为「浮窗整体放大（焦点裁切，只显示输入框+键盘）」，竖屏保持原全屏输入。
- (void)sl_animateKeyboardFullscreen:(BOOL)expand {
    BOOL wantLandscapeZoom = (SLDisplayRotationMode() != 0 && !_videoLandscape);
    if (expand) {
        if (_state != SLWindowStateFloat || _dockRestoreBlocking) {
            SLLog(@"[window] 键盘 忽略全屏（当前=%@%@） 槽=%ld",
                  SLWindowStateName(_state), _dockRestoreBlocking ? @" 恢复浮卡中" : @" 非浮卡", (long)_slot);
            return;
        }
        if (_keyboardFullscreen && _keyboardDesired) return;   // 已在全屏/正在展开
    } else {
        if (!_keyboardFullscreen || !_keyboardDesired) return; // 未展开或已在收起
    }
    [self sl_clearCollapseSnap];   // v0.1.159：新一次键盘过渡前清掉上一次收起的残留快照
    _kbReturning = NO;
    // v0.1.151：分屏中弹键盘 ⇒ 本窗先退出分屏（画布回规范整屏、卡片落回浮卡位），再走下面的
    //「铺满全屏输入」弹簧 —— 键盘是画在 App 自己画布里的 keyboard layer（_UIKeyboardLayerHostView），
    // 只有整屏画布才让它落在屏幕底部；分屏短画布下键盘会被压进卡片里（v0.1.150 日志 02:13:50）。
    // 让位期间另一窗保持原样（会被全屏输入卡整张盖住），键盘收起后下一轮 refresh 自动回分屏。
    // v0.1.157：弹键盘不用模糊 —— 起点/终点视觉矩形精确对齐，弹簧连续过渡
    BOOL kbReturnSplit = NO;
    CGRect kbFromSplit = CGRectZero;
    CGRect kbTargetSlot = CGRectZero;
    CGSize kbTargetCanvas = CGSizeZero;
    CGSize kbSnapContent = CGSizeZero;   // v0.1.160：收键盘等比快照的内容尺寸（全屏画布）
    BOOL kbMixedVideo = NO;              // v0.1.167：收键盘回混合态的横屏视频窗（画布保持 844x390，不改短画布）
    if (expand && _splitActive) {
        _splitActive = NO;
        _splitSlot = -1;
        // v0.1.162：不在这里清 _preSplitVisualValid —— 进分屏前的浮卡视觉框要保留到真正退出分屏，
        // 否则「分屏中弹键盘 → 收键盘回分屏 → 退出分屏」链路后 Float 分支拿不到视觉框，
        // _card.transform 残留分屏态 ⇒ 浮窗满宽 + 底部缺一块。
        sSLSplitApplied = NO;
        sSLSplitSuspended = YES;
        if (sSLSplitSeamView) sSLSplitSeamView.hidden = YES;
        // v0.1.166c：弹键盘回全屏画布同样不补 0.30s 重排踢（避免弹簧中段被尺寸扰动打断）
        if (_session) [_session setSplitCanvas:CGSizeZero kick:NO];
        kbFromSplit = _splitCardFrame;
        if (_card.layer.mask) _card.layer.mask = nil;
        _splitCardFrame = CGRectZero;
        SLLog(@"[split] 分屏中弹键盘 ⇒ 从当前槽位直接铺满全屏 槽=%ld", (long)_slot);
    }
    // v0.1.156/157：收起时画布先保持 390x844，弹簧用非等比变换精确落到原分屏槽位；
    // 到位后才换短画布并恢复等比（视觉矩形不变），彻底消除「先缩浮卡再跳回」与高度突变。
    if (!expand && sSLSplitSuspended && sSLSplitSession) {
        CGSize kbs = [self slScreenSize];
        SLWindow *kbPeer = [self sl_splitPeerWindow];
        if (kbPeer && SLSplitEnabledSetting() &&
            ([self sl_splitIsLandscape] != [kbPeer sl_splitIsLandscape])) {
            // v0.1.167：混合双窗 ⇒ 按混合几何取槽位；横屏视频窗保持 844x390 画布
            BOOL selfVideo = [self sl_splitIsLandscape];
            BOOL videoTop = !sSLSplitSwapped;
            CGRect vR = CGRectZero, bR = CGRectZero, sM = CGRectZero;
            SLSplitSolveMixedLayout(kbs, videoTop, 0.0, &vR, &bR, &sM);
            kbTargetSlot = selfVideo ? vR : bR;
            kbTargetCanvas = selfVideo ? SLVideoLandscapeCanvasSize()
                                       : SLSplitCanvasForSlot(kbTargetSlot, SLSceneCanvasSize());
            kbMixedVideo = selfVideo;
        } else {
            CGRect t = CGRectZero, b = CGRectZero, sm = CGRectZero;
            SLSplitSolveLayout(kbs, SLSplitCurrentRatio(), &t, &b, &sm);
            kbTargetSlot = (SLSplitPositionForWindowSlot(_slot) == 0) ? t : b;   // v0.1.166：交换上下后按位置取槽
            kbTargetCanvas = SLSplitCanvasForSlot(kbTargetSlot, SLSceneCanvasSize());
        }
        kbReturnSplit = YES;
        _kbReturning = YES;   // v0.1.166c：弹簧期间任何 republish 只更新已挂栈，不改卡片几何
        _splitCardFrame = kbTargetSlot;
        // v0.1.159：快照缩入（替代模糊遮瑕）—— 抓当前全屏内容快照，随卡片一起缩到槽位；
        // 底下真内容先隐，到位换短画布后淡出快照、淡入已正确重排的分屏内容（无压扁、无模糊残留）
        // v0.1.160：快照改为「等比缩入」—— 内容始终保持全屏宽高比（宽度对齐、顶部对齐、底部裁切），
        // 从全屏缩到扁宽的分屏槽位时不再被纵向压扁（旧版 scaleToFill 会把 390x844 压成 374x378）。
        kbSnapContent = _card.sceneContainer.bounds.size;
        UIView *snap = [self sl_makeAspectGhostAtFrame:[self visualCardFrame]
                                           contentSize:kbSnapContent
                                          cornerRadius:_card.layer.cornerRadius];
        if (snap) {
            snap.userInteractionEnabled = NO;
            [self.rootViewController.view addSubview:snap];
            _collapseSnap = snap;
            _card.sceneContainer.alpha = 0.0;
        }
        SLLog(@"[split] 键盘收起 ⇒ 快照缩入分屏槽位 槽=%ld 画布=%.0fx%.0f",
              (long)_slot, kbTargetCanvas.width, kbTargetCanvas.height);
        // v0.1.165：提前把远端 Scene 契约切回短屏（此刻真内容仍被不透明快照盖住、alpha=0）。
        // 旧版等 0.8s 弹簧到位才切，QQ 在 UIKeyboardWillHide 时按 390x844 排好后又被短屏推翻，
        // 产生收键盘那一闪 + 输入框落到槽位外。提前切换让 App 在弹簧收缩期间完成短屏重排。
        // v0.1.166c：提前切短屏契约不再补 0.30s 重排踢（kick:NO）—— 真机日志显示该踢恰落在弹簧中段
        // （≈起手后 0.30s + 0.10s），被不透明快照遮住仍会把卡片几何/变换改乱并在收尾前触发一次
        // `托管画布切换 ⇒ 卡片逻辑=281x608` 与 `分屏画布重排踢`；短屏 frame 本身已是真实尺寸变化，
        // App 会在弹簧期间自己重排，不需要额外扰动。
        _kbEarlyCanvasSwitch = YES;
        if (_session && !kbMixedVideo) [_session setSplitCanvas:kbTargetCanvas kick:NO];
        _kbEarlyCanvasSwitch = NO;
        SLLog(@"[split] 键盘收起 ⇒ 提前下发短屏契约 槽=%ld 画布=%.0fx%.0f",
              (long)_slot, kbTargetCanvas.width, kbTargetCanvas.height);
    }
    // 真横屏放大态：进入/退出都走专用过渡
    if (_kbLandscapeZoom || wantLandscapeZoom) {
        _kbReturning = NO;
        if (kbReturnSplit) [self sl_clearCollapseSnap];   // v0.1.159：不走弹簧 ⇒ 清掉刚设的收起快照
        [self sl_animateKeyboardLandscapeZoom:expand];
        return;
    }

    NSUInteger seq = ++_keyboardSeq;
    _keyboardDesired = expand;
    _autoDockPending = NO;
    _autoDockSeq++;

    // 1) 先抓当前呈现值：中途反向时从视觉当前帧续接，不会跳回起点
    CALayer *cardLayer = _card.layer;
    CALayer *cardPL = cardLayer.presentationLayer ?: cardLayer;
    CGPoint fromCenter = cardPL.position;
    CATransform3D fromTransform = cardPL.transform;
    CGFloat fromCardRadius = cardPL.cornerRadius;
    CGRect cardBounds = cardLayer.bounds;
    // v0.1.157：起点精确对齐分屏槽位矩形（非等比），避免清 mask 后先撑到 809pt 再弹
    if (!CGRectIsEmpty(kbFromSplit) && cardBounds.size.width > 1.0 && cardBounds.size.height > 1.0) {
        fromCenter = CGPointMake(CGRectGetMidX(kbFromSplit), CGRectGetMidY(kbFromSplit));
        fromTransform = CATransform3DMakeScale(kbFromSplit.size.width / cardBounds.size.width,
                                               kbFromSplit.size.height / cardBounds.size.height, 1.0);
    }
    CGPathRef fromShadow = SLCreateRoundedRectPath(cardBounds, fromCardRadius);
    UIView *clip = _card.sceneContainer;
    CALayer *clipLayer = clip.layer;
    CALayer *clipPL = clipLayer.presentationLayer ?: clipLayer;
    CGFloat fromClipRadius = clipPL.cornerRadius;
    [cardLayer removeAllAnimations];
    [clipLayer removeAllAnimations];

    // 2) 目标几何与圆角（v0.1.156：回到分屏槽位时用非等比变换保证视觉矩形精确一致）
    CGRect target = expand ? [self slScreenBounds]
                           : (kbReturnSplit ? kbTargetSlot : [self floatFrame]);
    CGFloat targetRadius = expand ? 0.0 : SLCardCornerRadius();
    CGPoint targetCenter = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
    CGFloat sx = (cardBounds.size.width > 0.0) ? target.size.width / cardBounds.size.width : 1.0;
    CGFloat sy = (cardBounds.size.height > 0.0) ? target.size.height / cardBounds.size.height : 1.0;
    CATransform3D targetTransform = CATransform3DMakeScale(sx, sy, 1.0);

    if (expand) {
        _keyboardFullscreen = YES;
        // v0.1.154：全屏输入窗压到另一扇之上并置 key —— 分屏里弹键盘时，下面那扇不能再挡住键盘
        [self activateWindowSlot];
        [self makeKeyAndVisible];
        [SLWindow refreshWindowLevels];
        [self syncChromeFrame];   // 立即隐藏把手/圆弧/收纳条/交互盾，放开宿主与键盘交互
    }
    SLLog(@"[window] 键盘 %@ ⇒ %@（弹簧过渡 刚度200 阻尼26） 槽=%ld",
          expand ? @"弹出" : @"收起", expand ? @"铺满全屏" : @"缩回浮窗", (long)_slot);

    // 3) 模型值直接落目标；SLCardLayer.setCornerRadius 同步更新画布圆角与 shadowPath
    _card.center = targetCenter;
    _card.transform = CGAffineTransformMakeScale(sx, sy);
    cardLayer.cornerRadius = targetRadius;
    CGFloat targetClipRadius = clipLayer.cornerRadius;
    CGPathRef toShadow = SLCreateRoundedRectPath(cardBounds, targetRadius);

    // 4) 同一组弹簧参数驱动所有属性（v0.1.101：比 150/22 稍快约 15%，仍保持顺滑收尾）
    CGFloat mass = 1.0, stiffness = 200.0, damping = 26.0;
    NSTimeInterval settle = 0.0;

    CASpringAnimation *posA = [CASpringAnimation animationWithKeyPath:@"position"];
    posA.mass = mass; posA.stiffness = stiffness; posA.damping = damping; posA.initialVelocity = 0.0;
    posA.fromValue = [NSValue valueWithCGPoint:fromCenter];
    posA.toValue = [NSValue valueWithCGPoint:targetCenter];
    posA.duration = posA.settlingDuration;
    settle = posA.duration;
    [cardLayer addAnimation:posA forKey:@"slKeyboardPosition"];

    CASpringAnimation *tfA = [CASpringAnimation animationWithKeyPath:@"transform"];
    tfA.mass = mass; tfA.stiffness = stiffness; tfA.damping = damping; tfA.initialVelocity = 0.0;
    tfA.fromValue = [NSValue valueWithCATransform3D:fromTransform];
    tfA.toValue = [NSValue valueWithCATransform3D:targetTransform];
    tfA.duration = tfA.settlingDuration;
    [cardLayer addAnimation:tfA forKey:@"slKeyboardTransform"];

    CASpringAnimation *radA = [CASpringAnimation animationWithKeyPath:@"cornerRadius"];
    radA.mass = mass; radA.stiffness = stiffness; radA.damping = damping; radA.initialVelocity = 0.0;
    radA.fromValue = @(fromCardRadius);
    radA.toValue = @(targetRadius);
    radA.duration = radA.settlingDuration;
    [cardLayer addAnimation:radA forKey:@"slKeyboardCorner"];

    CASpringAnimation *shA = [CASpringAnimation animationWithKeyPath:@"shadowPath"];
    shA.mass = mass; shA.stiffness = stiffness; shA.damping = damping; shA.initialVelocity = 0.0;
    shA.fromValue = (__bridge id)fromShadow;
    shA.toValue = (__bridge id)toShadow;
    shA.duration = shA.settlingDuration;
    [cardLayer addAnimation:shA forKey:@"slKeyboardShadow"];
    CGPathRelease(fromShadow);
    CGPathRelease(toShadow);

    CASpringAnimation *clipA = [CASpringAnimation animationWithKeyPath:@"cornerRadius"];
    clipA.mass = mass; clipA.stiffness = stiffness; clipA.damping = damping; clipA.initialVelocity = 0.0;
    clipA.fromValue = @(fromClipRadius);
    clipA.toValue = @(targetClipRadius);
    clipA.duration = clipA.settlingDuration;
    [clipLayer addAnimation:clipA forKey:@"slKeyboardClipCorner"];

    // v0.1.159：快照随卡片同节奏缩入槽位（真卡弹簧在快照下层，快照到位后淡出露出正确内容）
    // v0.1.160：改等比缩入 —— 同步重排内部等比内容，缩到扁宽槽位时不压扁
    if (kbReturnSplit && _collapseSnap) {
        UIView *csnap = _collapseSnap;
        CGSize snapContent = kbSnapContent;
        [UIView animateWithDuration:MAX(0.05, settle) delay:0.0
             usingSpringWithDamping:0.90 initialSpringVelocity:0.0
                            options:(UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction)
                         animations:^{
            SL_SetAspectGhost(csnap, kbTargetSlot, snapContent, SLCardCornerRadius());
        }
                         completion:nil];
    }

    // 5) 到位后的收尾：收起时此刻才恢复操作件（把手出现在最终浮卡位置）
    __weak SLWindow *weakSelf = self;
    NSTimeInterval wait = MAX(0.05, settle + 0.02);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLWindow *ss = weakSelf;
        if (!ss || seq != ss->_keyboardSeq || !ss->_open || ss->_closing) return;
        if (!expand) {
            ss->_kbReturning = NO;   // v0.1.166c：弹簧已到位，收尾换短画布起走正常 republish 路径
            ss->_keyboardFullscreen = NO;
            [SLWindow refreshWindowLevels];   // v0.1.154：退出全屏输入 ⇒ 恢复按活跃槽分层的常态
            if (kbReturnSplit) {
                // v0.1.162：先换短画布 + 通知宿主重排（真内容仍被快照盖住、alpha 保持 0），
                // 等宿主完成重排后再淡出快照、淡入真内容 —— 否则真内容会在「全屏旧内容被硬塞进
                // 短画布」的错误帧上开始淡入，产生收键盘那一下「闪」。
                ss->_splitActive = YES;
                if (kbMixedVideo) {
                    BOOL selfLand = [ss sl_splitIsLandscape];
                    BOOL videoTop = !sSLSplitSwapped;
                    ss->_splitSlot = (selfLand == videoTop) ? 0 : 1;   // v0.1.167：混合态按视频/大卡位置
                } else {
                    ss->_splitSlot = SLSplitPositionForWindowSlot(ss->_slot);   // v0.1.166：按交换后的上/下位置
                }
                ss->_splitCardFrame = kbTargetSlot;
                [ss->_card sl_setCanvasSize:kbTargetCanvas];
                ss->_card.bounds = (CGRect){ CGPointZero, kbTargetCanvas };
                ss->_mountedSceneStack.frame = (CGRect){ CGPointZero, kbTargetCanvas };
                [ss->_card setNeedsLayout];
                [ss->_card layoutIfNeeded];
                if (ss->_session && !kbMixedVideo) [ss->_session setSplitCanvas:kbTargetCanvas kick:NO];
                [ss applyCardVisualFrame:kbTargetSlot];

                UIView *csnap = ss->_collapseSnap;
                ss->_collapseSnap = nil;
                // 有快照才需要交接淡入；无快照（极端抓取失败）真内容一直可见，直接完成
                if (csnap) {
                    __weak SLWindow *w2 = weakSelf;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        SLWindow *s3 = w2;
                        if (!s3 || seq != s3->_keyboardSeq || !s3->_open || s3->_closing) {
                            [csnap removeFromSuperview];
                            return;
                        }
                        // v0.1.163：旧版「快照 1→0 + 真内容 0→1」交叉淡入 = 收键盘那一下「闪」的主因：
                        // 快照是 390x844 全屏内容等比缩入（顶部对齐），真内容是短屏重排后的布局，
                        // 两套不同画面交叉溶解，且 alpha 曲线相乘会先暗一帧再亮回来。
                        // 改为单层渐显：真内容始终不透明地藏在黑底不透明快照之下，只平缓淡出快照，
                        // 视觉上就是「缩到槽位的画面自然溶出成重排后的内容」，无暗帧、无内容拍跳。
                        s3->_card.sceneContainer.alpha = 1.0;
                        SLLog(@"[window] 键盘交接 单层渐显 ⇒ 快照淡出 槽=%ld", (long)s3->_slot);
                        [UIView animateWithDuration:0.26 delay:0.0 options:UIViewAnimationOptionCurveEaseInOut
                                         animations:^{ csnap.alpha = 0.0; }
                                         completion:^(BOOL finished){ (void)finished; [csnap removeFromSuperview]; }];
                    });
                }
                SLLog(@"[window] 键盘过渡完成 ⇒ 分屏槽位 可视=%.0fx%.0f 槽=%ld",
                      kbTargetSlot.size.width, kbTargetSlot.size.height, (long)ss->_slot);
            } else {
                [ss syncChromeFrame];
                SLLog(@"[window] 键盘过渡完成 ⇒ 居中浮卡 可视=%.0fx%.0f 槽=%ld",
                      target.size.width, target.size.height, (long)ss->_slot);
            }
        } else {
            [ss syncChromeFrame];
            SLLog(@"[window] 键盘过渡完成 ⇒ 全屏输入 可视=%.0fx%.0f 槽=%ld",
                  target.size.width, target.size.height, (long)ss->_slot);
        }
    });
}

#pragma mark - v0.1.102 竖屏浮窗 ⇒ 视频全屏自动横屏浮窗（系统方向不变）

/// 托管 App 自己上报方向变化时回调（优酷点全屏播放 ⇒ 横屏）
- (void)sceneHost:(id)host
 didObserveHostedOrientation:(UIInterfaceOrientation)orientation
                bundleId:(NSString *)bundleId
               generation:(NSUInteger)generation {
    (void)generation;
    if (![self slAcceptSession:host bundleId:bundleId]) return;
    if (!SLVideoLandscapeEnabled()) return;
    BOOL landscape = UIInterfaceOrientationIsLandscape(orientation);
    SLLog(@"[window] 托管 App 方向上报 横=%@ orientation=%ld ⇒ %@ 槽=%ld",
          landscape ? @"是" : @"否", (long)orientation,
          landscape ? @"浮窗转横屏" : @"浮窗回竖屏", (long)_slot);
    [self sl_setVideoLandscape:landscape orientation:orientation];
}

/// v0.1.136：手动「画面转 90°」兜底 —— App 没跟着转横屏（浮窗横、内容竖）时，
/// 用户点一下把画面整体转 90°（原样 ⇒ 顺时针 ⇒ 逆时针 ⇒ 原样）。不自动触发，避免误转正常 App。
- (void)sl_rotateCanvasTapped {
    if (!_videoLandscape || !_session) return;
    // v0.1.139：本方法有两条调用路（全局控制通道 + 按钮 target-action），一次点击会连着来两次，
    // 之前会走两档（原样→顺时针→逆时针）并写盘两次。0.30s 冷却，只认第一条。
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (_lastRotateTapTime > 0 && now - _lastRotateTapTime < 0.30) {
        if (_rotateTapLogCount < 8) {
            _rotateTapLogCount++;
            SLLog(@"[window] 旋转按钮重复触发 丢弃（间隔 %.0fms < 300ms） 槽=%ld",
                  (now - _lastRotateTapTime) * 1000.0, (long)_slot);
        }
        return;
    }
    _lastRotateTapTime = now;
    NSInteger mode = [_session cycleHostedCanvasRotation];
    NSString *title = (mode == 0) ? @"画面转90°" : ((mode > 0) ? @"画面↻90°" : @"画面↺90°");
    [_rotateCanvasButton setTitle:title forState:UIControlStateNormal];
    SLLog(@"[window] 手动画面旋转按钮 ⇒ %@（0=原样 1=顺时针 -1=逆时针） 槽=%ld", title, (long)_slot);
}

/// 切换横屏/竖屏浮窗：只改托管 scene 的方向契约与 Slip 卡片几何，系统仍竖屏。
- (void)sl_setVideoLandscape:(BOOL)enable orientation:(UIInterfaceOrientation)orientation {
    if (enable && !SLVideoLandscapeEnabled()) return;
    if (!_open || _closing) return;
    if (enable && (_state != SLWindowStateFloat || _keyboardFullscreen || _dockRestoreBlocking)) {
        SLLog(@"[window] 视频横屏 忽略（当前=%@%@） 槽=%ld", SLWindowStateName(_state),
              _keyboardFullscreen ? @" 键盘全屏" : @"", (long)_slot);
        return;
    }
    if (!enable && !_videoLandscape) return;
    if (enable && _videoLandscape && orientation == _videoLandscapeOrientation) return;

    // v0.1.167：混合双窗 —— 分屏会话中另一扇开着时，本窗转横屏不退分屏，直接按混合布局落位（视频卡 374×173）；
    // 视频窗退出横屏则回等分分屏。托管画布仍由 setHostedLandscape 切 844×390 / 390×844。
    SLWindow *peer = [self sl_splitPeerWindow];
    if (peer && _splitActive && sSLSplitSession && SLSplitEnabledSetting()) {
        _videoLandscapeSeq++;
        if (enable) {
            _videoLandscapeOrientation = orientation;
            _autoDockPending = NO;
            _autoDockSeq++;
            _videoLandscape = YES;
            _videoChromeHidden = NO;
            [_rotateCanvasButton setTitle:@"画面转90°" forState:UIControlStateNormal];
            [self syncChromeFrame];
            [_session setHostedLandscape:YES orientation:orientation];
            SLLog(@"[split] 混合双窗 ⇒ 横屏视频窗进入分屏（视频卡 374x173） 方向=%ld 槽=%ld",
                  (long)orientation, (long)_slot);
            [SLWindow sl_refreshSplitLayout:YES];
        } else {
            _videoLandscape = NO;
            _videoLandscapeOrientation = UIInterfaceOrientationPortrait;
            _videoChromeHidden = NO;
            [_rotateCanvasButton setTitle:@"画面转90°" forState:UIControlStateNormal];
            [self syncChromeFrame];
            [_session setHostedLandscape:NO orientation:UIInterfaceOrientationPortrait];
            SLLog(@"[split] 混合双窗 ⇒ 视频窗退出横屏，回等分分屏 槽=%ld", (long)_slot);
            [SLWindow sl_refreshSplitLayout:NO];
        }
        return;
    }

    NSUInteger seq = ++_videoLandscapeSeq;
    // v0.1.151：分屏画布先交还（回规范整屏 + 浮卡 bounds），横屏宽条动画才能按自己的画布算几何
    if (enable && _splitActive) {
        _splitActive = NO;
        _splitSlot = -1;
        _preSplitVisualValid = NO;
        if (_session) [_session setSplitCanvas:CGSizeZero];
        [self applyCardVisualFrame:[self floatFrame]];
        SLLog(@"[split] 视频横屏接管 ⇒ 本窗退出分屏画布 槽=%ld", (long)_slot);
    }
    // v0.1.136：每次横竖切换都把「画面转 90°」按钮标题复位（切换后画面回到原样）
    [_rotateCanvasButton setTitle:@"画面转90°" forState:UIControlStateNormal];
    _videoLandscapeOrientation = orientation;
    _autoDockPending = NO;
    _autoDockSeq++;
    // v0.1.103 连续几何弹簧：切托管画布会让 _card.bounds / transform 语义瞬间变化，
    // 必须先在旧坐标系里抓当前视觉中心与尺寸，动画再用「新 bounds 下的非等比 scale」续接，
    // 否则卡片会先整张跳到 844x390 再弹回 367x170（收起时先缩成极小再涨回）。
    CGRect before = [self visualCardFrame];
    _videoFromCenter = CGPointMake(CGRectGetMidX(before), CGRectGetMidY(before));
    _videoFromVisualSize = before.size;
    _videoFromLogicalSize = _card.bounds.size;
    _videoChromeHidden = YES;
    [self syncChromeFrame];
    _videoLandscape = enable;
    [_session setHostedLandscape:enable orientation:orientation];
    // v0.1.137：套用「记住的旋转校准」后，按钮标题跟着显示当前档位
    NSInteger rememberedRot = enable ? [_session canvasRotation] : 0;
    NSString *rotTitle = (rememberedRot == 0) ? @"画面转90°"
                        : ((rememberedRot > 0) ? @"画面↻90°" : @"画面↺90°");
    [_rotateCanvasButton setTitle:rotTitle forState:UIControlStateNormal];
    if (enable && rememberedRot != 0) {
        SLLog(@"[window] 套用记住的旋转 = %ld ⇒ %@ 槽=%ld", (long)rememberedRot, rotTitle, (long)_slot);
    }
    [self sl_animateVideoLandscape:enable seq:seq];
}

/// v0.1.103~105 连续几何弹簧（刚度200 阻尼26）：与 v0.1.101 键盘全屏同款，
/// 同步驱动 position / transform / 圆角 / 阴影 / 裁切圆角；不含 CATransition（v0.1.105 移除）。
- (void)sl_animateVideoLandscape:(BOOL)expand seq:(NSUInteger)seq {
    CALayer *cardLayer = _card.layer;
    CALayer *cardPL = cardLayer.presentationLayer ?: cardLayer;
    CGPoint fromCenter = _videoFromCenter;
    CGSize fromVisual = _videoFromVisualSize;
    CGFloat fromCardRadius = cardPL.cornerRadius;
    CGRect cardBounds = cardLayer.bounds;
    CGFloat fromSX = (cardBounds.size.width > 0.0) ? fromVisual.width / cardBounds.size.width : 1.0;
    CGFloat fromSY = (cardBounds.size.height > 0.0) ? fromVisual.height / cardBounds.size.height : 1.0;
    CGFloat oldScaleX = (_videoFromLogicalSize.width > 0.0) ? fromVisual.width / _videoFromLogicalSize.width : 1.0;
    CGFloat fromRadius = (fromSX > 0.01) ? fromCardRadius * oldScaleX / fromSX : fromCardRadius;
    CATransform3D fromTransform = CATransform3DMakeScale(fromSX, fromSY, 1.0);
    CGPathRef fromShadow = SLCreateRoundedRectPath((CGRect){ CGPointZero, fromVisual }, fromCardRadius);
    UIView *clip = _card.sceneContainer;
    CALayer *clipLayer = clip.layer;
    CALayer *clipPL = clipLayer.presentationLayer ?: clipLayer;
    CGFloat fromClipRadius = clipPL.cornerRadius;
    [cardLayer removeAllAnimations];
    [clipLayer removeAnimationForKey:@"slVideoLandscapeClipCorner"];
    [clipLayer removeAnimationForKey:@"slKeyboardClipCorner"];

    CGRect target;
    if (expand) {
        CGSize cs = SLVideoLandscapeCardSize();
        CGSize sz = [self slScreenSize];
        target = CGRectMake(round((sz.width - cs.width) / 2.0), round((sz.height - cs.height) / 2.0),
                            cs.width, cs.height);
    } else {
        target = [self floatFrame];
    }
    CGFloat targetRadius = SLCardCornerRadius();
    CGPoint targetCenter = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
    CGFloat toSX = cardBounds.size.width > 0.0 ? target.size.width / cardBounds.size.width : 1.0;
    CGFloat toSY = cardBounds.size.height > 0.0 ? target.size.height / cardBounds.size.height : 1.0;
    CATransform3D targetTransform = CATransform3DMakeScale(toSX, toSY, 1.0);

    [self syncChromeFrame];
    SLLog(@"[window] 视频横屏 %@ ⇒ %.0fx%.0f 方向=%ld（连续几何弹簧 刚度200 阻尼26） 槽=%ld",
          expand ? @"展开" : @"收起", target.size.width, target.size.height,
          (long)_videoLandscapeOrientation, (long)_slot);

    _card.center = targetCenter;
    _card.transform = CGAffineTransformMakeScale(toSX, toSY);
    cardLayer.cornerRadius = targetRadius;
    CGPathRef toShadow = SLCreateRoundedRectPath(cardBounds, targetRadius);
    CGFloat targetClipRadius = clipLayer.cornerRadius;

    CGFloat mass = 1.0, stiffness = 200.0, damping = 26.0;
    NSTimeInterval settle = 0.0;
    CASpringAnimation *posA = [CASpringAnimation animationWithKeyPath:@"position"];
    posA.mass = mass; posA.stiffness = stiffness; posA.damping = damping; posA.initialVelocity = 0.0;
    posA.fromValue = [NSValue valueWithCGPoint:fromCenter];
    posA.toValue = [NSValue valueWithCGPoint:targetCenter];
    posA.duration = posA.settlingDuration;
    settle = posA.duration;
    [cardLayer addAnimation:posA forKey:@"slVideoLandscapePosition"];

    CASpringAnimation *tfA = [CASpringAnimation animationWithKeyPath:@"transform"];
    tfA.mass = mass; tfA.stiffness = stiffness; tfA.damping = damping; tfA.initialVelocity = 0.0;
    tfA.fromValue = [NSValue valueWithCATransform3D:fromTransform];
    tfA.toValue = [NSValue valueWithCATransform3D:targetTransform];
    tfA.duration = tfA.settlingDuration;
    [cardLayer addAnimation:tfA forKey:@"slVideoLandscapeTransform"];

    CASpringAnimation *radA = [CASpringAnimation animationWithKeyPath:@"cornerRadius"];
    radA.mass = mass; radA.stiffness = stiffness; radA.damping = damping; radA.initialVelocity = 0.0;
    radA.fromValue = @(fromRadius);
    radA.toValue = @(targetRadius);
    radA.duration = radA.settlingDuration;
    [cardLayer addAnimation:radA forKey:@"slVideoLandscapeCorner"];

    CASpringAnimation *shA = [CASpringAnimation animationWithKeyPath:@"shadowPath"];
    shA.mass = mass; shA.stiffness = stiffness; shA.damping = damping; shA.initialVelocity = 0.0;
    shA.fromValue = (__bridge id)fromShadow;
    shA.toValue = (__bridge id)toShadow;
    shA.duration = shA.settlingDuration;
    [cardLayer addAnimation:shA forKey:@"slVideoLandscapeShadow"];
    CGPathRelease(fromShadow);
    CGPathRelease(toShadow);

    CASpringAnimation *clipA = [CASpringAnimation animationWithKeyPath:@"cornerRadius"];
    clipA.mass = mass; clipA.stiffness = stiffness; clipA.damping = damping; clipA.initialVelocity = 0.0;
    clipA.fromValue = @(fromClipRadius);
    clipA.toValue = @(targetClipRadius);
    clipA.duration = clipA.settlingDuration;
    [clipLayer addAnimation:clipA forKey:@"slVideoLandscapeClipCorner"];

    __weak SLWindow *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.05, settle + 0.02) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLWindow *ss = weakSelf;
        if (!ss || seq != ss->_videoLandscapeSeq || !ss->_open || ss->_closing) return;
        ss->_videoChromeHidden = NO;   // v0.1.103：弹簧收尾后才允许把手/圆弧出现
        [ss syncChromeFrame];
        SLLog(@"[window] 视频横屏过渡完成 ⇒ %@ 可视=%.0fx%.0f 槽=%ld",
              expand ? @"横屏宽条" : @"竖屏浮卡", target.size.width, target.size.height, (long)ss->_slot);
    });
}

- (void)sceneHost:(id)host
 didPublishSceneStack:(UIView *)stack
      keyboardStack:(UIView *)keyboardStack
           bundleId:(NSString *)bundleId
         generation:(NSUInteger)generation {
    if (![self slAcceptSession:host bundleId:bundleId]) return;   // v0.1.35 D4 / v0.1.62
    UIView *container = _card.sceneContainer;
    // v0.1.102：托管画布横竖切换时同步卡片逻辑 bounds（390x844 ⇄ 844x390），
    // 让 SLCardView.layoutCanvas 保持等比缩放，不拉伸视频画面。
    CGSize stackSize = stack.bounds.size;
    CGSize containerSize = [_card canvasSize];
    CGSize canvasNow = containerSize;
    if (_kbEarlyCanvasSwitch || _kbReturning) {
        // v0.1.165：收键盘起手提前下发短屏契约触发的同步 republish —— 只更新已挂栈，
        // 绝不动 _card.bounds/_canvasSize（弹簧 from/to 已按 390x844 算好，改动会错位）
        // v0.1.166c：收键盘回分屏的弹簧过渡全程（`_kbReturning`）同样只更新已挂栈，不改卡片几何
        if (stack != _mountedSceneStack || stack.superview != container) {
            [_mountedSceneStack removeFromSuperview];
            [_mountedKeyboardStack removeFromSuperview];
            _mountedSceneStack = nil;
            _mountedKeyboardStack = nil;
            stack.frame = (CGRect){ CGPointZero, canvasNow };
            stack.autoresizingMask = UIViewAutoresizingNone;
            [container addSubview:stack];
            _mountedSceneStack = stack;
            _card.sceneContainer.alpha = 0.0;   // 仍藏在快照下
        }
        _keyboardSeen = (keyboardStack != nil);
        return;
    }
    if (_splitActive && stackSize.width > 1.0 && stackSize.height > 1.0) {
        // v0.1.151：分屏自适应画布 —— 画布就是槽位等比尺寸，卡片逻辑 bounds 直接等于画布（1:1），
        // 再整体等比缩到槽位；App 已经按这个短屏视口重排，卡片铺满槽位宽度。
        // v0.1.167：混合双窗里的横屏视频窗（画布 844×390）不走短画布同步 —— 卡片逻辑 bounds 直接跟画布，
        // 视觉落位由 sl_refreshSplitLayout 按混合槽位给（进入/退出横屏时调用方紧跟 refresh）。
        // 判据用 _videoLandscape（用户转横屏的视频态），不能用「画布宽>高」——等分分屏上半屏短画布 390x346 宽本就 > 高，会被误判成横屏。
        if (_videoLandscape) {
            if (fabs(stackSize.width - containerSize.width) > 0.5 ||
                fabs(stackSize.height - containerSize.height) > 0.5) {
                [_card sl_setCanvasSize:stackSize];
                canvasNow = stackSize;
                [UIView performWithoutAnimation:^{
                    _card.bounds = (CGRect){ CGPointZero, stackSize };
                    stack.frame = (CGRect){ CGPointZero, stackSize };
                    [_card setNeedsLayout];
                    [_card layoutIfNeeded];
                }];
                SLLog(@"[split] 混合横屏画布同步 ⇒ 画布=%.0fx%.0f 槽=%ld",
                      stackSize.width, stackSize.height, (long)_slot);
            }
        } else if (fabs(stackSize.width - containerSize.width) > 0.5 ||
                   fabs(stackSize.height - containerSize.height) > 0.5) {
            [_card sl_setCanvasSize:stackSize];
            canvasNow = stackSize;
            [UIView performWithoutAnimation:^{
                _card.bounds = (CGRect){ CGPointZero, stackSize };
                stack.frame = (CGRect){ CGPointZero, stackSize };
                [_card setNeedsLayout];
                [_card layoutIfNeeded];
            }];
            // v0.1.156：键盘出现时画布会临时变 390x844 —— 用 cover+mask 把视觉矩形锁在原分屏槽位，
            // 避免等比按宽度缩放把卡片瞬间撑到 ~809pt 高（v0.1.155「弹键盘变形/闪烁」根因）
            if (!CGRectIsEmpty(_splitCardFrame)) [self applyCardVisualFrameStretch:_splitCardFrame];
            SLLog(@"[split] 分屏画布同步 ⇒ 画布=%.0fx%.0f 卡=%.0fx%.0f 槽=%ld",
                  stackSize.width, stackSize.height,
                  _splitCardFrame.size.width, _splitCardFrame.size.height, (long)_slot);
        }
    } else if (fabs(stackSize.width - containerSize.width) > 0.5 ||
               fabs(stackSize.height - containerSize.height) > 0.5) {
        BOOL landscape = stackSize.width > stackSize.height;
        // v0.1.157：关一扇后存活窗画布切整屏时，保持整屏逻辑 bounds 并锁住当前分屏视觉矩形
        BOOL expandToFull = _splitExpandToFullscreen && !_closing && !CGRectIsEmpty(_splitCardFrame);
        CGSize cardBounds = expandToFull ? stackSize
                          : (landscape ? SLVideoLandscapeCanvasSize() : SLCardFloatSize());
        [_card sl_setCanvasSize:stackSize];
        canvasNow = stackSize;
        [UIView performWithoutAnimation:^{
            if (!_kbLandscapeZoom) _card.bounds = (CGRect){ CGPointZero, cardBounds };
            [_card setNeedsLayout];
            [_card layoutIfNeeded];
        }];
        if (expandToFull) {
            // v0.1.157：画布已切整屏 —— 先把视觉矩形锁回原槽位（无跳变），再从槽位弹簧铺满全屏
            [self applyCardVisualFrameStretch:_splitCardFrame];
            _splitExpandToFullscreen = NO;
            _splitExpandSeq++;
            _splitCardFrame = CGRectZero;
            if (_card.layer.mask) _card.layer.mask = nil;
            [self animateCardToFrame:[self slScreenBounds] state:SLWindowStateFloat];
            SLLog(@"[split] 画布已切整屏 ⇒ 从原槽位丝滑铺满全屏 槽=%ld", (long)_slot);
        }
        SLLog(@"[window] 托管画布切换 ⇒ %.0fx%.0f 卡片逻辑=%.0fx%.0f 槽=%ld",
              stackSize.width, stackSize.height, cardBounds.width, cardBounds.height, (long)_slot);
    }
    // v0.1.8：主机层发布同一个 stack 指针时（仅键盘层变化）不摘主画面，只换键盘层。
    BOOL mainChanged = (stack != _mountedSceneStack || stack.superview != container);
    if (mainChanged) {
        [_mountedSceneStack removeFromSuperview];
        [_mountedKeyboardStack removeFromSuperview];
        _mountedSceneStack = nil;
        _mountedKeyboardStack = nil;
        // 画布保持整屏逻辑尺寸（390x844），由 SLCardView 统一等比缩放到卡片；不再把 stack 压进卡片 bounds。
        stack.frame = (CGRect){ CGPointZero, canvasNow };
        stack.autoresizingMask = UIViewAutoresizingNone;
        [container addSubview:stack];
        _mountedSceneStack = stack;
        // v0.1.127 ④：内容装入 ⇒ 画布轻淡入 0.20s，消除空卡「正在打开…」到内容的突兀切换
        // v0.1.184：live-cover 盖屏期间绝不淡入 —— alpha 0 会让整屏黑一下再淡入（「缩小前闪一下」的真凶之一），
        // 盖屏要的是同一画面无缝继续，内容装好直接亮出。
        if (_liveCoverFlow) {
            // v0.1.185：真内容已装上 ⇒ 撤掉快照占位换真内容（栈在快照之上，先撤更干净）
            if (_liveCoverSnap) {
                [_liveCoverSnap removeFromSuperview];
                _liveCoverSnap = nil;
            }
            _card.sceneContainer.alpha = 1.0;
            SLLog(@"[window] live-cover 内容直出（跳过淡入防闪黑） 槽=%ld", (long)_slot);
        } else {
            _card.sceneContainer.alpha = 0.0;
            [UIView animateWithDuration:0.20 delay:0.0
                                  options:(UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction)
                             animations:^{
                _card.sceneContainer.alpha = 1.0;
            } completion:nil];
            SLLog(@"[window] 内容淡入 槽=%ld", (long)_slot);
        }
    }
    // v0.1.163：跨分屏/键盘/交还全屏路径的最终兜底 —— 主栈复用（mainChanged=NO）时
    // 不走上面的 stack.frame 赋值，若历史路径把 stack 压成短画布(390xH)，浮窗底部就会缺一块。
    // 无论是否新装入，只要已挂主栈尺寸与当前画布不一致就拉回，保证内容铺满整张卡。
    if (_mountedSceneStack && canvasNow.width > 1.0 && canvasNow.height > 1.0) {
        CGRect want = (CGRect){ CGPointZero, canvasNow };
        if (fabs(_mountedSceneStack.frame.size.width - canvasNow.width) > 0.5 ||
            fabs(_mountedSceneStack.frame.size.height - canvasNow.height) > 0.5 ||
            fabs(_mountedSceneStack.frame.origin.x) > 0.5 || fabs(_mountedSceneStack.frame.origin.y) > 0.5) {
            [UIView performWithoutAnimation:^{
                _mountedSceneStack.frame = want;
                [self->_card setNeedsLayout];
                [self->_card layoutIfNeeded];
            }];
            static NSUInteger sSLStackFixLogCount = 0;
            if (sSLStackFixLogCount < 20) {
                sSLStackFixLogCount++;
                SLLog(@"[window] 画布栈复位 ⇒ %.0fx%.0f 槽=%ld", canvasNow.width, canvasNow.height, (long)_slot);
            }
        }
    }
    if (keyboardStack != _mountedKeyboardStack || (keyboardStack && keyboardStack.superview != container)) {
        [_mountedKeyboardStack removeFromSuperview];
        _mountedKeyboardStack = nil;
        if (keyboardStack) {
            keyboardStack.frame = (CGRect){ CGPointZero, canvasNow };
            keyboardStack.autoresizingMask = UIViewAutoresizingNone;
            [container addSubview:keyboardStack];
            _mountedKeyboardStack = keyboardStack;
        }
    }
    // v0.1.100：键盘层变化只在「变化」时处理一次；仅浮卡态铺满全屏输入，
    // 悬挂/收纳态保持原样（悬挂仍是点一下回浮卡）。
    // v0.1.124：真横屏改走「浮窗整体放大」（sl_animateKeyboardFullscreen 内分流）。
    BOOL kbNow = (keyboardStack != nil);
    if (kbNow != _keyboardSeen && _open && !_closing) {
        _keyboardSeen = kbNow;
        if (kbNow) {
            if (_state == SLWindowStateFloat && !_dockRestoreBlocking) {
                [self sl_animateKeyboardFullscreen:YES];
            } else {
                SLLog(@"[window] 键盘弹出 当前=%@ ⇒ 不进入键盘输入放大（悬挂点一下回浮卡即可） 槽=%ld",
                      SLWindowStateName(_state), (long)_slot);
            }
        } else if (_keyboardFullscreen) {
            [self sl_animateKeyboardFullscreen:NO];
        }
    }
    if (_kbLandscapeZoom) {
        // v0.1.124：放大态下键盘栈重建/画布更新 ⇒ 重新套用焦点裁切布局
        [_card setNeedsLayout];
        [_card layoutIfNeeded];
    }
    [_card setLoading:NO];
    if (!_loggedContentScale) {
        _loggedContentScale = YES;
        CGRect cf = [self visualCardFrame];
        CGSize canvas = canvasNow;
        SLLog(@"[window] 内容缩放 画布=%.0fx%.0f → 卡片=%.0fx%.0f 比例=%.3f 槽=%ld",
              canvas.width, canvas.height, cf.size.width, cf.size.height,
              cf.size.width / MAX(1.0, canvas.width), (long)_slot);
        [self scheduleAutoDockIfPending];
        // v0.1.183：live-cover ⇒ 缩只由 reveal 的落位定时器触发（这里幂等重入 reveal 即可，
        // 二次首帧绝不能提前缩 —— 那会在退桌面落位前把盖子缩走）。其余路径直接开始缩。
        if (_liveCoverFlow) {
            [self sl_liveCoverRevealIfNeeded];
        } else {
            [self sl_startPendingFullscreenShrinkIfNeeded];   // v0.1.178：首帧就绪 ⇒ 整屏缩成小窗开始
        }
    }
    SLLog(@"[window] 已装入 sceneStack gen=%lu 主栈=%@ 键盘=%@ 槽=%ld", (unsigned long)generation,
          mainChanged ? @"重挂" : @"复用", keyboardStack ? @"有" : @"无", (long)_slot);
}

- (void)sceneHost:(id)host
     didFailBundleId:(NSString *)bundleId
              reason:(NSString *)reason
          generation:(NSUInteger)generation {
    if (![self slAcceptSession:host bundleId:bundleId]) return;   // v0.1.35 D4 / v0.1.62
    SLLog(@"[window] 托管失败 %@ 槽=%ld", reason, (long)_slot);
    [self close];
}

#pragma mark - v0.1.150 双窗上下分屏（V1：对半上下 + 接缝把手拖比例）

/// v0.1.167：本窗当前是否处于「横屏窗」形态 —— 只认 _videoLandscape（用户转横屏的视频态）。
/// 不能用「画布宽>高」当判据：等分分屏上半屏短画布（390x346 等）宽本就大于高，会被误判成横屏，
/// 导致两竖窗被当成「一横一竖」误进混合双窗（v0.1.167 真机日志 02:47:36.691）。
- (BOOL)sl_splitIsLandscape {
    return _videoLandscape;
}

/// v0.1.167：另一扇已打开窗口（用于混合双窗判定：一横一竖）
- (SLWindow *)sl_splitPeerWindow {
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [SLWindow windowForSlot:slot];
        if (w && w != self && w->_open && !w->_closing) return w;
    }
    return nil;
}

/// 按「设置开关 + 上滑停顿发起的会话/占位 + 已开窗数 + 是否让位」重算分屏布局。
///  · v0.1.152：分屏只由「全屏 App 上滑停顿」发起（`openFullscreenAppAsSplit:` ⇒ `sSLSplitSession`），
///    不再靠两扇悬挂窗自动触发；占位期间（只开了上半屏那扇）下方弹 App 选择面板；
///  · 会话中正好两扇窗开着 且 没有窗处于横屏宽条/键盘全屏/横竖过渡 ⇒ 按比例求解上下两槽落位；
///  · 让位（横屏宽条/键盘全屏）⇒ 只藏接缝、不还原几何（几何交给它们），恢复后再落位；
///  · 其它（关开关 / 关掉一扇 / 会话结束）⇒ 退出分屏，把窗还原成进分屏前的形态与几何。
+ (void)sl_refreshSplitLayout:(BOOL)animated {
    BOOL settingOn = SLSplitEnabledSetting();
    SLWindow *w0 = nil, *w1 = nil;
    NSInteger openCount = 0;
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w || !w->_open || w->_closing) continue;
        openCount++;
        if (!w0) w0 = w;
        else if (!w1) w1 = w;
    }
    if (!settingOn) {
        // 关开关 ⇒ 会话与占位一起收掉（选择面板也收起）；先清占位再收面板，
        // 免得面板 teardown 的取消回调把窗也关了（关开关只退出分屏，窗留着）
        BOOL wasPending = sSLSplitPending;
        sSLSplitPending = NO;
        sSLSplitPendingSlot = -1;
        sSLSplitPendingApplied = NO;
        sSLSplitSession = NO;
        sSLSplitCloseIntent = 0;
        if (wasPending) [[SLAppPicker shared] hide];
    }
    if (sSLSplitPending) {
        SLWindow *pw = (sSLSplitPendingSlot >= 0) ? [self windowForSlot:sSLSplitPendingSlot] : nil;
        if (!pw || !pw->_open || pw->_closing) {
            SLLog(@"[split] 分屏占位 取消（上半屏窗口已关/不存在）");
            sSLSplitPending = NO;
            sSLSplitPendingSlot = -1;
            sSLSplitPendingApplied = NO;
            [[SLAppPicker shared] hide];
        } else if (openCount >= 2) {
            // 第 2 个 App 已经开了 ⇒ 占位结束，转入正常的双窗上下分屏
            SLLog(@"[split] 分屏占位 ⇒ 第 2 个 App 已开，转入双窗上下分屏");
            sSLSplitPending = NO;
            sSLSplitPendingSlot = -1;
            sSLSplitPendingApplied = NO;
            [[SLAppPicker shared] hide];
        }
    }
    BOOL want = settingOn && (sSLSplitSession || sSLSplitPending);
    // v0.1.167：恰好一扇横屏、一扇竖屏 ⇒ 混合双窗（横屏视频窗 374×173 + 竖屏大卡 374×598）
    BOOL l0 = (w0 && [w0 sl_splitIsLandscape]);
    BOOL l1 = (w1 && [w1 sl_splitIsLandscape]);
    BOOL mixedNow = (w0 && w1 && (l0 != l1));
    BOOL suspended = NO;
    if (SLDisplayRotationMode() != 0) suspended = YES;   // v0.1.151：系统真横屏不掺和分屏
    if (w0 && (w0->_keyboardFullscreen || w0->_videoChromeHidden)) suspended = YES;
    if (w1 && (w1->_keyboardFullscreen || w1->_videoChromeHidden)) suspended = YES;
    if (!mixedNow) {
        // 两竖走等分 V1；两横 / 占位期横屏保留 V1 让位规则（不混）
        if (w0 && w0->_videoLandscape) suspended = YES;
        if (w1 && w1->_videoLandscape) suspended = YES;
    }
    sSLSplitSuspended = suspended;

    // v0.1.152：占位态（只有上半屏那一扇）—— 上卡铺满上半屏 + 下方弹 App 选择面板
    if (sSLSplitPending && openCount == 1 && !suspended) {
        SLWindow *pw = [self windowForSlot:sSLSplitPendingSlot];
        if (pw && pw->_open && !pw->_closing) {
            [self sl_applySplitPendingForWindow:pw animated:animated];
            return;
        }
    }

    if (!(want && w0 && w1)) {
        sSLSplitSession = NO;   // 退出分屏 ⇒ 本次会话结束（下次要靠上滑停顿重新发起）
        sSLSplitPending = NO;
        sSLSplitPendingSlot = -1;
        sSLSplitPendingApplied = NO;
        BOOL goFull = (sSLSplitCloseToFullscreen && openCount == 1);
        sSLSplitCloseToFullscreen = NO;
        BOOL restored = NO;
        for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
            SLWindow *w = [self windowForSlot:slot];
            if (!w || !w->_splitActive) continue;
            w->_card.alpha = 1.0;   // v0.1.154：清掉关闭区变暗残留
            SLWindowState ps = w->_preSplitState;
            w->_splitActive = NO;
            w->_splitSlot = -1;
            w->_splitExpandToFullscreen = NO;
            BOOL alive = (w->_open && !w->_closing);
            // v0.1.159：关掉一扇 ⇒ 另一扇交还真实全屏（快照弹簧铺满 + 交还，不再是浮窗）
            if (goFull && alive) {
                w->_state = SLWindowStateFloat;
                w->_preSplitVisualValid = NO;
                // v0.1.163：这条路径原本直接 continue，跳过下面 mountedSceneStack.frame 复位；
                // 关一扇交还全屏后宿主栈仍是短画布(390xH)，之后再用浮窗 ⇒ 底部缺一块（拖角缩放触发重排才恢复）。
                [w->_card sl_setCanvasSize:SLSceneCanvasSize()];
                [w->_card setFocusRect:CGRectZero];
                w->_card.bounds = (CGRect){ CGPointZero, SLCardFloatSize() };
                w->_card.sceneContainer.bounds = (CGRect){ CGPointZero, SLSceneCanvasSize() };
                if (w->_mountedSceneStack) {
                    w->_mountedSceneStack.frame = (CGRect){ CGPointZero, SLSceneCanvasSize() };
                }
                [w->_card setNeedsLayout];
                [w->_card layoutIfNeeded];
                [w sl_expandSplitToFullscreen];
                restored = YES;
                continue;
            }
            // v0.1.167：混合会话结束但横屏窗仍在横屏态 ⇒ 还原成居中横屏宽条（不再走等分还原）
            if (alive && w->_videoLandscape && !w->_keyboardFullscreen && !w->_videoChromeHidden) {
                w->_state = SLWindowStateFloat;
                w->_preSplitVisualValid = NO;
                CGSize cs = SLVideoLandscapeCardSize();
                CGSize sz = [w slScreenSize];
                CGRect lf = CGRectMake(round((sz.width - cs.width) / 2.0), round((sz.height - cs.height) / 2.0),
                                       cs.width, cs.height);
                [w applyCardVisualFrame:lf];
                restored = YES;
                continue;
            }
            // v0.1.151：正在「让位给横屏宽条 / 键盘全屏 / 横竖过渡」的窗不还原几何
            //（它们的几何由那条路自己收尾；v0.1.150 日志 02:13:50 键盘全屏时把窗还原成右上挂靠卡就是踩了这里）
            BOOL takeover = (w->_keyboardFullscreen || w->_videoLandscape || w->_videoChromeHidden);
            if (!alive || takeover) { w->_preSplitVisualValid = NO; continue; }
            if (w->_session) {
                [w->_session setSplitCanvas:CGSizeZero];   // v0.1.151：画布回规范整屏
                // v0.1.165：只在真正退出分屏时补一次重排踢（弹键盘让位不在这里，避免误扰动全屏输入）
                [w->_session sl_kickCanvasContract:SLSceneCanvasSize() tag:@"退出分屏画布重排踢"];
            }
            // v0.1.158：退出分屏 ⇒ 卡片逻辑 bounds 复位到基准浮卡尺寸（分屏期间被设成短画布 390xH），
            // 否则后续浮卡按短画布基座计算会缩小/变形
            [UIView performWithoutAnimation:^{
                [w->_card sl_setCanvasSize:SLSceneCanvasSize()];
                [w->_card setFocusRect:CGRectZero];
                w->_card.bounds = (CGRect){ CGPointZero, SLCardFloatSize() };
                w->_card.sceneContainer.bounds = (CGRect){ CGPointZero, SLSceneCanvasSize() };
                // v0.1.161：分屏期间 mountedSceneStack 被设成短画布（390xH），退出分屏若不复位，
                // 内容只占 sceneContainer 顶部 H、底部露黑 ⇒ 浮窗「缺底部一块」。这里同步拉回整屏画布。
                if (w->_mountedSceneStack) {
                    w->_mountedSceneStack.frame = (CGRect){ CGPointZero, SLSceneCanvasSize() };
                }
                [w->_card setNeedsLayout];
                [w->_card layoutIfNeeded];
            }];
            if (ps == SLWindowStateStowed) {
                w->_card.hidden = NO;
                w->_state = SLWindowStateFloat;
                w->_preSplitVisualValid = NO;
                [w stow];
                restored = YES;
            } else if (SLWindowStateIsDocked(ps)) {
                w->_state = ps;
                w->_preSplitVisualValid = NO;
                [w applyCardVisualFrame:[w dockFrame:ps]];
                restored = YES;
            } else {
                w->_state = SLWindowStateFloat;
                if (w->_preSplitVisualValid) {
                    w->_preSplitVisualValid = NO;
                    [w applyCardVisualFrame:w->_preSplitVisualFrame];
                    restored = YES;
                } else {
                    // v0.1.162 兜底：视觉框已丢（如历史版本弹键盘误清）⇒ 退回居中浮卡，
                    // 否则 transform 残留分屏/键盘态，浮窗会满宽 + 底部缺一块。
                    [w applyCardVisualFrame:[w floatFrame]];
                    SLLog(@"[split] 退出分屏 视觉框已丢 ⇒ 兜底居中浮卡 槽=%ld", (long)w->_slot);
                    restored = YES;
                }
            }
        }
        if (sSLSplitApplied) {
            if (sSLSplitRestoreLogCount < 20) {
                sSLSplitRestoreLogCount++;
                SLLog(@"[split] 退出分屏 ⇒ 还原两窗原几何");
            }
        }
        if (sSLSplitSeamView) sSLSplitSeamView.hidden = YES;
        sSLSplitApplied = NO;
        sSLSplitRatioCache = -1.0;
        sSLSplitAppliedRatio = -1.0;
        sSLSplitAppliedScreen = CGSizeZero;
        sSLSplitAppliedTop = CGRectZero;
        sSLSplitAppliedBottom = CGRectZero;
        sSLSplitCanvasStale = NO;
        sSLSplitCloseIntent = 0;
        // v0.1.166：退出分屏 ⇒ 上下互换与白条弹性一并复位（下次会话从默认上 0 下 1 开始）
        sSLSplitSwapped = NO;
        sSLSplitSeamSwiped = NO;
        sSLSplitSeamStretch = 0.0;
        sSLSplitSeamSnapBar = NO;
        sSLSplitMixed = NO;
        sSLSplitAppliedMixed = NO;
        sSLSplitMixedOffset = 0.0;
        sSLSplitSeamHitRectCache = CGRectZero;
        (void)restored;
        return;
    }
    if (suspended) {
        // v0.1.151：让位（横屏宽条 / 键盘全屏 / 系统真横屏）—— 只藏接缝、不还原几何、不换画布，
        // 条件解除后下一轮 refresh 会重新落位（v0.1.150 在第二轮把窗还原了导致键盘期状态全乱）
        sSLSplitApplied = NO;
        sSLSplitMixed = NO;
        sSLSplitMixedOffset = 0.0;
        sSLSplitSeamHitRectCache = CGRectZero;
        if (sSLSplitSeamView) sSLSplitSeamView.hidden = YES;
        return;
    }

    // 生效：求解 + 落位
    CGFloat ratio = SLSplitCurrentRatio();
    CGSize scr = [w0 slScreenSize];
    BOOL mixed = mixedNow;
    sSLSplitMixed = mixed;
    CGRect topR = CGRectZero, botR = CGRectZero, seamR = CGRectZero;
    CGRect videoR = CGRectZero, bigR = CGRectZero;
    BOOL videoTop = !sSLSplitSwapped;
    if (mixed) {
        SLSplitSolveMixedLayout(scr, videoTop, sSLSplitMixedOffset, &videoR, &bigR, &seamR);
        topR = videoTop ? videoR : bigR;
        botR = videoTop ? bigR : videoR;
    } else {
        SLSplitSolveLayout(scr, ratio, &topR, &botR, &seamR);
        sSLSplitMixedOffset = 0.0;
    }
    SLWindow *wins[SLMaxWindows] = { w0, w1 };
    // v0.1.166：上下互换（sSLSplitSwapped）⇒ 窗口槽位 1 在上、槽位 0 在下
    NSInteger topIdx = sSLSplitSwapped ? 1 : 0;
    // v0.1.194：逐窗算期望槽位与视觉框偏差 —— needs 之前只比「求解输入」（比例/屏尺寸/槽矩形/槽标记），
    // 任何旁路把卡片挪离槽位（把手拖走 / 动画残影 / applyCardVisualFrame 旁路）都判 needs=NO 永不纠正；
    // 现在任何外部位移都会在 0.35s 守护 tick 被拉回（suspended 时本函数已提前 return，不干扰键盘让位）。
    BOOL slotMismatch = NO;
    for (NSInteger i = 0; i < 2 && !slotMismatch; i++) {
        SLWindow *w = wins[i];
        if (!w || !w->_open || w->_closing) continue;
        BOOL wVideo = mixed ? ((i == 0) ? l0 : l1) : NO;
        NSInteger winPos;
        CGRect slotRect;
        if (mixed) {
            slotRect = wVideo ? videoR : bigR;
            winPos = (slotRect.origin.y < (wVideo ? bigR.origin.y : videoR.origin.y)) ? 0 : 1;
        } else {
            winPos = (i == topIdx) ? 0 : 1;   // 0 = 上槽 / 1 = 下槽
            slotRect = (winPos == 0) ? topR : botR;
        }
        if (w->_splitSlot != winPos) { slotMismatch = YES; break; }   // 混合态此前不校验槽标记
        CGRect vis = [w visualCardFrame];
        if (fabs(vis.origin.x - slotRect.origin.x) > 1.0 || fabs(vis.origin.y - slotRect.origin.y) > 1.0 ||
            fabs(vis.size.width - slotRect.size.width) > 1.0 || fabs(vis.size.height - slotRect.size.height) > 1.0) {
            slotMismatch = YES;
        }
    }
    BOOL needs = !sSLSplitApplied ||
                 mixed != sSLSplitAppliedMixed ||
                 fabs(sSLSplitAppliedRatio - ratio) > 0.0001 ||
                 !CGSizeEqualToSize(sSLSplitAppliedScreen, scr) ||
                 !CGRectEqualToRect(sSLSplitAppliedTop, topR) ||
                 !CGRectEqualToRect(sSLSplitAppliedBottom, botR) ||
                 !w0->_splitActive || !w1->_splitActive ||
                 (!mixed && (w0->_splitSlot != ((topIdx == 0) ? 0 : 1) ||
                             w1->_splitSlot != ((topIdx == 1) ? 0 : 1))) ||
                 sSLSplitCanvasStale ||
                 slotMismatch;
    if (needs) {
        BOOL pushed = NO;
        for (NSInteger i = 0; i < 2; i++) {
            SLWindow *w = wins[i];
            BOOL wVideo = mixed ? ((i == 0) ? l0 : l1) : NO;
            NSInteger winPos;
            CGRect slotRect;
            if (mixed) {
                slotRect = wVideo ? videoR : bigR;
                winPos = (slotRect.origin.y < (wVideo ? bigR.origin.y : videoR.origin.y)) ? 0 : 1;
            } else {
                winPos = (i == topIdx) ? 0 : 1;   // 0 = 上槽 / 1 = 下槽
                slotRect = (winPos == 0) ? topR : botR;
            }
            [w sl_splitPrepareFloatForLayout];
            w->_splitSlot = winPos;
            w->_splitCardFrame = slotRect;
            if (mixed && wVideo) {
                // v0.1.167：横屏视频窗画布保持 844×390（不写分屏短画布 / 不碰 settings / 不补重排踢）
                CGSize cvV = SLVideoLandscapeCanvasSize();
                CGSize curV = [w->_card canvasSize];
                if (fabs(curV.width - cvV.width) > 0.5 || fabs(curV.height - cvV.height) > 0.5) {
                    [UIView performWithoutAnimation:^{
                        [w->_card sl_setCanvasSize:cvV];
                        w->_card.bounds = (CGRect){ CGPointZero, cvV };
                        w->_card.sceneContainer.bounds = (CGRect){ CGPointZero, cvV };
                        if (w->_mountedSceneStack) w->_mountedSceneStack.frame = (CGRect){ CGPointZero, cvV };
                        [w->_card setNeedsLayout];
                        [w->_card layoutIfNeeded];
                    }];
                }
                if (animated) {
                    [UIView animateWithDuration:0.25 delay:0.0
                                        options:(UIViewAnimationOptionBeginFromCurrentState |
                                                 UIViewAnimationOptionCurveEaseOut)
                                     animations:^{ [w applyCardVisualFrame:slotRect]; }
                                     completion:nil];
                } else {
                    [w applyCardVisualFrame:slotRect];
                }
                continue;
            }
            // v0.1.151：画布随槽位自适应（宽=390，高=390×槽高/槽宽）⇒ App 按短屏视口重排，卡片铺满槽位宽度
            // v0.1.152：**拖动中不换画布**（换一次画布＝两份 App 全量重排，是 v0.1.151 拖动卡顿的根因），
            // 拖动时只把卡片非等比拉伸铺满槽位；松手后这里才补一次画布并回到等比落位（不拉伸）。
            CGSize cv;
            if (mixed) {
                // 大卡画布按基准（弹性偏移=0）的槽位求，拖动 ±8pt 不换画布
                CGRect vb = CGRectZero, bb = CGRectZero, sb = CGRectZero;
                SLSplitSolveMixedLayout(scr, videoTop, 0.0, &vb, &bb, &sb);
                cv = SLSplitCanvasForSlot(bb, SLSceneCanvasSize());
            } else {
                cv = SLSplitCanvasForSlot(slotRect, SLSceneCanvasSize());
            }
            CGSize cur = [w->_card canvasSize];
            BOOL allow = !sSLSplitSeamDragged;
            // v0.1.154：微调比例（目标画布高差 <12pt）不换画布 —— 省掉两份 App 同步重排，
            // 卡片只带 ≤3% 的极轻微拉伸，手感比「松手突然全部重排一次」更自然。
            if (allow && fabs(cur.width - cv.width) < 0.5 && fabs(cur.height - cv.height) < 12.0) {
                allow = NO;
            }
            if (allow) {
                // v0.1.166b：轻扫换位期间换画布不补 0.3s 重排踢（否则换位后 0.3s 内容还会抖一下）
                if (w->_session) [w->_session setSplitCanvas:cv kick:!sSLSplitSwapInProgress];
                pushed = YES;
                cur = [w->_card canvasSize];
            }
            BOOL canvasOK = (fabs(cur.width - cv.width) < 0.5 && fabs(cur.height - cv.height) < 0.5);
            if (animated && canvasOK) {
                [UIView animateWithDuration:0.25 delay:0.0
                                    options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                                 animations:^{
                    [w applyCardVisualFrame:slotRect];
                } completion:nil];
            } else if (canvasOK) {
                [w applyCardVisualFrame:slotRect];
            } else if (sSLSplitSeamDragged) {
                // v0.1.156：拖动中宽度比例恒定、不缩放内容 + 模糊遮瑕；松手换画布后淡出
                [w applyCardVisualFrameDrag:slotRect];
                [w sl_setSplitVeil:0.68 frame:slotRect];
            } else {
                // 画布还没换上（刚进分屏 / 键盘切换临时画布）⇒ cover 缩放 + mask 裁到槽位，视觉矩形不变
                [w applyCardVisualFrameStretch:slotRect];
            }
        }
        // v0.1.154：只有拖动中才欠画布；松手后无论是补了画布还是微小调整接受拉伸，都不再欠
        sSLSplitCanvasStale = mixed ? NO : sSLSplitSeamDragged;
        (void)pushed;
        sSLSplitAppliedRatio = ratio;
        sSLSplitAppliedScreen = scr;
        sSLSplitAppliedTop = topR;
        sSLSplitAppliedBottom = botR;
        sSLSplitAppliedMixed = mixed;
        if (!sSLSplitSeamDragged && sSLSplitLayoutLogCount < 24) {
            sSLSplitLayoutLogCount++;
            if (mixed) {
                SLLog(@"[split] 分屏布局 形态=2 视频=(%.0f,%.0f;%.0fx%.0f) 大卡=(%.0f,%.0f;%.0fx%.0f) 视频在上=%d",
                      CGRectGetMinX(videoR), CGRectGetMinY(videoR),
                      CGRectGetWidth(videoR), CGRectGetHeight(videoR),
                      CGRectGetMinX(bigR), CGRectGetMinY(bigR),
                      CGRectGetWidth(bigR), CGRectGetHeight(bigR), videoTop ? 1 : 0);
            } else {
                SLWindow *topWin = wins[topIdx];
                SLWindow *botWin = wins[1 - topIdx];
                SLLog(@"[split] 分屏布局 形态=1 比例=%.2f 上卡=(%.0f,%.0f;%.0fx%.0f) 下卡=(%.0f,%.0f;%.0fx%.0f)",
                      ratio,
                      CGRectGetMinX(topWin->_splitCardFrame), CGRectGetMinY(topWin->_splitCardFrame),
                      CGRectGetWidth(topWin->_splitCardFrame), CGRectGetHeight(topWin->_splitCardFrame),
                      CGRectGetMinX(botWin->_splitCardFrame), CGRectGetMinY(botWin->_splitCardFrame),
                      CGRectGetWidth(botWin->_splitCardFrame), CGRectGetHeight(botWin->_splitCardFrame));
            }
        }
    }
    UIView *seam = SLSplitSeamHostView(w0);
    if (seam) {
        if (seam.superview) [seam.superview bringSubviewToFront:seam];
        seam.hidden = NO;
        CGRect seamHit = CGRectInset(seamR, -SLSplitSeamHitPad * 1.5, -SLSplitSeamHitPad);
        sSLSplitSeamHitRectCache = seamHit;
        if (!CGRectEqualToRect(seam.frame, seamHit)) seam.frame = seamHit;
        if (sSLSplitSeamBar) {
            // v0.1.166：白条随拖动拉长/加粗（44×5 → 62×7.6），松手/轻扫后 0.22s 弹性回弹
            CGFloat stretch = MAX(0.0, MIN(1.0, sSLSplitSeamStretch));
            CGFloat barW = SLSplitSeamBarW + SLSplitSeamStretchW * stretch;
            CGFloat barH = SLSplitSeamBarH + SLSplitSeamStretchH * stretch;
            CGRect barF = CGRectMake(round((seam.bounds.size.width - barW) * 0.5),
                                     round((seam.bounds.size.height - barH) * 0.5),
                                     barW, barH);
            CGFloat barRad = barH * 0.5;
            if (!CGRectEqualToRect(sSLSplitSeamBar.frame, barF) ||
                fabs(sSLSplitSeamBar.layer.cornerRadius - barRad) > 0.05) {
                if (sSLSplitSeamSnapBar) {
                    [UIView animateWithDuration:0.22 delay:0.0
                                        options:(UIViewAnimationOptionBeginFromCurrentState |
                                                 UIViewAnimationOptionCurveEaseOut |
                                                 UIViewAnimationOptionAllowUserInteraction)
                                     animations:^{
                        sSLSplitSeamBar.frame = barF;
                        sSLSplitSeamBar.layer.cornerRadius = barRad;
                    } completion:nil];
                } else {
                    sSLSplitSeamBar.frame = barF;
                    sSLSplitSeamBar.layer.cornerRadius = barRad;
                }
            }
            sSLSplitSeamSnapBar = NO;
            // v0.1.152：拖到关闭区 ⇒ 白条变红，提示「松手就关掉这一扇」
            BOOL hot = (sSLSplitCloseIntent != 0);
            if (hot != sSLSplitSeamBarHot) {
                sSLSplitSeamBarHot = hot;
                sSLSplitSeamBar.backgroundColor = hot
                    ? [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.95]
                    : [UIColor colorWithWhite:1.0 alpha:0.62];
            }
        }
    }
    sSLSplitApplied = YES;
}

/// v0.1.152：分屏占位（只开了上半屏那一扇）—— 上卡铺满上半屏，下方弹 App 选择面板选第 2 个 App。
+ (void)sl_applySplitPendingForWindow:(SLWindow *)pw animated:(BOOL)animated {
    if (!pw) return;
    CGSize scr = [pw slScreenSize];
    CGRect topR = CGRectZero, botR = CGRectZero, seamR = CGRectZero;
    // v0.1.195（S5）：占位槽位跟随存盘比例（此前硬编码 0.5，选中第 2 个 App 后 refresh 用
    // SLSplitCurrentRatio 重排 ⇒ 比例 ≠0.5 时上半屏预览会跳一下；现在占位即终态几何）。
    SLSplitSolveLayout(scr, SLSplitCurrentRatio(), &topR, &botR, &seamR);
    BOOL needs = !sSLSplitPendingApplied ||
                 !CGSizeEqualToSize(sSLSplitPendingScreen, scr) ||
                 !CGRectEqualToRect(sSLSplitPendingTop, topR) ||
                 !pw->_splitActive || pw->_splitSlot != 0;
    if (needs) {
        [pw sl_splitPrepareFloatForLayout];
        pw->_splitSlot = 0;
        pw->_splitCardFrame = topR;
        CGSize cv = SLSplitCanvasForSlot(topR, SLSceneCanvasSize());
        if (pw->_session) [pw->_session setSplitCanvas:cv];
        CGSize cur = [pw->_card canvasSize];
        BOOL canvasOK = (fabs(cur.width - cv.width) < 0.5 && fabs(cur.height - cv.height) < 0.5);
        if (animated && canvasOK) {
            [UIView animateWithDuration:0.25 delay:0.0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                             animations:^{
                [pw applyCardVisualFrame:topR];
            } completion:nil];
        } else if (canvasOK) {
            [pw applyCardVisualFrame:topR];
        } else {
            [pw applyCardVisualFrameStretch:topR];
        }
        sSLSplitPendingApplied = YES;
        sSLSplitPendingScreen = scr;
        sSLSplitPendingTop = topR;
        SLLog(@"[split] 分屏占位 上半屏=(%.0f,%.0f;%.0fx%.0f) 下方选 App 区=(%.0f,%.0f;%.0fx%.0f) 目标=%@",
              topR.origin.x, topR.origin.y, topR.size.width, topR.size.height,
              botR.origin.x, botR.origin.y, botR.size.width, botR.size.height, pw->_bundleId);
    }
    if (sSLSplitSeamView) sSLSplitSeamView.hidden = YES;
    sSLSplitApplied = NO;
    SLAppPicker *picker = [SLAppPicker shared];
    if (!picker.isShowing) {
        picker.onCancel = ^{ [SLWindow cancelSplitPendingAndCloseWindow]; };
        [picker showInFrame:CGRectInset(botR, 6.0, 4.0)];
    }
}

/// v0.1.167c：取消分屏占位（选择面板被关掉 / 没选中）⇒ 上半屏 App 交还真实全屏（不再关窗）。
+ (void)cancelSplitPendingAndCloseWindow {
    if (!sSLSplitPending) return;   // 占位已经结束（选中了 App / 被别处收掉）⇒ 不再处理
    NSInteger slot = sSLSplitPendingSlot;
    SLLog(@"[split] 分屏占位 取消 ⇒ 上半屏 App 交还全屏 槽=%ld", (long)slot);
    sSLSplitPending = NO;
    sSLSplitPendingSlot = -1;
    sSLSplitPendingApplied = NO;
    sSLSplitSession = NO;
    // 复用「关一扇 ⇒ 另一扇交还全屏」的已验证路径：置交还标志 + 重算布局，
    // goFull 分支会先把短画布复位成整屏，再弹簧铺满 + closeHandingBack:YES 交还真实全屏
    sSLSplitCloseToFullscreen = YES;
    [self sl_refreshSplitLayout:NO];
}

/// v0.1.152：上滑停顿（全屏 App 底部中段上滑并停住）⇒ 触发分屏 —— 该 App 收进上半屏占位，
/// 下方弹出 App 选择面板选第 2 个要分屏的 App；选中后它开在下半屏，进入正常的上下分屏。
+ (void)openFullscreenAppAsSplit:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    if (!SLSplitEnabledSetting()) return;
    if ([self hasOpenWindow]) return;   // 已有小窗 ⇒ 不接（避免打断已有窗口）
    SLWindow *target = nil;
    NSInteger slot = 0;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (!w->_open || w->_closing) { target = w; slot = i; break; }
    }
    if (!target) return;
    sSLSplitSession = YES;
    sSLSplitPending = YES;
    sSLSplitPendingSlot = slot;
    sSLSplitPendingApplied = NO;
    sSLSplitCanvasStale = NO;
    sSLSplitSwapped = NO;   // v0.1.166：新会话从默认（槽 0 上 / 槽 1 下）开始
    sSLSplitSeamSwiped = NO;
    sSLSplitSeamStretch = 0.0;
    // 系统上滑停顿已把 App 收起 ⇒ 跳过「全屏前台同名 App 先等退桌面」那段（与 v0.1.55 上滑停驻一致）
    target->_dockHintWanted = YES;
    target->_dockHintDockTopRight = NO;
    SLLog(@"[split] 上滑停顿触发分屏 ⇒ 上半屏占位 + 下方选第 2 个 App 槽=%ld 目标=%@", (long)slot, bundleId);
    [target openWithBundleId:bundleId];
}

/// v0.1.196：当前活跃窗口在分屏里的半区（0 上半 / 1 下半）；无活跃分屏窗回落上半
+ (NSInteger)sl_splitActiveHalfForReplace {
    if (sSLActiveSlot < 0 || sSLActiveSlot >= SLMaxWindows) return 0;
    SLWindow *aw = [self windowForSlot:sSLActiveSlot];
    if (aw && aw->_open && !aw->_closing && aw->_splitActive) return (aw->_splitSlot == 1) ? 1 : 0;
    return 0;
}

/// v0.1.196：按视觉半区找分屏窗（0 上半 / 1 下半）
+ (SLWindow *)sl_splitWindowAtHalf:(NSInteger)half {
    if (half != 0 && half != 1) return nil;
    for (NSInteger i = 0; i < SLMaxWindows; i++) {
        SLWindow *w = [self windowForSlot:i];
        if (w && w->_open && !w->_closing && w->_splitActive && w->_splitSlot == half) return w;
    }
    return nil;
}

/// v0.1.196：长按接缝把手 ⇒ 轻震动 + 弹选择器（标题「替换分屏 App」+ 上半/下半分段，默认预选半区 half）
+ (void)sl_splitPromptReplaceAppAtHalf:(NSInteger)half {
    if (half != 1) half = 0;
    if (!sSLSplitSession || !SLSplitEnabledSetting()) {
        SLLog(@"[split] 长按接缝换 App 忽略：当前不在分屏会话");
        return;
    }
    if (!sSLSplitApplied || sSLSplitSuspended || sSLSplitPending) {
        SLLog(@"[split] 长按接缝换 App 忽略：分屏未生效/已让位/占位中");
        return;
    }
    SLAppPicker *picker = [SLAppPicker shared];
    if (picker.isShowing) return;
    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [fb prepare];
    [fb impactOccurred];
    if (sSLSplitReplaceLogCount < 12) {
        sSLSplitReplaceLogCount++;
        SLLog(@"[split] 长按接缝把手 ⇒ 替换%@分屏 App", (half == 0) ? @"上半" : @"下半");
    }
    picker.onPickSplitApp = ^(NSString *bid, NSString *name, NSInteger h) {
        SLLog(@"[split] 替换%@分屏 App 选中 %@ (%@)", (h == 1) ? @"下半" : @"上半", name, bid);
        [SLWindow replaceSplitAppWithBundleId:bid half:h];
    };
    [picker showForReplacingSplitHalf:half];
}

/// v0.1.168：分屏会话中弹 App 选择器，选中后替换「上分屏」App（QuickPanel「Slip 换上分屏」）
+ (void)promptReplaceTopSplitApp {
    if (!sSLSplitSession || !SLSplitEnabledSetting()) {
        SLLog(@"[split] 替换上分屏 App 忽略：当前不在分屏会话");
        return;
    }
    SLAppPicker *picker = [SLAppPicker shared];
    if (picker.isShowing) return;
    picker.onPickApp = ^(NSString *bid, NSString *name) {
        SLLog(@"[split] 替换上分屏 App 选中 %@ (%@)", name, bid);
        [SLWindow replaceSplitAppWithBundleId:bid half:0];
    };
    [picker showForReplacingTopSplit];
}

/// v0.1.168：原地把上分屏窗口的托管 App 换成 bundleId —— 复用原会话（generation 递增 ⇒ 新画面淡入），
/// 不关窗、不重播粒子消散、不动下分屏 App 与当前分屏比例/换位状态。
/// v0.1.196：泛化为任意半区（0 上半 / 1 下半），长按接缝把手换 App 复用同一套。
+ (void)replaceTopSplitAppWithBundleId:(NSString *)bundleId {
    [self replaceSplitAppWithBundleId:bundleId half:0];
}

+ (void)replaceSplitAppWithBundleId:(NSString *)bundleId half:(NSInteger)half {
    if (bundleId.length == 0) return;
    if (half != 1) half = 0;
    NSString *halfName = (half == 1) ? @"下半" : @"上半";
    if (!sSLSplitSession) {
        SLLog(@"[split] 替换%@分屏 App 忽略：当前不在分屏会话", halfName);
        return;
    }
    SLWindow *target = [self sl_splitWindowAtHalf:half];
    if (!target) {
        // 兜底：布局槽标记未对齐时按「是否上下互换」找物理窗口槽
        NSInteger preferred = (half == 0) ? (sSLSplitSwapped ? 1 : 0) : (sSLSplitSwapped ? 0 : 1);
        SLWindow *w = [self windowForSlot:preferred];
        if (w && w->_open && !w->_closing && w->_splitActive) target = w;
    }
    if (!target || !target->_open || target->_closing) {
        SLLog(@"[split] 替换%@分屏 App 忽略：找不到%@槽窗口", halfName, halfName);
        return;
    }
    if ([target->_bundleId isEqualToString:bundleId]) {
        SLLog(@"[split] 替换%@分屏 App 跳过：%@槽已是 %@", halfName, halfName, bundleId);
        return;
    }
    SLWindow *peer = [target sl_splitPeerWindow];
    if (peer && [peer->_bundleId isEqualToString:bundleId]) {
        SLLog(@"[split] 替换%@分屏 App 忽略：%@ 已在另一扇（避免同 App 双份宿主）", halfName, bundleId);
        return;
    }
    NSString *old = [target->_bundleId copy];
    SLLog(@"[split] 替换%@分屏 App %@ ⇒ %@ 槽=%ld", halfName, old ?: @"(空)", bundleId, (long)target->_slot);
    SLHostedRemoveBundleId(old);
    SLHostedAddBundleId(bundleId);
    SLRememberTarget(bundleId);
    SLRememberRecentApp(bundleId);
    target->_bundleId = [bundleId copy];
    target->_openStamp = [NSDate timeIntervalSinceReferenceDate];
    target->_dedupeArmed = NO;
    target->_dedupeArmLogged = NO;
    target->_dedupeHitCount = 0;
    target->_keyboardFullscreen = NO;
    target->_keyboardSeen = NO;
    target->_keyboardDesired = NO;
    target->_kbEarlyCanvasSwitch = NO;
    target->_kbReturning = NO;
    target->_videoLandscape = NO;
    target->_videoChromeHidden = NO;
    target->_videoLandscapeOrientation = UIInterfaceOrientationPortrait;
    target->_videoLandscapeSeq++;
    target->_rotateCanvasButton.hidden = YES;
    [target->_card setFocusRect:CGRectZero];
    [target sl_clearCollapseSnap];
    [target sl_setSplitVeil:0.0 frame:CGRectZero];
    // 复用会话原地换目标；若会话异常丢失则新开一条
    if (target->_session) {
        [target->_session openBundleId:bundleId];
    } else {
        target->_session = [[SLSceneHost shared] openSessionForBundleId:bundleId delegate:target];
    }
    CGSize cv = SLSplitCanvasForSlot(target->_splitCardFrame, SLSceneCanvasSize());
    if (target->_session && cv.width > 1.0 && cv.height > 1.0) {
        [target->_session setSplitCanvas:cv kick:NO];
    }
    [self sl_refreshSplitLayout:NO];
}

/// v0.1.152：分屏开关（上滑停顿触发分屏的总闸；给系统手势观察流用）
+ (BOOL)splitLayoutEnabled {
    return SLSplitEnabledSetting();
}

/// v0.1.194：底角扇形手势的分屏暂停条件（SLCornerGesturePaused 询问）——
/// 等分/混合布局已落位且未被键盘/横屏/系统横屏让位时返回 YES。
+ (BOOL)splitGestureActiveForRadial {
    return sSLSplitApplied && !sSLSplitSuspended;
}

/// v0.1.154：进入/离开关闭区时给待关那扇窗轻微变暗 + 轻震动反馈（松手即关更自然）
+ (void)sl_splitUpdateCloseVisual:(NSInteger)intent {
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w || !w->_open || w->_closing || !w->_splitActive) continue;
        BOOL doomed = (intent != 0 && w->_splitSlot == (intent == 1 ? 0 : 1));
        CGFloat a = doomed ? 0.72 : 1.0;
        if (fabs(w->_card.alpha - a) > 0.01) w->_card.alpha = a;
    }
}

/// 接缝拖动：按手指的逻辑 y 反解比例（0.30~0.70，0.01 步进），立即重排两窗。
/// 因为是「位置→比例」的绝对映射，全局通道与本地 pan 各调一次也不会叠加位移。
/// v0.1.152：拖过头上/下界 ⇒ 进入「关闭区」（白条变红，松手就关掉那一扇窗）。
+ (void)sl_splitDragToY:(CGFloat)y {
    if (!sSLSplitApplied) return;
    SLWindow *host = [self windowForSlot:0];
    CGSize scr = [host slScreenSize];
    CGFloat top = SLSplitTopInsetForScreen(scr);
    CGFloat availH = scr.height - top - SLSplitBottomMargin - SLSplitSeamGap;
    if (availH < 80.0) return;
    CGFloat raw = (y - top - SLSplitSeamGap * 0.5) / availH;
    NSInteger intent = 0;
    if (raw <= SLSplitCloseGateTop) intent = 1;
    else if (raw >= SLSplitCloseGateBottom) intent = 2;
    if (intent != sSLSplitCloseIntent) {
        sSLSplitCloseIntent = intent;
        [self sl_splitUpdateCloseVisual:intent];
        if (intent == 0) SLLog(@"[split] 接缝离开关闭区（松手只改比例） 比例=%.2f", raw);
        else {
            SLLog(@"[split] 接缝进入关闭区 ⇒ 松手%@ 比例=%.2f",
                  intent == 1 ? @"关掉上面那扇" : @"关掉下面那扇", raw);
            UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [fb impactOccurred];
        }
    }
    CGFloat r = raw;
    if (r < SLSplitRatioMin) r = SLSplitRatioMin;
    if (r > SLSplitRatioMax) r = SLSplitRatioMax;
    r = round(r * 100.0) / 100.0;
    if (fabs(r - SLSplitCurrentRatio()) >= 0.004) {
        SLSplitSetRatio(r);
        if (sSLSplitDragLogCount < 24) {
            sSLSplitDragLogCount++;
            SLLog(@"[split] 接缝拖动 比例=%.2f", r);
        }
    }
    // 比例没变也要走一遍：白条的关闭区配色要跟着刷新
    [self sl_refreshSplitLayout:NO];
}

/// v0.1.194：接缝拖拽被系统取消（来电 / 控制中心 / 通知横幅 / 切后台）⇒ 放弃本次拖动：
/// 不按松手提交（原来落在顶/底关闭区会直接关掉一扇 App）、不存比例 ——
/// 拖动中的实时比例只在 sSLSplitRatioCache 内存里，清掉即回落到存盘值；白条回弹 + 清关闭区视觉。
+ (void)sl_splitDragCancelled {
    if (!sSLSplitApplied) return;
    sSLSplitCloseIntent = 0;
    sSLSplitSeamStretch = 0.0;
    sSLSplitSeamSwiped = NO;
    sSLSplitRatioCache = -1.0;
    [self sl_splitUpdateCloseVisual:0];
    [self sl_refreshSplitLayout:NO];
    sSLSplitSeamSnapBar = YES;
    SLLog(@"[split] 接缝拖动被系统取消 ⇒ 放弃（不关窗、比例还原）");
}

/// 接缝松手：落在关闭区 ⇒ 关掉那一扇窗；否则把比例存进设置、清掉拖动缓存并补画布。
+ (void)sl_splitDragEnded {
    sSLSplitSeamDragged = NO;   // 松手 ⇒ 允许补画布（拖动中是不换画布的）
    sSLSplitSeamSwiped = NO;    // v0.1.166：松手清横向轻扫标记
    sSLSplitSeamStretch = 0.0;  // v0.1.166：白条回弹
    sSLSplitSeamSnapBar = YES;
    NSInteger intent = sSLSplitCloseIntent;
    sSLSplitCloseIntent = 0;
    [self sl_splitUpdateCloseVisual:0];
    if (intent != 0) {
        SLWindow *victim = nil;
        for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
            SLWindow *w = [self windowForSlot:slot];
            if (!w || !w->_open || w->_closing) continue;
            if (w->_splitActive && w->_splitSlot == (intent == 1 ? 0 : 1)) { victim = w; break; }
        }
        if (victim) {
            SLLog(@"[split] 接缝拖到%@ ⇒ 关闭该窗 槽=%ld 目标=%@",
                  intent == 1 ? @"顶" : @"底", (long)victim->_slot, victim->_bundleId);
            sSLSplitRatioCache = -1.0;
            sSLSplitCloseToFullscreen = YES;   // v0.1.156：关掉一扇 ⇒ 另一扇丝滑铺满全屏
            // v0.1.158：清掉两窗拖动遮瑕 —— 接缝拖到关闭时走此分支提前 return，幸存窗 0.68 模糊会残留
            for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
                SLWindow *s = [self windowForSlot:slot];
                if (s && s->_open && !s->_closing) [s sl_setSplitVeil:0.0 frame:CGRectZero];
            }
            [victim close];
            [self sl_refreshSplitLayout:NO];
            sSLSplitSeamSnapBar = NO;
            return;
        }
    }
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (w && w->_open && !w->_closing) [w sl_setSplitVeil:0.0 frame:CGRectZero];
    }
    CGFloat r = SLSplitCurrentRatio();
    if (!sSLSplitApplied) { sSLSplitRatioCache = -1.0; sSLSplitSeamSnapBar = NO; return; }
    SLSplitSaveRatio(r);
    sSLSplitRatioCache = -1.0;
    SLLog(@"[split] 接缝松手 存盘 比例=%.3f", r);
    [self sl_refreshSplitLayout:NO];
    sSLSplitSeamSnapBar = NO;
}

/// v0.1.166：接缝左右轻扫 ⇒ 交换上下两窗（不改比例；白条弹性回弹 + 过渡换位）。
/// v0.1.166c：换位过渡改回「两窗卡片本体移动互换」并保证每次都播 ——
/// 先抓两窗卡片当前呈现值（presentationLayer 的 position/bounds/transform），
/// 再无动画落到互换后的终态（画布是否随槽位切换都走 `applyCardVisualFrame:` 同一终态），
/// 最后给两窗 card.layer 显式加 CA 动画从旧呈现值平滑移到新槽位（0.34s ease-in-out）。
/// 画布宽恒为 390 ⇒ 两窗 transform 缩放相同、仅 bounds 高与 position 插值，视觉即「两窗上下移动互换」。
+ (void)sl_splitSwipeSwap {
    if (!sSLSplitApplied) return;
    // 1) 抓两窗换位前的呈现几何（中途再次轻扫时从当前动画帧续接，不跳回起点）
    // v0.1.195（S9）：数组尺寸用 SLMaxWindows，消除与槽位上限的魔数耦合
    //（写入上限仍是 swCount < 2：换位语义只对两扇成立）。
    SLWindow *swWin[SLMaxWindows] = { nil, nil };
    CGPoint swPos[SLMaxWindows] = { CGPointZero, CGPointZero };
    CGRect swBounds[SLMaxWindows] = { CGRectZero, CGRectZero };
    CATransform3D swTf[SLMaxWindows] = { CATransform3DIdentity, CATransform3DIdentity };
    BOOL swValid[SLMaxWindows] = { NO, NO };
    NSInteger swCount = 0;
    for (NSInteger slot = 0; slot < SLMaxWindows && swCount < 2; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w || !w->_open || w->_closing || !w->_splitActive) continue;
        CALayer *pl = w->_card.layer.presentationLayer ?: w->_card.layer;
        swWin[swCount] = w;
        swPos[swCount] = pl.position;
        swBounds[swCount] = pl.bounds;
        swTf[swCount] = pl.transform;
        swValid[swCount] = YES;
        swCount++;
    }
    // 2) 横向轻扫不改比例：丢弃拖动期间的预览比例缓存（回到存盘值）、清关闭区/遮瑕/白条弹性
    sSLSplitRatioCache = -1.0;
    sSLSplitCloseIntent = 0;
    sSLSplitSeamDragged = NO;
    sSLSplitSeamSwiped = NO;
    [self sl_splitUpdateCloseVisual:0];
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (w && w->_open && !w->_closing) [w sl_setSplitVeil:0.0 frame:CGRectZero];
    }
    sSLSplitSwapped = !sSLSplitSwapped;
    sSLSplitMixedOffset = 0.0;
    sSLSplitSeamStretch = 0.0;
    sSLSplitSeamSnapBar = YES;
    SLLog(@"[split] 接缝轻扫左右 ⇒ 交换上下");
    // 3) 无动画直接落到互换后的最终几何（画布切换同步完成，不补 0.3s 重排踢）
    sSLSplitSwapInProgress = YES;
    [self sl_refreshSplitLayout:NO];
    sSLSplitSwapInProgress = NO;
    sSLSplitSeamSnapBar = NO;
    // 4) 两窗卡片本体从旧槽位平滑移动到互换后的新槽位（模型值已是终态，CA 动画从旧呈现值起步）
    for (NSInteger k = 0; k < swCount; k++) {
        if (!swValid[k]) continue;
        SLWindow *w = swWin[k];
        if (!w || !w->_open || w->_closing) continue;
        CALayer *layer = w->_card.layer;
        // v0.1.195（S7）：只清自家换位动画 —— removeAllAnimations 会连键盘/横屏视频等
        // 路径挂在同一 layer 上的在飞动画一起打断；换位期间那些路径都在让位态，不会在飞。
        [layer removeAnimationForKey:@"slSwapPosition"];
        [layer removeAnimationForKey:@"slSwapBounds"];
        [layer removeAnimationForKey:@"slSwapTransform"];
        CGPoint toPos = layer.position;
        CGRect toBounds = layer.bounds;
        CATransform3D toTf = layer.transform;
        BOOL moved = !CGPointEqualToPoint(swPos[k], toPos) ||
                     !CGRectEqualToRect(swBounds[k], toBounds) ||
                     !CATransform3DEqualToTransform(swTf[k], toTf);
        if (!moved) continue;
        CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        CABasicAnimation *pa = [CABasicAnimation animationWithKeyPath:@"position"];
        pa.fromValue = [NSValue valueWithCGPoint:swPos[k]];
        pa.toValue = [NSValue valueWithCGPoint:toPos];
        pa.duration = SLSplitSwapDuration;
        pa.timingFunction = ease;
        [layer addAnimation:pa forKey:@"slSwapPosition"];
        CABasicAnimation *ba = [CABasicAnimation animationWithKeyPath:@"bounds"];
        ba.fromValue = [NSValue valueWithCGRect:swBounds[k]];
        ba.toValue = [NSValue valueWithCGRect:toBounds];
        ba.duration = SLSplitSwapDuration;
        ba.timingFunction = ease;
        [layer addAnimation:ba forKey:@"slSwapBounds"];
        if (!CATransform3DEqualToTransform(swTf[k], toTf)) {
            CABasicAnimation *ta = [CABasicAnimation animationWithKeyPath:@"transform"];
            ta.fromValue = [NSValue valueWithCATransform3D:swTf[k]];
            ta.toValue = [NSValue valueWithCATransform3D:toTf];
            ta.duration = SLSplitSwapDuration;
            ta.timingFunction = ease;
            [layer addAnimation:ta forKey:@"slSwapTransform"];
        }
    }
}

/// v0.1.167：混合态接缝上下拖松手（未到换位/退出阈值）⇒ 弹性偏移回弹到 0（并触发动画回落）。
+ (void)sl_splitMixedOffsetEnded {
    if (!sSLSplitMixed) return;
    sSLSplitMixedOffset = 0.0;
    sSLSplitSeamStretch = 0.0;
    sSLSplitSeamSnapBar = YES;
    [self sl_refreshSplitLayout:YES];
    sSLSplitSeamSnapBar = NO;
}

/// v0.1.167：混合态接缝上滑 ⇒ 退出双窗、保留竖屏大卡（关掉横屏视频窗，大卡丝滑交还全屏）。
+ (void)sl_splitMixedExitKeepingBig {
    if (!sSLSplitMixed) return;
    SLWindow *video = nil;
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (!w || !w->_open || w->_closing) continue;
        if ([w sl_splitIsLandscape]) { video = w; break; }
    }
    if (!video) return;
    SLLog(@"[split] 混合态接缝上滑 ⇒ 退出双窗保留大卡 槽=%ld", (long)video->_slot);
    sSLSplitMixedOffset = 0.0;
    sSLSplitSeamDragged = NO;
    sSLSplitSeamSwiped = NO;
    sSLSplitSeamStretch = 0.0;
    sSLSplitSeamSnapBar = YES;
    sSLSplitRatioCache = -1.0;
    sSLSplitCloseIntent = 0;
    [self sl_splitUpdateCloseVisual:0];
    for (NSInteger slot = 0; slot < SLMaxWindows; slot++) {
        SLWindow *w = [self windowForSlot:slot];
        if (w && w->_open && !w->_closing) [w sl_setSplitVeil:0.0 frame:CGRectZero];
    }
    sSLSplitCloseToFullscreen = YES;   // 关掉视频窗后，另一半大卡丝滑铺满全屏
    [video close];
    [self sl_refreshSplitLayout:NO];
    sSLSplitSeamSnapBar = NO;
}

/// 点按接缝把手 ⇒ 比例回 0.50（并存盘）；混合态不改比例，只清弹性偏移。
+ (void)sl_splitResetRatio {
    if (!sSLSplitApplied) return;
    if ([[SLAppPicker shared] isShowing]) return;   // v0.1.196：选择器弹着时松手不算点按
    if (sSLSplitMixed) {
        if (fabs(sSLSplitMixedOffset) > 0.01) [self sl_splitMixedOffsetEnded];
        return;
    }
    sSLSplitRatioCache = -1.0;
    SLSplitSaveRatio(0.5);
    SLLog(@"[split] 接缝点按 ⇒ 比例回 0.50");
    [self sl_refreshSplitLayout:YES];
}

/// 分屏接管前的准备：记住进分屏前的形态与卡框（只记一次），禁掉自动吸附，
/// 形态强制回浮卡（槽位由分屏布局给，不再走挂靠/收纳）。
- (void)sl_splitPrepareFloatForLayout {
    if (!_splitActive) {
        _preSplitState = _state;
        if (!_preSplitVisualValid) {
            _preSplitVisualFrame = [self visualCardFrame];
            _preSplitVisualValid = YES;
        }
    }
    _autoDockPending = NO;
    _autoDockSeq++;
    if (_state == SLWindowStateStowed) _card.hidden = NO;
    if (_card.layer.mask) _card.layer.mask = nil;   // v0.1.155：清掉拖动中的等比裁剪 mask
    _state = SLWindowStateFloat;
    _splitActive = YES;
}

/// 接缝把手本地拖动（桌面态/本地路径；App 前台时由系统手势通道驱动同一套函数）
/// v0.1.195（S8）：改类方法 —— target 不再绑宿主实例，坐标基准每次从槽 0 现取。
+ (void)sl_splitSeamPan:(UIPanGestureRecognizer *)g {
    if ([[SLAppPicker shared] isShowing]) return;   // v0.1.196：选择器弹着时不吃接缝拖动
    if (sSLGlobalCtlKind == SLControlKindSplitSeam && sSLGlobalCtlDownTime > 0.0) return;   // 全局通道在驱动
    SLWindow *host = [self windowForSlot:0];
    UIView *root = host.rootViewController.view;
    CGPoint p = root ? [g locationInView:root] : CGPointZero;
    CGPoint tr = root ? [g translationInView:root] : CGPointZero;
    if (g.state == UIGestureRecognizerStateBegan) {
        sSLSplitSeamDragged = YES;
        sSLSplitSeamSwiped = NO;
        sSLSplitMixedOffset = 0.0;
        SLLog(@"[split] 接缝开始拖动 于=(%.0f,%.0f)", p.x, p.y);
    } else if (g.state == UIGestureRecognizerStateChanged) {
        sSLSplitSeamDragged = YES;
        // v0.1.166：横向占优 ⇒ 判定为左右轻扫换位，只拉长白条不改比例
        if (!sSLSplitSeamSwiped && fabs(tr.x) > 8.0 && fabs(tr.x) > fabs(tr.y) * 1.25) {
            sSLSplitSeamSwiped = YES;
        }
        if (sSLSplitSeamSwiped) {
            sSLSplitSeamStretch = MIN(1.0, fabs(tr.x) / 90.0);
            [SLWindow sl_refreshSplitLayout:NO];
            return;
        }
        if (sSLSplitMixed) {
            // v0.1.167：混合态上下拖不改比例，只给 ±8pt 弹性偏移
            sSLSplitMixedOffset = SLSplitMixedElasticMax * (tr.y / (fabs(tr.y) + 48.0));
            sSLSplitSeamStretch = MIN(1.0, fabs(tr.y) / 140.0);
            [SLWindow sl_refreshSplitLayout:NO];
            return;
        }
        sSLSplitSeamStretch = MIN(1.0, hypot(tr.x, tr.y) / 140.0);
        [SLWindow sl_splitDragToY:p.y];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (g.state == UIGestureRecognizerStateCancelled && !sSLSplitSeamDragged) return;
        CGPoint v = root ? [g velocityInView:root] : CGPointZero;
        BOOL swipe = NO;
        if (g.state == UIGestureRecognizerStateEnded && sSLSplitCloseIntent == 0 &&
            (fabs(tr.x) > 22.0 || (fabs(v.x) > 240.0 && fabs(tr.x) > 5.0)) &&
            fabs(tr.x) > fabs(tr.y)) {
            swipe = YES;
        }
        if (sSLSplitMixed) {
            BOOL wasDragged = sSLSplitSeamDragged;
            sSLSplitSeamDragged = NO;
            sSLSplitSeamSwiped = NO;
            BOOL vSwipe = NO;
            if (g.state == UIGestureRecognizerStateEnded && wasDragged &&
                (fabs(tr.y) > 22.0 || (fabs(v.y) > 240.0 && fabs(tr.y) > 5.0)) &&
                fabs(tr.y) > fabs(tr.x)) {
                vSwipe = YES;
            }
            if (wasDragged && swipe) [SLWindow sl_splitSwipeSwap];
            else if (wasDragged && vSwipe && tr.y < 0.0) [SLWindow sl_splitMixedExitKeepingBig];
            else if (wasDragged && vSwipe) [SLWindow sl_splitSwipeSwap];
            else if (wasDragged || g.state == UIGestureRecognizerStateCancelled ||
                     fabs(sSLSplitMixedOffset) > 0.01) {
                [SLWindow sl_splitMixedOffsetEnded];
            }
            return;
        }
        if (swipe) [SLWindow sl_splitSwipeSwap];
        else if (g.state == UIGestureRecognizerStateCancelled) [SLWindow sl_splitDragCancelled];   // v0.1.194：取消 ⇒ 放弃（不关窗）
        else [SLWindow sl_splitDragEnded];
        sSLSplitSeamDragged = NO;
        sSLSplitSeamSwiped = NO;
    }
}

/// 接缝把手本地点按 ⇒ 比例回 0.50
+ (void)sl_splitSeamTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if ([[SLAppPicker shared] isShowing]) return;   // v0.1.196：选择器弹着时松手不算点按
    if (sSLGlobalCtlKind == SLControlKindSplitSeam && sSLGlobalCtlDownTime > 0.0) return;
    [SLWindow sl_splitResetRatio];
}

/// v0.1.196：长按接缝把手（桌面/本地触摸路径）⇒ 弹选择器替换上半/下半分屏 App。
/// App 前台时由全局通道的 0.45s 定时器负责（这里只在非全局通道时兜底）。
+ (void)sl_splitSeamLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (sSLGlobalCtlKind == SLControlKindSplitSeam && sSLGlobalCtlDownTime > 0.0) return;
    if ([[SLAppPicker shared] isShowing]) return;
    [SLWindow sl_splitPromptReplaceAppAtHalf:[self sl_splitActiveHalfForReplace]];
}

@end

#pragma mark - 左右下角底角手势（v0.1.87 照抄 Hoerire/Free 的 CornerGestureEngine + RadialOverlay）

@interface SLTriggerView () <UIGestureRecognizerDelegate>
@end

@implementation SLTriggerView {
    SLRadialGestureRecognizer *_arc;
    __weak UIView *_recognizerHost;
    BOOL _fanActive;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        // 本视图只当几何标记（userInteractionEnabled=NO + hitTest 恒 nil），
        // 识别器挂到主屏 window 上：子视图照常收触摸，只有斜向拉出后才接管这次触摸。
        self.userInteractionEnabled = NO;
        _arc = [[SLRadialGestureRecognizer alloc] initWithTarget:self action:@selector(handleArcGesture:)];
        _arc.delegate = self;
        // 保持挂起（RadialKeepOpen）下的点选由扇形菜单自己提交
        [SLFanMenu shared].commitHandler = ^(NSString *bid, BOOL isMore) {
            if (isMore) [[SLAppPicker shared] show];
            else if (bid.length > 0) [SLWindow openOrFocusBundleId:bid fromCornerGesture:YES];
        };
    }
    return self;
}

- (void)attachRecognizerToHostView:(UIView *)hostView {
    UIView *target = hostView.window ?: hostView;
    if (!target || _recognizerHost == target) return;
    if (_arc.view) [_arc.view removeGestureRecognizer:_arc];
    [target addGestureRecognizer:_arc];
    _recognizerHost = target;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}

#pragma mark - UIGestureRecognizerDelegate

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != _arc) return YES;
    if (self.hidden || !self.window) return NO;
    // v0.1.91：系统手势全局通道已注册（能收到 App 前台触摸）⇒ 本地识别器让位，避免桌面双触发
    if (SLRadialSystemChannelActive()) return NO;
    return SLRadialEnabled();
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

#pragma mark - 扇形滑选

- (void)commitBundleId:(NSString *)bid isMore:(BOOL)isMore {
    if (isMore) {
        [[SLAppPicker shared] show];
    } else if (bid.length > 0) {
        [SLWindow openOrFocusBundleId:bid fromCornerGesture:YES];
    }
}

/// 松手收尾（对齐 Free 的 RadialHitRules.gestureReleaseTarget / releaseTarget）：
/// 入场未放行 + 保持挂起 ⇒ 只保留菜单不提交；没选中 ⇒ 保持挂起/收起；选中 ⇒ 提交。
- (void)finishArcGesture:(BOOL)cancelled {
    if (!_fanActive) return;
    _fanActive = NO;
    SLFanMenu *fan = [SLFanMenu shared];
    if (cancelled) {
        SLLog(@"[radial] 手势被取消 ⇒ 收起");
        [fan retract];
        return;
    }
    BOOL keepOpen = SLRadialKeepOpen();
    if (!fan.entrySettled && keepOpen) {
        SLLog(@"[radial] 松手 入场未放行 + 保持挂起 ⇒ 保留菜单（不提交）");
        [fan holdOpenClearingSelection];
        return;
    }
    NSInteger idx = fan.selectedIndex;
    if (idx < 0) {
        if (keepOpen) {
            SLLog(@"[radial] 松手 未选中 + 保持挂起 ⇒ 保留菜单");
            [fan holdOpenClearingSelection];
        } else {
            SLLog(@"[radial] 松手 未选中 ⇒ 收起");
            [fan retract];
        }
        return;
    }
    BOOL isMore = fan.selectedIsMore;
    NSString *bid = fan.selectedBundleId;
    if (isMore) SLLog(@"[radial] 松手 ⇒ 更多（弹窗选择）");
    else SLLog(@"[radial] 松手 ⇒ 打开小窗 %@", bid);
    [fan captureSelectedIcon];   // v0.1.128：浮窗从选中圆形图标里弹出
    [fan retract];   // v0.1.119：松手打开不震动（只在触发与滑选时震）
    [self commitBundleId:bid isMore:isMore];
}

- (void)handleArcGesture:(SLRadialGestureRecognizer *)g {
    CGPoint p = [g locationInView:self];
    switch (g.state) {
        case UIGestureRecognizerStateBegan: {
            _fanActive = YES;
            [[SLFanMenu shared] showLeftCorner:g.leftCorner atPoint:p];
            SLLog(@"[radial] 角手势开始 角=%@ 起点=(%.0f,%.0f)",
                  g.leftCorner ? @"左下" : @"右下", g.downPoint.x, g.downPoint.y);
            break;
        }
        case UIGestureRecognizerStateChanged:
            if (_fanActive) [[SLFanMenu shared] updateWithPoint:p];
            break;
        case UIGestureRecognizerStateEnded:
            [self finishArcGesture:NO];
            break;
        case UIGestureRecognizerStateCancelled:
            [self finishArcGesture:YES];
            break;
        default:
            break;
    }
}

@end
