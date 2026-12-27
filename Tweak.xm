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

static SLDockSystemGestureRecognizer *sSlDockSystemGesture = nil;

@interface SLDockSystemGestureDelegate : NSObject <UIGestureRecognizerDelegate>
- (void)handleDockGesture:(UILongPressGestureRecognizer *)g;
@end

@implementation SLDockSystemGestureDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g != sSlDockSystemGesture) return NO;
    return [SLWindow hasDockedTapAtPoint:[touch locationInView:nil]];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != sSlDockSystemGesture) return NO;
    return [SLWindow hasDockedTapAtPoint:[g locationInView:nil]];
}
- (void)handleDockGesture:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:nil];
    if (![SLWindow hasDockedTapAtPoint:p]) return;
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
    g.cancelsTouchesInView = YES;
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

// ===== v0.1.55：对齐 flyme homeDockGesture + OPPO 小窗（v0.1.58 抢在系统手势前确认）=====
// 全屏 App 时在屏幕底部中段（Home 指示条区，100pt 高）上滑停驻 ⇒ 把当前全屏前台 App
// 收成 Slip 居中浮卡小窗（不自动吸附）+ 右上角常驻悬挂提示，拖入提示块松手即悬挂右上角。
// 关键机制（照 flyme 实测结论）：独立透明窗口只截底部中段；识别器 0.06s（v0.1.58，原 0.15s）
// 内位移 <26pt 即进入 Began，抢在系统主屏手势之前由 UIKit 手势闸门压住系统手势
// （canPreventGestureRecognizer=YES、canBePreventedByGestureRecognizer=NO）；期间位移 ≥26pt 则立刻失败
// ⇒ 快速上滑回主屏照常。

static const CGFloat SLHomeDockZoneHeight = 100.0;

static BOOL SLHomeDockPointInZone(CGPoint p, CGRect bounds) {
    CGFloat w = CGRectGetWidth(bounds);
    if (p.x < CGRectGetMinX(bounds) + w * 0.30) return NO;
    if (p.x > CGRectGetMinX(bounds) + w * 0.70) return NO;
    if (p.y < CGRectGetMaxY(bounds) - SLHomeDockZoneHeight) return NO;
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

/// v0.1.57 兜底③：FBSceneManager 的活跃 App 场景（非 SpringBoard）→ 从 sceneID:<bundle>-xxx 解析 bundleID。
/// 真机日志里 SBMainWorkspace.frontmostApplication 与 _accessibilityFrontMostApplication 会阶段性返回 nil，
/// 只要有一个 App 场景处于 active 就说明全屏 App 在前台。
static NSString *SLHomeDockActiveSceneBundleId(void) {
    Class mgrCls = NSClassFromString(@"FBSceneManager");
    id mgr = (mgrCls && [mgrCls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(mgrCls, @selector(sharedInstance)) : nil;
    if (!mgr || ![mgr respondsToSelector:@selector(enumerateScenesWithBlock:)]) return nil;
    __block NSString *found = nil;
    @try {
        // 注解：Tweak.xm 不引 FrontBoard 头，block 形参用 id + objc_msgSend 调用，避免 FBScene 未声明。
        void (^enumerate)(id, BOOL *) = ^(id scene, BOOL *stop) {
            if (!scene) return;
            BOOL active = [scene respondsToSelector:@selector(isActive)] ? [scene isActive] : NO;
            if (!active) return;
            id identObj = [scene respondsToSelector:@selector(identifier)] ? [scene identifier] : nil;
            if (![identObj isKindOfClass:[NSString class]]) return;
            NSString *ident = (NSString *)identObj;
            if (![ident hasPrefix:@"sceneID:"]) return;
            NSString *rest = [ident substringFromIndex:[@"sceneID:" length]];
            NSRange dash = [rest rangeOfString:@"-"];
            NSString *bundle = dash.location == NSNotFound ? rest : [rest substringToIndex:dash.location];
            if (bundle.length == 0 || [bundle isEqualToString:@"com.apple.springboard"]) return;
            found = bundle;
            *stop = YES;
        };
        ((void (*)(id, SEL, id))objc_msgSend)(mgr, @selector(enumerateScenesWithBlock:), enumerate);
    } @catch (NSException *e) {
        SLLog(@"[window] 上滑停驻 枚举活跃场景异常: %@", e.reason);
    }
    return found;
}

/// 当前全屏前台 App 的 bundleID：① SBMainWorkspace.frontmostApplication ② UIApplication
/// _accessibilityFrontMostApplication ③ v0.1.57 活跃 App 场景兜底。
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
    return SLHomeDockActiveSceneBundleId();
}

/// 守门：没开着小窗 + 未锁屏 + 前台是普通 App（不是 SpringBoard / 锁屏）。
static BOOL SLHomeDockEligible(void) {
    if ([SLWindow hasOpenWindow]) return NO;
    if (SLHomeDockLocked()) return NO;
    NSString *front = SLHomeDockFrontmostBundleId();
    if (front.length == 0) return NO;
    if ([front isEqualToString:@"com.apple.springboard"]) return NO;
    return YES;
}

static NSUInteger sSlHomeDockTouchLogCount = 0;
static NSUInteger sSlHomeDockCancelLogCount = 0;

@interface SLHomeDockGestureRecognizer : UIGestureRecognizer
@property (nonatomic, assign) NSTimeInterval pressDuration;
@property (nonatomic, assign) CGFloat movementTolerance;
@property (nonatomic, assign) CGFloat swipeThreshold;
@property (nonatomic, assign, readonly) BOOL pressConfirmed;
@property (nonatomic, assign, readonly) BOOL triggered;
@end

@implementation SLHomeDockGestureRecognizer {
    CGPoint _pressStart;
    NSUInteger _pressToken;
    CGFloat _maxUpward;
}

- (instancetype)initWithTarget:(id)target action:(SEL)action {
    self = [super initWithTarget:target action:action];
    if (self) {
        // v0.1.58：v0.1.57 真机日志显示两次「触摸 Began」后既无「长按确认」也无「移动 ≥26pt 让给系统」
        // —— 说明 0.15s 确认前手指已被系统主屏手势取消/抬手，还没来得及抢在 system gesture 之前进入 Began。
        // 把确认压到 0.06s（60ms）：慢起手（60ms 内位移 <26pt）立刻 Began 压住系统手势，之后上滑 ≥40pt 触发；
        // 快划回主屏（>430pt/s，60ms 内已远超 26pt）仍自行失败让给系统。
        _pressDuration = 0.06;
        _movementTolerance = 26.0;
        _swipeThreshold = 40.0;
    }
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (self.state != UIGestureRecognizerStatePossible) return;
    UITouch *first = [touches anyObject];
    if (!first) return;
    _pressStart = [first locationInView:nil];
    _pressConfirmed = NO;
    _triggered = NO;
    _maxUpward = 0.0;
    _pressToken += 1;
    if (sSlHomeDockTouchLogCount < 12) {
        sSlHomeDockTouchLogCount++;
        SLLog(@"[window] 上滑停驻 触摸 Began 于=(%.0f,%.0f) ⇒ %.2fs 内位移 <%.0fpt 后成立",
              _pressStart.x, _pressStart.y, self.pressDuration, self.movementTolerance);
    }
    NSUInteger token = _pressToken;
    __weak SLHomeDockGestureRecognizer *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(self.pressDuration * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLHomeDockGestureRecognizer *strong = weakSelf;
        if (!strong || strong->_pressToken != token ||
            strong.state != UIGestureRecognizerStatePossible) {
            // v0.1.58 诊断：确认前被取消/抬手/超容差 ⇒ 留痕（前 10 次），区分「手势没成立」与「没触发」
            if (sSlHomeDockCancelLogCount < 10) {
                sSlHomeDockCancelLogCount++;
                SLLog(@"[window] 上滑停驻 按压确认未成立 token=%d state=%ld",
                      (strong && strong->_pressToken == token) ? 1 : 0,
                      (long)(strong ? strong.state : -1));
            }
            return;
        }
        strong->_pressConfirmed = YES;
        strong.state = UIGestureRecognizerStateBegan;
    });
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    UITouch *first = [touches anyObject];
    if (!first) return;
    CGPoint loc = [first locationInView:nil];
    if (self.state == UIGestureRecognizerStatePossible) {
        // v0.1.57：确认前位移 ≥26pt ⇒ 自行失败，把这次上滑让给系统主屏手势
        if (hypot(loc.x - _pressStart.x, loc.y - _pressStart.y) >= self.movementTolerance) {
            _pressToken += 1;
            if (sSlHomeDockTouchLogCount < 12) {
                sSlHomeDockTouchLogCount++;
                SLLog(@"[window] 上滑停驻 %.2fs 内移动 ≥%.0fpt ⇒ 让给系统主屏手势 落点=(%.0f,%.0f)",
                      self.pressDuration, self.movementTolerance, loc.x, loc.y);
            }
            self.state = UIGestureRecognizerStateFailed;
        }
        return;
    }
    if (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged) {
        CGFloat upward = _pressStart.y - loc.y;
        if (upward > _maxUpward) _maxUpward = upward;
        if (upward >= self.swipeThreshold) {
            if (!_triggered) _triggered = YES;
            self.state = UIGestureRecognizerStateChanged;
        }
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    UITouch *first = [touches anyObject];
    CGPoint loc = first ? [first locationInView:nil] : _pressStart;
    CGFloat moved = hypot(loc.x - _pressStart.x, loc.y - _pressStart.y);
    if (self.state == UIGestureRecognizerStatePossible) {
        _pressToken += 1;
        if (sSlHomeDockCancelLogCount < 10) {
            sSlHomeDockCancelLogCount++;
            SLLog(@"[window] 上滑停驻 确认前松手 位移=%.0fpt（需 <%.0fpt 且 %.2fs）",
                  moved, self.movementTolerance, self.pressDuration);
        }
        self.state = UIGestureRecognizerStateFailed;
    } else if (self.state == UIGestureRecognizerStateBegan ||
               self.state == UIGestureRecognizerStateChanged) {
        // v0.1.57 诊断：已确认但松手时还没滑够阈值 ⇒ 留痕看是「按住了但没继续上滑」还是手势没收到
        if (!_triggered) {
            SLLog(@"[window] 上滑停驻 按压确认后松手 上滑=%.0fpt（需 %.0fpt）已确认=%d",
                  _maxUpward, self.swipeThreshold, self.pressConfirmed ? 1 : 0);
        }
        self.state = UIGestureRecognizerStateEnded;
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    UITouch *first = [touches anyObject];
    CGPoint loc = first ? [first locationInView:nil] : _pressStart;
    CGFloat moved = hypot(loc.x - _pressStart.x, loc.y - _pressStart.y);
    if (self.state == UIGestureRecognizerStatePossible) {
        _pressToken += 1;
        if (sSlHomeDockCancelLogCount < 10) {
            sSlHomeDockCancelLogCount++;
            SLLog(@"[window] 上滑停驻 触摸被取消（系统手势接管）状态=%ld 位移=%.0fpt",
                  (long)self.state, moved);
        }
        self.state = UIGestureRecognizerStateFailed;
    }
}

- (void)reset {
    [super reset];
    _pressToken += 1;
    _pressStart = CGPointZero;
    _maxUpward = 0.0;
    _pressConfirmed = NO;
    _triggered = NO;
}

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

@interface SLHomeDockController : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL handled;
- (void)handleHomeDockGesture:(SLHomeDockGestureRecognizer *)g;
@end

@implementation SLHomeDockController
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    (void)touch;
    if (![g isKindOfClass:[SLHomeDockGestureRecognizer class]]) return NO;
    return SLHomeDockEligible();
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g isKindOfClass:[SLHomeDockGestureRecognizer class]]) return NO;
    return SLHomeDockEligible();
}
- (void)handleHomeDockGesture:(SLHomeDockGestureRecognizer *)g {
    switch (g.state) {
        case UIGestureRecognizerStateBegan:
            self.handled = NO;
            SLLog(@"[window] 上滑停驻 长按确认 前台=%@", SLHomeDockFrontmostBundleId() ?: @"<none>");
            break;
        case UIGestureRecognizerStateChanged: {
            if (!g.triggered || self.handled) break;
            self.handled = YES;
            NSString *front = SLHomeDockFrontmostBundleId();
            if (front.length == 0 || [front isEqualToString:@"com.apple.springboard"] ||
                [SLWindow hasOpenWindow]) {
                SLLog(@"[window] 上滑停驻 放弃 前台=%@", front ?: @"<none>");
                break;
            }
            SLLog(@"[window] 上滑停驻 上滑≥40pt ⇒ 收成 Slip 小窗 + 右上角悬挂提示 前台=%@", front);
            [SLWindow openFullscreenAppAsSmallWindow:front];
            UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [fb impactOccurred];
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            self.handled = NO;
            break;
        default:
            break;
    }
}
@end

static NSUInteger sSlHomeDockHitLogCount = 0;

/// 独立透明窗口：只在「底部中段 56pt + 守门通过」时接管触摸，其它位置 hitTest 返回 nil 全穿透。
@interface SLHomeDockWindow : UIWindow
@end

@implementation SLHomeDockWindow
- (BOOL)canBecomeKeyWindow {
    return NO;
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!SLHomeDockPointInZone(point, self.bounds)) return nil;
    if (!SLHomeDockEligible()) {
        // v0.1.56：落点已进入停驻区却被守门拒 ⇒ 留痕（前 12 次），区分「窗口没收到」与「守门拒」
        if (sSlHomeDockHitLogCount < 12) {
            sSlHomeDockHitLogCount++;
            SLLog(@"[window] 上滑停驻 hitTest 拒 于=(%.0f,%.0f) 锁屏=%d 有窗=%d 前台=%@ bounds=%.0fx%.0f",
                  point.x, point.y, SLHomeDockLocked(), [SLWindow hasOpenWindow],
                  SLHomeDockFrontmostBundleId() ?: @"<none>", self.bounds.size.width, self.bounds.size.height);
        }
        return nil;
    }
    if (sSlHomeDockHitLogCount < 12) {
        sSlHomeDockHitLogCount++;
        SLLog(@"[window] 上滑停驻 hitTest 命中 于=(%.0f,%.0f) 前台=%@", point.x, point.y,
              SLHomeDockFrontmostBundleId() ?: @"<none>");
    }
    return [super hitTest:point withEvent:event];
}
@end

static SLHomeDockWindow *sSlHomeDockWindow = nil;
static SLHomeDockController *sSlHomeDockController = nil;
static SLHomeDockGestureRecognizer *sSlHomeDockGesture = nil;
static UIView *sSlHomeDockZone = nil;
static NSUInteger sSlHomeDockSetupTries = 0;

/// v0.1.56：按当前屏幕 bounds 校正手势窗口与底部中段条（启动早期 bounds 可能为 0，建窗后也会变）。
static void SLSlLayoutHomeDockWindow(void) {
    if (!sSlHomeDockWindow) return;
    UIWindowScene *scene = sSlHomeDockWindow.windowScene;
    CGRect b = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    if (CGRectGetWidth(b) < 100.0 || CGRectGetHeight(b) < 100.0) return;
    if (!CGRectEqualToRect(sSlHomeDockWindow.frame, b)) sSlHomeDockWindow.frame = b;
    if (sSlHomeDockZone) {
        CGRect zf = CGRectMake(CGRectGetWidth(b) * 0.30, CGRectGetHeight(b) - SLHomeDockZoneHeight,
                               CGRectGetWidth(b) * 0.40, SLHomeDockZoneHeight);
        if (!CGRectEqualToRect(sSlHomeDockZone.frame, zf)) sSlHomeDockZone.frame = zf;
    }
}

static void SLSlSetupHomeDock(void) {
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    if (sSlHomeDockWindow) {
        SLSlLayoutHomeDockWindow();
        return;
    }
    if (!scene) {
        if (sSlHomeDockSetupTries++ < 30) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ SLSlSetupHomeDock(); });
        } else {
            SLLog(@"[window] 上滑停驻窗口 无可用 UIWindowScene ⇒ 未创建（手势不可用）");
        }
        return;
    }
    CGRect sb = scene.coordinateSpace.bounds;
    if (CGRectGetWidth(sb) < 100.0 || CGRectGetHeight(sb) < 100.0) {
        // v0.1.56：scene 已连上但 bounds 还是 0（SpringBoard 启动早期）⇒ 等布局完成再建，
        // 否则会建出 0×0 窗口 + 空手势条，之后永远收不到触摸。
        if (sSlHomeDockSetupTries++ < 30) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ SLSlSetupHomeDock(); });
        } else {
            SLLog(@"[window] 上滑停驻窗口 scene bounds 无效 %.0fx%.0f ⇒ 未创建",
                  CGRectGetWidth(sb), CGRectGetHeight(sb));
        }
        return;
    }
    SLHomeDockWindow *w = [[SLHomeDockWindow alloc] initWithWindowScene:scene];
    w.frame = sb;
    // v0.1.56：v0.1.55 的 StatusBar+0.5(1000.5) 低于全屏 App 宿主窗口 ⇒ hitTest 根本不落本窗。
    // 提到 StatusBar+1.5(1001.5)：高于全屏 App 宿主与 Slip 卡片窗(1001~1001.2)、低于选择器/设置页(1002)
    // 与控制中心(1080)。
    w.windowLevel = UIWindowLevelStatusBar + 1.5;
    w.backgroundColor = [UIColor clearColor];
    w.userInteractionEnabled = YES;
    UIViewController *vc = [[UIViewController alloc] initWithNibName:nil bundle:nil];
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.userInteractionEnabled = YES;
    w.rootViewController = vc;
    UIView *zone = [[UIView alloc] initWithFrame:CGRectZero];
    zone.backgroundColor = [UIColor clearColor];
    zone.userInteractionEnabled = YES;
    [vc.view addSubview:zone];
    sSlHomeDockZone = zone;
    sSlHomeDockController = [[SLHomeDockController alloc] init];
    sSlHomeDockGesture = [[SLHomeDockGestureRecognizer alloc] initWithTarget:sSlHomeDockController
                                                                     action:@selector(handleHomeDockGesture:)];
    sSlHomeDockGesture.delegate = sSlHomeDockController;
    sSlHomeDockGesture.cancelsTouchesInView = YES;
    sSlHomeDockGesture.delaysTouchesBegan = NO;
    sSlHomeDockGesture.delaysTouchesEnded = NO;
    [zone addGestureRecognizer:sSlHomeDockGesture];
    w.hidden = NO;
    sSlHomeDockWindow = w;
    SLSlLayoutHomeDockWindow();
    (void)[SLWindow hasOpenWindow];   // 预热 Slip 卡片窗口槽，避免首次 hitTest 里 alloc UIWindow
    SLLog(@"[window] 上滑停驻窗口 就绪 level=%.1f bounds=%.0fx%.0f 区=底%.0fpt 中段30%%~70%%（静止按压%.2fs + 上滑%.0fpt ⇒ 收成小窗并显示右上角提示）",
          w.windowLevel, w.bounds.size.width, w.bounds.size.height, SLHomeDockZoneHeight,
          sSlHomeDockGesture.pressDuration, sSlHomeDockGesture.swipeThreshold);
}

/// v0.1.56：对齐 flyme 在 SpringBoard.applicationDidFinishLaunching 后再起控制器 ——
/// 等启动完成、窗口场景与屏幕 bounds 就绪再建手势窗口。
%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    (void)application;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        sSlHomeDockSetupTries = 0;
        SLSlSetupHomeDock();
    });
}

%end

%ctor {
    @autoreleasepool {
        %init;
        SLLog(@"Slip %s ctor (%s) target=%@", SL_VERSION, __DATE__, SLTargetBundleId());
        // v0.1.54：系统手势仲裁层注册必须在触摸分发给前台 App 之前完成。
        dispatch_async(dispatch_get_main_queue(), ^{
            SLSlRegisterSystemGesture();
        });
        // v0.1.55：全屏 App 底部中段停驻上滑 ⇒ 收成小窗所需的手势窗口（等首个 UIWindowScene 就绪）
        dispatch_async(dispatch_get_main_queue(), ^{
            SLSlSetupHomeDock();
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
