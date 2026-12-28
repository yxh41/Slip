// 轻窗 Slip · SpringBoard 侧 PoC（iOS 16 roothide，v0.1.35 起双窗口多会话）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <objc/runtime.h>
#import <objc/message.h>

#import "SLConfig.h"
#import "SLWindow.h"
#import "SLSceneHost.h"
#import "SLAppSettings.h"

// SDK 里 SBHomeScreenViewController 只有前向声明，补继承以便编译期看到 view 属性。
@interface SBHomeScreenViewController : UIViewController
@end

static SLTriggerView *SLEnsureTriggerOnView(UIView *hostView) {
    if (!hostView) return nil;
    SLTriggerView *tv = nil;
    for (UIView *v in hostView.subviews) {
        if ([v isKindOfClass:[SLTriggerView class]]) { tv = (SLTriggerView *)v; break; }
    }
    if (!tv) {
        tv = [[SLTriggerView alloc] initWithFrame:hostView.bounds];
        tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [hostView addSubview:tv];
        SLLog(@"[trigger] 已挂到 %@", NSStringFromClass([hostView class]));
    }
    tv.frame = hostView.bounds;
    // 每次布局都尝试把识别器挂到（已存在的）主屏 window 上；viewDidLoad 时 window 还是 nil。
    [tv attachRecognizerToHostView:hostView];
    return tv;
}

%hook SBHomeScreenViewController

- (void)viewDidLoad {
    %orig;
    SLEnsureTriggerOnView(self.view);
}

- (void)viewDidLayoutSubviews {
    %orig;
    SLEnsureTriggerOnView(self.view);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SLEnsureTriggerOnView(self.view);
}

%end

// v0.1.6 场景保护：用户打开其他 App 时 SpringBoard 会把托管 App 的场景降级/回收 layer，
// 小窗随即变黑。借鉴 flyme-multitasking-ios 的 SceneLifecycle 做法：在降级管理器里
// 对受保护场景强制 deactivationReasons=0 / foreground=YES / backgrounded=NO。
%hook UIApplicationSceneDeactivationManager

- (void)_setDeactivationReasons:(unsigned long long)reasons
                        onScene:(id)scene
                   withSettings:(id)settings
                         reason:(id)reason {
    BOOL isProtected = SLIsProtectedScene(scene);
    SLLogDeactivationHookEntry(scene, isProtected, reasons);
    if (isProtected) {
        SLLogProtectedHit(reasons);
        SLPatchProtectedSceneSettings(settings);
        %orig(0, scene, settings, reason);
        return;
    }
    %orig;
}

- (void)amendSceneSettings:(id)settings forScene:(id)scene {
    %orig;
    if (SLIsProtectedScene(scene)) {
        SLPatchProtectedSceneSettings(settings);
    }
}

%end

// 受保护场景若仍被销毁（App 崩溃/被强杀），清理保护并通知 Slip 关闭窗口，避免留黑卡。
%hook SBDeviceApplicationSceneHandle

- (void)_didDestroyScene:(id)scene {
    BOOL wasProtected = SLIsProtectedScene(scene) || SLIsProtectedScene(self);
    %orig;
    if (wasProtected) {
        SLLog(@"[keeper] 受保护 scene 被销毁");
        // 已经确认销毁的是受保护场景：只解除这一条 scene 的保护（双窗口下别误清另一条），
        // 再让管理器逐会话认领失效的那条会话（另一个窗口不受影响）。
        SLClearProtectedScene(scene ?: self);
        [[SLSceneHost shared] protectedSceneDidDie];
    }
}

%end

// v0.1.54：对齐 flyme registerGlobalCornerGesture —— 真正能掐断「触摸进前台 App」的是
// _UISystemGestureManager 的全局手势仲裁（在 SpringBoard 把 IOHID 触摸分发给前台 scene 之前）。
// v0.1.48~53 全在其下游（UIApplication sendEvent: / UIWindow / host view），因此都挡不住抖音单击。
@interface SLDockSystemGestureRecognizer : UILongPressGestureRecognizer
@end

@implementation SLDockSystemGestureRecognizer
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)preventingGestureRecognizer {
    (void)preventingGestureRecognizer;
    return NO;
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)preventedGestureRecognizer {
    (void)preventedGestureRecognizer;
    return YES;
}
- (BOOL)shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)otherGestureRecognizer;
    return NO;
}
- (BOOL)shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)otherGestureRecognizer;
    return NO;
}
@end

static __unsafe_unretained UITouch *sSlDockClaimedTouch = nil;
static CGPoint sSlDockClaimedStart = CGPointZero;
static CFAbsoluteTime sSlDockTailUntil = 0.0;
static BOOL sSlDockClaimedInTrigger = NO;
static NSUInteger sSlDockBlockSeq = 0;
static NSUInteger sSlDockSwallowLogCount = 0;
static NSUInteger sSlDockControlLogCount = 0;

static SLDockSystemGestureRecognizer *sSlDockSystemGesture = nil;

@interface SLDockSystemGestureDelegate : NSObject <UIGestureRecognizerDelegate>
- (void)handleDockGesture:(UILongPressGestureRecognizer *)g;
@end

@implementation SLDockSystemGestureDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g != sSlDockSystemGesture) return NO;
    CGPoint p = [touch locationInView:nil];
    return [SLWindow hasDockedTapAtPoint:p] || [SLWindow hasSlipControlAtPoint:p];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != sSlDockSystemGesture) return NO;
    CGPoint p = [g locationInView:nil];
    return [SLWindow hasDockedTapAtPoint:p] || [SLWindow hasSlipControlAtPoint:p];
}
- (void)handleDockGesture:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:nil];
    // v0.1.64：浮卡把手/圆弧只借系统手势仲裁压住主屏手势，不吞触摸、不改形态
    if (![SLWindow hasDockedTapAtPoint:p]) {
        if ([SLWindow hasSlipControlAtPoint:p] && sSlDockControlLogCount < 8) {
            sSlDockControlLogCount++;
            SLLog(@"[window] 系统手势保护浮卡控制区 于=(%.0f,%.0f)", p.x, p.y);
        }
        return;
    }
    [SLWindow setDockedTapHostTouchBlocked:YES];
    // 同时让全局 sendEvent 兜底吞掉该手指后续 1.00s 事件（指针跨事件可能不稳，靠时间窗）
    sSlDockClaimedTouch = nil;
    sSlDockClaimedStart = p;
    sSlDockTailUntil = CFAbsoluteTimeGetCurrent() + 1.00;
    sSlDockClaimedInTrigger = NO;
    sSlDockBlockSeq++;
    if ([SLWindow handleGlobalDockedTouchAtPoint:p]) {
        SLLog(@"[window] 系统手势接管悬挂卡 于=(%.0f,%.0f)", p.x, p.y);
    } else {
        [SLWindow setDockedTapHostTouchBlocked:NO];
    }
}
@end

static SLDockSystemGestureDelegate *sSlDockSystemGestureDelegate = nil;

static void SLSlRegisterSystemGesture(void) {
    Class mgrCls = NSClassFromString(@"_UISystemGestureManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    id mgr = (mgrCls && [mgrCls respondsToSelector:sharedSel])
        ? ((id (*)(id, SEL))objc_msgSend)(mgrCls, sharedSel) : nil;
    SEL dcSel = NSSelectorFromString(@"displayConfiguration");
    id dc = ([UIScreen.mainScreen respondsToSelector:dcSel])
        ? ((id (*)(id, SEL))objc_msgSend)(UIScreen.mainScreen, dcSel) : nil;
    SEL idSel = NSSelectorFromString(@"identity");
    id identity = (dc && [dc respondsToSelector:idSel])
        ? ((id (*)(id, SEL))objc_msgSend)(dc, idSel) : nil;
    SEL regSel = NSSelectorFromString(@"addGestureRecognizer:toDisplayWithIdentity:");
    if (!mgr || !identity || ![mgr respondsToSelector:regSel]) {
        SLLog(@"[window] 系统手势管理器不可用 ⇒ 仅走全局 sendEvent 兜底");
        return;
    }
    sSlDockSystemGestureDelegate = [[SLDockSystemGestureDelegate alloc] init];
    SLDockSystemGestureRecognizer *g = [[SLDockSystemGestureRecognizer alloc]
        initWithTarget:sSlDockSystemGestureDelegate action:@selector(handleDockGesture:)];
    g.delegate = sSlDockSystemGestureDelegate;
    g.minimumPressDuration = 0.0;
    g.allowableMovement = CGFLOAT_MAX;
    g.cancelsTouchesInView = NO;   // v0.1.64：悬挂点按的吞串由 sendEvent 负责；这里取消会连带掐死自己的圆弧/把手 pan
    g.delaysTouchesBegan = NO;
    g.delaysTouchesEnded = NO;
    g.enabled = YES;
    ((void (*)(id, SEL, id, id))objc_msgSend)(mgr, regSel, g, identity);
    sSlDockSystemGesture = g;
    SLLog(@"[window] 系统手势管理器已注册 manager=%@ identity=%@", NSStringFromClass([mgr class]), identity);
}

// v0.1.48：卡内触摸被托管 scene 的 remote view / 更高层窗口抢走，从未进过 SLWindow 的
// hitTest / sendEvent: ⇒ 在 SpringBoard 的 UIApplication 事件总入口先于任何窗口分发拦截。
// v0.1.49：吞掉点击串 Moved/Ended（位移 <15pt）。
// v0.1.50：v0.1.49 只吞 Moved/Ended，Began 仍进了托管 App 的远程 scene 视图 ⇒ 抖音仍能识别 tap 暂停/播放。
// 命中悬挂卡时连 Began 一起吞，并按「指针 + 时间窗」兜底吞同一串的 Moved/Ended。
// v0.1.51：真机证明 v0.1.50 仍触发抖音暂停/播放——两处漏点：
//   ① handleDockShieldTouchDown → animateCardToFrame: 在 Began 当帧同步把 _state 切回 Float 并
//      syncChromeFrame，手指未抬就重新打开了托管 scene 交互（[SLWindow setDockedTapHostTouchBlocked:] 按住）；
//   ② 0.30s 时间窗短于恢复动画 0.30s + 抬手耗时，且 moved>=15pt 抖动会放行整串。
//   现在：非下角触发区起手 ⇒ 整串（Began/Moved/Ended）无条件吞到抬手，1.00s 时间窗兜底；
//   下角触发区起手仍保留位移 <15pt 才吞的规则，不破坏下角上滑开新窗。
static void SLSlEndDockTapSuppression(void) {
    sSlDockClaimedTouch = nil;
    sSlDockTailUntil = 0.0;
    sSlDockClaimedInTrigger = NO;
    sSlDockBlockSeq++;
    [SLWindow setDockedTapHostTouchBlocked:NO];
}

static void SLSlObserveHomeSwipeTouches(NSSet *touches);
static void SLSlRegisterHomeSwipeSystemGesture(void);

%hook UIApplication

- (void)sendEvent:(UIEvent *)event {
    // v0.1.66：上滑停驻改由 _UISystemGestureManager 的 SLHomeSwipeSystemGestureRecognizer 统一驱动，
    // 不再在 sendEvent 重复观察（避免双事件流与系统提前取消触摸）。
    if (event.type == UIEventTypeTouches) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        BOOL swallow = NO;
        for (UITouch *t in event.allTouches) {
            BOOL sameTouch = (sSlDockClaimedTouch && t == sSlDockClaimedTouch);
            BOOL tailWindow = (now < sSlDockTailUntil && t.phase != UITouchPhaseBegan);
            if (sameTouch || tailWindow) {
                CGPoint p = [t locationInView:nil];
                CGFloat moved = fabs(p.x - sSlDockClaimedStart.x) + fabs(p.y - sSlDockClaimedStart.y);
                BOOL ended = (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled);
                if (sSlDockClaimedInTrigger && moved >= 15.0 && !ended) {
                    SLSlEndDockTapSuppression();         // 触发区明显上滑 ⇒ 放行整串
                    continue;
                }
                swallow = YES;                           // 点击串一律吞到抬手，App 收不到任何触摸
                if (ended) SLSlEndDockTapSuppression();
                continue;
            }
            if (t.phase == UITouchPhaseBegan) {
                CGPoint p = [t locationInView:nil];
                CGSize scr = self.keyWindow ? self.keyWindow.bounds.size : [UIScreen mainScreen].bounds.size;
                CGFloat tw = SLTriggerZoneWidth(), th = SLTriggerZoneHeight();
                BOOL inTrigger = (p.y >= scr.height - th) &&
                                 (p.x <= tw || p.x >= scr.width - tw);
                BOOL blocked = !inTrigger;
                if (blocked) [SLWindow setDockedTapHostTouchBlocked:YES];
                BOOL hit = [SLWindow handleGlobalDockedTouchAtPoint:p];
                if (!hit) {
                    if (blocked) [SLWindow setDockedTapHostTouchBlocked:NO];
                } else {
                    sSlDockClaimedTouch = t;
                    sSlDockClaimedStart = p;
                    sSlDockTailUntil = now + 1.00;
                    sSlDockClaimedInTrigger = inTrigger;
                    NSUInteger seq = ++sSlDockBlockSeq;
                    if (blocked) {
                        swallow = YES;                   // 连 Began 一起吞，App 收不到任何触摸
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            if (seq == sSlDockBlockSeq) SLSlEndDockTapSuppression();
                        });
                        if (sSlDockSwallowLogCount < 8) {
                            sSlDockSwallowLogCount++;
                            SLLog(@"[window] 全局吞悬挂点击 Began 于=(%.0f,%.0f) 槽=悬挂", p.x, p.y);
                        }
                    }
                }
            }
        }
        if (swallow) return;
    }
    %orig;
}

%end

// ===== v0.1.60：系统原生上滑「悬停」⇒ 右上角占位提示框 ⇒ 手指移入松手直接悬挂右上角 =====
// v0.1.61：停驻判定改「0.05s 定频采样 + 0.10s 窗口内漂移 <=14pt」——v0.1.60 每次 Moved 都
// ++sSlHomeSwipeHoldSeq 重排 dispatch_after，手指轻微抖动/系统持续上报触摸事件时 0.10s 计时器
// 永远不成立（10 次起手只成功 1 次）。现在起手即开一个 0.05s 固定周期采样器，维护最近 3 个
// 样本（跨 0.10s），只与样本窗口比较漂移，不再受 Moved 频率影响；确认时不重新要求
// SLHomeDockEligible()（系统转场后 frontmostApplication 可能变 nil，改用起手缓存的 front）。
// 按用户要求不再自定义截触摸/长按确认，完全沿用系统原生上滑手势——只在 SpringBoard 的
// UIApplication sendEvent: 里观察触摸轨迹（不吞任何事件）：
// v0.1.65：确认窗口 0.10s→0.06s（0.02s 定频 × 3 样本），漂移 14→10pt，并加「窗口内上移 <=6pt」
// 速度门限：停住约 0.06s 即弹框，48~97ms 的短停顿也能触发，而持续快速上滑不会误弹。
// v0.1.66：真机按 App 统计发现 5 次确认的事件数全 >=16、未确认全 <=14 —— 瓶颈是系统手势
// 提前取消触摸，不是灵敏度。改由 _UISystemGestureManager 的 SLHomeSwipeSystemGestureRecognizer
// 统一驱动（平时 Possible 只观察、快速上滑照常回主屏；确认停住才 activateLock 压住系统手势锁定
// 后续 Moved/Ended），不再在 sendEvent: 重复观察。
// v0.1.67：最终触发方式改为「系统上滑缩小跟手的 App 卡片」接触右上角占位框 —— 卡片与占位框
// 接触（矩形相交，含 8pt 容差）即就绪并高亮「松手悬挂」，松手才真正悬挂；不松手把卡片移开
// （不再接触）就绪态立刻解除，松手时交还系统正常回主屏。因此不再要求手指精确拖进占位框。
//   ① 全屏 App 底部中段(30%~70%、底 100pt)起手，系统原生上滑到 >=90pt 后手指停住不放手
//      (0.06s 内漂移 <=10pt 且上移 <=6pt) ⇒ 右上角出现占位提示框；
//   ② 继续上滑：系统把当前 App 缩成卡片跟手移动/缩小，卡片接触占位框 ⇒ 就绪高亮「松手悬挂」；
//      卡片移开（不再接触占位框）⇒ 就绪解除；
//   ③ 就绪态松手 ⇒ [SLWindow openFullscreenAppAsSmallWindow:缓存前台 dockedTopRight:YES]
//      直接把当前 App 收成右上角悬挂小窗；
//   ④ 停驻前松手、就绪解除后松手、手指回落(<40pt) ⇒ 不做任何干预，系统正常回主屏。
// 起手时缓存前台 bundleID，避免系统转场后 frontmostApplication 变 nil。

static const CGFloat SLHomeSwipeZoneHeight = 100.0;
static const CGFloat SLHomeSwipeHoldUp = 90.0;
static const NSTimeInterval SLHomeSwipeSampleInterval = 0.02;
static const NSInteger SLHomeSwipeStillSamples = 3;    // 3 * 0.02s = 0.06s 采样窗口
static const NSTimeInterval SLHomeSwipeStillInterval = 0.06;
static const CGFloat SLHomeSwipeStillDelta = 10.0;
static const CGFloat SLHomeSwipeStillUpDelta = 6.0;    // v0.1.65：窗口内继续上移 <=6pt 才算停住
static const CGFloat SLHomeSwipeCancelUp = 40.0;

static BOOL SLHomeDockPointInZone(CGPoint p, CGRect bounds) {
    CGFloat w = CGRectGetWidth(bounds);
    if (p.x < CGRectGetMinX(bounds) + w * 0.30) return NO;
    if (p.x > CGRectGetMinX(bounds) + w * 0.70) return NO;
    if (p.y < CGRectGetMaxY(bounds) - SLHomeSwipeZoneHeight) return NO;
    return YES;
}

static BOOL SLHomeDockLocked(void) {
    Class ls = NSClassFromString(@"SBLockScreenManager");
    id mgr = (ls && [ls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(ls, @selector(sharedInstance)) : nil;
    SEL visSel = NSSelectorFromString(@"isLockScreenVisible");
    if (mgr && [mgr respondsToSelector:visSel]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, visSel);
    }
    return NO;
}

static NSString *SLHomeDockIdentifierFromApp(id app) {
    if (!app) return nil;
    for (NSString *selName in @[ @"bundleIdentifier", @"displayIdentifier", @"applicationIdentifier" ]) {
        SEL s = NSSelectorFromString(selName);
        if ([app respondsToSelector:s]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(app, s);
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
        }
    }
    return nil;
}

/// 当前全屏前台 App 的 bundleID：① SBMainWorkspace.frontmostApplication ② UIApplication
/// _accessibilityFrontMostApplication（桌面返回 nil / com.apple.springboard，正确拒绝）。
static NSString *SLHomeDockFrontmostBundleId(void) {
    Class wsCls = NSClassFromString(@"SBMainWorkspace");
    id ws = (wsCls && [wsCls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(wsCls, @selector(sharedInstance)) : nil;
    SEL fmSel = NSSelectorFromString(@"frontmostApplication");
    id app = (ws && [ws respondsToSelector:fmSel])
        ? ((id (*)(id, SEL))objc_msgSend)(ws, fmSel) : nil;
    NSString *bid = SLHomeDockIdentifierFromApp(app);
    if (bid.length > 0) return bid;
    UIApplication *sb = [UIApplication sharedApplication];
    SEL accSel = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if ([sb respondsToSelector:accSel]) {
        bid = SLHomeDockIdentifierFromApp(((id (*)(id, SEL))objc_msgSend)(sb, accSel));
        if (bid.length > 0) return bid;
    }
    return nil;
}

/// v0.1.60：只认我们自己的选择器/设置页窗口(1002)，不再全量扫描系统窗口
/// （v0.1.59 的 1002~2090 全量扫描把正常场景全拒成 遮挡=1）。
static BOOL SLHomeDockOverlayWindowVisible(void) {
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.hidden || w.windowLevel < UIWindowLevelStatusBar + 2.0) continue;
        UIViewController *root = w.rootViewController;
        UINavigationController *nav = [root isKindOfClass:[UINavigationController class]]
            ? (UINavigationController *)root : nil;
        NSString *top = NSStringFromClass([nav.topViewController class]);
        if ([top isEqualToString:@"SLAppPickerController"] ||
            [top isEqualToString:@"SLAppSettingsController"]) return YES;
    }
    return NO;
}

/// 守门：没开着小窗 + 未锁屏 + 无选择器/设置页 + 前台是普通 App（不是 SpringBoard / 桌面）。
static BOOL SLHomeDockEligible(void) {
    if ([SLWindow hasOpenWindow]) return NO;
    if (SLHomeDockLocked()) return NO;
    if (SLHomeDockOverlayWindowVisible()) return NO;
    NSString *front = SLHomeDockFrontmostBundleId();
    if (front.length == 0) return NO;
    if ([front isEqualToString:@"com.apple.springboard"]) return NO;
    return YES;
}

@interface SLHomeSwipeSystemGestureRecognizer : UIGestureRecognizer {
    BOOL _locked;
}
- (void)activateLock;
@end
static __unsafe_unretained SLHomeSwipeSystemGestureRecognizer *sSlHomeSwipeSystemGesture = nil;
static __unsafe_unretained UITouch *sSlHomeSwipeTouch = nil;
static NSString *sSlHomeSwipeFront = nil;
static CGPoint sSlHomeSwipeStart = CGPointZero;
static CGPoint sSlHomeSwipeLast = CGPointZero;
static BOOL sSlHomeSwipePaused = NO;
static BOOL sSlHomeSwipeHot = NO;
static BOOL sSlHomeSwipeReachedHold = NO;
static CGFloat sSlHomeSwipeMaxUp = 0.0;
static NSUInteger sSlHomeSwipeMoveCount = 0;
static NSUInteger sSlHomeSwipeToken = 0;
static NSUInteger sSlHomeSwipeBeginLogCount = 0;
static NSUInteger sSlHomeSwipeDupBeginLogCount = 0;
static NSUInteger sSlHomeSwipeDiagLogCount = 0;
static CGPoint sSlHomeSwipeSamples[SLHomeSwipeStillSamples];
static NSInteger sSlHomeSwipeSampleCount = 0;
static dispatch_source_t sSlHomeSwipeTimer = nil;
// v0.1.68：系统上滑卡片（switcher 卡片视图）弱引用缓存与诊断计数
// 缓存视图必须逐次通过「屏内交集 + 手指命中」校验，失效立即重扫（系统复用同一视图挪到相邻页）
static __weak UIView *sSlHomeSwipeCardView = nil;
static NSUInteger sSlHomeSwipeCardDiagCount = 0;
static NSUInteger sSlHomeSwipeCardRectLogCount = 0;
static CFAbsoluteTime sSlHomeSwipeCardScanAt = 0.0;
static CFAbsoluteTime sSlHomeSwipeCardLogAt = 0.0;

static void SLSlStopHomeSwipeSampler(void) {
    if (sSlHomeSwipeTimer) {
        dispatch_source_cancel(sSlHomeSwipeTimer);
        sSlHomeSwipeTimer = nil;
    }
}

/// v0.1.61 / v0.1.65：0.02s 定频采样器，维护最近 3 个触摸点（跨 0.06s）。
/// 与 v0.1.60 的 dispatch_after 不同，Moved 事件频率/微抖动不再重排或取消计时器。
static void SLSlStartHomeSwipeSampler(NSUInteger token) {
    SLSlStopHomeSwipeSampler();
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    if (!timer) return;
    dispatch_source_set_timer(timer,
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SLHomeSwipeSampleInterval * NSEC_PER_SEC)),
        (uint64_t)(SLHomeSwipeSampleInterval * NSEC_PER_SEC),
        (uint64_t)(0.005 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        if (sSlHomeSwipeToken != token || !sSlHomeSwipeTouch || sSlHomeSwipePaused) {
            SLSlStopHomeSwipeSampler();
            return;
        }
        // 环形窗口：samples[0] 最新，samples[2] 约 0.06s 前
        for (NSInteger i = SLHomeSwipeStillSamples - 1; i > 0; i--) {
            sSlHomeSwipeSamples[i] = sSlHomeSwipeSamples[i - 1];
        }
        sSlHomeSwipeSamples[0] = sSlHomeSwipeLast;
        if (sSlHomeSwipeSampleCount < SLHomeSwipeStillSamples) sSlHomeSwipeSampleCount++;
        if (sSlHomeSwipeSampleCount < SLHomeSwipeStillSamples) return;

        CGFloat up = sSlHomeSwipeStart.y - sSlHomeSwipeLast.y;
        if (up < SLHomeSwipeHoldUp) return;

        CGFloat maxDrift = 0.0;
        for (NSInteger i = 1; i < SLHomeSwipeStillSamples; i++) {
            CGFloat d = hypot(sSlHomeSwipeSamples[0].x - sSlHomeSwipeSamples[i].x,
                              sSlHomeSwipeSamples[0].y - sSlHomeSwipeSamples[i].y);
            if (d > maxDrift) maxDrift = d;
        }
        // v0.1.65 速度门限：窗口内几乎不再向上移动（最老样本 y - 最新样本 y <=6pt），
        // 避免手指仍在缓慢上滑时误弹占位框。
        CGFloat upDelta = sSlHomeSwipeSamples[SLHomeSwipeStillSamples - 1].y - sSlHomeSwipeSamples[0].y;
        // 确认时不再调用 SLHomeDockEligible()：系统原生悬停可能已让 frontmostApplication 变 nil，
        // 起手已缓存前台 bundleID，这里只检查没有被别的小窗/锁屏占住。
        if (maxDrift <= SLHomeSwipeStillDelta && upDelta <= SLHomeSwipeStillUpDelta &&
            ![SLWindow hasOpenWindow] && !SLHomeDockLocked() && sSlHomeSwipeFront.length > 0) {
            sSlHomeSwipePaused = YES;
            [SLWindow showTopRightDockHint:YES hot:NO];
            [sSlHomeSwipeSystemGesture activateLock];   // v0.1.66：此刻才压住系统主屏手势并锁定后续 Moved
            SLLog(@"[window] 上滑停驻 悬停确认 上滑=%.0fpt 前台=%@ 漂移=%.1fpt 上移=%.1fpt ⇒ 右上角占位框已显示（移入松手即悬挂）",
                  up, sSlHomeSwipeFront, maxDrift, upDelta);
            SLSlStopHomeSwipeSampler();
        }
    });
    sSlHomeSwipeTimer = timer;
    dispatch_resume(timer);
}

static void SLSlResetHomeSwipe(void) {
    sSlHomeSwipeToken++;
    SLSlStopHomeSwipeSampler();
    sSlHomeSwipeTouch = nil;
    sSlHomeSwipeFront = nil;
    sSlHomeSwipeStart = CGPointZero;
    sSlHomeSwipeLast = CGPointZero;
    sSlHomeSwipePaused = NO;
    sSlHomeSwipeHot = NO;
    sSlHomeSwipeReachedHold = NO;
    sSlHomeSwipeMaxUp = 0.0;
    sSlHomeSwipeMoveCount = 0;
    sSlHomeSwipeSampleCount = 0;
    sSlHomeSwipeCardView = nil;
    sSlHomeSwipeCardRectLogCount = 0;
    sSlHomeSwipeCardScanAt = 0.0;
    sSlHomeSwipeCardLogAt = 0.0;
    for (NSInteger i = 0; i < SLHomeSwipeStillSamples; i++) sSlHomeSwipeSamples[i] = CGPointZero;
    [SLWindow showTopRightDockHint:NO hot:NO];
}

/// v0.1.63：SpringBoard 进程里系统手势网关会把同一根手指分发出两份 UITouch 对象
/// （真机日志见 3ms 内同坐标重复「观察起手」）。按轨迹坐标认同一根手指，不绑死单一指针。
static BOOL SLSlHomeSwipeTouchMatches(UITouch *t) {
    if (!sSlHomeSwipeTouch) return NO;
    if (t == sSlHomeSwipeTouch) return YES;
    CGPoint p = [t locationInView:nil];
    return hypot(p.x - sSlHomeSwipeLast.x, p.y - sSlHomeSwipeLast.y) <= 60.0;
}

// ===== v0.1.67：读取系统主屏手势缩出来的「当前 App 卡片」真实屏幕矩形 =====
// 上滑停住后占位框出现，用户继续上滑时系统会把当前 App 缩成圆角卡片跟手移动/缩小；
// 卡片与右上角占位框「接触」（矩形相交）即就绪（占位框高亮「松手悬挂」），松手才真正悬挂；
// 不松手把卡片移开（不再接触）就绪态立刻解除，松手时系统照常回桌面 ⇒ 中途可反悔。
// 卡片视图只在 SpringBoard 的 switcher 视图树里（SBFluidSwitcherItemContainer /
// SBAppSwitcherPageView / *SwitcherSceneLiveContentOverlay 一类），取其 presentationLayer
// 变换链换算到屏幕坐标；读不到（类名不符/不在层级）则退化为旧的手指进入占位框判定。
static BOOL SLSlNameContainsAny(NSString *s, NSArray<NSString *> *keys) {
    if (s.length == 0) return NO;
    for (NSString *k in keys) {
        if ([s rangeOfString:k].location != NSNotFound) return YES;
    }
    return NO;
}

/// 把图层内一点按 presentationLayer 的真实变换（transform/position/anchorPoint）逐层映射到 window 坐标系。
static CGPoint SLSlLayerPointToRoot(CGPoint p, CALayer *layer) {
    CALayer *cur = layer;
    NSInteger guard = 0;
    while (cur && guard++ < 80) {
        CALayer *st = cur.presentationLayer ?: cur;
        CGRect b = st.bounds;
        CGPoint anchor = CGPointMake(b.origin.x + st.anchorPoint.x * b.size.width,
                                     b.origin.y + st.anchorPoint.y * b.size.height);
        CATransform3D t = st.transform;
        CGFloat qx = p.x - anchor.x, qy = p.y - anchor.y;
        p = CGPointMake(st.position.x + t.m41 + t.m11 * qx + t.m21 * qy,
                        st.position.y + t.m42 + t.m12 * qx + t.m22 * qy);
        cur = cur.superlayer;
    }
    return p;
}

/// 视图在当前动画帧里的真实屏幕矩形（模型值 + presentationLayer 变换链）。
static CGRect SLSlPresentationRectInWindow(UIView *v) {
    CALayer *l = v.layer;
    if (!l) return CGRectZero;
    CALayer *st = l.presentationLayer ?: l;
    CGRect b = st.bounds;
    CGPoint pts[4] = {
        { b.origin.x, b.origin.y },
        { CGRectGetMaxX(b), b.origin.y },
        { CGRectGetMaxX(b), CGRectGetMaxY(b) },
        { b.origin.x, CGRectGetMaxY(b) }
    };
    CGFloat minX = CGFLOAT_MAX, minY = CGFLOAT_MAX, maxX = -CGFLOAT_MAX, maxY = -CGFLOAT_MAX;
    for (int i = 0; i < 4; i++) {
        CGPoint m = SLSlLayerPointToRoot(pts[i], l);
        if (m.x < minX) minX = m.x;
        if (m.y < minY) minY = m.y;
        if (m.x > maxX) maxX = m.x;
        if (m.y > maxY) maxY = m.y;
    }
    if (maxX <= minX || maxY <= minY) return CGRectZero;
    return CGRectMake(minX, minY, maxX - minX, maxY - minY);
}

/// v0.1.68：候选卡片必须与屏幕有足够交集（排除 switcher 左右相邻页的整屏 page view）。
static BOOL SLSlCardRectOnScreen(CGRect r, CGRect screen) {
    if (CGRectIsEmpty(r) || CGRectIsNull(r)) return NO;
    CGRect inter = CGRectIntersection(r, screen);
    if (CGRectIsNull(inter) || CGRectIsEmpty(inter)) return NO;
    return inter.size.width >= screen.size.width * 0.35 &&
           inter.size.height >= screen.size.height * 0.35;
}

/// v0.1.68：候选打分 —— 手指所在卡片绝对优先，其次按屏内交集面积、离手指距离排序。
/// 旧版「面积最大」会选中 390x844 的相邻整屏页，输给跟手缩小的当前卡片。
static CGFloat SLSlCardScore(CGRect r, CGPoint finger, CGRect screen) {
    CGRect inter = CGRectIntersection(r, screen);
    CGFloat area = CGRectIsNull(inter) ? 0.0 : inter.size.width * inter.size.height;
    CGPoint center = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    CGFloat dist = hypot(center.x - finger.x, center.y - finger.y);
    BOOL containsFinger = CGRectContainsPoint(CGRectInset(r, -30.0, -30.0), finger);
    CGFloat screenArea = screen.size.width * screen.size.height;
    return area + (containsFinger ? screenArea * 2.0 : 0.0) - dist * 500.0;
}

static void SLSlScanForSwipeCard(UIView *v, CGRect screen, CGPoint finger,
                                 NSInteger depth, NSInteger *visited,
                                 UIView **bestView, CGRect *bestRect, CGFloat *bestScore,
                                 NSMutableArray *diag) {
    if (!v || depth > 64 || *visited > 6000) return;
    (*visited)++;
    NSString *cn = NSStringFromClass([v class]);
    CGRect r = SLSlPresentationRectInWindow(v);
    UIWindow *win = (UIWindow *)([v isKindOfClass:[UIWindow class]] ? (UIWindow *)v : v.window);
    if (win) { r.origin.x += win.frame.origin.x; r.origin.y += win.frame.origin.y; }
    CGFloat area = r.size.width * r.size.height;
    CGFloat screenArea = screen.size.width * screen.size.height;
    BOOL big = (area > screenArea * 0.18 && area < screenArea * 1.25 &&
                SLSlCardRectOnScreen(r, screen));
    if (big) {
        // 系统 App 卡片候选：switcher 的卡片容器 / 页面视图 / 全屏 live overlay
        if (SLSlNameContainsAny(cn, @[ @"SBFluidSwitcherItemContainer",
                                      @"AppSwitcherPageView",
                                      @"SwitcherPageView",
                                      @"SwitcherSceneLiveContentOverlay" ])) {
            CGFloat score = SLSlCardScore(r, finger, screen);
            if (score > *bestScore) {
                *bestScore = score;
                *bestView = v;
                *bestRect = r;
            }
        }
        if (diag.count < 16 && ![cn hasPrefix:@"SL"] && ![cn hasPrefix:@"_UI"] &&
            ![cn hasPrefix:@"UI"] && ![cn hasPrefix:@"FB"]) {
            [diag addObject:[NSString stringWithFormat:@"%@=%@", cn, NSStringFromCGRect(r)]];
        }
    }
    for (UIView *sub in v.subviews) {
        SLSlScanForSwipeCard(sub, screen, finger, depth + 1, visited,
                             bestView, bestRect, bestScore, diag);
    }
}

/// v0.1.68：找当前承载跟手 App 卡片的视图。
/// 缓存视图可能被系统复用挪到相邻页（真机日志出现 -414/-828/-1242 等），
/// 所以每次必须校验「仍与屏幕大面积相交且包含手指」，失效立即重扫。
static UIView *SLSlHomeSwipeCardView(CGPoint finger) {
    CGRect screen = [UIScreen mainScreen].bounds;
    if (sSlHomeSwipeCardView && sSlHomeSwipeCardView.window) {
        CGRect r = SLSlPresentationRectInWindow(sSlHomeSwipeCardView);
        UIWindow *win = (UIWindow *)([sSlHomeSwipeCardView isKindOfClass:[UIWindow class]]
            ? (UIWindow *)sSlHomeSwipeCardView : sSlHomeSwipeCardView.window);
        if (win) { r.origin.x += win.frame.origin.x; r.origin.y += win.frame.origin.y; }
        if (SLSlCardRectOnScreen(r, screen) &&
            CGRectContainsPoint(CGRectInset(r, -40.0, -40.0), finger)) {
            return sSlHomeSwipeCardView;
        }
        sSlHomeSwipeCardView = nil;
    }
    // 没找到有效候选时最多每 0.02s 扫一次，避免 Moved 高频事件里反复遍历窗口树
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - sSlHomeSwipeCardScanAt < 0.02) return nil;
    sSlHomeSwipeCardScanAt = now;
    UIApplication *app = [UIApplication sharedApplication];
    UIView *best = nil;
    CGRect bestRect = CGRectZero;
    CGFloat bestScore = -CGFLOAT_MAX;
    NSMutableArray *diag = [NSMutableArray array];
    NSInteger visited = 0;
    for (UIWindow *w in app.windows) {
        if (w.hidden || w.alpha < 0.01) continue;
        if ([w isKindOfClass:[SLWindow class]]) continue;
        if ([NSStringFromClass([w class]) rangeOfString:@"SLDockHintWindow"].location != NSNotFound) continue;
        SLSlScanForSwipeCard(w, screen, finger, 0, &visited, &best, &bestRect, &bestScore, diag);
    }
    if (best) {
        sSlHomeSwipeCardView = best;
        return best;
    }
    if (diag.count > 0 && sSlHomeSwipeCardDiagCount < 3) {
        sSlHomeSwipeCardDiagCount++;
        SLLog(@"[window] 上滑停驻 未见卡片候选 扫过=%ld 个视图，大视图类名=%@",
              (long)visited, [diag componentsJoinedByString:@" | "]);
    }
    return nil;
}

/// 当前系统 App 卡片的屏幕矩形（读不到返回零矩形）。
static CGRect SLSlHomeSwipeCardRect(CGPoint finger) {
    UIView *v = SLSlHomeSwipeCardView(finger);
    if (!v) return CGRectZero;
    CGRect r = SLSlPresentationRectInWindow(v);
    UIWindow *win = (UIWindow *)([v isKindOfClass:[UIWindow class]] ? (UIWindow *)v : v.window);
    if (win) { r.origin.x += win.frame.origin.x; r.origin.y += win.frame.origin.y; }
    return r;
}

/// 就绪判定：卡片接触占位框（读不到卡片则退化为手指在占位框内）。
static BOOL SLSlHomeSwipeHotAtPoint(CGPoint p, CGRect *cardOut, BOOL *cardKnownOut) {
    CGRect card = SLSlHomeSwipeCardRect(p);
    BOOL known = !CGRectIsEmpty(card) && !CGRectIsNull(card);
    if (cardOut) *cardOut = card;
    if (cardKnownOut) *cardKnownOut = known;
    if (known) {
        BOOL hot = [SLWindow cardRectTouchesTopRightDockHint:card];
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        // v0.1.68：限频留痕（接触态变化或每 0.25s），便于核对每一帧的卡片矩形
        if (sSlHomeSwipeCardRectLogCount < 12 &&
            (now - sSlHomeSwipeCardLogAt >= 0.25 || hot != sSlHomeSwipeHot)) {
            sSlHomeSwipeCardRectLogCount++;
            sSlHomeSwipeCardLogAt = now;
            SLLog(@"[window] 上滑停驻 卡片 已识别 类=%@ 矩形=%@ 于=(%.0f,%.0f) 接触=%@",
                  NSStringFromClass([sSlHomeSwipeCardView class]),
                  NSStringFromCGRect(card), p.x, p.y, hot ? @"是" : @"否");
        }
        return hot;
    }
    return [SLWindow pointInTopRightDockHint:p];
}

static void SLSlObserveHomeSwipeTouches(NSSet *touches) {
    if (!touches || touches.count == 0) return;
    CGRect bounds = [UIScreen mainScreen].bounds;
    for (UITouch *t in touches) {
        UITouchPhase ph = t.phase;
        CGPoint p = [t locationInView:nil];
        if (ph == UITouchPhaseBegan) {
            if (sSlHomeSwipeTouch) {
                // v0.1.63：同一次起手的第二份 Began ⇒ 不重置、不重复打日志；
                // 若本事件里没有正在追踪的那根 touch，改绑到这一根，让它的 Moved/Ended 能接上。
                if (hypot(p.x - sSlHomeSwipeStart.x, p.y - sSlHomeSwipeStart.y) <= 30.0) {
                    BOOL trackedInEvent = NO;
                    for (UITouch *x in touches) {
                        if (x == sSlHomeSwipeTouch) { trackedInEvent = YES; break; }
                    }
                    if (!trackedInEvent) sSlHomeSwipeTouch = t;
                    if (sSlHomeSwipeDupBeginLogCount < 3) {
                        sSlHomeSwipeDupBeginLogCount++;
                        SLLog(@"[window] 上滑停驻 忽略重复起手 于=(%.0f,%.0f) 前台=%@（双事件流合并）",
                              p.x, p.y, sSlHomeSwipeFront);
                    }
                }
                continue;
            }
            if (!SLHomeDockEligible()) continue;
            if (!SLHomeDockPointInZone(p, bounds)) continue;
            NSString *front = SLHomeDockFrontmostBundleId();
            if (front.length == 0 || [front isEqualToString:@"com.apple.springboard"]) continue;
            sSlHomeSwipeToken++;
            sSlHomeSwipeTouch = t;
            sSlHomeSwipeFront = front;
            sSlHomeSwipeStart = p;
            sSlHomeSwipeLast = p;
            sSlHomeSwipePaused = NO;
            sSlHomeSwipeHot = NO;
            sSlHomeSwipeReachedHold = NO;
            sSlHomeSwipeMaxUp = 0.0;
            sSlHomeSwipeMoveCount = 0;
            sSlHomeSwipeSampleCount = 0;
            for (NSInteger i = 0; i < SLHomeSwipeStillSamples; i++) sSlHomeSwipeSamples[i] = p;
            SLSlStartHomeSwipeSampler(sSlHomeSwipeToken);
            if (sSlHomeSwipeBeginLogCount < 10) {
                sSlHomeSwipeBeginLogCount++;
                SLLog(@"[window] 上滑停驻 观察起手 于=(%.0f,%.0f) 前台=%@（系统原生上滑 ≥%.0fpt 后停住不放手 ⇒ 右上角出占位框）",
                      p.x, p.y, front, SLHomeSwipeHoldUp);
            }
        } else if (sSlHomeSwipeTouch) {
            if (!SLSlHomeSwipeTouchMatches(t)) continue;
            if (t != sSlHomeSwipeTouch) sSlHomeSwipeTouch = t;   // 跟随当前有事件上报的那根
            if (ph == UITouchPhaseMoved) {
                CGFloat up = sSlHomeSwipeStart.y - p.y;
                sSlHomeSwipeMoveCount++;
                if (up > sSlHomeSwipeMaxUp) sSlHomeSwipeMaxUp = up;
                if (up >= 40.0 && sSlHomeSwipeMoveCount == 1 && sSlHomeSwipeDiagLogCount < 60) {
                    sSlHomeSwipeDiagLogCount++;
                    SLLog(@"[window] 上滑停驻 首个明显上滑 上滑=%.0fpt 前台=%@", up, sSlHomeSwipeFront);
                }
                if (!sSlHomeSwipePaused) {
                    if (up >= SLHomeSwipeHoldUp && !sSlHomeSwipeReachedHold) {
                        sSlHomeSwipeReachedHold = YES;
                        if (sSlHomeSwipeDiagLogCount < 60) {
                            sSlHomeSwipeDiagLogCount++;
                            SLLog(@"[window] 上滑停驻 达阈值 上滑=%.0fpt 前台=%@（%.2fs 定频采样，%.2fs 内漂移 <=%.0fpt 且上移 <=%.0fpt 确认悬停）",
                                  up, sSlHomeSwipeFront, SLHomeSwipeSampleInterval,
                                  SLHomeSwipeStillInterval, SLHomeSwipeStillDelta, SLHomeSwipeStillUpDelta);
                        }
                    }
                } else {
                    if (up < SLHomeSwipeCancelUp) {
                        sSlHomeSwipePaused = NO;
                        sSlHomeSwipeHot = NO;
                        [SLWindow showTopRightDockHint:NO hot:NO];
                        SLLog(@"[window] 上滑停驻 手指回落取消悬停 上滑=%.0fpt", up);
                    } else {
                        // v0.1.67：系统 App 卡片接触右上角占位框 ⇒ 就绪（松手才悬挂）；移开即解除
                        CGRect card = CGRectZero;
                        BOOL cardKnown = NO;
                        BOOL hot = SLSlHomeSwipeHotAtPoint(p, &card, &cardKnown);
                        if (hot != sSlHomeSwipeHot) {
                            sSlHomeSwipeHot = hot;
                            [SLWindow showTopRightDockHint:YES hot:hot];
                            SLLog(@"[window] 上滑停驻 卡片%@右上角占位框 卡片=%@ 于=(%.0f,%.0f) ⇒ %@",
                                  hot ? @"接触" : @"离开",
                                  cardKnown ? NSStringFromCGRect(card) : @"未读到(退化为手指判定)",
                                  p.x, p.y, hot ? @"松手即悬挂" : @"移开取消");
                        }
                    }
                }
                sSlHomeSwipeLast = p;
            } else if (ph == UITouchPhaseEnded || ph == UITouchPhaseCancelled) {
                // v0.1.67：松手时以「系统 App 卡片是否接触右上角占位框」为准（松手才触发悬挂）
                CGRect endCard = CGRectZero;
                BOOL endCardKnown = NO;
                BOOL endHot = sSlHomeSwipePaused && ph == UITouchPhaseEnded
                    ? SLSlHomeSwipeHotAtPoint(p, &endCard, &endCardKnown) : NO;
                if (sSlHomeSwipePaused && ph == UITouchPhaseEnded && endHot) {
                    NSString *front = sSlHomeSwipeFront;
                    SLLog(@"[window] 上滑停驻 松手（卡片接触右上角占位框 卡片=%@）⇒ 直接悬挂右上角 前台=%@",
                          endCardKnown ? NSStringFromCGRect(endCard) : @"未读到", front);
                    [SLWindow showTopRightDockHint:NO hot:NO];
                    [SLWindow openFullscreenAppAsSmallWindow:front dockedTopRight:YES];
                    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
                    [fb impactOccurred];
                } else if (sSlHomeSwipePaused) {
                    SLLog(@"[window] 上滑停驻 松手时卡片未接触占位框（已移开）⇒ 交还系统（正常回主屏） 卡片=%@ 于=(%.0f,%.0f)",
                          endCardKnown ? NSStringFromCGRect(endCard) : @"未读到", p.x, p.y);
                }
                // v0.1.62：所有候选起手都留痕，后续未触发时可直接看出 Moved 是否到达、峰值和相位
                if (sSlHomeSwipeDiagLogCount < 60) {
                    sSlHomeSwipeDiagLogCount++;
                    SLLog(@"[window] 上滑停驻 观察结束 峰值=%.0fpt 末次=%.0fpt 事件=%lu 前台=%@ 相位=%@",
                          sSlHomeSwipeMaxUp, sSlHomeSwipeStart.y - p.y,
                          (unsigned long)sSlHomeSwipeMoveCount, sSlHomeSwipeFront,
                          ph == UITouchPhaseCancelled ? @"被系统取消" : @"松手");
                }
                SLSlResetHomeSwipe();
            }
        }
    }
}


// ===== v0.1.66：系统手势仲裁层接管底部中段上滑 =====
// 识别器平时保持 Possible，只观察轨迹（canBePreventedByGestureRecognizer=NO ⇒ 系统主屏手势
// 无法把我们 fail 掉，快速上滑回主屏照常）；只有采样器确认「停住 ≥0.06s」才 activateLock
// 进入 Began，此刻 canPreventGestureRecognizer=YES 压住系统主屏手势并锁定后续 Moved/Ended，
// 从而跨 App 不再被系统提前取消触摸。cancelsTouchesInView=NO 不吞前台 App 的触摸。
@interface SLHomeSwipeSystemGestureDelegate : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SLHomeSwipeSystemGestureDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g != sSlHomeSwipeSystemGesture) return NO;
    if (sSlHomeSwipeTouch) return YES;   // 已跟踪中的手指持续接收（滑出底部区也继续）
    if (!SLHomeDockEligible()) return NO;
    return SLHomeDockPointInZone([touch locationInView:nil], [UIScreen mainScreen].bounds);
}
@end

@implementation SLHomeSwipeSystemGestureRecognizer
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)preventingGestureRecognizer {
    (void)preventingGestureRecognizer;
    return NO;   // 系统主屏手势不能 fail 掉我们的观察流
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)preventedGestureRecognizer {
    (void)preventedGestureRecognizer;
    return _locked;   // 未确认停住前不压系统手势，快速上滑回主屏完全不受影响
}
- (void)activateLock {
    if (_locked || self.state != UIGestureRecognizerStatePossible) return;
    _locked = YES;
    self.state = UIGestureRecognizerStateBegan;
    SLLog(@"[window] 上滑停驻 系统手势已接管（停住确认 ⇒ 锁定触摸流）");
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    SLSlObserveHomeSwipeTouches(touches);
    if (sSlHomeSwipePaused) [self activateLock];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    SLSlObserveHomeSwipeTouches(touches);
    if (sSlHomeSwipePaused) [self activateLock];
    if (_locked) self.state = UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    SLSlObserveHomeSwipeTouches(touches);
    if (_locked) { self.state = UIGestureRecognizerStateEnded; _locked = NO; }
    else self.state = UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    SLSlObserveHomeSwipeTouches(touches);
    if (_locked) { self.state = UIGestureRecognizerStateCancelled; _locked = NO; }
    else self.state = UIGestureRecognizerStateFailed;
}
@end

static SLHomeSwipeSystemGestureDelegate *sSlHomeSwipeSystemGestureDelegate = nil;

static void SLSlRegisterHomeSwipeSystemGesture(void) {
    Class mgrCls = NSClassFromString(@"_UISystemGestureManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    id mgr = (mgrCls && [mgrCls respondsToSelector:sharedSel])
        ? ((id (*)(id, SEL))objc_msgSend)(mgrCls, sharedSel) : nil;
    SEL dcSel = NSSelectorFromString(@"displayConfiguration");
    id dc = ([UIScreen.mainScreen respondsToSelector:dcSel])
        ? ((id (*)(id, SEL))objc_msgSend)(UIScreen.mainScreen, dcSel) : nil;
    SEL idSel = NSSelectorFromString(@"identity");
    id identity = (dc && [dc respondsToSelector:idSel])
        ? ((id (*)(id, SEL))objc_msgSend)(dc, idSel) : nil;
    SEL regSel = NSSelectorFromString(@"addGestureRecognizer:toDisplayWithIdentity:");
    if (!mgr || !identity || ![mgr respondsToSelector:regSel]) {
        SLLog(@"[window] 上滑停驻 系统手势管理器不可用 ⇒ 停驻功能禁用");
        return;
    }
    sSlHomeSwipeSystemGestureDelegate = [[SLHomeSwipeSystemGestureDelegate alloc] init];
    SLHomeSwipeSystemGestureRecognizer *g = [[SLHomeSwipeSystemGestureRecognizer alloc]
        initWithTarget:nil action:NULL];
    g.delegate = sSlHomeSwipeSystemGestureDelegate;
    g.cancelsTouchesInView = NO;
    g.delaysTouchesBegan = NO;
    g.delaysTouchesEnded = NO;
    g.enabled = YES;
    ((void (*)(id, SEL, id, id))objc_msgSend)(mgr, regSel, g, identity);
    sSlHomeSwipeSystemGesture = g;
    SLLog(@"[window] 上滑停驻 系统手势观察器已注册 manager=%@ identity=%@", NSStringFromClass([mgr class]), identity);
}

%ctor {
    @autoreleasepool {
        %init;
        SLLog(@"Slip %s ctor (%s) target=%@", SL_VERSION, __DATE__, SLTargetBundleId());
        // v0.1.54 / v0.1.66：系统手势仲裁层注册必须在触摸分发给前台 App 之前完成。
        dispatch_async(dispatch_get_main_queue(), ^{
            SLSlRegisterSystemGesture();
            SLSlRegisterHomeSwipeSystemGesture();
        });

        int openToken = -1, closeToken = -1, settingsToken = -1;
        notify_register_dispatch(SL_OPEN_NOTIFICATION, &openToken, dispatch_get_main_queue(), ^(int token) {
            SLLog(@"[notify] open");
            [SLWindow openOrFocusBundleId:SLTargetBundleId()];
        });
        notify_register_dispatch(SL_CLOSE_NOTIFICATION, &closeToken, dispatch_get_main_queue(), ^(int token) {
            SLLog(@"[notify] close");
            [SLWindow closeAllWindows];
        });
        notify_register_dispatch(SL_SETTINGS_NOTIFICATION, &settingsToken, dispatch_get_main_queue(), ^(int token) {
            SLLog(@"[notify] settings");
            [[SLAppSettings shared] show];
        });
    }
}
