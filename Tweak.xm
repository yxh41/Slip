// 轻窗 Slip · SpringBoard 侧 PoC（iOS 16 roothide，v0.1.35 起双窗口多会话）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <math.h>

#import "SLConfig.h"
#import "SLRadial.h"
#import "SLRadialGesture.h"
#import "SLWindow.h"
#import "SLSceneHost.h"
#import "SLAppSettings.h"
#import "SLFanMenu.h"
#import "SLAppPicker.h"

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

// v0.1.116：对齐 FloatSplit —— 托管 App clientSettings 一变就即时检测方向（纯读，不写任何 settings）。
// v0.1.117：updateSettings 两入口原样 %orig 后再通知主队列，仅对 Live 横屏态托管 scene 做窄范围定向校正
// （不内联改写 FBS settings、不碰 resolver、不重建宿主栈，全程 @try 隔离）。
%hook FBScene
- (void)client:(id)client didUpdateClientSettings:(id)settings withDiff:(id)diff transitionContext:(id)context {
    %orig;
    SLHostedSceneClientSettingsDidUpdate(self);
}
- (void)updateSettings:(id)settings withTransitionContext:(id)context {
    %orig;
    SLHostedSceneSettingsDidUpdate(self);
}
- (void)updateSettings:(id)settings withTransitionContext:(id)context completion:(id)completion {
    %orig;
    SLHostedSceneSettingsDidUpdate(self);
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
// v0.1.54 / v0.1.75：对齐 flyme floatingDockInputGesture —— 真正掐断「触摸进前台 App」的是
// _UISystemGestureManager 的全局手势仲裁（在 SpringBoard 把 IOHID 触摸分发给前台 scene 之前）。
// v0.1.48~53 全在其下游（UIApplication sendEvent: / UIWindow / host view），因此都挡不住抖音单击。
// v0.1.75：合并 v0.1.74 的第二枚识别器（实测从未 Began）到这枚已验证能 Began 的识别器上，
// 悬挂卡命中时动态 cancelsTouchesInView=YES 取消整串 IOHID；浮卡控制区保持 NO 不掐死自己的 pan。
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

static CGPoint sSlDockClaimedStart = CGPointZero;
static CFAbsoluteTime sSlDockTailUntil = 0.0;
static BOOL sSlDockClaimedInTrigger = NO;
static NSUInteger sSlDockBlockSeq = 0;
static NSUInteger sSlDockSwallowLogCount = 0;
static NSUInteger sSlDockControlLogCount = 0;
static NSUInteger sSlRadialPilferLogCount = 0;   // v0.1.88：底角手势抢流命中次数（日志限流）
static BOOL sSlDockGestureDriving = NO;   // v0.1.75：系统手势已接管悬挂卡串（点击/四向滑动）
static BOOL sSlCtlDriving = NO;           // v0.1.92：系统手势已接管浮窗控制区（把手/圆弧/细条）
static NSUInteger sSlCtlLogCount = 0;

// v0.1.91：底角扇形手势「全局通道」状态机（系统手势管理器上那枚识别器能收到前台 App 的触摸；
// 本地 SLRadialGestureRecognizer 挂在主屏 window 上只收得到桌面触摸 ⇒ App 里拉不出来）。
// 与 SLRadialGestureRecognizer 的判定完全一致，只是换成系统通道驱动，并同步更新 SLFanMenu。
static BOOL sSlArcTracking = NO;      // 本次触摸在角区按下、正在跟踪
static BOOL sSlArcClaimed = NO;       // 已达标接管（扇形菜单已展开）
static BOOL sSlArcLeft = NO;          // 所属角（YES=左下）
static CGPoint sSlArcDown = CGPointZero;
static CGFloat sSlArcLastInward = 0.0;
static CGFloat sSlArcLastUpward = 0.0;
static BOOL sSlArcLoggedBlock = NO;
static BOOL sSlArcFanActive = NO;     // 与 SLTriggerView 的 _fanActive 等价
static NSUInteger sSlArcClaimLogCount = 0;

static NSMutableArray *sSlArcLockedScrolls = nil;
static NSUInteger sSlArcLockPerfCount = 0;   // v0.1.189：角区起手遍历耗时埋点（限次日志，为 P1-5 缓存拿基线）
// v0.1.190：滚动容器缓存（weak 表，对象销毁自动清除）—— 全树遍历实测 ~1.5ms/次起手，
// 桌面滚动容器在 SpringBoard 生命周期内基本不变 ⇒ 缓存命中后 <0.1ms。
// 窗口数变化或每 8 次起手强制全扫一次对账，防止系统新增窗口后漏锁。
static NSHashTable *sSlArcScrollCache = nil;
static NSUInteger sSlArcLockSeq = 0;
static NSInteger sSlArcCacheWinCount = -1;
static NSUInteger sSlArcCachePerfCount = 0;
static void SLSlArcLockHomeScroll(BOOL lock);   // v0.1.188 前向声明（看门狗要用）
static void SLSlArcArmUnlockWatchdog(NSUInteger attempt);   // v0.1.188 前向声明

/// v0.1.188：滚动锁看门狗 —— 角手势若被系统整段吞掉（我们的 handler 一次都没被调用），
/// SLSlArcLockHomeScroll(YES) 锁住的主屏滚动会一直 scrollEnabled=NO（桌面卡住不能翻页）。
/// 锁定 1.5s 后检查：仍在跟踪/扇形展开 ⇒ 顺延（最多 2 轮，正常手势不会拖这么久）；
/// 否则强制清态 + 解锁。正常路径都会走 SLSlArcReset ⇒ 看门狗到点时锁已释放，直接返回。
static void SLSlArcUnlockWatchdogTick(NSUInteger attempt) {
    if (!sSlArcLockedScrolls.count) return;   // 已正常解锁 ⇒ 看门狗结束
    BOOL busy = (sSlArcTracking || sSlArcFanActive);
    if (busy && attempt < 2) {
        SLSlArcArmUnlockWatchdog(attempt + 1);
        return;
    }
    SLLog(@"[arc] 看门狗 %s ⇒ 强制解锁主屏滚动", busy ? @"跟踪超时仍锁着" : @"锁定后无在途手势");
    sSlArcTracking = NO;
    sSlArcClaimed = NO;
    sSlArcFanActive = NO;
    SLSlArcLockHomeScroll(NO);
}

static void SLSlArcArmUnlockWatchdog(NSUInteger attempt) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLSlArcUnlockWatchdogTick(attempt);
    });
}

/// v0.1.171：角区起手期间只锁 SpringBoard 自己的可滚动容器（主屏 SBIconScrollView / 翻页滚动视图），
/// 不吞触摸 ⇒ 角落图标点按、App 内右下角按钮照常可点，桌面也不会跟手翻页。
static void SLSlArcLockHomeScroll(BOOL lock) {
    if (lock) {
        if (sSlArcLockedScrolls.count) return;
        sSlArcLockedScrolls = [NSMutableArray array];
        if (!sSlArcScrollCache) sSlArcScrollCache = [NSHashTable weakObjectsHashTable];
        CFAbsoluteTime lockT0 = CFAbsoluteTimeGetCurrent();   // v0.1.189：起手遍历耗时基线
        NSUInteger visitedTotal = 0;
        NSArray<UIWindow *> *wins = [UIApplication sharedApplication].windows;
        sSlArcLockSeq++;
        // v0.1.190：缓存命中（全部容器仍挂在 window 上）且窗口数没变 ⇒ 直接锁缓存容器，
        // 跳过 ~1.5ms 全树遍历；窗口数变化 / 每 8 次起手 ⇒ 强制全扫对账。
        BOOL allValid = sSlArcScrollCache.count > 0;
        for (UIScrollView *sv in sSlArcScrollCache) {
            if (!sv || !sv.window) { allValid = NO; break; }
        }
        BOOL fullScan = !allValid || sSlArcCacheWinCount != (NSInteger)wins.count || (sSlArcLockSeq % 8 == 0);
        BOOL fromCache = NO;
        if (!fullScan) {
            for (UIScrollView *sv in sSlArcScrollCache) {
                if (sv.scrollEnabled) {
                    sv.scrollEnabled = NO;
                    [sSlArcLockedScrolls addObject:sv];
                }
            }
            fromCache = sSlArcLockedScrolls.count > 0;
        }
        if (!fromCache) {
            [sSlArcScrollCache removeAllObjects];
            for (UIWindow *w in wins) {
                NSMutableArray *stack = [NSMutableArray arrayWithObject:w];
                NSUInteger guard = 0;
                while (stack.count && guard++ < 4000) {
                    visitedTotal++;
                    UIView *v = stack.lastObject;
                    [stack removeLastObject];
                    if ([v isKindOfClass:[UIScrollView class]]) {
                        UIScrollView *sv = (UIScrollView *)v;
                        NSString *cn = NSStringFromClass([v class]);
                        BOOL homePage = [cn containsString:@"IconScroll"] || [cn containsString:@"SBIconScroll"];
                        if ((homePage || sv.pagingEnabled) && sv.scrollEnabled) {
                            sv.scrollEnabled = NO;
                            [sSlArcLockedScrolls addObject:sv];
                            [sSlArcScrollCache addObject:sv];
                        }
                    }
                    [stack addObjectsFromArray:v.subviews];
                }
            }
        }
        sSlArcCacheWinCount = (NSInteger)wins.count;
        CFAbsoluteTime lockT1 = CFAbsoluteTimeGetCurrent();
        if (fromCache) {
            if (sSlArcCachePerfCount < 8) {
                sSlArcCachePerfCount++;
                SLLog(@"[perf] 角区起手 锁滚动(缓存) 耗时=%.2fms 锁住=%lu个滚动容器 窗口=%lu",
                      (lockT1 - lockT0) * 1000.0,
                      (unsigned long)sSlArcLockedScrolls.count, (unsigned long)wins.count);
            }
        } else if (sSlArcLockPerfCount < 8) {
            sSlArcLockPerfCount++;
            SLLog(@"[perf] 角区起手 锁滚动遍历 耗时=%.2fms 遍历=%ld视图 锁住=%lu个滚动容器 窗口=%lu",
                  (lockT1 - lockT0) * 1000.0, (long)visitedTotal,
                  (unsigned long)sSlArcLockedScrolls.count, (unsigned long)wins.count);
        }
        SLSlArcArmUnlockWatchdog(0);   // v0.1.188：锁定即武装看门狗，防手势被系统吞掉后永久锁死
        return;
    }
    for (UIScrollView *sv in sSlArcLockedScrolls) {
        if (sv.window) sv.scrollEnabled = YES;
    }
    [sSlArcLockedScrolls removeAllObjects];
    sSlArcLockedScrolls = nil;
}

static void SLSlArcReset(void) {
    sSlArcTracking = NO;
    sSlArcClaimed = NO;
    sSlArcLastInward = 0.0;
    sSlArcLastUpward = 0.0;
    sSlArcLoggedBlock = NO;
    SLSlArcLockHomeScroll(NO);
}

/// 与 SLTriggerView finishArcGesture: 完全一致（保持挂起 / 未选中 / 选中提交）。
static void SLSlArcFinish(BOOL cancelled) {
    if (!sSlArcFanActive) return;
    sSlArcFanActive = NO;
    SLFanMenu *fan = [SLFanMenu shared];
    if (cancelled) {
        SLLog(@"[radial] 系统通道 手势取消 ⇒ 收起");
        [fan retract];
        return;
    }
    BOOL keepOpen = SLRadialKeepOpen();
    if (!fan.entrySettled && keepOpen) {
        SLLog(@"[radial] 系统通道 松手 入场未放行 + 保持挂起 ⇒ 保留菜单（不提交）");
        [fan holdOpenClearingSelection];
        return;
    }
    NSInteger idx = fan.selectedIndex;
    if (idx < 0) {
        if (keepOpen) {
            SLLog(@"[radial] 系统通道 松手 未选中 + 保持挂起 ⇒ 保留菜单");
            [fan holdOpenClearingSelection];
        } else {
            SLLog(@"[radial] 系统通道 松手 未选中 ⇒ 收起");
            [fan retract];
        }
        return;
    }
    BOOL isMore = fan.selectedIsMore;
    NSString *bid = fan.selectedBundleId;
    if (isMore) SLLog(@"[radial] 系统通道 松手 ⇒ 更多（弹窗选择）");
    else SLLog(@"[radial] 系统通道 松手 ⇒ 打开小窗 %@", bid);
    [fan captureSelectedIcon];   // v0.1.128：浮窗从选中圆形图标里弹出
    [fan retract];   // v0.1.119：松手打开不震动（只在触发与滑选时震）
    if (fan.commitHandler) {
        fan.commitHandler(bid, isMore);
    } else if (isMore) {
        [[SLAppPicker shared] show];
    } else if (bid.length > 0) {
        [SLWindow openOrFocusBundleId:bid fromCornerGesture:YES];
    }
}

static SLDockSystemGestureRecognizer *sSlDockSystemGesture = nil;

static void SLSlEndDockTapSuppression(void);

@interface SLDockSystemGestureDelegate : NSObject <UIGestureRecognizerDelegate>
- (void)handleDockGesture:(UILongPressGestureRecognizer *)g;
@end

@implementation SLDockSystemGestureDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g != sSlDockSystemGesture) return NO;
    // v0.1.125：应用选择器弹窗显示期间，系统手势通道整体让位（弹窗内点按/滚动不被浮窗控制区抢走）
    if ([[SLAppPicker shared] isShowing]) return NO;
    // v0.1.122：真横屏时系统手势点在竖屏窗口坐标里，先转逻辑屏坐标再判浮窗控制区
    CGPoint p = SLDisplayLogicalPointFromWindowPoint([touch locationInView:nil]);
    BOOL dock = [SLWindow hasDockedTapAtPoint:p];
    BOOL ctrl = [SLWindow hasSlipControlAtPoint:p];
    // v0.1.88：底角手势触发区也认领这根手指（抢流）。悬挂卡命中时让位给吞串路径，
    // 否则 docked 卡落在底角时 cancelsTouchesInView 会被算成 NO，点按会漏进卡内 App。
    BOOL radial = !dock && [SLWindow hasRadialCornerAtPoint:p];
    // v0.1.171：角区不再整串吞触摸（v0.1.170 会把角落图标/App 右下角按钮一起掐死）；
    // 桌面不跟手改由 SLSlArcLockHomeScroll() 临时关掉主屏滚动容器实现。
    g.cancelsTouchesInView = dock && !ctrl;
    return dock || ctrl || radial;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != sSlDockSystemGesture) return NO;
    if ([[SLAppPicker shared] isShowing]) return NO;
    CGPoint p = SLDisplayLogicalPointFromWindowPoint([g locationInView:nil]);
    BOOL dock = [SLWindow hasDockedTapAtPoint:p];
    BOOL ctrl = [SLWindow hasSlipControlAtPoint:p];
    BOOL radial = !dock && [SLWindow hasRadialCornerAtPoint:p];
    g.cancelsTouchesInView = dock && !ctrl;
    return dock || ctrl || radial;
}
- (void)handleDockGesture:(UILongPressGestureRecognizer *)g {
    if (g != sSlDockSystemGesture) return;
    if ([[SLAppPicker shared] isShowing]) {
        // v0.1.186：弹窗显示期间不再驱动新手势；但若在途手势状态没收尾（底角长按开选择器的路径
        // 会让后续 Changed/Ended 全被旧 return 吞掉 ⇒ 桌面滚动锁、扇形跟踪态、驱动标记全卡死），
        // 这里统一强制收尾。
        if (sSlCtlDriving || sSlDockGestureDriving || sSlArcTracking || sSlArcClaimed || sSlArcFanActive) {
            CGPoint rp = SLDisplayLogicalPointFromWindowPoint([g locationInView:nil]);
            if (sSlCtlDriving) {
                [SLWindow globalControlEndedAtPoint:rp cancelled:YES];
                sSlCtlDriving = NO;
            }
            if (sSlDockGestureDriving) {
                [SLWindow handleGlobalDockedTouchEndedAtPoint:rp cancelled:YES];
                sSlDockGestureDriving = NO;
                SLSlEndDockTapSuppression();
            }
            SLSlArcReset();
            if (sSlArcFanActive) {
                sSlArcFanActive = NO;
                [[SLFanMenu shared] retract];
            }
            g.cancelsTouchesInView = NO;
        }
        return;
    }
    CGPoint p = SLDisplayLogicalPointFromWindowPoint([g locationInView:nil]);
    if (g.state == UIGestureRecognizerStateBegan) {
        if ([SLWindow hasDockedTapAtPoint:p] && ![SLWindow hasSlipControlAtPoint:p]) {
            sSlDockGestureDriving = YES;
            g.cancelsTouchesInView = YES;   // v0.1.76：Began 兜底置位，确保整串 IOHID 在分发给远程 scene 前被取消
            sSlDockClaimedStart = p;
            sSlDockTailUntil = CFAbsoluteTimeGetCurrent() + 1.50;
            sSlDockClaimedInTrigger = NO;
            sSlDockBlockSeq++;
            [SLWindow setDockedTapHostTouchBlocked:YES];
            [SLWindow handleGlobalDockedTouchBeganAtPoint:p];
            if (sSlDockSwallowLogCount < 8) {
                sSlDockSwallowLogCount++;
                SLLog(@"[window] 系统手势吞悬挂卡 于=(%.0f,%.0f)", p.x, p.y);
            }
            return;
        }
        // v0.1.91：底角手势触发区（等价 Free 抢流）——在全局通道里跟踪角区按下，
        // 达标后才接管（与本地识别器同一套判定），送达后由 SLSlArcFinish 收尾。
        if ([SLWindow hasRadialCornerAtPoint:p]) {
            SLSlArcReset();
            sSlArcDown = p;
            BOOL left = NO;
            SLRadialHitCorner(p, SLDisplayLogicalSize(), &left);
            sSlArcLeft = left;
            sSlArcTracking = YES;
            sSlArcFanActive = NO;
            // v0.1.171：只锁主屏滚动容器，不吞触摸（角落点按照常生效、桌面不跟手）
            SLSlArcLockHomeScroll(YES);
            if (sSlRadialPilferLogCount < 8) {
                sSlRadialPilferLogCount++;
                SLLog(@"[arc] 系统通道角区按下 于=(%.0f,%.0f) 角=%@ 触发范围=%.0fpt",
                      p.x, p.y, left ? @"左下" : @"右下", SLCornerTriggerRange());
            }
        } else if ([SLWindow hasSlipControlAtPoint:p]) {
            SLControlKind ck = [SLWindow controlKindAtPoint:p];
            if (ck != SLControlKindNone) {
                // v0.1.92：App 前台时浮窗本地 pan/tap 收不到这根手指（窗口层级低于全屏 App 宿主），
                // 这里改由系统手势通道直接驱动同一套把手/圆弧处理体，并取消送往 App 的触摸。
                SLSlArcReset();
                sSlCtlDriving = YES;
                g.cancelsTouchesInView = YES;
                [SLWindow globalControlBeganAtPoint:p];
                if (sSlCtlLogCount < 12) {
                    sSlCtlLogCount++;
                    SLLog(@"[window] 系统手势接管浮卡控制 于=(%.0f,%.0f) 类型=%ld", p.x, p.y, (long)ck);
                }
            } else if (sSlDockControlLogCount < 8) {
                sSlDockControlLogCount++;
                SLLog(@"[window] 系统手势保护浮卡控制区 于=(%.0f,%.0f)", p.x, p.y);
            }
        }
        return;
    }
    if (sSlCtlDriving) {
        if (g.state == UIGestureRecognizerStateChanged) {
            [SLWindow globalControlMovedToPoint:p];
        } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
            [SLWindow globalControlEndedAtPoint:p cancelled:(g.state == UIGestureRecognizerStateCancelled)];
            sSlCtlDriving = NO;
            g.cancelsTouchesInView = NO;
        }
        return;
    }
    if (sSlArcTracking) {
        if (g.state == UIGestureRecognizerStateChanged) {
            CGFloat inward = sSlArcLeft ? (p.x - sSlArcDown.x) : (sSlArcDown.x - p.x);
            CGFloat upward = sSlArcDown.y - p.y;
            sSlArcLastInward = inward;
            sSlArcLastUpward = upward;
            if (!sSlArcClaimed) {
                // 判定期间反向余量（与 SLRadialGestureRecognizer 一致：8pt × 3 = 24pt）
                if (inward < -24.0 || upward < -24.0) {
                    SLLog(@"[arc] 系统通道 反向位移超余量 (inward=%.0f upward=%.0f) ⇒ 交还系统",
                          inward, upward);
                    SLSlArcReset();
                    return;
                }
                if (!SLRadialPullSatisfied(inward, upward)) {
                    if (!sSlArcLoggedBlock && (fabs(inward) > 24.0 || fabs(upward) > 24.0)) {
                        sSlArcLoggedBlock = YES;
                        SLLog(@"[arc] 系统通道 明显示意但未达标 inward=%.0f upward=%.0f ⇒ %@",
                              inward, upward, SLRadialPullBlockReasonText(inward, upward));
                    }
                    return;
                }
                sSlArcClaimed = YES;
                sSlArcFanActive = YES;
                // 接管后取消送往视图/前台 App 的触摸（判定期间保持 NO 不挡输入）
                g.cancelsTouchesInView = YES;
                [[SLFanMenu shared] showLeftCorner:sSlArcLeft atPoint:p];
                if (sSlArcClaimLogCount < 16) {
                    sSlArcClaimLogCount++;
                    SLLog(@"[radial] 系统通道 角手势开始 角=%@ 起点=(%.0f,%.0f) inward=%.0f upward=%.0f",
                          sSlArcLeft ? @"左下" : @"右下", sSlArcDown.x, sSlArcDown.y, inward, upward);
                }
            } else {
                [[SLFanMenu shared] updateWithPoint:p];
            }
            return;
        }
        if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
            BOOL claimed = sSlArcClaimed;
            CGFloat inward = sSlArcLastInward;
            CGFloat upward = sSlArcLastUpward;
            BOOL cancelled = (g.state == UIGestureRecognizerStateCancelled);
            SLSlArcReset();
            if (claimed) {
                SLSlArcFinish(cancelled);
            } else {
                SLLog(@"[arc] 系统通道 未达标就松手 inward=%.0f upward=%.0f ⇒ 原样交还", inward, upward);
            }
            g.cancelsTouchesInView = NO;
            return;
        }
        return;
    }
    if (!sSlDockGestureDriving) return;
    if (g.state == UIGestureRecognizerStateChanged) {
        [SLWindow handleGlobalDockedTouchMovedToPoint:p];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        [SLWindow handleGlobalDockedTouchEndedAtPoint:p cancelled:(g.state == UIGestureRecognizerStateCancelled)];
        sSlDockGestureDriving = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!sSlDockGestureDriving) SLSlEndDockTapSuppression();
        });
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
    g.cancelsTouchesInView = NO;   // 默认不吞；悬挂卡命中时由 delegate 动态置 YES
    g.delaysTouchesBegan = NO;
    g.delaysTouchesEnded = NO;
    g.enabled = YES;
    ((void (*)(id, SEL, id, id))objc_msgSend)(mgr, regSel, g, identity);
    sSlDockSystemGesture = g;
    // v0.1.91：全局通道已可用 ⇒ 角手势改由系统手势驱动（含 App 前台），本地主屏 window 识别器让位
    SLRadialSetSystemChannelActive(YES);
    if (![SLFanMenu shared].commitHandler) {
        [SLFanMenu shared].commitHandler = ^(NSString *bid, BOOL isMore) {
            if (isMore) [[SLAppPicker shared] show];
            else if (bid.length > 0) [SLWindow openOrFocusBundleId:bid fromCornerGesture:YES];
        };
    }
    SLLog(@"[window] 系统手势管理器已注册 manager=%@ identity=%@ 悬挂卡吞串=动态YES 底角通道=全局",
          NSStringFromClass([mgr class]), identity);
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
    sSlDockTailUntil = 0.0;
    sSlDockClaimedInTrigger = NO;
    sSlDockBlockSeq++;
    [SLWindow setDockedTapHostTouchBlocked:NO];
}

static void SLSlObserveHomeSwipeTouches(NSSet *touches);
static void SLSlRegisterHomeSwipeSystemGesture(void);

%hook UIApplication

- (void)sendEvent:(UIEvent *)event {
    // v0.1.76：绝不在此 swallow 悬挂卡触摸！
    // v0.1.73~75 在 sendEvent: 抢先 return 吞串，导致挂在 _UISystemGestureManager 上的
    // SLDockSystemGestureRecognizer 根本收不到 Began（日志「系统手势吞悬挂卡」0 次），
    // cancelsTouchesInView=YES 从未生效，远程 scene 仍并行收到 IOHID 点击。
    // 现在只锁宿主输入 + 登记起点，把整串事件交给系统手势仲裁层取消；
    // 状态机（点按恢复/四向滑动）由 handleDockGesture: 与 _dockShield 共同驱动。
    if (event.type == UIEventTypeTouches) {
        for (UITouch *t in event.allTouches) {
            if (t.phase != UITouchPhaseBegan) continue;
            if ([[SLAppPicker shared] isShowing]) continue;   // v0.1.125：弹窗期间不吞点击
            CGPoint p = SLDisplayLogicalPointFromWindowPoint([t locationInView:nil]);
            if (![SLWindow hasDockedTapAtPoint:p]) continue;
            sSlDockClaimedStart = p;
            sSlDockTailUntil = CFAbsoluteTimeGetCurrent() + 1.50;
            sSlDockClaimedInTrigger = NO;
            sSlDockBlockSeq++;
            [SLWindow setDockedTapHostTouchBlocked:YES];
            if (sSlDockSwallowLogCount < 8) {
                sSlDockSwallowLogCount++;
                SLLog(@"[window] 放行系统手势仲裁 悬挂卡 于=(%.0f,%.0f)", p.x, p.y);
            }
        }
    }
    %orig;
}

%end

// ===== v0.1.72：全屏 App 上滑悬停 ⇒ 系统真把 App 缩成卡片并停稳 ⇒ 才出右上角占位框 =====
// ⇒ 卡片触及占位框才高亮「松手悬挂」⇒ 松手才悬挂。
// v0.1.71 太敏感：停稳 0.26s 就出占位框且直接高亮、松手即悬挂，普通上滑停一下也误触。
// v0.1.72 恢复 v0.1.68 的系统卡片识别并收紧判据：
//   ① 底部中段（30%~70%、底 100pt）起手，沿系统原生上滑 >=80pt 后停住不放手；
//   ② 0.02s 定频采样 13 样本（0.26s 窗口）漂移 <=10pt 且窗口内继续上移 <=6pt，**且系统已把当前 App
//      缩成跟手卡片**（读得到卡片矩形，且宽或高至少一维 <= 整屏 92% = 真的“成卡片了”）
//      ⇒ 才确认悬停：锁定系统手势并显示右上角占位框（此时不高亮，文案普通提示）；
//   ③ 悬停期间每 0.05s 轮询（Moved 也立即刷新）卡片矩形：卡片已明显缩小（宽 <= 整屏 60%）且与占位框相交
//      ⇒ 占位框才高亮「松手悬挂」；卡片移开/移出即恢复普通占位（中途可反悔）；短时读不到卡片 0.30s 内保持防抖；
//   ④ 松手：仅当卡片正接触占位框（且触摸未取消）才把当前全屏 App 收成右上角悬挂小窗；
//      卡片未到/已离开/未读到 ⇒ 交还系统正常回主屏。
// 起手时缓存前台 bundleID，避免系统转场后 frontmostApplication 变 nil。

static const CGFloat SLHomeSwipeZoneHeight = 100.0;
static const CGFloat SLHomeSwipeHoldUp = 80.0;   // 系统原生上滑门槛（停稳 + 成卡片才真正确认）
static const NSTimeInterval SLHomeSwipeSampleInterval = 0.02;
static const NSInteger SLHomeSwipeStillSamples = 13;   // 13 * 0.02s = 0.26s 采样窗口，停稳才确认
static const NSTimeInterval SLHomeSwipeStillInterval = 0.26;
static const CGFloat SLHomeSwipeStillDelta = 10.0;
static const CGFloat SLHomeSwipeStillUpDelta = 6.0;    // v0.1.65：窗口内继续上移 <=6pt 才算停住
static const CGFloat SLHomeSwipeCancelUp = 40.0;
static const CGFloat SLHomeSwipeCardShrinkRatio = 0.92;  // v0.1.73：96%→92%，必须明显缩成卡片才算就绪
static const NSTimeInterval SLHomeSwipeHotPollInterval = 0.05;  // v0.1.72：悬停期间轮询卡片是否触及占位框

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
        // v0.1.125：应用选择器改成弹窗容器（根控制器为 SLAppPickerPopupController）
        if ([NSStringFromClass([root class]) isEqualToString:@"SLAppPickerPopupController"]) return YES;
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
    // v0.1.122：真横屏下系统主屏手势方向/坐标均不同，上滑停驻先停用（竖屏保持原样）
    if (SLDisplayRotationMode() != 0) return NO;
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
// v0.1.186：改 __weak —— UITouch 在识别器 touchesEnded 后可能被系统释放，__unsafe_unretained 会留野指针；
// 这里只做指针比对（t == sSlHomeSwipeTouch），弱引用会在对象释放时自动置 nil，比对更安全。
static __weak UITouch *sSlHomeSwipeTouch = nil;
static NSString *sSlHomeSwipeFront = nil;
static CGPoint sSlHomeSwipeStart = CGPointZero;
static CGPoint sSlHomeSwipeLast = CGPointZero;
static BOOL sSlHomeSwipePaused = NO;
static BOOL sSlHomeSwipeHot = NO;
static BOOL sSlHomeSwipeSplitHot = NO;   // v0.1.153：卡片是否接触左上角分屏占位框
static BOOL sSlHomeSwipeReachedHold = NO;
static BOOL sSlHomeSwipeWaitingCardLogged = NO;
static CGFloat sSlHomeSwipeMaxUp = 0.0;
static NSUInteger sSlHomeSwipeMoveCount = 0;
static NSUInteger sSlHomeSwipeToken = 0;
static NSUInteger sSlHomeSwipeBeginLogCount = 0;
static NSUInteger sSlHomeSwipeDupBeginLogCount = 0;
static NSUInteger sSlHomeSwipeDiagLogCount = 0;
static CGPoint sSlHomeSwipeSamples[SLHomeSwipeStillSamples];
static NSInteger sSlHomeSwipeSampleCount = 0;
static dispatch_source_t sSlHomeSwipeTimer = nil;
static __weak UIView *sSlHomeSwipeCardView = nil;
static __weak UIWindow *sSlHomeSwipeCardWin = nil;   // v0.1.190：上次命中窗口（窄扫用）
static NSUInteger sSlHomeSwipeScanPerfCount = 0;   // v0.1.189：全窗口扫描耗时埋点（限次）
static NSUInteger sSlHomeSwipeHitPerfCount = 0;    // v0.1.189：缓存命中校验耗时埋点（限次）
static NSUInteger sSlHomeSwipeNarrowPerfCount = 0;   // v0.1.190：窄扫耗时埋点（限次）
static NSUInteger sSlHomeSwipeCardDiagCount = 0;
static NSUInteger sSlHomeSwipeCardRectLogCount = 0;
static NSUInteger sSlHomeSwipeNoCardLogCount = 0;
static CFAbsoluteTime sSlHomeSwipeCardScanAt = 0.0;
static CFAbsoluteTime sSlHomeSwipeCardLogAt = 0.0;
static CFAbsoluteTime sSlHomeSwipeNoCardLogAt = 0.0;
static CFAbsoluteTime sSlHomeSwipeHotPollAt = 0.0;
static CFAbsoluteTime sSlHomeSwipeHotLostAt = 0.0;   // v0.1.73：高亮期间短时读不到卡片时的防抖起点

static CGRect SLSlHomeSwipeCardRect(CGPoint finger);
static BOOL SLSlCardRectOnScreen(CGRect r, CGRect screen);
static BOOL SLSlCardShrunk(CGRect r, CGRect screen);
static void SLSlHomeSwipeRefreshHot(void);
static void SLSlStopHomeSwipeSampler(void);

static void SLSlStopHomeSwipeSampler(void) {
    if (sSlHomeSwipeTimer) {
        dispatch_source_cancel(sSlHomeSwipeTimer);
        sSlHomeSwipeTimer = nil;
    }
}

/// v0.1.61 / v0.1.65 / v0.1.72：0.02s 定频采样器。
/// 未确认：维护最近 13 个触摸点（0.26s 窗口），满足「上滑够 + 停稳 + 真的已成卡片」才确认悬停；
/// 确认后：采样器不停止，改为每 0.05s 轮询卡片矩形是否接触右上角占位框（不依赖 Moved 事件频率）。
static void SLSlStartHomeSwipeSampler(NSUInteger token) {
    SLSlStopHomeSwipeSampler();
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    if (!timer) return;
    dispatch_source_set_timer(timer,
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(SLHomeSwipeSampleInterval * NSEC_PER_SEC)),
        (uint64_t)(SLHomeSwipeSampleInterval * NSEC_PER_SEC),
        (uint64_t)(0.005 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(timer, ^{
        if (sSlHomeSwipeToken != token || !sSlHomeSwipeTouch) {
            SLSlStopHomeSwipeSampler();
            return;
        }
        if (sSlHomeSwipePaused) {
            // v0.1.72：悬停中轮询“卡片是否接触占位框”，接触态变化只由 RefreshHot 统一更新并打日志
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if (now - sSlHomeSwipeHotPollAt >= SLHomeSwipeHotPollInterval) {
                sSlHomeSwipeHotPollAt = now;
                SLSlHomeSwipeRefreshHot();
            }
            return;
        }
        // 环形窗口：samples[0] 最新，samples[12] 约 0.26s 前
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
        if (maxDrift > SLHomeSwipeStillDelta || upDelta > SLHomeSwipeStillUpDelta) return;
        // 确认时不再调用 SLHomeDockEligible()：系统原生悬停可能已让 frontmostApplication 变 nil，
        // 起手已缓存前台 bundleID，这里只检查没有被别的小窗/锁屏占住。
        if ([SLWindow hasOpenWindow] || SLHomeDockLocked() || sSlHomeSwipeFront.length == 0) return;

        // v0.1.72：必须读得到系统把当前 App 缩成的卡片，且确实比整屏小（真的开始成卡片了）
        CGRect screen = [UIScreen mainScreen].bounds;
        CGRect card = SLSlHomeSwipeCardRect(sSlHomeSwipeLast);
        BOOL cardReady = SLSlCardRectOnScreen(card, screen) && SLSlCardShrunk(card, screen);
        if (!cardReady) {
            if (!sSlHomeSwipeWaitingCardLogged) {
                sSlHomeSwipeWaitingCardLogged = YES;
                SLLog(@"[window] 上滑停驻 停稳但尚未成卡片（卡片=%@）⇒ 暂不显示占位框，继续等系统把 App 缩成卡片",
                      CGRectIsEmpty(card) ? @"未识别" : NSStringFromCGRect(card));
            }
            return;
        }
        sSlHomeSwipePaused = YES;
        sSlHomeSwipeHot = NO;
        sSlHomeSwipeSplitHot = NO;
        sSlHomeSwipeHotPollAt = 0.0;
        sSlHomeSwipeHotLostAt = 0.0;
        [sSlHomeSwipeSystemGesture activateLock];   // v0.1.66：此刻才压住系统主屏手势并锁定后续 Moved
        // v0.1.179（移植回 v0.1.103）：全屏视频上滑悬挂与系统「自动启动画中画」是同一个手势，
        // 此刻临时抑制 SBAllowAutoPIP，手势结束再恢复，避免抖音同时弹出系统画中画。
        SLSlSetAutoPIPSuppressed(YES);
        [SLWindow showTopRightDockHint:YES hot:NO];
        BOOL splitOn = [SLWindow splitLayoutEnabled];
        if (splitOn) [SLWindow showSplitDockHint:YES hot:NO];
        SLLog(@"[window] 上滑停驻 悬停确认 已成卡片且停稳 上滑=%.0fpt 卡片=%@ 前台=%@ 漂移=%.1fpt 上移=%.1fpt ⇒ 显示右上角悬挂占位%@（卡片拖到哪个占位框松手就走哪条）",
              up, NSStringFromCGRect(card), sSlHomeSwipeFront, maxDrift, upDelta,
              splitOn ? @" + 左上角分屏占位" : @"");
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
    sSlHomeSwipeSplitHot = NO;
    sSlHomeSwipeReachedHold = NO;
    sSlHomeSwipeWaitingCardLogged = NO;
    sSlHomeSwipeMaxUp = 0.0;
    sSlHomeSwipeMoveCount = 0;
    sSlHomeSwipeSampleCount = 0;
    sSlHomeSwipeCardView = nil;
    sSlHomeSwipeCardRectLogCount = 0;
    sSlHomeSwipeCardScanAt = 0.0;
    sSlHomeSwipeCardLogAt = 0.0;
    sSlHomeSwipeNoCardLogCount = 0;
    sSlHomeSwipeNoCardLogAt = 0.0;
    sSlHomeSwipeHotPollAt = 0.0;
    sSlHomeSwipeHotLostAt = 0.0;
    for (NSInteger i = 0; i < SLHomeSwipeStillSamples; i++) sSlHomeSwipeSamples[i] = CGPointZero;
    [SLWindow showTopRightDockHint:NO hot:NO];
    [SLWindow showSplitDockHint:NO hot:NO];
    // v0.1.179：手势结束（悬挂/取消）后延迟恢复系统自动画中画开关，覆盖整个悬挂过渡
    SLSlScheduleAutoPIPRestore();
}

/// v0.1.63：SpringBoard 进程里系统手势网关会把同一根手指分发出两份 UITouch 对象
/// （真机日志见 3ms 内同坐标重复「观察起手」）。按轨迹坐标认同一根手指，不绑死单一指针。
static BOOL SLSlHomeSwipeTouchMatches(UITouch *t) {
    if (!sSlHomeSwipeTouch) return NO;
    if (t == sSlHomeSwipeTouch) return YES;
    CGPoint p = [t locationInView:nil];
    return hypot(p.x - sSlHomeSwipeLast.x, p.y - sSlHomeSwipeLast.y) <= 60.0;
}

// ===== v0.1.72：读取系统主屏手势缩出来的「当前 App 卡片」真实屏幕矩形（恢复 v0.1.68 并收紧） =====
// 系统上滑把当前 App 缩成圆角卡片跟手移动/缩小；只有读到卡片并且卡片矩形小于整屏（真的已成卡片）
// 才允许出占位框；卡片与右上角占位框「接触」（矩形相交）才高亮「松手悬挂」，松手才悬挂；
// 移开（不再接触）立刻恢复普通占位，松手时系统照常回桌面 ⇒ 中途可反悔。
// 卡片视图在 SpringBoard 的 switcher 视图树里（SBFluidSwitcherItemContainer / SBAppSwitcherPageView /
// *SwitcherSceneLiveContentOverlay 一类），取其 presentationLayer 变换链换算到屏幕坐标。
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
    // v0.1.73：35%→28%——卡片被拖向右上角时会缩到 ~37%，贴近角落再小一点也不能判没卡片
    return inter.size.width >= screen.size.width * 0.28 &&
           inter.size.height >= screen.size.height * 0.28;
}

/// v0.1.72：真的“成卡片了”——宽或高至少一维明显小于整屏（排除仍铺满整屏的 live content overlay）。
static BOOL SLSlCardShrunk(CGRect r, CGRect screen) {
    if (CGRectIsEmpty(r) || CGRectIsNull(r)) return NO;
    if (screen.size.width < 1.0 || screen.size.height < 1.0) return NO;
    return CGRectGetWidth(r) <= screen.size.width * SLHomeSwipeCardShrinkRatio ||
           CGRectGetHeight(r) <= screen.size.height * SLHomeSwipeCardShrinkRatio;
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
        // v0.1.189：缓存命中路径耗时埋点（PresentationRect 变换链也是成本，为缓存优化拿基线）
        CFAbsoluteTime hitT0 = CFAbsoluteTimeGetCurrent();
        CGRect r = SLSlPresentationRectInWindow(sSlHomeSwipeCardView);
        UIWindow *win = (UIWindow *)([sSlHomeSwipeCardView isKindOfClass:[UIWindow class]]
            ? (UIWindow *)sSlHomeSwipeCardView : sSlHomeSwipeCardView.window);
        if (win) { r.origin.x += win.frame.origin.x; r.origin.y += win.frame.origin.y; }
        BOOL onScreen = SLSlCardRectOnScreen(r, screen);
        CFAbsoluteTime hitT1 = CFAbsoluteTimeGetCurrent();
        if (sSlHomeSwipeHitPerfCount < 10) {
            sSlHomeSwipeHitPerfCount++;
            SLLog(@"[perf] 上滑停驻 缓存命中 校验耗时=%.2fms", (hitT1 - hitT0) * 1000.0);
        }
        // v0.1.73：不再要求手指落在卡片 40pt 内——拖向右上角时手指常在卡片下方，
        // 旧条件会把缓存判失效→重扫时选不到/读不到卡片（日志 23 次「卡片未识别」高亮闪烁）
        if (onScreen) {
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
    // v0.1.189：全窗口扫描耗时埋点（P1-4 优化的基线数字）
    CFAbsoluteTime scanT0 = CFAbsoluteTimeGetCurrent();
    BOOL narrow = NO;   // v0.1.190：是否走了「上次命中窗口」窄扫
    // v0.1.190：全扫实测 19~31ms（真机埋点），缓存失效那一帧必卡 —— 先只扫上次命中的窗口
    // （单窗 <1ms），未命中再全扫。搜索逻辑同一套 SLSlScanForSwipeCard，只改搜索顺序不改判定。
    if (sSlHomeSwipeCardWin) {
        for (UIWindow *w in app.windows) {
            if (w != sSlHomeSwipeCardWin) continue;
            if (!w.hidden && w.alpha >= 0.01) {
                SLSlScanForSwipeCard(w, screen, finger, 0, &visited, &best, &bestRect, &bestScore, diag);
                narrow = YES;
            }
            break;
        }
    }
    if (!best) {
        // 窄扫未命中 ⇒ 回退全扫（清窄扫残留的评分/诊断，保证与旧行为完全一致）
        narrow = NO;
        visited = 0;
        bestRect = CGRectZero;
        bestScore = -CGFLOAT_MAX;
        [diag removeAllObjects];
        for (UIWindow *w in app.windows) {
            if (w.hidden || w.alpha < 0.01) continue;
            if ([w isKindOfClass:[SLWindow class]]) continue;
            if ([NSStringFromClass([w class]) rangeOfString:@"SLDockHintWindow"].location != NSNotFound) continue;
            SLSlScanForSwipeCard(w, screen, finger, 0, &visited, &best, &bestRect, &bestScore, diag);
        }
    }
    CFAbsoluteTime scanT1 = CFAbsoluteTimeGetCurrent();
    if (narrow) {
        if (sSlHomeSwipeNarrowPerfCount < 12) {
            sSlHomeSwipeNarrowPerfCount++;
            SLLog(@"[perf] 上滑停驻 上次窗口扫描 耗时=%.2fms 扫过=%ld视图 命中=%@",
                  (scanT1 - scanT0) * 1000.0, (long)visited, best ? @"是" : @"否");
        }
    } else if (sSlHomeSwipeScanPerfCount < 12) {
        sSlHomeSwipeScanPerfCount++;
        SLLog(@"[perf] 上滑停驻 全窗口扫描 耗时=%.2fms 扫过=%ld视图 窗口=%lu 命中=%@",
              (scanT1 - scanT0) * 1000.0, (long)visited,
              (unsigned long)app.windows.count, best ? @"是" : @"否");
    }
    if (best) {
        sSlHomeSwipeCardView = best;
        // v0.1.190：记下命中窗口，下次缓存失效先窄扫这个窗口
        sSlHomeSwipeCardWin = [best isKindOfClass:[UIWindow class]]
            ? (UIWindow *)best : best.window;
        return best;
    }
    if (diag.count > 0 && sSlHomeSwipeCardDiagCount < 1) {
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

/// v0.1.72：就绪判定只看系统卡片 —— 读不到卡片一律不就绪（不再退化为“手指在占位框内”）。
static BOOL SLSlHomeSwipeHotAtPoint(CGPoint p, CGRect *cardOut, BOOL *cardKnownOut, BOOL *splitHotOut) {
    CGRect card = SLSlHomeSwipeCardRect(p);
    BOOL known = !CGRectIsEmpty(card) && !CGRectIsNull(card);
    if (cardOut) *cardOut = card;
    if (cardKnownOut) *cardKnownOut = known;
    if (splitHotOut) *splitHotOut = NO;
    if (!known) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (sSlHomeSwipeNoCardLogCount < 6 && now - sSlHomeSwipeNoCardLogAt >= 0.50) {
            sSlHomeSwipeNoCardLogCount++;
            sSlHomeSwipeNoCardLogAt = now;
            SLLog(@"[window] 上滑停驻 卡片未识别（读不到跟手卡片矩形 ⇒ 不判就绪） 于=(%.0f,%.0f)", p.x, p.y);
        }
        return NO;
    }
    BOOL hot = [SLWindow cardRectTouchesTopRightDockHint:card];
    BOOL splitHot = [SLWindow cardRectTouchesSplitDockHint:card];   // v0.1.153/154：上半屏分屏占位
    if (hot && splitHot) {
        // v0.1.154：上半屏大占位与右上角小占位可能同时被碰到 ⇒ 按卡片中心偏向裁决（偏右悬挂，偏左/居中分屏）
        CGSize scr = [UIScreen mainScreen].bounds.size;
        if (CGRectGetMidX(card) > scr.width * 0.55) splitHot = NO;
        else hot = NO;
    }
    if (splitHotOut) *splitHotOut = splitHot;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // v0.1.68：限频留痕（接触态变化或每 0.25s），便于核对每一帧的卡片矩形
    if (sSlHomeSwipeCardRectLogCount < 12 &&
        (now - sSlHomeSwipeCardLogAt >= 0.25 || hot != sSlHomeSwipeHot || splitHot != sSlHomeSwipeSplitHot)) {
        sSlHomeSwipeCardRectLogCount++;
        sSlHomeSwipeCardLogAt = now;
        SLLog(@"[window] 上滑停驻 卡片 已识别 类=%@ 矩形=%@ 于=(%.0f,%.0f) 右上=%@ 左上分屏=%@",
              NSStringFromClass([sSlHomeSwipeCardView class]),
              NSStringFromCGRect(card), p.x, p.y, hot ? @"接触" : @"否", splitHot ? @"接触" : @"否");
    }
    return hot;
}

/// v0.1.72 / v0.1.153：刷新两个占位框的高亮 —— 卡片碰到右上角 ⇒「松手悬挂」，
/// 碰到左上角分屏占位 ⇒「松手分屏」；悬停期间由 0.05s 轮询与 Moved 双路调用。
static void SLSlHomeSwipeRefreshHot(void) {
    if (!sSlHomeSwipePaused || !sSlHomeSwipeTouch) return;
    CGPoint p = sSlHomeSwipeLast;
    CGRect card = CGRectZero;
    BOOL cardKnown = NO;
    BOOL splitHot = NO;
    BOOL hot = SLSlHomeSwipeHotAtPoint(p, &card, &cardKnown, &splitHot);
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!cardKnown) {
        if (sSlHomeSwipeHot || sSlHomeSwipeSplitHot) {
            // v0.1.73：高亮期间短时读不到卡片（系统卡片层级重建/动画瞬态）先保持 0.30s，
            // 不立刻掉回普通提示，避免占位框反复明暗闪烁
            if (sSlHomeSwipeHotLostAt <= 0.0) sSlHomeSwipeHotLostAt = now;
            if (now - sSlHomeSwipeHotLostAt < 0.30) return;
            sSlHomeSwipeHot = NO;
            sSlHomeSwipeSplitHot = NO;
            sSlHomeSwipeHotLostAt = 0.0;
            [SLWindow showTopRightDockHint:YES hot:NO];
            [SLWindow showSplitDockHint:YES hot:NO];
            SLLog(@"[window] 上滑停驻 卡片持续未识别 ⇒ 占位框恢复普通提示（不高亮） 于=(%.0f,%.0f)", p.x, p.y);
        }
        return;
    }
    sSlHomeSwipeHotLostAt = 0.0;
    if (hot != sSlHomeSwipeHot) {
        sSlHomeSwipeHot = hot;
        // v0.1.161：分屏占位展开成上半屏大槽（splitHot）时，右上角悬挂框隐藏；移开后再出现
        [SLWindow showTopRightDockHint:!sSlHomeSwipeSplitHot hot:hot];
        SLLog(@"[window] 上滑停驻 卡片%@右上角占位框 卡片=%@ 于=(%.0f,%.0f) ⇒ %@",
              hot ? @"接触" : @"离开", NSStringFromCGRect(card), p.x, p.y,
              hot ? @"高亮提示「松手悬挂」（此刻松手才悬挂）" : @"恢复普通占位（移开即取消，松手交还系统）");
    }
    if (splitHot != sSlHomeSwipeSplitHot) {
        sSlHomeSwipeSplitHot = splitHot;
        [SLWindow showSplitDockHint:YES hot:splitHot];
        // v0.1.161：分屏占位展开 ⇒ 隐藏右上角悬挂框；收回小角标 ⇒ 右上角悬挂框恢复（用当前 hot 状态）
        [SLWindow showTopRightDockHint:!splitHot hot:sSlHomeSwipeHot];
        SLLog(@"[window] 上滑停顿 卡片%@左上角分屏占位框 卡片=%@ 于=(%.0f,%.0f) ⇒ %@",
              splitHot ? @"接触" : @"离开", NSStringFromCGRect(card), p.x, p.y,
              splitHot ? @"高亮提示「松手分屏」" : @"恢复普通分屏占位");
    }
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
            sSlHomeSwipeWaitingCardLogged = NO;
            sSlHomeSwipeMaxUp = 0.0;
            sSlHomeSwipeMoveCount = 0;
            sSlHomeSwipeSampleCount = 0;
            sSlHomeSwipeCardView = nil;
            sSlHomeSwipeCardRectLogCount = 0;
            sSlHomeSwipeCardScanAt = 0.0;
            sSlHomeSwipeCardLogAt = 0.0;
            sSlHomeSwipeNoCardLogCount = 0;
            sSlHomeSwipeNoCardLogAt = 0.0;
            sSlHomeSwipeHotPollAt = 0.0;
            sSlHomeSwipeHotLostAt = 0.0;
            for (NSInteger i = 0; i < SLHomeSwipeStillSamples; i++) sSlHomeSwipeSamples[i] = p;
            SLSlStartHomeSwipeSampler(sSlHomeSwipeToken);
            if (sSlHomeSwipeBeginLogCount < 10) {
                sSlHomeSwipeBeginLogCount++;
                SLLog(@"[window] 上滑停驻 观察起手 于=(%.0f,%.0f) 前台=%@（系统原生上滑使 App 真的成卡片并停住 ⇒ 才出占位框；卡片触及占位框才提示松手悬挂）",
                      p.x, p.y, front);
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
                            SLLog(@"[window] 上滑停驻 达阈值 上滑=%.0fpt 前台=%@（%.2fs 定频采样，%.2fs 内漂移 ≤%.0fpt、上移 ≤%.0fpt 且已成卡片才确认悬停）",
                                  up, sSlHomeSwipeFront, SLHomeSwipeSampleInterval,
                                  SLHomeSwipeStillInterval, SLHomeSwipeStillDelta, SLHomeSwipeStillUpDelta);
                        }
                    }
                } else if (up < SLHomeSwipeCancelUp) {
                    sSlHomeSwipePaused = NO;
                    sSlHomeSwipeHot = NO;
                    sSlHomeSwipeSplitHot = NO;
                    sSlHomeSwipeSampleCount = 0;
                    [SLWindow showTopRightDockHint:NO hot:NO];
                    [SLWindow showSplitDockHint:NO hot:NO];
                    SLLog(@"[window] 上滑停驻 手指回落取消悬停 上滑=%.0fpt ⇒ 隐藏占位框", up);
                }
                sSlHomeSwipeLast = p;
                if (sSlHomeSwipePaused) SLSlHomeSwipeRefreshHot();
            } else if (ph == UITouchPhaseEnded || ph == UITouchPhaseCancelled) {
                // v0.1.72 / v0.1.153：松手按「卡片正接触哪个占位框」分流 —— 左上角=分屏，右上角=悬挂小窗，
                // 都没碰到则交还系统正常回主屏。
                CGRect endCard = CGRectZero;
                BOOL endCardKnown = NO;
                BOOL endHot = NO;
                BOOL endSplitHot = NO;
                if (sSlHomeSwipePaused && ph == UITouchPhaseEnded) {
                    endHot = SLSlHomeSwipeHotAtPoint(p, &endCard, &endCardKnown, &endSplitHot);
                }
                if (sSlHomeSwipePaused && ph == UITouchPhaseEnded && endSplitHot) {
                    NSString *front = sSlHomeSwipeFront;
                    SLLog(@"[window] 上滑停顿 松手（卡片正接触左上角分屏占位框 卡片=%@）⇒ 触发分屏占位 前台=%@",
                          endCardKnown ? NSStringFromCGRect(endCard) : @"未读到", front);
                    [SLWindow showTopRightDockHint:NO hot:NO];
                    [SLWindow showSplitDockHint:NO hot:NO];
                    [SLWindow openFullscreenAppAsSplit:front];
                    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
                    [fb impactOccurred];
                } else if (sSlHomeSwipePaused && ph == UITouchPhaseEnded && endHot) {
                    NSString *front = sSlHomeSwipeFront;
                    SLLog(@"[window] 上滑停驻 松手（卡片正接触右上角占位框 卡片=%@）⇒ 直接悬挂右上角 前台=%@",
                          endCardKnown ? NSStringFromCGRect(endCard) : @"未读到", front);
                    [SLWindow showTopRightDockHint:NO hot:NO];
                    [SLWindow showSplitDockHint:NO hot:NO];
                    // v0.1.73：把松手时系统卡片的矩形传给开窗逻辑 ⇒ 卡片从松手位置弹簧缩到右上角悬挂位
                    [SLWindow openFullscreenAppAsSmallWindow:front dockedTopRight:YES
                                                fromCardRect:(endCardKnown ? endCard : CGRectZero)];
                    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
                    [fb impactOccurred];
                } else if (sSlHomeSwipePaused) {
                    SLLog(@"[window] 上滑停驻 松手时卡片未接触占位框（未到达左上角/右上角或已移开）⇒ 交还系统（正常回主屏） 卡片=%@ 于=(%.0f,%.0f)",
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
        // v0.1.54 / v0.1.71：下角/卡片控制区保护 + 上滑悬停观察器注册必须在触摸分发给前台 App 之前完成。
        // v0.1.187：⚠️ 这里必须保持 dispatch_async(main)！真机崩溃日志（v0.1.186 误改同步直调）：
        // %ctor 在 dyld 初始化阶段同步执行时，_UISystemGestureManager sharedInstance 的 init 会直接
        // 抛 NSException ⇒ abort ⇒ 安全模式（SpringBoard 尚未完成启动，系统手势管理器不可用）。
        // 延迟到主 runloop 跑起来之后再注册，正是为了等 SpringBoard 启动完成。
        dispatch_async(dispatch_get_main_queue(), ^{
            SLSlRegisterSystemGesture();
            SLSlRegisterHomeSwipeSystemGesture();
        });

        // v0.1.87：底角手势「场景屏蔽 · 拉起键盘」——SpringBoard 自己的键盘（搜索/输入）显隐
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillShowNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            SLRadialNoteKeyboard(YES);
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillHideNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            SLRadialNoteKeyboard(NO);
        }];

        int openToken = -1, closeToken = -1, settingsToken = -1, floatToken = -1;
        int dockTopRightToken = -1, replaceTopSplitToken = -1;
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
        // v0.1.137：把「当前全屏的 App」收成浮窗（QuickPanel 快捷面板的「Slip 浮窗」按钮）
        notify_register_dispatch(SL_FLOAT_FRONT_NOTIFICATION, &floatToken, dispatch_get_main_queue(), ^(int token) {
            NSString *front = SLFrontmostAppBundleId();
            SLLog(@"[notify] floatFrontmost 前台=%@", front ?: @"(读不到)");
            if (front.length == 0) return;
            // v0.1.176：按钮语义是「打开成浮窗」—— 走 openFloatCardFromExternal: 强制浮卡起步、
            // 不自动吸附右下角（旧的 openOrFocusBundleId: 会在内容就绪 0.45s 后自己吸到右下角）。
            // 已是浮窗目标就聚焦、不重复开（内部已处理）
            [SLWindow openFloatCardFromExternal:front];
        });
        // v0.1.168：把「当前全屏的 App」直接收成右上角悬挂小窗（QuickPanel「Slip 右上悬挂」）
        notify_register_dispatch(SL_DOCK_TOPRIGHT_FRONT_NOTIFICATION, &dockTopRightToken, dispatch_get_main_queue(), ^(int token) {
            NSString *front = SLFrontmostAppBundleId();
            SLLog(@"[notify] dockTopRightFrontmost 前台=%@", front ?: @"(读不到)");
            if (front.length == 0) return;
            [SLWindow dockTopRightFrontmostApp:front];
        });
        // v0.1.168：分屏会话中弹 App 选择器替换上分屏 App（QuickPanel「Slip 换上分屏」）
        notify_register_dispatch(SL_REPLACE_TOP_SPLIT_NOTIFICATION, &replaceTopSplitToken, dispatch_get_main_queue(), ^(int token) {
            SLLog(@"[notify] replaceTopSplit");
            [SLWindow promptReplaceTopSplitApp];
        });
    }
}
