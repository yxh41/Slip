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
        // v0.1.70：这里只补 settings，绝不做关窗/改 scene 等重活（参考 flyme SceneLifecycle.xm）——
        // 在降级管理器回调里同步关窗会重入 scene 更新，SpringBoard 直接异常进安全模式。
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

%hook UIApplication

- (void)sendEvent:(UIEvent *)event {
    // v0.1.70：底部中段上滑停驻触发已整体移除（误触率高）；这里只剩悬挂卡点按拦截。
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

// v0.1.70：已移除底部中段（Home 条）上滑停驻触发——正常向上滑回主屏时太容易误触发，
// 且全局手势接管/在降级回调里同步关窗都会把 SpringBoard 带进安全模式。当前小窗入口：
// 左下/右下角上滑、下角长按选择器、外部通知。

%ctor {
    @autoreleasepool {
        %init;
        SLLog(@"Slip %s ctor (%s) target=%@", SL_VERSION, __DATE__, SLTargetBundleId());
        // v0.1.54：下角/卡片控制区保护识别器注册必须在触摸分发给前台 App 之前完成。
        dispatch_async(dispatch_get_main_queue(), ^{
            SLSlRegisterSystemGesture();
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
