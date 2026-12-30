#import "SLSceneHost.h"
#import "SLConfig.h"
#import "SLPrivate.h"
#import <objc/message.h>

static NSString * const SLRequester = @"com.yxh41.slip";

typedef NS_ENUM(NSInteger, SLHostState) {
    SLHostStateIdle = 0,
    SLHostStatePreparing,
    SLHostStateActivating,
    SLHostStateLive,
    SLHostStateReleasing,
};

static CGRect SLCanonicalSceneFrame(void) {
    // 画布尺寸与 SLConfig 的 SLSceneCanvasSize() 单一来源：App 始终按整屏布局。
    CGSize c = SLSceneCanvasSize();
    return CGRectMake(0, 0, c.width, c.height);
}

/// v0.1.102：横屏浮窗态下托管画布长短边互换（844x390），竖屏仍是 390x844。
static CGRect SLHostedCanvasFrame(BOOL landscape) {
    CGSize c = landscape ? SLVideoLandscapeCanvasSize() : SLSceneCanvasSize();
    return CGRectMake(0, 0, c.width, c.height);
}

static BOOL SLLaunchTarget(NSString *bundleId) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL sel = @selector(launchApplicationWithIdentifier:suspended:);
    if ([app respondsToSelector:sel]) {
        @try {
            [app launchApplicationWithIdentifier:bundleId suspended:YES];
            return YES;
        } @catch (NSException *e) {
            SLLog(@"[host] launchApplicationWithIdentifier 异常: %@", e.reason);
        }
    }
    Class ws = NSClassFromString(@"LSApplicationWorkspace");
    id space = (ws && [ws respondsToSelector:@selector(defaultWorkspace)])
        ? ((id (*)(id, SEL))objc_msgSend)(ws, @selector(defaultWorkspace)) : nil;
    SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (space && [space respondsToSelector:openSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(space, openSel, bundleId);
            return YES;
        } @catch (NSException *e) {
            SLLog(@"[host] LSApplicationWorkspace 异常: %@", e.reason);
        }
    }
    return NO;
}

/// v0.1.14：上滑收起时把 App 交还全屏（suspended:NO ⇒ SpringBoard 切回该 App 全屏）。
void SLBringBundleToForeground(NSString *bundleId) {
    if (bundleId.length == 0) return;
    BOOL ok = NO;
    UIApplication *app = [UIApplication sharedApplication];
    SEL sel = @selector(launchApplicationWithIdentifier:suspended:);
    if ([app respondsToSelector:sel]) {
        @try {
            [app launchApplicationWithIdentifier:bundleId suspended:NO];
            ok = YES;
        } @catch (NSException *e) {
            SLLog(@"[host] 交还全屏异常: %@", e.reason);
        }
    }
    if (!ok) {
        Class ws = NSClassFromString(@"LSApplicationWorkspace");
        id space = (ws && [ws respondsToSelector:@selector(defaultWorkspace)])
            ? ((id (*)(id, SEL))objc_msgSend)(ws, @selector(defaultWorkspace)) : nil;
        SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
        if (space && [space respondsToSelector:openSel]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(space, openSel, bundleId);
                ok = YES;
            } @catch (NSException *e) {
                SLLog(@"[host] 交还全屏 workspace 异常: %@", e.reason);
            }
        }
    }
    SLLog(@"[host] 交还全屏 %@ ⇒ %@", bundleId, ok ? @"已发出" : @"无可用入口");
}

static FBScene *SLFindScene(NSString *bundleId) {
    if (bundleId.length == 0) return nil;
    Class mgrCls = NSClassFromString(@"FBSceneManager");
    id mgr = (mgrCls && [mgrCls respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(mgrCls, @selector(sharedInstance)) : nil;
    __block FBScene *best = nil;
    __block NSInteger bestScore = NSIntegerMin;
    if (mgr && [mgr respondsToSelector:@selector(enumerateScenesWithBlock:)]) {
        @try {
            [mgr enumerateScenesWithBlock:^(FBScene *scene, BOOL *stop) {
                NSString *ident = [scene respondsToSelector:@selector(identifier)] ? [scene identifier] : nil;
                if (ident.length == 0) return;
                BOOL valid = YES;
                if ([scene respondsToSelector:@selector(isValid)]) valid = [scene isValid];
                NSString *canonical = [NSString stringWithFormat:@"sceneID:%@-default", bundleId];
                // v0.1.109：已失效的 default scene 不再直接抢占（旧版会让打开浮窗拿到死 scene）
                if ([ident isEqualToString:canonical] && valid) { best = scene; *stop = YES; return; }
                if (![ident containsString:bundleId]) return;
                NSInteger score = [ident hasPrefix:bundleId] ? 100 : 10;
                score += valid ? 10 : -100;
                if ([scene respondsToSelector:@selector(isActive)] && [scene isActive]) score += 5;
                if (score > bestScore) { bestScore = score; best = scene; }
            }];
        } @catch (NSException *e) {
            SLLog(@"[host] enumerateScenes 异常: %@", e.reason);
        }
    }
    if (best) return best;

    Class ac = NSClassFromString(@"SBApplicationController");
    id ctrl = (ac && [ac respondsToSelector:@selector(sharedInstance)])
        ? ((id (*)(id, SEL))objc_msgSend)(ac, @selector(sharedInstance)) : nil;
    SEL appSel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
    if (ctrl && [ctrl respondsToSelector:appSel]) {
        @try {
            SBApplication *app = ((SBApplication *(*)(id, SEL, id))objc_msgSend)(ctrl, appSel, bundleId);
            if ([app respondsToSelector:@selector(mainScene)]) return [app mainScene];
        } @catch (NSException *e) {
            SLLog(@"[host] SBApplicationController 异常: %@", e.reason);
        }
    }
    return nil;
}

/// v0.1.102：PullOver-X 同款托管场景方向契约（只写托管 scene，不动系统方向）
static BOOL SLOrientationIsConcrete(UIInterfaceOrientation o) {
    return o == UIInterfaceOrientationPortrait || o == UIInterfaceOrientationPortraitUpsideDown ||
           o == UIInterfaceOrientationLandscapeLeft || o == UIInterfaceOrientationLandscapeRight;
}

static NSUInteger SLReadOrientationMask(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (!obj || ![obj respondsToSelector:sel]) return 0;
    return ((NSUInteger (*)(id, SEL))objc_msgSend)(obj, sel);
}

static UIInterfaceOrientation SLReadOrientationGetter(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (!obj || ![obj respondsToSelector:sel]) return UIInterfaceOrientationUnknown;
    NSInteger v = ((NSInteger (*)(id, SEL))objc_msgSend)(obj, sel);
    return SLOrientationIsConcrete((UIInterfaceOrientation)v) ? (UIInterfaceOrientation)v : UIInterfaceOrientationUnknown;
}

/// 读托管 App clientSettings 自己上报的方向：effective → preferred → 唯一 mask。
static UIInterfaceOrientation SLHostedClientOrientation(FBScene *scene) {
    id cs = nil;
    if ([scene respondsToSelector:@selector(clientSettings)]) cs = [scene clientSettings];
    if (!cs) cs = [scene valueForKey:@"_clientSettings"];
    if (!cs) return UIInterfaceOrientationUnknown;
    NSUInteger mask = SLReadOrientationMask(cs, @"supportedInterfaceOrientations");
    UIInterfaceOrientation effective = SLReadOrientationGetter(cs, @"sb_effectiveInterfaceOrientation");
    UIInterfaceOrientation preferred = SLReadOrientationGetter(cs, @"preferredInterfaceOrientation");
    BOOL (^allowed)(UIInterfaceOrientation) = ^BOOL(UIInterfaceOrientation o) {
        return mask == 0 || (mask & (1u << (NSUInteger)o)) != 0;
    };
    if (SLOrientationIsConcrete(effective) && allowed(effective)) return effective;
    if (SLOrientationIsConcrete(preferred) && allowed(preferred)) return preferred;
    if (mask != 0) {
        // 唯一横/竖屏 mask 时可直接判定（如全屏播放器只支持某一个横屏方向）
        UIInterfaceOrientation hits[4] = {
            UIInterfaceOrientationPortrait, UIInterfaceOrientationPortraitUpsideDown,
            UIInterfaceOrientationLandscapeLeft, UIInterfaceOrientationLandscapeRight
        };
        UIInterfaceOrientation sole = UIInterfaceOrientationUnknown;
        for (int i = 0; i < 4; i++) {
            if (mask & (1u << (NSUInteger)hits[i])) {
                if (sole != UIInterfaceOrientationUnknown) return UIInterfaceOrientationUnknown;
                sole = hits[i];
            }
        }
        return sole;
    }
    return UIInterfaceOrientationUnknown;
}

// v0.1.108：UIInterfaceOrientation → UIDeviceOrientation 的映射已收口到 SLConfig 的
// SLApplyHostedSettingsContract（FBScene 强制钩子共用），这里不再保留重复实现。

static void SLUpdateSceneSettings(FBScene *scene, BOOL foreground, UIInterfaceOrientation orientation) {
    @try {
        id settings = nil;
        if ([scene respondsToSelector:@selector(mutableSettings)]) settings = [[scene mutableSettings] mutableCopy];
        if (!settings && [scene respondsToSelector:@selector(settings)]) settings = [[scene settings] mutableCopy];
        if (!settings) settings = [[scene valueForKey:@"_mutableSettings"] mutableCopy];
        if (!settings) { SLLog(@"[host] 拿不到 mutableSettings"); return; }

        UIMutableApplicationSceneSettings *s = (UIMutableApplicationSceneSettings *)settings;
        if (foreground) {
            UIInterfaceOrientation want = SLOrientationIsConcrete(orientation) ? orientation : UIInterfaceOrientationPortrait;
            // v0.1.108：frame / interfaceOrientation / deviceOrientation / 显示配置 / 跨方向映射 / 零降级
            // 全部收口到 SLConfig 的同一份契约，FBScene updateSettings 强制钩子也调它，避免两套写法漂移。
            SLApplyHostedSettingsContract(s, want);
        }
        if ([s respondsToSelector:@selector(setForeground:)]) [s setForeground:foreground];
        if ([s respondsToSelector:@selector(setBackgrounded:)]) [s setBackgrounded:!foreground];

        // v0.1.108：Slip 自己提交 settings 时绕过 FBScene 强制钩子（钩子会再强制一次，白白多拷贝一份）
        SLHostedForceBypassPush();
        @try {
            if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:completion:)]) {
                [scene updateSettings:s withTransitionContext:nil completion:nil];
            } else if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:)]) {
                [scene updateSettings:s withTransitionContext:nil];
            }
        } @finally {
            SLHostedForceBypassPop();
        }
        SLLog(@"[host] settings foreground=%d frame=%@ orientation=%ld", (int)foreground,
              NSStringFromCGRect(SLCanonicalSceneFrame()),
              (long)(SLOrientationIsConcrete(orientation) ? orientation : UIInterfaceOrientationPortrait));
    } @catch (NSException *e) {
        SLLog(@"[host] updateSettings 异常: %@", e.reason);
    }
}

static UIView *SLBuildSceneStack(FBScene *scene, CGSize canvasSize, UIView **keyboardStackOut) {
    UIView *keyboardStack = nil;
    UIView *sceneStack = nil;
    @try {
        FBSceneLayerManager *lm = nil;
        if ([scene respondsToSelector:@selector(layerManager)]) lm = [scene layerManager];
        if (!lm) lm = (FBSceneLayerManager *)[scene valueForKey:@"_layerManager"];
        id raw = [lm respondsToSelector:@selector(layers)] ? [lm layers] : nil;
        NSArray *layers = nil;
        if ([raw respondsToSelector:@selector(array)]) layers = [raw array];
        else if ([raw isKindOfClass:[NSArray class]]) layers = (NSArray *)raw;

        CGRect frame = (CGRect){ CGPointZero, canvasSize };
        sceneStack = [[UIView alloc] initWithFrame:frame];
        keyboardStack = [[UIView alloc] initWithFrame:frame];
        NSUInteger mainCount = 0, kbCount = 0;

        for (FBSceneLayer *layer in layers) {
            @try {
                NSString *extID = [layer respondsToSelector:@selector(externalSceneID)] ? [layer externalSceneID] : nil;
                BOOL isKB = [layer respondsToSelector:@selector(isKeyboardLayer)] && [layer isKeyboardLayer];
                if (isKB) {
                    Class kc = NSClassFromString(@"_UIKeyboardLayerHostView");
                    if ([kc respondsToSelector:@selector(alloc)]) {
                        UIView *v = ((UIView *(*)(id, SEL))objc_msgSend)(kc, NSSelectorFromString(@"alloc"));
                        SEL initSel = NSSelectorFromString(@"initWithKeyboardLayer:owningScene:");
                        if ([v respondsToSelector:initSel]) {
                            v = ((UIView *(*)(id, SEL, id, id))objc_msgSend)(v, initSel, layer, scene);
                            v.frame = keyboardStack.bounds;
                            v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                            [keyboardStack addSubview:v];
                            kbCount++;
                        }
                    }
                } else if (extID == nil) {
                    Class hc = NSClassFromString(@"_UIContextLayerHostView");
                    SEL initSel = NSSelectorFromString(@"initWithSceneLayer:");
                    if (hc && [hc instancesRespondToSelector:initSel]) {
                        UIView *v = ((UIView *(*)(id, SEL, id))objc_msgSend)([hc alloc], initSel, layer);
                        if (v) {
                            v.frame = sceneStack.bounds;
                            v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                            [sceneStack addSubview:v];
                            mainCount++;
                        }
                    }
                }
            } @catch (NSException *e) {
                SLLog(@"[host] layer 构造异常: %@", e.reason);
            }
        }
        SLLog(@"[host] sceneStack 构造 main=%lu keyboard=%lu", (unsigned long)mainCount, (unsigned long)kbCount);
        if (mainCount == 0) sceneStack = nil;
        if (kbCount == 0) keyboardStack = nil;
    } @catch (NSException *e) {
        SLLog(@"[host] layerManager 异常: %@", e.reason);
    }
    if (keyboardStackOut) *keyboardStackOut = keyboardStack;
    return sceneStack;
}

/// v0.1.8：只重建键盘层栈（主画面 layer 组没变时复用已挂载的 sceneStack，不再整栈摘掉重挂）。
static UIView *SLBuildKeyboardStack(FBScene *scene, CGSize canvasSize) {
    UIView *keyboardStack = nil;
    @try {
        FBSceneLayerManager *lm = nil;
        if ([scene respondsToSelector:@selector(layerManager)]) lm = [scene layerManager];
        if (!lm) lm = (FBSceneLayerManager *)[scene valueForKey:@"_layerManager"];
        id raw = [lm respondsToSelector:@selector(layers)] ? [lm layers] : nil;
        NSArray *layers = nil;
        if ([raw respondsToSelector:@selector(array)]) layers = [raw array];
        else if ([raw isKindOfClass:[NSArray class]]) layers = (NSArray *)raw;

        CGRect frame = (CGRect){ CGPointZero, canvasSize };
        keyboardStack = [[UIView alloc] initWithFrame:frame];
        NSUInteger kbCount = 0;
        for (FBSceneLayer *layer in layers) {
            @try {
                BOOL isKB = [layer respondsToSelector:@selector(isKeyboardLayer)] && [layer isKeyboardLayer];
                if (!isKB) continue;
                Class kc = NSClassFromString(@"_UIKeyboardLayerHostView");
                if ([kc respondsToSelector:@selector(alloc)]) {
                    UIView *v = ((UIView *(*)(id, SEL))objc_msgSend)(kc, NSSelectorFromString(@"alloc"));
                    SEL initSel = NSSelectorFromString(@"initWithKeyboardLayer:owningScene:");
                    if ([v respondsToSelector:initSel]) {
                        v = ((UIView *(*)(id, SEL, id, id))objc_msgSend)(v, initSel, layer, scene);
                        v.frame = keyboardStack.bounds;
                        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                        [keyboardStack addSubview:v];
                        kbCount++;
                    }
                }
            } @catch (NSException *e) {
                SLLog(@"[host] keyboard layer 构造异常: %@", e.reason);
            }
        }
        SLLog(@"[host] 键盘栈重建 keyboard=%lu（主画面复用）", (unsigned long)kbCount);
        if (kbCount == 0) keyboardStack = nil;
    } @catch (NSException *e) {
        SLLog(@"[host] keyboard layerManager 异常: %@", e.reason);
    }
    return keyboardStack;
}

/// v0.1.53：对齐 flyme hostViewForSceneHandle —— 用系统 uiPresentationManager 的
/// presentationView 作为宿主视图。远程触摸转发走系统 presenter 通道，遵守 userInteractionEnabled，
/// 避免手拼 _UIContextLayerHostView initWithSceneLayer: 绕过 UIKit 命中/交互开关。
static UIView *SLAcquirePresenterHost(id scene, id existingPresenter,
                                      id *managerOut, id *presenterOut) {
    id manager = nil, presenter = existingPresenter;
    UIView *host = nil;
    @try {
        SEL uiSel = NSSelectorFromString(@"uiPresentationManager");
        SEL pmSel = NSSelectorFromString(@"presentationManager");
        if ([scene respondsToSelector:uiSel]) {
            manager = ((id (*)(id, SEL))objc_msgSend)(scene, uiSel);
        }
        if (!manager && [scene respondsToSelector:pmSel]) {
            manager = ((id (*)(id, SEL))objc_msgSend)(scene, pmSel);
        }
        if (!presenter && [manager respondsToSelector:@selector(createPresenterWithIdentifier:)]) {
            presenter = ((id (*)(id, SEL, id))objc_msgSend)(
                manager, @selector(createPresenterWithIdentifier:), @"com.yxh41.slip.centered");
            if ([presenter respondsToSelector:@selector(activate)]) {
                ((void (*)(id, SEL))objc_msgSend)(presenter, @selector(activate));
            }
        }
        if ([presenter respondsToSelector:@selector(presentationView)]) {
            host = ((id (*)(id, SEL))objc_msgSend)(presenter, @selector(presentationView));
        }
    } @catch (NSException *e) {
        SLLog(@"[host] presenter 异常: %@", e.reason);
        return nil;
    }
    if (managerOut) *managerOut = manager;
    if (presenterOut) *presenterOut = presenter;
    return [host isKindOfClass:[UIView class]] ? host : nil;
}

static void SLInvalidatePresenter(id presenter) {
    if (!presenter) return;
    @try {
        if ([presenter respondsToSelector:@selector(deactivate)]) {
            ((void (*)(id, SEL))objc_msgSend)(presenter, @selector(deactivate));
        }
        if ([presenter respondsToSelector:@selector(invalidate)]) {
            ((void (*)(id, SEL))objc_msgSend)(presenter, @selector(invalidate));
        }
    } @catch (NSException *e) {}
}

static UIView *SLEnableHostingAndGetFallback(FBScene *scene, CGSize canvasSize, FBSceneHostManager **hmOut) {
    @try {
        FBSceneHostManager *hm = nil;
        if ([scene respondsToSelector:@selector(hostManager)]) hm = [scene hostManager];
        if (!hm) return nil;
        if ([hm respondsToSelector:@selector(enableHostingForRequester:orderFront:)]) {
            [hm enableHostingForRequester:SLRequester orderFront:YES];
        }
        UIView *v = nil;
        if ([hm respondsToSelector:@selector(hostViewForRequester:enableAndOrderFront:)]) {
            v = [hm hostViewForRequester:SLRequester enableAndOrderFront:YES];
        }
        if (v) {
            v.frame = (CGRect){ CGPointZero, canvasSize };
            v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            if (hmOut) *hmOut = hm;
            SLLog(@"[host] fallback hostView 可用: %@", NSStringFromClass([v class]));
        }
        return v;
    } @catch (NSException *e) {
        SLLog(@"[host] hostManager 异常: %@", e.reason);
        return nil;
    }
}

/// v0.1.35（D4 双窗口）：本类从全局单例改为「每窗口一条会话」，scene / layer / generation 全部留在会话内；
/// 多会话由文件末尾的 SLSceneHost 管理器持有。
@implementation SLSceneSession {
    SLHostState _state;
    NSUInteger _probeSeq;
    FBScene *_scene;
    FBSceneHostManager *_hostManager;
    FBSceneLayerManager *_observedLayerManager;
    BOOL _observingLayers;
    NSUInteger _publishedGeneration;
    // v0.1.3：冷启动空窗修复用的会话内一次性状态
    UIView *_fallbackHostView;
    BOOL _settingsApplied;
    BOOL _hostingEnabled;
    NSUInteger _layerWaitSeq;
    // v0.1.5：上一次已构造/发布过的 layer 组签名，用于 KVO 去重
    // v0.1.8：拆成主画面/键盘两个签名，键盘变化只换键盘层，主画面栈复用
    NSString *_lastMainSignature;
    NSString *_lastKeyboardSignature;
    UIView *_currentSceneStack;
    UIView *_currentKeyboardStack;
    // v0.1.53：flyme presenter 宿主（系统 uiPresentationManager presenterView）
    id _presentationManager;
    id _presenter;
    UIView *_presenterHostView;
    NSUInteger _presenterWaitSeq;
    BOOL _presenterResolved;
    // v0.1.102：托管场景方向契约与 clientSettings 方向轮询
    BOOL _hostedLandscape;
    UIInterfaceOrientation _hostedOrientation;
    UIInterfaceOrientation _lastClientOrientation;
    NSUInteger _orientationPollSeq;
    NSUInteger _canvasSwitchSeq;
    // v0.1.108：Slip 刚强制切换方向的时刻（过渡期内忽略 App 反向报告，防抖）
    NSTimeInterval _hostedSwitchAt;
    // v0.1.111：scene 被系统销毁后处于重试接管中（打开 10s 超时看门狗不能提前判失败）
    BOOL _recovering;
}

- (instancetype)init {
    self = [super init];
    if (self) _state = SLHostStateIdle;
    return self;
}

- (void)dealloc {
    [self stopObservingLayers];
}

#pragma mark - 会话入口

- (void)openBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    [self close];
    NSUInteger gen = ++_generation;
    _activeBundleId = [bundleId copy];
    _state = SLHostStatePreparing;
    _probeSeq = 0;
    _settingsApplied = NO;
    _hostingEnabled = NO;
    _layerWaitSeq = 0;
    _lastMainSignature = nil;
    _lastKeyboardSignature = nil;
    _currentSceneStack = nil;
    _currentKeyboardStack = nil;
    _hostedLandscape = NO;
    _hostedOrientation = UIInterfaceOrientationPortrait;
    _lastClientOrientation = UIInterfaceOrientationUnknown;
    _orientationPollSeq = 0;
    _canvasSwitchSeq = 0;
    _hostedSwitchAt = 0.0;
    _recovering = NO;
    [self invalidatePresenter];
    SLLog(@"[host] open bundle=%@ gen=%lu", bundleId, (unsigned long)gen);

    BOOL launched = SLLaunchTarget(bundleId);
    SLLog(@"[host] 启动目标 %@ ⇒ %@", launched ? @"已发出" : @"无可用入口", bundleId);

    // 10s 超时保护：scene 一直不来就明确报失败，不留悬空态
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // v0.1.111：正在重试接管时不判失败（由 recoverSceneForGeneration 自己按约 10s 窗口收尾）
        if (_generation != gen || _state == SLHostStateLive || _recovering) return;
        NSString *reason = @"10s 内未拿到可用 FBScene";
        SLLog(@"[host] 失败 %@", reason);
        _state = SLHostStateIdle;
        id<SLSceneHostDelegate> d = self.delegate;
        if ([d respondsToSelector:@selector(sceneHost:didFailBundleId:reason:generation:)]) {
            [d sceneHost:self didFailBundleId:bundleId reason:reason generation:gen];
        }
    });

    [self probeForGeneration:gen];
}

- (void)closeSessionBackgroundingApplication:(BOOL)backgroundApplication {
    NSUInteger gen = ++_generation;
    _state = SLHostStateReleasing;
    SLLog(@"[host] close gen=%lu scene=%@", (unsigned long)gen, _scene ? [_scene identifier] : @"nil");
    [self stopObservingLayers];
    FBScene *scene = _scene;
    // v0.1.35 D4：多窗口下只解除本会话这条 scene 的保护，别把另一个窗口的也清掉
    if (scene) SLClearProtectedScene(scene);
    else SLClearProtectedScene(nil);
    FBSceneHostManager *hm = _hostManager;
    [self invalidatePresenter];
    _scene = nil;
    _hostManager = nil;
    _fallbackHostView = nil;
    _activeBundleId = nil;
    _publishedGeneration = 0;
    _settingsApplied = NO;
    _hostingEnabled = NO;
    _layerWaitSeq = 0;
    _lastMainSignature = nil;
    _lastKeyboardSignature = nil;
    _currentSceneStack = nil;
    _currentKeyboardStack = nil;
    _hostedLandscape = NO;
    _hostedOrientation = UIInterfaceOrientationPortrait;
    _lastClientOrientation = UIInterfaceOrientationUnknown;
    _orientationPollSeq = 0;
    _canvasSwitchSeq = 0;
    _hostedSwitchAt = 0.0;
    _recovering = NO;
    _state = SLHostStateIdle;

    if (hm && [hm respondsToSelector:@selector(disableHostingForRequester:)]) {
        @try { [hm disableHostingForRequester:SLRequester]; } @catch (NSException *e) {}
    }
    if (scene && backgroundApplication) {
        SLUpdateSceneSettings(scene, NO, UIInterfaceOrientationPortrait);
    }
}

- (void)close {
    [self closeSessionBackgroundingApplication:YES];
}

/// v0.1.70：只释放 presenter / 解除保护，不把 scene 改回后台（同名 App 已全屏激活时用）。
- (void)closeKeepingApplication {
    [self closeSessionBackgroundingApplication:NO];
}

#pragma mark - 探测与激活

- (void)probeForGeneration:(NSUInteger)gen {
    if (gen != _generation || _state != SLHostStatePreparing) return;
    NSString *bundleId = _activeBundleId;
    FBScene *scene = SLFindScene(bundleId);
    // v0.1.109：拿到已失效的 scene 不激活，继续按退避探测新 scene（避免一开窗就失败秒关）
    if (scene && [scene respondsToSelector:@selector(isValid)] && ![scene isValid]) scene = nil;
    if (!scene) {
        static const NSTimeInterval intervals[] = { 0.05, 0.08, 0.12, 0.20, 0.30, 0.50, 0.80, 1.20 };
        NSUInteger count = sizeof(intervals) / sizeof(intervals[0]);
        NSTimeInterval delay = _probeSeq < count ? intervals[_probeSeq++] : 1.2;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self probeForGeneration:gen];
        });
        return;
    }
    SLLog(@"[host] 命中 scene=%@ gen=%lu", [scene identifier], (unsigned long)gen);
    [self activateScene:scene generation:gen];
}

- (void)publishStack:(UIView *)stack keyboardStack:(UIView *)keyboardStack generation:(NSUInteger)gen {
    if (gen != _generation || !stack) return;
    BOOL first = (_state != SLHostStateLive);
    _state = SLHostStateLive;
    _publishedGeneration = gen;
    if (first) {
        SLLog(@"[host] LIVE gen=%lu bundle=%@", (unsigned long)gen, _activeBundleId);
        // v0.1.109：托管会话已 Live（画面即将首次发布）才给方向契约上膛，
        // 之前阶段 FBScene updateSettings 强制钩子保持不干预（避免打开浮窗秒关）。
        if (_scene) SLSetProtectedSceneLive(_scene, YES);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self checkForegroundForGeneration:gen];
        });
        // v0.1.102：开始监听托管 App 自己上报的方向（全屏视频播放）
        if (_orientationPollSeq != gen) {
            _orientationPollSeq = gen;
            [self pollHostedOrientationForGeneration:gen];
        }
    }
    id<SLSceneHostDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(sceneHost:didPublishSceneStack:keyboardStack:bundleId:generation:)]) {
        [d sceneHost:self didPublishSceneStack:stack keyboardStack:keyboardStack
            bundleId:_activeBundleId generation:gen];
    }
}

/// v0.1.6 前台看门狗：若托管场景被外部改回背景，立刻重新置前（layer 被回收前兜底）。
- (void)checkForegroundForGeneration:(NSUInteger)gen {
    if (gen != _generation || _state != SLHostStateLive || !_scene) return;
    FBScene *scene = _scene;
    BOOL foreground = YES;
    @try {
        if ([scene respondsToSelector:@selector(settings)]) {
            id st = [scene settings];
            SEL fgSel = NSSelectorFromString(@"isForeground");
            if ([st respondsToSelector:fgSel]) foreground = ((BOOL (*)(id, SEL))objc_msgSend)(st, fgSel);
        }
    } @catch (NSException *e) {}
    if (!foreground) {
        SLLog(@"[host] 前台失守 ⇒ 重新置前 gen=%lu", (unsigned long)gen);
        SLProtectScene(scene);
        SLUpdateSceneSettings(scene, YES, _hostedOrientation);
        SEL actSel = NSSelectorFromString(@"activate");
        if ([scene respondsToSelector:actSel]) {
            @try { ((void (*)(id, SEL))objc_msgSend)(scene, actSel); } @catch (NSException *e) {}
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self checkForegroundForGeneration:gen];
    });
}

/// v0.1.35 D4：本会话的 scene 是否还活着（销毁钩子不传会话，管理器靠这个逐会话认领）。
- (BOOL)isSceneAlive {
    @try {
        if (_scene && [_scene respondsToSelector:@selector(isValid)]) return [_scene isValid];
    } @catch (NSException *e) {}
    return _scene != nil;
}

/// v0.1.35 D4：管理器收到「有受保护 scene 被销毁」后逐会话调用；scene 还活着就不是我这条，直接忽略。
- (void)handleProtectedSceneDidDie {
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing) return;
    if ([self isSceneAlive]) return;
    [self protectedSceneDidDie];
}

/// v0.1.110：真机日志证实冷开抖音时场景会在 Live 后约 0.9s 被系统销毁（`受保护 scene 被销毁`），
/// 直接判失败就是「打开浮窗秒关」。这里恢复 v0.1.107 的重试接管思路并修正两点：
/// ① SLFindScene 不再把已失效的 default scene 当命中；② 重试期间按需重发启动（App 进程可能已死），窗口不关。
- (void)protectedSceneDidDie {
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing) return;
    if (!_scene) return;
    NSUInteger gen = _generation;
    NSString *bundleId = [_activeBundleId copy];
    FBScene *deadScene = _scene;
    SLLog(@"[host] 受保护 scene 被销毁 gen=%lu bundle=%@", (unsigned long)gen, bundleId ?: @"nil");
    FBSceneHostManager *hm = _hostManager;
    [self invalidatePresenter];
    _scene = nil;
    _hostManager = nil;
    _fallbackHostView = nil;
    _lastMainSignature = nil;
    _lastKeyboardSignature = nil;
    _currentSceneStack = nil;
    _currentKeyboardStack = nil;
    _settingsApplied = NO;
    _hostingEnabled = NO;
    _layerWaitSeq = 0;
    _orientationPollSeq = 0;
    _lastClientOrientation = UIInterfaceOrientationUnknown;
    _hostedSwitchAt = 0.0;
    [self stopObservingLayers];
    if (deadScene) SLClearProtectedScene(deadScene);
    if (hm && [hm respondsToSelector:@selector(disableHostingForRequester:)]) {
        @try { [hm disableHostingForRequester:SLRequester]; } @catch (NSException *e) {}
    }
    if (bundleId.length > 1 && gen == _generation && _state != SLHostStateReleasing) {
        _state = SLHostStatePreparing;
        _probeSeq = 0;
        _recovering = YES;
        SLLog(@"[host] scene 销毁 ⇒ 重试接管 %@（最多约 10s，不关窗） gen=%lu", bundleId, (unsigned long)gen);
        [self recoverSceneForGeneration:gen bundleId:bundleId attempt:0];
        return;
    }
    [self failAfterSceneDeathForGeneration:gen bundleId:bundleId];
}

/// 找回同一 App 的新 scene 接管；找不到就退避重试并按需重发启动，超时才判失败。
- (void)recoverSceneForGeneration:(NSUInteger)gen bundleId:(NSString *)bundleId attempt:(NSUInteger)attempt {
    if (gen != _generation || _state == SLHostStateReleasing || _state == SLHostStateIdle) return;
    static const NSTimeInterval delays[] = { 0.15, 0.25, 0.35, 0.50, 0.70, 0.90, 1.10, 1.30, 1.50, 1.70, 1.90 };
    NSUInteger count = sizeof(delays) / sizeof(delays[0]);
    FBScene *scene = (attempt == 0) ? nil : SLFindScene(bundleId);   // attempt 0 先等一退避，别抓到正在销毁的那条
    BOOL alive = scene != nil;
    if (alive && [scene respondsToSelector:@selector(isValid)]) alive = [scene isValid];
    if (alive) {
        _recovering = NO;
        _state = SLHostStatePreparing;
        _scene = nil;
        _settingsApplied = NO;
        _hostingEnabled = NO;
        _layerWaitSeq = 0;
        _probeSeq = 0;
        _lastMainSignature = nil;
        _lastKeyboardSignature = nil;
        _currentSceneStack = nil;
        _currentKeyboardStack = nil;
        _orientationPollSeq = 0;
        _lastClientOrientation = UIInterfaceOrientationUnknown;
        _hostedSwitchAt = 0.0;
        [self invalidatePresenter];
        SLLog(@"[host] scene 重生 接管 %@ attempt=%lu gen=%lu", [scene identifier], (unsigned long)attempt, (unsigned long)gen);
        [self activateScene:scene generation:gen];
        return;
    }
    if (attempt >= count) {
        SLLog(@"[host] scene 重生失败（重试 %lu 次仍无可用 scene）⇒ 判失败 gen=%lu", (unsigned long)count, (unsigned long)gen);
        [self failAfterSceneDeathForGeneration:gen bundleId:bundleId];
        return;
    }
    // App 进程可能随 scene 一起退出：在若干次尝试节点重新拉起（失败也无妨，继续探测）
    if (attempt == 2 || attempt == 5 || attempt == 8) {
        SLLog(@"[host] scene 重生 重发启动 %@ attempt=%lu gen=%lu", bundleId, (unsigned long)attempt, (unsigned long)gen);
        SLLaunchTarget(bundleId);
    }
    NSTimeInterval delay = delays[attempt];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self recoverSceneForGeneration:gen bundleId:bundleId attempt:attempt + 1];
    });
}

- (void)failAfterSceneDeathForGeneration:(NSUInteger)gen bundleId:(NSString *)bundleId {
    _recovering = NO;
    _state = SLHostStateIdle;
    _activeBundleId = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != _generation) return;
        id<SLSceneHostDelegate> d = self.delegate;
        if ([d respondsToSelector:@selector(sceneHost:didFailBundleId:reason:generation:)]) {
            [d sceneHost:self didFailBundleId:bundleId reason:@"受保护 scene 被系统销毁" generation:gen];
        }
    });
}

/// v0.1.9：FBSceneLayer 包装对象不保证跨回调同指针（v0.1.8 真机日志键盘每次切换都判主栈变了）。
/// 优先取层的稳定字段（contextID / layerID / level 等）做身份；都取不到才退回对象指针。
static NSString *SLLayerStableToken(FBSceneLayer *layer) {
    if (!layer) return @"nil";
    for (NSString *nm in @[ @"contextID", @"layerID", @"sceneLayerID", @"layerIdentifier", @"level" ]) {
        SEL sel = NSSelectorFromString(nm);
        if (![layer respondsToSelector:sel]) continue;
        Method m = class_getInstanceMethod(object_getClass(layer), sel);
        const char *types = m ? method_getTypeEncoding(m) : NULL;
        if (!types || types[0] == '\0') continue;
        @try {
            char t = types[0];
            if (t == '@') {
                id v = ((id (*)(id, SEL))objc_msgSend)(layer, sel);
                if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) {
                    return [NSString stringWithFormat:@"%@:%@", nm, v];
                }
            } else if (t == 'I' || t == 'i') {
                unsigned int v = ((unsigned int (*)(id, SEL))objc_msgSend)(layer, sel);
                return [NSString stringWithFormat:@"%@:%u", nm, v];
            } else if (t == 'Q' || t == 'L') {
                unsigned long long v = ((unsigned long long (*)(id, SEL))objc_msgSend)(layer, sel);
                return [NSString stringWithFormat:@"%@:%llu", nm, v];
            } else if (t == 'q' || t == 'l') {
                long long v = ((long long (*)(id, SEL))objc_msgSend)(layer, sel);
                return [NSString stringWithFormat:@"%@:%lld", nm, v];
            } else if (t == 'd') {
                double v = ((double (*)(id, SEL))objc_msgSend)(layer, sel);
                return [NSString stringWithFormat:@"%@:%.3f", nm, v];
            } else if (t == 'f') {
                float v = ((float (*)(id, SEL))objc_msgSend)(layer, sel);
                return [NSString stringWithFormat:@"%@:%.3f", nm, v];
            }
        } @catch (NSException *e) {}
    }
    return [NSString stringWithFormat:@"ptr:%p", (__bridge void *)layer];
}

/// 当前 layer 组拆成主画面 / 键盘两个签名：各自层的稳定身份（+external 长度）变化才重建对应栈。
- (void)layerSignaturesForScene:(FBScene *)scene main:(NSString **)mainOut keyboard:(NSString **)kbOut {
    NSString *mainSig = @"m";
    NSString *kbSig = @"k";
    @try {
        FBSceneLayerManager *lm = nil;
        if ([scene respondsToSelector:@selector(layerManager)]) lm = [scene layerManager];
        if (!lm) lm = (FBSceneLayerManager *)[scene valueForKey:@"_layerManager"];
        id raw = [lm respondsToSelector:@selector(layers)] ? [lm layers] : nil;
        NSArray *layers = nil;
        if ([raw respondsToSelector:@selector(array)]) layers = [raw array];
        else if ([raw isKindOfClass:[NSArray class]]) layers = (NSArray *)raw;
        NSMutableString *ms = [NSMutableString stringWithString:@"m"];
        NSMutableString *ks = [NSMutableString stringWithString:@"k"];
        for (FBSceneLayer *layer in layers) {
            BOOL isKB = [layer respondsToSelector:@selector(isKeyboardLayer)] && [layer isKeyboardLayer];
            NSString *extID = [layer respondsToSelector:@selector(externalSceneID)] ? [layer externalSceneID] : nil;
            if (isKB) {
                [ks appendFormat:@"|%@:%lu", SLLayerStableToken(layer), (unsigned long)extID.length];
            } else if (extID == nil) {
                [ms appendFormat:@"|%@", SLLayerStableToken(layer)];
            }
        }
        if (_fallbackHostView) [ms appendString:@"|fb"];
        mainSig = ms;
        kbSig = ks;
        // v0.1.53：presenter 宿主视图由系统 presenter 管理，不随 layer 组重建；主栈签名固定。
        if (_presenterHostView) mainSig = @"presenter";
    } @catch (NSException *e) {}
    if (mainOut) *mainOut = mainSig;
    if (kbOut) *kbOut = kbSig;
}

/// 仅当 layer 组变化时重建并发布 sceneStack。
/// 🔴 v0.1.5：按签名去重，同一组 layer 不重复构造。
/// 🔴 v0.1.8：主画面层与键盘层分开判定——键盘弹出/收起只换键盘层，主画面宿主视图原地复用
///   （旧版每次键盘变化都 remove 整个 sceneStack 再重挂主画面，画面闪、触摸状态被打断）。
- (BOOL)tryPublishFromLayersForGeneration:(NSUInteger)gen {
    if (gen != _generation || !_scene) return NO;
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing) return NO;
    NSString *mainSig = nil, *kbSig = nil;
    [self layerSignaturesForScene:_scene main:&mainSig keyboard:&kbSig];
    BOOL mainChanged = ![_lastMainSignature isEqualToString:mainSig];
    BOOL kbChanged = ![_lastKeyboardSignature isEqualToString:kbSig];
    if (!mainChanged && !kbChanged) return NO;
    SLLog(@"[host] 层签名变化 主=%@ 键=%@", mainSig, kbSig);

    if (mainChanged) {
        _lastMainSignature = mainSig;
        _lastKeyboardSignature = kbSig;
        UIView *keyboardStack = nil;
        UIView *stack = nil;
        if (_presenterHostView) {
            // v0.1.53：presenter 宿主视图原地复用，主栈只做画布容器；键盘层仍按 layer 组构造。
            if (_currentSceneStack && _currentSceneStack.subviews.count > 0) {
                stack = _currentSceneStack;
            } else {
                stack = [[UIView alloc] initWithFrame:SLHostedCanvasFrame(_hostedLandscape)];
                _presenterHostView.frame = stack.bounds;
                [stack addSubview:_presenterHostView];
            }
            keyboardStack = SLBuildKeyboardStack(_scene, SLHostedCanvasFrame(_hostedLandscape).size);
        } else {
            stack = SLBuildSceneStack(_scene, SLHostedCanvasFrame(_hostedLandscape).size, &keyboardStack);
            if (!stack && _fallbackHostView) {
                stack = [[UIView alloc] initWithFrame:SLHostedCanvasFrame(_hostedLandscape)];
                [stack addSubview:_fallbackHostView];
            }
        }
        if (!stack || stack.subviews.count == 0) return NO;
        _currentSceneStack = stack;
        _currentKeyboardStack = keyboardStack;
        [self publishStack:stack keyboardStack:keyboardStack generation:gen];
        return YES;
    }

    // 只有键盘层变化：主画面栈不动，仅重建/移除键盘层
    if (!_currentSceneStack) return NO;
    _lastKeyboardSignature = kbSig;
    BOOL hasKb = kbSig.length > 1;
    UIView *keyboardStack = hasKb ? SLBuildKeyboardStack(_scene, SLHostedCanvasFrame(_hostedLandscape).size) : nil;
    _currentKeyboardStack = keyboardStack;
    [self publishStack:_currentSceneStack keyboardStack:keyboardStack generation:gen];
    return YES;
}

/// 等 App 首批渲染 layer。只读 layerManager，不反复 updateSettings / enableHosting。
- (void)pollLayersForGeneration:(NSUInteger)gen {
    if (gen != _generation) return;
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing || _state == SLHostStateLive) return;
    if (!_scene) return;
    if ([self tryPublishFromLayersForGeneration:gen]) return;
    if (_layerWaitSeq == 0) {
        SLLog(@"[host] 暂无可渲染 layer，等 KVO/退避重试（不再反复 updateSettings）");
    }
    NSTimeInterval delay = MIN(0.15 * (_layerWaitSeq + 1), 0.6);
    _layerWaitSeq++;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self pollLayersForGeneration:gen];
    });
}

/// v0.1.53：关窗/重开时彻底释放 presenter 与其 presentationView。
- (void)invalidatePresenter {
    UIView *host = _presenterHostView;
    id pres = _presenter;
    _presenterHostView = nil;
    _presenter = nil;
    _presentationManager = nil;
    _presenterResolved = NO;
    _presenterWaitSeq = 0;
    if (host) [host removeFromSuperview];
    SLInvalidatePresenter(pres);
}

/// v0.1.53：仅在 presenter 通道不可用（1s 超时）时退回旧 FBSceneHostManager 宿主。
- (void)enableFallbackHosting {
    if (_hostingEnabled) return;
    FBSceneHostManager *hm = nil;
    _fallbackHostView = SLEnableHostingAndGetFallback(_scene, SLHostedCanvasFrame(_hostedLandscape).size, &hm);
    if (hm) _hostManager = hm;
    _hostingEnabled = YES;
    _layerWaitSeq = 0;
    SLLog(@"[host] fallback hostView 启用 host=%@", _fallbackHostView ? NSStringFromClass([_fallbackHostView class]) : @"nil");
}

/// v0.1.53：对齐 flyme hostViewForSceneHandle：settings 提交后留 0.10s settle，
/// 再从 uiPresentationManager 创建 presenter 并取 presentationView；最多重试 10 轮（1.0s）。
- (void)acquirePresenterForGeneration:(NSUInteger)gen {
    if (gen != _generation || !_scene || _presenterResolved) return;
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing || _state == SLHostStateLive) return;
    if (_presenterWaitSeq == 0) {
        _presenterWaitSeq = 1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self acquirePresenterForGeneration:gen];
        });
        return;
    }
    id mgr = nil, pres = nil;
    UIView *host = SLAcquirePresenterHost(_scene, _presenter, &mgr, &pres);
    if (host) {
        _presentationManager = mgr;
        _presenter = pres;
        _presenterHostView = host;
        _presenterResolved = YES;
        _hostingEnabled = YES;
        host.frame = (CGRect){ CGPointZero, SLHostedCanvasFrame(_hostedLandscape).size };
        host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        host.userInteractionEnabled = NO;
        SLLog(@"[host] presenter 宿主就绪 host=%@ manager=%@ presenter=%@",
              NSStringFromClass([host class]), NSStringFromClass([mgr class]), NSStringFromClass([pres class]));
        [self pollLayersForGeneration:gen];
        return;
    }
    _presenter = pres;               // 复用已建 presenter，下轮只重查 presentationView
    _presentationManager = mgr;
    _presenterWaitSeq++;
    if (_presenterWaitSeq > 10) {
        SLLog(@"[host] presenter 不可用 ⇒ 退回 FBSceneHostManager 宿主");
        _presenterResolved = YES;
        [self invalidatePresenter];
        [self enableFallbackHosting];
        [self pollLayersForGeneration:gen];
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self acquirePresenterForGeneration:gen];
    });
}

- (void)activateScene:(FBScene *)scene generation:(NSUInteger)gen {
    if (gen != _generation || _state != SLHostStatePreparing) return;
    _state = SLHostStateActivating;
    _scene = scene;

    // 🔴 v0.1.3：settings / hosting / KVO 每轮会话只做一次。
    // 旧版无 layer 时每 0.25s 再进 activateScene，反复 updateSettings + enableHosting + 重装 KVO：
    // 冷启动 4s 内刷 13 轮、日志全是 main=0，还可能跟 App 首批 layer 提交打架。
    if (!_settingsApplied) {
        // v0.1.6：开窗即保护托管场景，避免打开其他 App 时被 SpringBoard 降级丢 layer 变黑。
        SLProtectScene(scene);
        // v0.1.108：把当前会话的方向契约挂到保护槽位（新建会话恒为竖屏），供强制钩子读取
        SLSetProtectedSceneOrientation(scene, _hostedOrientation);
        SLUpdateSceneSettings(scene, YES, _hostedOrientation);
        // v0.1.53（对齐 flyme prepareFloatingScene）：presenter 创建前先让场景激活。
        SEL actSel = NSSelectorFromString(@"activate");
        if ([scene respondsToSelector:actSel]) {
            @try { ((void (*)(id, SEL))objc_msgSend)(scene, actSel); } @catch (NSException *e) {}
        }
        _settingsApplied = YES;
    }
    if (!_observingLayers) [self startObservingLayers:scene];
    [self acquirePresenterForGeneration:gen];
    [self pollLayersForGeneration:gen];
}

#pragma mark - v0.1.102 托管 App 方向监测与场景方向契约

/// 轻量轮询 scene.clientSettings：优酷等 App 点「全屏播放」时，即使系统仍竖屏，
/// clientSettings 的 sb_effectiveInterfaceOrientation / preferredInterfaceOrientation 也会切横屏。
- (void)pollHostedOrientationForGeneration:(NSUInteger)gen {
    if (gen != _generation || _orientationPollSeq != gen ||
        _state == SLHostStateIdle || _state == SLHostStateReleasing || !_scene) return;
    [self checkHostedOrientationNowForGeneration:gen];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self pollHostedOrientationForGeneration:gen];
    });
}

/// v0.1.108：立即检测一次托管 App 上报的方向（FBScene client:didUpdateClientSettings: 钩子与轮询共用）。
/// 防抖：① 与当前托管契约同类的报告只更新去重值、不再回调（避免左右侧不同把动画反复重放）；
/// ② Slip 刚强制切换后的 0.5s 内出现的反向报告当作 App 过渡噪声忽略，之后由轮询/下一次钩子再判。
- (void)checkHostedOrientationNowForGeneration:(NSUInteger)gen {
    if (gen != _generation || _orientationPollSeq != gen ||
        _state != SLHostStateLive || !_scene) return;
    UIInterfaceOrientation o = SLHostedClientOrientation(_scene);
    if (!SLOrientationIsConcrete(o) || o == _lastClientOrientation) return;
    BOOL reportedLandscape = UIInterfaceOrientationIsLandscape(o);
    if (reportedLandscape == _hostedLandscape) {
        _lastClientOrientation = o;
        return;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (_hostedSwitchAt > 0.0 && now - _hostedSwitchAt < 0.5) return;
    _lastClientOrientation = o;
    SLLog(@"[host] 托管 App 方向变化 ⇒ %ld bundle=%@ gen=%lu（系统不变）",
          (long)o, _activeBundleId ?: @"?", (unsigned long)gen);
    id<SLSceneHostDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(sceneHost:didObserveHostedOrientation:bundleId:generation:)]) {
        [d sceneHost:self didObserveHostedOrientation:o
            bundleId:_activeBundleId generation:gen];
    }
}

/// v0.1.108：FBScene 客户端设置更新钩子按指针归属会话（主线程调用）。
- (BOOL)ownsHostedScene:(id)scene {
    return scene && _scene && _scene == (FBScene *)scene;
}

/// 宿主浮窗切入/退出横屏：只改托管 scene 的 orientation contract + 宿主画布尺寸，不改系统方向。
- (void)setHostedLandscape:(BOOL)landscape orientation:(UIInterfaceOrientation)orientation {
    if (landscape && !SLOrientationIsConcrete(orientation)) orientation = UIInterfaceOrientationLandscapeRight;
    if (!landscape) orientation = UIInterfaceOrientationPortrait;
    BOOL changed = (landscape != _hostedLandscape) || (orientation != _hostedOrientation);
    _hostedLandscape = landscape;
    _hostedOrientation = orientation;
    if (!_scene || !changed) return;
    _hostedSwitchAt = [NSDate timeIntervalSinceReferenceDate];

    SLLog(@"[host] 托管场景横竖切换 ⇒ %@ orientation=%ld（仅托管 scene，系统仍竖屏）gen=%lu",
          landscape ? @"横屏浮窗" : @"竖屏浮窗", (long)orientation, (unsigned long)_generation);
    // v0.1.108：先更新保护槽位里的方向契约，再提交 settings；之后 App 每次 updateSettings
    // 都会被钩子按同一契约强制回来，不再只靠这一次性的写入。
    SLSetProtectedSceneOrientation(_scene, orientation);
    SLUpdateSceneSettings(_scene, YES, orientation);

    CGRect canvasFrame = SLHostedCanvasFrame(landscape);
    CGSize canvas = canvasFrame.size;

    // 🔴 v0.1.104：横竖切换只改画布尺寸，不重建、不重挂宿主视图。
    // v0.1.103 及以前每次都 new 一份栈：presenter 路径会把 _UIScenePresentationView 从旧父视图摘下来再挂到新栈，
    // layer 路径会整批销毁并重建 _UIContextLayerHostView（日志 sceneStack 构造 main=2 + 主栈=重挂）。
    // 抖音这类把视频画面挂在独立 context 的播放器会在宿主视图重建时丢掉渲染面：
    // 横屏（App 自己在做全屏转场、会重建播放视图）看起来正常，退出全屏回竖屏后却一直「加载中」，
    // 必须滑到下一个视频重建播放器才恢复。这里改成原地改 frame/bounds 复用同一批宿主视图。
    UIView *live = _currentSceneStack;
    if (live && live.subviews.count > 0) {
        live.frame = canvasFrame;
        for (UIView *sub in live.subviews) sub.frame = (CGRect){ CGPointZero, canvas };
        UIView *kb = _currentKeyboardStack;
        if (kb && kb.subviews.count > 0) {
            kb.frame = canvasFrame;
            for (UIView *sub in kb.subviews) sub.frame = (CGRect){ CGPointZero, canvas };
        } else {
            kb = SLBuildKeyboardStack(_scene, canvas);
            _currentKeyboardStack = kb;
        }
        SLLog(@"[host] 横竖切换 复用宿主视图（不重挂） 画布=%.0fx%.0f 主视图=%lu gen=%lu",
              canvas.width, canvas.height, (unsigned long)live.subviews.count, (unsigned long)_generation);
        [self publishStack:live keyboardStack:kb generation:_generation];
        [self settleHostedOrientationForGeneration:_generation attempt:0];
        return;
    }

    UIView *stack = [[UIView alloc] initWithFrame:canvasFrame];
    UIView *hostView = _presenterHostView ?: _fallbackHostView;
    if (hostView) {
        hostView.frame = stack.bounds;
        hostView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [stack addSubview:hostView];
    } else {
        UIView *kb = nil;
        UIView *rebuilt = SLBuildSceneStack(_scene, canvas, &kb);
        if (rebuilt) {
            stack = rebuilt;
            _currentKeyboardStack = kb;
            [self publishStack:stack keyboardStack:kb generation:_generation];
            [self settleHostedOrientationForGeneration:_generation attempt:0];
            return;
        }
    }
    _currentSceneStack = stack;
    _currentKeyboardStack = SLBuildKeyboardStack(_scene, canvas);
    [self publishStack:stack keyboardStack:_currentKeyboardStack generation:_generation];
    [self settleHostedOrientationForGeneration:_generation attempt:0];
}

/// v0.1.104：横竖切换后的收尾校正。
/// App 偶发漏吃一次接口方向契约（clientSettings 报的方向和我们要的不一致），
/// 0.45s 与 1.30s 各补推一次契约，把 App 从「旋转到一半」拉回来；一致则只记日志不动。
- (void)settleHostedOrientationForGeneration:(NSUInteger)gen attempt:(NSUInteger)attempt {
    if (gen != _generation || !_scene || _state == SLHostStateIdle || _state == SLHostStateReleasing) return;
    if (attempt > 1) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((attempt == 0 ? 0.45 : 0.85) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gen != _generation || !_scene || _state == SLHostStateIdle || _state == SLHostStateReleasing) return;
        UIInterfaceOrientation want = _hostedOrientation;
        UIInterfaceOrientation got = SLHostedClientOrientation(_scene);
        if (SLOrientationIsConcrete(got) && got == want) return;
        SLLog(@"[host] 横竖收尾校正 第%lu次 App 报=%ld 目标=%ld ⇒ 补推方向契约 gen=%lu",
              (unsigned long)(attempt + 1), (long)got, (long)want, (unsigned long)gen);
        SLUpdateSceneSettings(_scene, YES, want);
        [self settleHostedOrientationForGeneration:gen attempt:attempt + 1];
    });
}

#pragma mark - layerManager KVO

- (void)startObservingLayers:(FBScene *)scene {
    [self stopObservingLayers];
    FBSceneLayerManager *lm = nil;
    @try {
        if ([scene respondsToSelector:@selector(layerManager)]) lm = [scene layerManager];
        if (!lm) lm = (FBSceneLayerManager *)[scene valueForKey:@"_layerManager"];
        if (lm && [lm respondsToSelector:@selector(layers)]) {
            // 只要变更后的通知；Prior 通知会拿旧 layers 多重建一次（日志成对、视图闪一下）。
            [lm addObserver:self forKeyPath:@"layers"
                    options:NSKeyValueObservingOptionNew
                    context:NULL];
            _observedLayerManager = lm;
            _observingLayers = YES;
        }
    } @catch (NSException *e) {
        SLLog(@"[host] KVO 装失败: %@", e.reason);
    }
}

- (void)stopObservingLayers {
    if (!_observingLayers || !_observedLayerManager) { _observingLayers = NO; return; }
    @try { [_observedLayerManager removeObserver:self forKeyPath:@"layers"]; } @catch (NSException *e) {}
    _observedLayerManager = nil;
    _observingLayers = NO;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (![keyPath isEqualToString:@"layers"] || !_scene) return;
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing) return;
    // 同一组 layer（含仍是空 layers）不重复构造；等 layer 期间（Activating）也能直接推成 LIVE。
    [self tryPublishFromLayersForGeneration:_generation];
}

@end

#pragma mark - v0.1.35 D4：多会话管理器

@implementation SLSceneHost {
    NSMutableArray<SLSceneSession *> *_sessions;   // 主线程使用；条数 = 当前窗口数
}

+ (instancetype)shared {
    static SLSceneHost *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLSceneHost alloc] init]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) _sessions = [NSMutableArray array];
    return self;
}

- (SLSceneSession *)openSessionForBundleId:(NSString *)bundleId
                                  delegate:(id<SLSceneHostDelegate>)delegate {
    if (bundleId.length == 0) return nil;
    // 同一 bundleId 已有旧会话（同 App 换窗口重开）：先静默关掉，避免同一 App 两份宿主视图打架。
    for (SLSceneSession *old in [_sessions copy]) {
        if ([old.activeBundleId isEqualToString:bundleId]) {
            SLLog(@"[host] 多会话 关闭同目标旧会话 %@", bundleId);
            old.delegate = nil;
            [old close];
            [_sessions removeObject:old];
        }
    }
    SLSceneSession *session = [[SLSceneSession alloc] init];
    session.delegate = delegate;
    [_sessions addObject:session];
    SLLog(@"[host] 多会话 新会话 %@ 会话数=%lu", bundleId, (unsigned long)_sessions.count);
    [session openBundleId:bundleId];
    return session;
}

- (void)closeSession:(SLSceneSession *)session {
    if (!session) return;
    session.delegate = nil;
    [session close];
    [_sessions removeObject:session];
    SLLog(@"[host] 多会话 关闭会话 剩=%lu", (unsigned long)_sessions.count);
}

/// v0.1.70：去重关窗 —— 释放宿主但不把同名 App 的 scene 改回后台（系统正全屏显示它）。
- (void)closeSessionKeepingApplication:(SLSceneSession *)session {
    if (!session) return;
    session.delegate = nil;
    [session closeKeepingApplication];
    [_sessions removeObject:session];
    SLLog(@"[host] 多会话 关闭会话（保留 App 前台） 剩=%lu", (unsigned long)_sessions.count);
}

- (void)protectedSceneDidDie {
    for (SLSceneSession *s in [_sessions copy]) {
        [s handleProtectedSceneDidDie];
    }
}

/// v0.1.108：客户端上报的 supportedInterfaceOrientations / preferredInterfaceOrientation 一变即检测，
/// 不再等 0.25s 轮询（抖音点全屏/退出全屏的瞬间就能响应）。
- (void)hostedSceneClientSettingsDidUpdate:(id)scene {
    if (!scene) return;
    for (SLSceneSession *s in [_sessions copy]) {
        if ([s ownsHostedScene:scene]) {
            [s checkHostedOrientationNowForGeneration:s.generation];
            break;
        }
    }
}

@end

void SLHostedSceneClientSettingsDidUpdate(id scene) {
    if (!scene) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SLSceneHost shared] hostedSceneClientSettingsDidUpdate:scene];
    });
}
