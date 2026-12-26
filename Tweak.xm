// 轻窗 Slip · SpringBoard 侧 PoC（iOS 16 roothide，v0.1.35 起双窗口多会话）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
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

// v0.1.48：卡内触摸被托管 scene 的 remote view / 更高层窗口抢走，从未进过 SLWindow 的
// hitTest / sendEvent: ⇒ 在 SpringBoard 的 UIApplication 事件总入口先于任何窗口分发拦截。
// v0.1.49：吞掉点击串 Moved/Ended（位移 <15pt）。
// v0.1.50：v0.1.49 只吞 Moved/Ended，Began 仍进了托管 App 的远程 scene 视图 ⇒ 抖音仍能识别 tap 暂停/播放。
// 现在命中悬挂卡时**连 Began 一起吞**（远程 scene 视图完全收不到该 finger 的任何触摸），
// 并按「指针 + 0.30s 时间窗」兜底吞同一串的 Moved/Ended（不依赖 UITouch 指针跨事件稳定）；
// 明显位移 >=15pt（下角上滑/拖动）或落点在下角触发区 ⇒ 放行，保住触发手势链。
static __unsafe_unretained UITouch *sSlDockClaimedTouch = nil;
static CGPoint sSlDockClaimedStart = CGPointZero;
static CFAbsoluteTime sSlDockTailUntil = 0.0;
static NSUInteger sSlDockSwallowLogCount = 0;

%hook UIApplication

- (void)sendEvent:(UIEvent *)event {
    if (event.type == UIEventTypeTouches) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        BOOL swallow = NO;
        for (UITouch *t in event.allTouches) {
            BOOL sameTouch = (sSlDockClaimedTouch && t == sSlDockClaimedTouch);
            BOOL tailWindow = (now < sSlDockTailUntil && t.phase != UITouchPhaseBegan);
            if (sameTouch || tailWindow) {
                CGPoint p = [t locationInView:nil];
                CGFloat moved = fabs(p.x - sSlDockClaimedStart.x) + fabs(p.y - sSlDockClaimedStart.y);
                if (moved >= 15.0) {
                    sSlDockClaimedTouch = nil;
                    sSlDockTailUntil = 0.0;             // 明显上滑/拖动 ⇒ 整串放行
                } else if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) {
                    sSlDockClaimedTouch = nil;
                    sSlDockTailUntil = 0.0;
                    swallow = YES;                       // 点击抬手 ⇒ 吞掉
                } else if (t.phase == UITouchPhaseMoved) {
                    swallow = YES;
                }
                continue;
            }
            if (t.phase == UITouchPhaseBegan) {
                CGPoint p = [t locationInView:nil];
                if ([SLWindow handleGlobalDockedTouchAtPoint:p]) {
                    CGSize scr = self.keyWindow ? self.keyWindow.bounds.size : [UIScreen mainScreen].bounds.size;
                    CGFloat tw = SLTriggerZoneWidth(), th = SLTriggerZoneHeight();
                    BOOL inTrigger = (p.y >= scr.height - th) &&
                                     (p.x <= tw || p.x >= scr.width - tw);
                    sSlDockClaimedTouch = t;
                    sSlDockClaimedStart = p;
                    sSlDockTailUntil = now + 0.30;
                    if (!inTrigger) {
                        swallow = YES;                   // 连 Began 一起吞，App 收不到任何触摸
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

%ctor {
    @autoreleasepool {
        %init;
        SLLog(@"Slip %s ctor (%s) target=%@", SL_VERSION, __DATE__, SLTargetBundleId());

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
