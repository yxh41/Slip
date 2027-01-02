#import "SLSceneHost.h"
#import "SLConfig.h"
#import "SLPrivate.h"
#import <objc/message.h>

static NSString * const SLRequester = @"com.yxh41.slip";
// v0.1.117：定向校正自身触发的 updateSettings 不再递归进通知（FBS 回调线程读，原子_bool）
static volatile BOOL sSLReconcileBypass = NO;
// v0.1.164：本进程用过分屏画布后，下一次以规范整屏画布 LIVE 的会话要踢一次真实重排，
// 防止远端 Scene 仍按上一轮短屏/缓存安全区布局 ⇒ 浮窗底部工具栏被裁掉一块。
static BOOL sSLSplitCanvasEverUsed = NO;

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
                NSString *canonical = [NSString stringWithFormat:@"sceneID:%@-default", bundleId];
                if ([ident isEqualToString:canonical]) { best = scene; *stop = YES; return; }
                // v0.1.186：只认「同一 App 自己的 scene」（sceneID:<bid>-xxx），把扩展/小组件场景
                // （sceneID:<bid>.widget-xxx、sceneID:<bid>.share-extension-xxx 之类）排除掉，
                // 避免目标 bundleID 是另一 App 前缀时误抓扩展场景。
                NSString *appScenePrefix = [NSString stringWithFormat:@"sceneID:%@-", bundleId];
                if (![ident hasPrefix:appScenePrefix]) return;
                NSInteger score = 100;
                if ([scene respondsToSelector:@selector(isValid)] && [scene isValid]) score += 10;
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

/// v0.1.137：把 clientSettings 的方向三元组原样打出来（effective / preferred / mask）。
/// effective 会是陈旧值，下一次真机日志要靠 mask、preferred 才能看出 App 究竟想竖还是想横。
static void SLLogHostedOrientationTriple(FBScene *scene, NSString *tag) {
    id cs = nil;
    if ([scene respondsToSelector:@selector(clientSettings)]) cs = [scene clientSettings];
    if (!cs) cs = [scene valueForKey:@"_clientSettings"];
    if (!cs) return;
    NSUInteger mask = SLReadOrientationMask(cs, @"supportedInterfaceOrientations");
    UIInterfaceOrientation effective = SLReadOrientationGetter(cs, @"sb_effectiveInterfaceOrientation");
    UIInterfaceOrientation preferred = SLReadOrientationGetter(cs, @"preferredInterfaceOrientation");
    static NSUInteger sTripleLog = 0;
    if (sTripleLog < 40) {
        sTripleLog++;
        SLLog(@"[host] 方向三元组 %@ effective=%ld preferred=%ld mask=%lu",
              tag ?: @"", (long)effective, (long)preferred, (unsigned long)mask);
    }
}

/// v0.1.139：手动退出横屏后的「竖屏宽限期」截止时刻（CACurrentMediaTime 口径）。
/// 背景：哔哩哔哩点 Slip 的「退出横屏」后，App 的 clientSettings 还会继续报 mask=8（只支持横屏）
/// 约 9 秒（17:53:47.78 → 17:53:56.69），而 effective 早就是 1（竖屏）。旧逻辑里 allowed(effective)
/// 为假 ⇒ 落到「唯一 mask」兜底 ⇒ 判出 3（横屏）⇒ 浮卡会被弹回横屏宽条。
/// 现在宽限期内只要 App 自报的 effective 是竖屏就照信它，不认陈旧 mask。
static CFAbsoluteTime sSLManualPortraitGraceUntil = 0;

void SLNoteManualPortraitChoice(void) {
    sSLManualPortraitGraceUntil = CFAbsoluteTimeGetCurrent() + 12.0;
    SLLog(@"[host] 手动退出横屏 ⇒ 开竖屏宽限期 12s（期内 App 自报 effective 竖屏即判竖屏，不认陈旧 mask）");
}

/// v0.1.147：撤销宽限期 —— 手动退出被回滚（App 锁死横屏）后必须清掉，否则我们写进去的 1 会被 App
/// 回声成 effective=1，宽限期又把它当「App 自己回竖屏」把浮卡切成竖卡（v0.1.146 日志 21:50:05.364 就这样）。
void SLClearManualPortraitGrace(void) {
    sSLManualPortraitGraceUntil = 0;
}

/// v0.1.140：读 clientSettings 上报的 supportedInterfaceOrientations 位掩码（判断「只竖屏」用）。
static NSUInteger SLHostedClientMask(FBScene *scene) {
    id cs = nil;
    if ([scene respondsToSelector:@selector(clientSettings)]) cs = [scene clientSettings];
    if (!cs) cs = [scene valueForKey:@"_clientSettings"];
    if (!cs) return 0;
    return SLReadOrientationMask(cs, @"supportedInterfaceOrientations");
}

/// v0.1.141：mask 是否「只允许竖屏」
static BOOL SLMaskIsPortraitOnly(NSUInteger mask) {
    return mask != 0 &&
        (mask & ((1u << UIInterfaceOrientationPortrait) | (1u << UIInterfaceOrientationPortraitUpsideDown))) != 0 &&
        (mask & ((1u << UIInterfaceOrientationLandscapeLeft) | (1u << UIInterfaceOrientationLandscapeRight))) == 0;
}

/// v0.1.145：只读 clientSettings 的 sb_effectiveInterfaceOrientation（App 自己报的「我现在是竖还是横」）。
static UIInterfaceOrientation SLHostedEffectiveOrientation(FBScene *scene) {
    id cs = nil;
    if ([scene respondsToSelector:@selector(clientSettings)]) cs = [scene clientSettings];
    if (!cs) cs = [scene valueForKey:@"_clientSettings"];
    if (!cs) return UIInterfaceOrientationUnknown;
    return SLReadOrientationGetter(cs, @"sb_effectiveInterfaceOrientation");
}

/// 读托管 App clientSettings 自己上报的方向：effective → preferred → 唯一 mask。
/// v0.1.140：拆成 Ex 版，`allowMaskFallback=NO` 时**不认**「唯一 mask」兜底（竖屏锁定期间用）。
static UIInterfaceOrientation SLHostedClientOrientationEx(FBScene *scene, BOOL allowMaskFallback) {
    id cs = nil;
    if ([scene respondsToSelector:@selector(clientSettings)]) cs = [scene clientSettings];
    if (!cs) cs = [scene valueForKey:@"_clientSettings"];
    if (!cs) return UIInterfaceOrientationUnknown;
    NSUInteger mask = SLReadOrientationMask(cs, @"supportedInterfaceOrientations");
    UIInterfaceOrientation effective = SLReadOrientationGetter(cs, @"sb_effectiveInterfaceOrientation");
    UIInterfaceOrientation preferred = SLReadOrientationGetter(cs, @"preferredInterfaceOrientation");
    // v0.1.139：竖屏宽限期 —— effective 已回竖屏就别再被陈旧 mask=8 拽回横屏
    if (sSLManualPortraitGraceUntil > 0) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now >= sSLManualPortraitGraceUntil) {
            sSLManualPortraitGraceUntil = 0;
        } else if (mask != 0 && SLOrientationIsConcrete(effective) &&
                   !UIInterfaceOrientationIsLandscape(effective)) {
            static NSUInteger sGraceLog = 0;
            if (sGraceLog < 8) {
                sGraceLog++;
                SLLog(@"[host] 方向判定走「手动退出宽限期」⇒ %ld（effective=%ld preferred=%ld mask=%lu 剩余=%.1fs）",
                      (long)effective, (long)effective, (long)preferred, (unsigned long)mask,
                      sSLManualPortraitGraceUntil - now);
            }
            return effective;
        }
    }
    BOOL (^allowed)(UIInterfaceOrientation) = ^BOOL(UIInterfaceOrientation o) {
        return mask == 0 || (mask & (1u << (NSUInteger)o)) != 0;
    };
    // v0.1.137：① mask 里**只允许竖屏** ⇒ 直接判竖屏。
    // 为什么放在 effective 前面：App 退出全屏最常见就是回到「只支持竖屏」，而
    // sb_effectiveInterfaceOrientation 会留在陈旧的横屏值上（抖音 3 秒还是 3）。
    // 老代码里 mask 只有一位时也能推出竖屏，但 mask 同时给 Portrait + PortraitUpsideDown（3）
    // 两位时 sole 判定会得出 Unknown ⇒ 方向变化收不到 ⇒ 浮窗卡在横屏宽条缩不回去
    // （用户看到的就是「退出全屏后 App 里的全屏按钮点不了，得先点 Slip 的退出横屏」）。
    if (mask != 0) {
        BOOL anyPortrait = (mask & ((1u << UIInterfaceOrientationPortrait) |
                                    (1u << UIInterfaceOrientationPortraitUpsideDown))) != 0;
        BOOL anyLandscape = (mask & ((1u << UIInterfaceOrientationLandscapeLeft) |
                                     (1u << UIInterfaceOrientationLandscapeRight))) != 0;
        if (anyPortrait && !anyLandscape) {
            if (SLOrientationIsConcrete(effective) && !allowed(effective)) {
                static NSUInteger sPortraitMaskLog = 0;
                if (sPortraitMaskLog < 8) {
                    sPortraitMaskLog++;
                    SLLog(@"[host] 方向判定走「mask 只允许竖屏」⇒ 1（effective=%ld preferred=%ld mask=%lu）",
                          (long)effective, (long)preferred, (unsigned long)mask);
                }
            }
            return UIInterfaceOrientationPortrait;
        }
    }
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
        // v0.1.134：诊断 —— 「唯一 mask」兜底会把浮窗判成横屏，但场景自己报的 effective 可能还是竖屏
        if (SLOrientationIsConcrete(sole)) {
            if (!allowMaskFallback) {
                // v0.1.140：竖屏锁定期间（用户手动退过横屏）不认这个兜底 ——
                // 哔哩哔哩停在全屏播放器界面时 mask 恒为 8，靠它会把浮窗一次次弹回横屏宽条。
                static NSUInteger sStickySkipLog = 0;
                if (sStickySkipLog < 8) {
                    sStickySkipLog++;
                    SLLog(@"[host] 竖屏锁定 ⇒ 不信「唯一 mask」兜底 %ld（effective=%ld preferred=%ld mask=%lu）",
                          (long)sole, (long)effective, (long)preferred, (unsigned long)mask);
                }
                return UIInterfaceOrientationUnknown;
            }
            static NSUInteger sMaskFallbackLog = 0;
            if (sMaskFallbackLog < 8) {
                sMaskFallbackLog++;
                SLLog(@"[host] 方向判定走「唯一 mask」兜底 ⇒ %ld（effective=%ld preferred=%ld mask=%lu）",
                      (long)sole, (long)effective, (long)preferred, (unsigned long)mask);
            }
        }
        return sole;
    }
    return UIInterfaceOrientationUnknown;
}

/// 兼容版：默认允许「唯一 mask」兜底（诊断/自检等非托管判定路径用）。
static UIInterfaceOrientation SLHostedClientOrientation(FBScene *scene) {
    return SLHostedClientOrientationEx(scene, YES);
}

/// UIInterfaceOrientation → UIDeviceOrientation（PullOver-X 的反向映射）。
/// v0.1.116 说明：UIInterfaceOrientationLandscapeRight=3 / UIDeviceOrientationLandscapeLeft=3，
/// 因此本映射在横屏时写入的数值 = interfaceOrientation（3 或 4），与 FloatSplit 0.4.98 的
/// `setDeviceOrientation: orientation` 完全相同。v0.1.115 误改为「同枚举名」反而写出 device=4，
/// 已回退；B/C 的差异不在 settings 数值，而在检测/维持/收尾时机。
static NSInteger SLDeviceOrientationForInterfaceOrientation(UIInterfaceOrientation o) {
    switch (o) {
        case UIInterfaceOrientationPortrait:            return UIDeviceOrientationPortrait;
        case UIInterfaceOrientationPortraitUpsideDown:  return UIDeviceOrientationPortraitUpsideDown;
        case UIInterfaceOrientationLandscapeLeft:       return UIDeviceOrientationLandscapeRight;
        case UIInterfaceOrientationLandscapeRight:      return UIDeviceOrientationLandscapeLeft;
        default:                                        return UIDeviceOrientationPortrait;
    }
}

/// v0.1.116：对齐 FloatSplit 0.4.98 RebuildHostStack 的两个 _UIContextLayerHostView 标志位。
static void SLApplyHostViewFlags(UIView *v) {
    if (!v) return;
    SEL secureSel = NSSelectorFromString(@"setStopsSecureSuperlayersValidation:");
    if ([v respondsToSelector:secureSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(v, secureSel, YES);
    }
    SEL hitSel = NSSelectorFromString(@"setStopsHitTestTransformAccumulation:");
    if ([v respondsToSelector:hitSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(v, hitSel, YES);
    }
}

static void SLUpdateSceneSettingsFramed(FBScene *scene, BOOL foreground, UIInterfaceOrientation orientation, CGRect hostFrame) {
    @try {
        id settings = nil;
        if ([scene respondsToSelector:@selector(mutableSettings)]) settings = [[scene mutableSettings] mutableCopy];
        if (!settings && [scene respondsToSelector:@selector(settings)]) settings = [[scene settings] mutableCopy];
        if (!settings) settings = [[scene valueForKey:@"_mutableSettings"] mutableCopy];
        if (!settings) { SLLog(@"[host] 拿不到 mutableSettings"); return; }

        UIMutableApplicationSceneSettings *s = (UIMutableApplicationSceneSettings *)settings;
        if (foreground) {
            // v0.1.102：iPhone 上 server frame 始终维持竖屏规范尺寸（PullOver-X enforceHostedServerFrameOnSettings），
            // 横屏由 interfaceOrientation 契约驱动客户端布局，避免重建整屏画布。
            // v0.1.151：分屏自适应画布例外 —— 按槽位下发的短屏 frame 让 App 自己重排铺满卡片宽度。
            if ([s respondsToSelector:@selector(setFrame:)]) [s setFrame:hostFrame];
            if ([s respondsToSelector:@selector(setDeviceOrientationEventsEnabled:)]) [s setDeviceOrientationEventsEnabled:YES];
            UIInterfaceOrientation want = SLOrientationIsConcrete(orientation) ? orientation : UIInterfaceOrientationPortrait;
            SEL ioSel = NSSelectorFromString(@"setInterfaceOrientation:");
            if ([s respondsToSelector:ioSel]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(s, ioSel, (NSInteger)want);
            }
            SEL devSel = NSSelectorFromString(@"setDeviceOrientation:");
            if ([s respondsToSelector:devSel]) {
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(s, devSel, SLDeviceOrientationForInterfaceOrientation(want));
            }
            SEL dcSel = NSSelectorFromString(@"displayConfiguration");
            if ([UIScreen.mainScreen respondsToSelector:dcSel]) {
                id dc = ((id (*)(id, SEL))objc_msgSend)(UIScreen.mainScreen, dcSel);
                if (dc && [s respondsToSelector:@selector(setDisplayConfiguration:)]) [s setDisplayConfiguration:dc];
            }
            // v0.1.6：保持受保护场景零降级原因，打开其他 App 时 layer 不被回收。
            SEL drSel = NSSelectorFromString(@"setDeactivationReasons:");
            if ([s respondsToSelector:drSel]) {
                ((void (*)(id, SEL, unsigned long long))objc_msgSend)(s, drSel, 0);
            }
        }
        if ([s respondsToSelector:@selector(setForeground:)]) [s setForeground:foreground];
        if ([s respondsToSelector:@selector(setBackgrounded:)]) [s setBackgrounded:!foreground];

        if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:completion:)]) {
            [scene updateSettings:s withTransitionContext:nil completion:nil];
        } else if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:)]) {
            [scene updateSettings:s withTransitionContext:nil];
        }
        UIInterfaceOrientation logged = SLOrientationIsConcrete(orientation) ? orientation : UIInterfaceOrientationPortrait;
        SLLog(@"[host] settings foreground=%d frame=%@ orientation=%ld device=%ld", (int)foreground,
              NSStringFromCGRect(hostFrame), (long)logged,
              (long)SLDeviceOrientationForInterfaceOrientation(logged));
    } @catch (NSException *e) {
        SLLog(@"[host] updateSettings 异常: %@", e.reason);
    }
}

/// 规范画布版本（范围/行为与 v0.1.150 完全一致）
static void SLUpdateSceneSettings(FBScene *scene, BOOL foreground, UIInterfaceOrientation orientation) {
    SLUpdateSceneSettingsFramed(scene, foreground, orientation, SLCanonicalSceneFrame());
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
                            SLApplyHostViewFlags(v);
                            v.frame = sceneStack.bounds;
                            v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                            [sceneStack addSubview:v];
                            mainCount++;
                            // v0.1.118：抖音 main=2、B站 main=1，记前几条 layer 明细用于定位 B/C 残留
                            static NSUInteger sLayerDiagCount = 0;
                            if (sLayerDiagCount < 12) {
                                sLayerDiagCount++;
                                NSValue *lv = nil;
                                @try { lv = [layer valueForKey:@"frame"]; } @catch (NSException *e2) {}
                                SLLog(@"[host] 主画面 layer 明细 #%lu cls=%@ frame=%@",
                                      (unsigned long)mainCount, NSStringFromClass([layer class]),
                                      lv ? NSStringFromCGRect([lv CGRectValue]) : @"未读到");
                            }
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
    NSUInteger _presenterWaitPolls;   // v0.1.138：presenter 未定期内 layer 路径的等待轮数（上限 25）
    // v0.1.102：托管场景方向契约与 clientSettings 方向轮询
    BOOL _hostedLandscape;
    UIInterfaceOrientation _hostedOrientation;
    // v0.1.151：双窗上下分屏的自适应画布（非 0 ⇒ 宿主画布/场景 frame 按它来，App 自己按新视口重排）
    CGSize _splitCanvasSize;
    UIInterfaceOrientation _lastClientOrientation;
    NSUInteger _orientationPollSeq;
    NSUInteger _canvasSwitchSeq;
    // v0.1.117：横屏态 settings 定向校正节流与日志限次
    CFAbsoluteTime _lastReconcileTime;
    NSUInteger _reconcileLogCount;
    // v0.1.134：连续漂移计数（原来用「累计 24 次」做安全闸，长视频里额度会被用光）
    NSUInteger _reconcileStreak;
    // v0.1.136：手动「画面转 90°」兜底（v0.1.135 的自动判定已撤 —— layerManager 拿不到 frame）
    // 0 = 不转（默认，App 自己转）／1 = 顺时针 90°／-1 = 逆时针 90°
    NSInteger _canvasRotation;
    // v0.1.140：用户手动退出横屏后的「竖屏锁定」——关掉「唯一 mask」兜底，
    // 直到 App 真的回到只竖屏界面（稳定 ≥1.5s）才解除。见 noteManualPortraitChoice。
    BOOL _manualPortraitSticky;
    CFAbsoluteTime _portraitMaskSince;
    NSUInteger _stickyLogCount;
    // v0.1.140：layer KVO 被 presenter 闸挡住时的日志限次（并发路径也要守闸）
    BOOL _kvoGateLogged;
    // v0.1.141：竖屏基线 —— 本会话见过「只竖屏」mask 之后才认「唯一 mask」兜底判横屏
    BOOL _sawPortraitMask;
    BOOL _noBaselineLogged;
    // v0.1.143：手动退出横屏「只写契约、等 App 自己回竖屏」的等待标记（0.45s 超时兜底）
    BOOL _pendingPortraitExit;
    // v0.1.144：竖→横 方向变化的「待确认」状态（防把 Slip 自己写进去的契约回声当用户全屏）
    UIInterfaceOrientation _pendingLandscapeOrientation;
    CFAbsoluteTime _pendingLandscapeSince;
    // v0.1.145：手动退出待确认期间「App 还横着 ⇒ 先别切画布」日志限次
    BOOL _portraitGateLogged;
    // v0.1.146：手动退出那条路已经写过一次竖屏契约 ⇒ 窗口切画布时不再重复写
    BOOL _portraitContractWritten;
    // v0.1.147：手动退出请求代次（旧定时器不得替新点击收尾）
    NSUInteger _portraitExitSeq;
    // v0.1.197：首次进入 Live 的时刻（开窗首 0.3s 内禁止翻转宿主方向，见 observeHostedOrientationForGeneration:）
    CFAbsoluteTime _liveSince;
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
    _lastReconcileTime = 0;
    _reconcileLogCount = 0;
    _reconcileStreak = 0;
    _canvasRotation = 0;
    _manualPortraitSticky = NO;   // v0.1.140：新开窗/换 App 一律清掉竖屏锁定
    _portraitMaskSince = 0;
    _stickyLogCount = 0;
    _kvoGateLogged = NO;
    _sawPortraitMask = NO;   // v0.1.141：新会话重新攒竖屏基线
    _noBaselineLogged = NO;
    _pendingPortraitExit = NO;   // v0.1.143
    _pendingLandscapeOrientation = UIInterfaceOrientationUnknown;   // v0.1.197：新会话清方向待确认态
    _pendingLandscapeSince = 0;
    _liveSince = 0.0;            // v0.1.197：新会话重新计 Live 时刻
    [self invalidatePresenter];
    SLLog(@"[host] open bundle=%@ gen=%lu", bundleId, (unsigned long)gen);

    BOOL launched = SLLaunchTarget(bundleId);
    SLLog(@"[host] 启动目标 %@ ⇒ %@", launched ? @"已发出" : @"无可用入口", bundleId);

    // 10s 超时保护：scene 一直不来就明确报失败，不留悬空态
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (_generation != gen || _state == SLHostStateLive) return;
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
    // v0.1.114：本会话还没拿到 scene 时绝不能调 SLClearProtectedScene(nil)（那会清掉所有窗口的保护）
    if (scene) SLClearProtectedScene(scene);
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
    _liveSince = 0.0;   // v0.1.197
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
        _liveSince = CFAbsoluteTimeGetCurrent();   // v0.1.197：开窗首 0.3s 方向保护计时起点
        SLLog(@"[host] LIVE gen=%lu bundle=%@", (unsigned long)gen, _activeBundleId);
        // v0.1.164：曾用过分屏画布 ⇒ 这次规范整屏画布 LIVE 时补一次真实尺寸扰动，
        // 让远端 App 重新按 390x844 排底部工具栏/安全区（否则浮窗底部缺一块，拖角缩放才恢复）。
        if (sSLSplitCanvasEverUsed && _splitCanvasSize.width <= 1.0 && !_hostedLandscape) {
            sSLSplitCanvasEverUsed = NO;
            __weak typeof(self) ws = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.20 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [ws sl_kickCanvasContract:SLCanonicalSceneFrame().size tag:@"分屏后浮窗画布重排踢"];
            });
        }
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
    // v0.1.136：每次重发栈都会把子视图摆回整块画布；手动「画面转 90°」生效中就在这里补回旋转
    if (stack == _currentSceneStack && _canvasRotation != 0 && _hostedLandscape) {
        [self applyHostedCanvasRotation];
    }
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

/// v0.1.6：受保护场景仍被系统销毁（例如 App 崩溃/被强杀）时，清干净并通知窗口关闭，避免留黑卡。
- (void)protectedSceneDidDie {
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing) return;
    NSUInteger gen = _generation;
    NSString *bundleId = [_activeBundleId copy];
    FBScene *deadScene = _scene;
    SLLog(@"[host] 受保护 scene 被销毁 gen=%lu bundle=%@", (unsigned long)gen, bundleId ?: @"nil");
    FBSceneHostManager *hm = _hostManager;
    [self invalidatePresenter];
    _state = SLHostStateIdle;
    _scene = nil;
    _hostManager = nil;
    _fallbackHostView = nil;
    _activeBundleId = nil;
    _lastMainSignature = nil;
    _lastKeyboardSignature = nil;
    _currentSceneStack = nil;
    _currentKeyboardStack = nil;
    _settingsApplied = NO;
    _hostingEnabled = NO;
    _layerWaitSeq = 0;
    [self stopObservingLayers];
    if (deadScene) SLClearProtectedScene(deadScene);
    if (hm && [hm respondsToSelector:@selector(disableHostingForRequester:)]) {
        @try { [hm disableHostingForRequester:SLRequester]; } @catch (NSException *e) {}
    }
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
                stack = [[UIView alloc] initWithFrame:[self slCanvasFrame]];
                _presenterHostView.frame = stack.bounds;
                [stack addSubview:_presenterHostView];
            }
            keyboardStack = SLBuildKeyboardStack(_scene, [self slCanvasSize]);
        } else {
            stack = SLBuildSceneStack(_scene, [self slCanvasSize], &keyboardStack);
            if (!stack && _fallbackHostView) {
                stack = [[UIView alloc] initWithFrame:[self slCanvasFrame]];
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
    UIView *keyboardStack = hasKb ? SLBuildKeyboardStack(_scene, [self slCanvasSize]) : nil;
    _currentKeyboardStack = keyboardStack;
    [self publishStack:_currentSceneStack keyboardStack:keyboardStack generation:gen];
    return YES;
}

/// 等 App 首批渲染 layer。只读 layerManager，不反复 updateSettings / enableHosting。
- (void)pollLayersForGeneration:(NSUInteger)gen {
    if (gen != _generation) return;
    if (_state == SLHostStateIdle || _state == SLHostStateReleasing || _state == SLHostStateLive) return;
    if (!_scene) return;
    // v0.1.138：presenter 还在争取期间（0.10s 起步、最多 10 轮）**不许 layer 拼装路径抢先发布**。
    // 真机日志（v0.1.137）：抖音开窗 72ms layer 就到了，tryPublishFromLayers 抢先发布 ⇒ 状态变 Live
    // ⇒ acquirePresenterForGeneration 第一行 `if (_state == Live) return;` 永久放弃 presenter，
    // 之后每次层集合变化都走 SLBuildSceneStack 重建整个栈 + 摘挂重装 + 内容淡入（退出全屏「卡加载」）。
    // 等 presenter 有结论（拿到 host 或 10 轮后 enableFallbackHosting 放弃）再发布；最多等 25 轮兜底。
    if (!_presenterResolved && _presenterWaitPolls < 25) {
        _presenterWaitPolls++;
        if (_presenterWaitPolls == 1) {
            SLLog(@"[host] presenter 未定 ⇒ 暂不发布 layer 栈（避免抢跑成 Live 丢掉 presenter 通道）gen=%lu",
                  (unsigned long)gen);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self pollLayersForGeneration:gen];
        });
        return;
    }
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
    _presenterWaitPolls = 0;   // v0.1.138
    if (host) [host removeFromSuperview];
    SLInvalidatePresenter(pres);
}

/// v0.1.53：仅在 presenter 通道不可用（1s 超时）时退回旧 FBSceneHostManager 宿主。
- (void)enableFallbackHosting {
    if (_hostingEnabled) return;
    FBSceneHostManager *hm = nil;
    _fallbackHostView = SLEnableHostingAndGetFallback(_scene, [self slCanvasSize], &hm);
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
        SLApplyHostViewFlags(host);
        host.frame = (CGRect){ CGPointZero, [self slCanvasSize] };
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

/// v0.1.140：用户手动点了「退出横屏」⇒ 该会话进入「竖屏锁定」。
/// 为什么需要（v0.1.139 日志实证）：哔哩哔哩点了 App 内全屏后，`supportedInterfaceOrientations`
/// 会**一直是 8（只支持横屏）**，直到用户真的退出它的全屏播放器；而 Slip 的「退出横屏」只把
/// 浮窗变回竖卡，App 仍在全屏播放器里 ⇒ mask 还是 8。v0.1.139 只加了 12s 宽限期，一过期
/// 「唯一 mask」兜底又判出 3，浮窗被弹回横屏宽条（18:46:50.226 / 55.112 / 18:47:18.728 三次）。
/// 现在改成锁定：不再信「唯一 mask」兜底，直到 App 真的回到只竖屏界面并稳定 1.5s 才解除。
- (void)noteManualPortraitChoice {
    SLNoteManualPortraitChoice();      // v0.1.139：12s 宽限期仍然保留（双保险）
    _manualPortraitSticky = YES;
    _portraitMaskSince = 0;
    SLLog(@"[host] 手动退出横屏 ⇒ 竖屏锁定（不再信「唯一 mask」兜底的横屏；App 回只竖屏界面并稳定 1.5s 后解除）gen=%lu",
          (unsigned long)_generation);
}

/// 竖屏锁定的维护：App 真的回到「只允许竖屏」并稳定 1.5s ⇒ 解除锁定（此时 App 已退出全屏播放器，
/// 之后再出现 mask=8 才是用户又点了全屏）。
- (void)maintainManualPortraitSticky {
    if (!_manualPortraitSticky) return;
    NSUInteger mask = SLHostedClientMask(_scene);
    BOOL portraitOnly = SLMaskIsPortraitOnly(mask);
    if (!portraitOnly) {
        _portraitMaskSince = 0;
        return;
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (_portraitMaskSince <= 0) {
        _portraitMaskSince = now;
        return;
    }
    if (now - _portraitMaskSince < 1.5) return;
    CFAbsoluteTime held = now - _portraitMaskSince;
    _manualPortraitSticky = NO;
    _portraitMaskSince = 0;
    if (_stickyLogCount < 8) {
        _stickyLogCount++;
        SLLog(@"[host] 竖屏锁定解除 ⇒ App 已回只竖屏界面并稳定 %.1fs（mask=%lu）gen=%lu",
              held, (unsigned long)mask, (unsigned long)_generation);
    }
}

/// 轻量轮询 scene.clientSettings：优酷等 App 点「全屏播放」时，即使系统仍竖屏，
/// clientSettings 的 sb_effectiveInterfaceOrientation / preferredInterfaceOrientation 也会切横屏。
- (void)observeHostedOrientationForGeneration:(NSUInteger)gen {
    if (gen != _generation || _state != SLHostStateLive || !_scene) return;
    [self maintainManualPortraitSticky];
    // v0.1.141：竖屏基线 —— 本会话里 App 必须**出现过「只竖屏」**，才认「唯一 mask」兜底判出的横屏。
    // 为什么（v0.1.140 日志实证）：哔哩哔哩被手动退出横屏后，App 还停在横屏全屏播放器里，
    // mask 一直是 8；用户上滑关掉浮窗再重新打开（19:16:47.401），新会话 mask 一上来就是 8
    // ⇒ 116ms 后 `唯一 mask 兜底 ⇒ 3` ⇒ 浮窗一开就是横屏宽条。开窗时 mask=8 无法区分
    // 「刚打开」和「用户点了全屏」，所以一律先按竖屏起，等见过竖屏再把 mask=8 当进全屏。
    NSUInteger maskNow = SLHostedClientMask(_scene);
    if (SLMaskIsPortraitOnly(maskNow)) {
        if (!_sawPortraitMask) {
            _sawPortraitMask = YES;
            SLLog(@"[host] 竖屏基线建立（mask=%lu）⇒ 之后 mask 变横才算用户真的进全屏 gen=%lu",
                  (unsigned long)maskNow, (unsigned long)gen);
        }
    } else if (!_sawPortraitMask && !_manualPortraitSticky && maskNow != 0) {
        if (!_noBaselineLogged) {
            _noBaselineLogged = YES;
            SLLog(@"[host] 开窗未见竖屏基线（mask=%lu）⇒ 不认「唯一 mask」兜底的横屏，先按竖屏起 gen=%lu",
                  (unsigned long)maskNow, (unsigned long)gen);
        }
    }
    // v0.1.145：手动退出横屏待确认期间，**App 自己还是横屏（effective 横）就先不切画布**。
    // v0.1.144 日志实证：抖音 `20:51:24.567` / `28.754` 写契约后 15~20ms 就报 `effective=3 mask=2`
    // （只是支持的 mask 变成只竖屏，App 自己还没转），窗口立刻把画布切成 390x844 ⇒ App 的全屏播放器
    // 被硬塞进竖卡（抖音视频黑、B 站布局错乱、全屏按钮点不动）。现在只认 App 自己报的 effective 竖屏，
    // mask 只竖屏不再当「已经退出」；实在不转就等 1.6s 超时兜底。
    if (_pendingPortraitExit) {
        UIInterfaceOrientation effNow = SLHostedEffectiveOrientation(_scene);
        BOOL lockLandscape = (maskNow != 0) &&
            (maskNow & ((1u << UIInterfaceOrientationPortrait) |
                        (1u << UIInterfaceOrientationPortraitUpsideDown))) == 0;
        if ((SLOrientationIsConcrete(effNow) && UIInterfaceOrientationIsLandscape(effNow)) || lockLandscape) {
            if (!_portraitGateLogged) {
                _portraitGateLogged = YES;
                SLLog(@"[host] 手动退出待确认 ⇒ App 还没退全屏（effective=%ld mask=%lu 锁横=%d）⇒ 先不切画布 gen=%lu",
                      (long)effNow, (unsigned long)maskNow, (int)lockLandscape, (unsigned long)gen);
            }
            return;
        }
    }
    UIInterfaceOrientation o = SLHostedClientOrientationEx(_scene, !_manualPortraitSticky && _sawPortraitMask);
    // v0.1.197：开窗首 0.3s 不翻转宿主 —— 冷启动 App 首帧就上报横屏（抖音极速版 mask=24 / effective=3）时，
    // 一进 LIVE 就给刚建好的保护 scene 写横屏契约，0.2s 后系统销毁该 scene ⇒ 分屏占位塌成单浮卡（195 日志 P1）。
    // 首 0.3s 内忽略横屏上报（不记 _lastClientOrientation、不通知窗口），到点由既有 0.25s 轮询重新判定。
    if (UIInterfaceOrientationIsLandscape(o) && _liveSince > 0.0) {
        CFAbsoluteTime liveElapsed = CFAbsoluteTimeGetCurrent() - _liveSince;
        if (liveElapsed < 0.30) {
            static NSUInteger sLiveGuardLog = 0;
            if (sLiveGuardLog < 8) {
                sLiveGuardLog++;
                SLLog(@"[host] 开窗首 0.3s 不翻转宿主 ⇒ 忽略横屏上报 %ld（已托管 %.2fs）gen=%lu",
                      (long)o, liveElapsed, (unsigned long)gen);
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.31 - liveElapsed) * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self observeHostedOrientationForGeneration:gen];
            });
            return;
        }
    }
    // v0.1.144：竖→横 要先「复看一次」确认（0.17s 后仍是横屏才认）。
    // v0.1.197：冷启动首报横屏（_lastClientOrientation 还是 Unknown）同样先复看一次，不直接认。
    // v0.1.143 日志实证（哔哩哔哩）：手动退出横屏后 `effective` 每 ~0.25s 在 1↔3 之间来回翻
    // （`方向三元组 变化时 effective=1 preferred=0 mask=8` / `effective=3 preferred=0 mask=8`），
    // 浮窗跟着横↔竖抖了 40 秒（20:15:55.891 → 20:16:36.339 上百次）。那是 Slip 自己写进 settings
    // 的契约被 App 回声成 effective，不是用户真去点全屏；一次回声就切横屏会把状态机带进死循环。
    if (!UIInterfaceOrientationIsLandscape(o)) {
        _pendingLandscapeOrientation = UIInterfaceOrientationUnknown;
    }
    if (SLOrientationIsConcrete(o) && o != _lastClientOrientation) {
        if (UIInterfaceOrientationIsLandscape(o) &&
            (_lastClientOrientation == UIInterfaceOrientationPortrait ||
             _lastClientOrientation == UIInterfaceOrientationUnknown)) {
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            if (_pendingLandscapeOrientation != o) {
                _pendingLandscapeOrientation = o;
                _pendingLandscapeSince = now;
                SLLog(@"[host] 竖→横 待确认 ⇒ %ld（0.17s 后再看一次，仍是横屏才切；防契约回声打乒乓）gen=%lu",
                      (long)o, (unsigned long)gen);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.17 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [self observeHostedOrientationForGeneration:gen];
                });
                return;
            }
            if (now - _pendingLandscapeSince < 0.17) return;
            _pendingLandscapeOrientation = UIInterfaceOrientationUnknown;
            SLLog(@"[host] 竖→横 确认 ⇒ %ld（复看仍是横屏）gen=%lu", (long)o, (unsigned long)gen);
        }
        _lastClientOrientation = o;
        SLLog(@"[host] 托管 App 方向变化 ⇒ %ld bundle=%@ gen=%lu（系统不变）",
              (long)o, _activeBundleId ?: @"?", (unsigned long)gen);
        SLLogHostedOrientationTriple(_scene, @"变化时");
        id<SLSceneHostDelegate> d = self.delegate;
        if ([d respondsToSelector:@selector(sceneHost:didObserveHostedOrientation:bundleId:generation:)]) {
            [d sceneHost:self didObserveHostedOrientation:o
                bundleId:_activeBundleId generation:gen];
        }
    }
}

/// v0.1.116：FBScene client:didUpdateClientSettings: 即时检测入口（纯读，不改 settings）。
- (void)checkHostedOrientationNowForScene:(id)scene {
    if (!scene || _scene != scene) return;
    [self observeHostedOrientationForGeneration:_generation];
}

/// v0.1.117：FBScene updateSettings 后的窄范围定向校正（只在主队列、只对 Live 横屏态托管 scene）。
/// 只钉住 interfaceOrientation / deviceOrientation / foreground / backgrounded / deactivationReasons，
/// 不改 frame、不碰 orientation map resolver、不重建宿主栈，且全程 @try 隔离，避免 NSException
/// 穿过 FBS 的 C++ 边界（v0.1.113 崩溃根因）。
- (void)reconcileHostedSettingsForScene:(id)scene {
    if (!scene || scene != _scene) return;
    if (_state != SLHostStateLive || !_hostedLandscape || !SLOrientationIsConcrete(_hostedOrientation)) return;
    // v0.1.144：手动退出横屏「只写了竖屏契约、还在等 App 回竖屏」期间绝不能再把 3 写回去 ——
    // v0.1.143 日志实证：`只用竖屏契约` 4ms 后就来一条 `定向校正 interface=1→3`（4 次全中），
    // 抖音被这条多余的横屏契约打断退出全屏（视频黑/进度条停），哔哩哔哩则被它带进 1↔3 乒乓。
    if (_pendingPortraitExit) return;
    // v0.1.134：安全闸从「累计 24 次」改成「连续漂移 60 次」——原来额度在长视频播放期间就用光了，
    // 之后 settings 再被覆回竖屏就再没人拉回（表现为：浮窗横着、App 内容竖着）。无漂移即清零。
    if (_reconcileStreak >= 60) {
        if (_reconcileStreak == 60) {
            _reconcileStreak = 61;
            SLLog(@"[host] 定向校正 连续漂移 达上限 ⇒ 停手（防打乒乓） gen=%lu", (unsigned long)_generation);
        }
        return;
    }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - _lastReconcileTime < 0.20) return;

    @try {
        SEL settingsSel = NSSelectorFromString(@"settings");
        if (![scene respondsToSelector:settingsSel]) return;
        id settings = ((id (*)(id, SEL))objc_msgSend)(scene, settingsSel);
        if (!settings) return;

        NSInteger wantIface = (NSInteger)_hostedOrientation;
        NSInteger wantDev = SLDeviceOrientationForInterfaceOrientation(_hostedOrientation);
        SEL gI = NSSelectorFromString(@"interfaceOrientation");
        SEL gD = NSSelectorFromString(@"deviceOrientation");
        SEL gF = NSSelectorFromString(@"foreground");
        SEL gB = NSSelectorFromString(@"backgrounded");
        SEL gR = NSSelectorFromString(@"deactivationReasons");
        BOOL hasI = [settings respondsToSelector:gI];
        BOOL hasD = [settings respondsToSelector:gD];
        BOOL hasF = [settings respondsToSelector:gF];
        BOOL hasB = [settings respondsToSelector:gB];
        BOOL hasR = [settings respondsToSelector:gR];
        NSInteger curI = hasI ? ((NSInteger (*)(id, SEL))objc_msgSend)(settings, gI) : wantIface;
        NSInteger curD = hasD ? ((NSInteger (*)(id, SEL))objc_msgSend)(settings, gD) : wantDev;
        BOOL curF = hasF ? ((BOOL (*)(id, SEL))objc_msgSend)(settings, gF) : YES;
        BOOL curB = hasB ? ((BOOL (*)(id, SEL))objc_msgSend)(settings, gB) : NO;
        unsigned long long curR = hasR ? ((unsigned long long (*)(id, SEL))objc_msgSend)(settings, gR) : 0;
        BOOL need = (hasI && curI != wantIface) || (hasD && curD != wantDev) ||
                    (hasF && !curF) || (hasB && curB) || (hasR && curR != 0);
        static NSUInteger sCheckLogCount = 0;
        if (sCheckLogCount < 12) {
            sCheckLogCount++;
            SLLog(@"[host] 定向检查 iface=%ld dev=%ld fg=%d bg=%d reasons=%llu 目标=%ld 漂移=%d gen=%lu",
                  (long)curI, (long)curD, (int)curF, (int)curB, curR, (long)wantIface,
                  (int)need, (unsigned long)_generation);
        }
        if (!need) {
            _reconcileStreak = 0;   // v0.1.134：这次没漂移 ⇒ 连续计数清零，长视频里额度不会耗光
            return;
        }

        id mutable = [settings mutableCopy];
        if (!mutable) return;
        SEL sI = NSSelectorFromString(@"setInterfaceOrientation:");
        SEL sD = NSSelectorFromString(@"setDeviceOrientation:");
        SEL sF = NSSelectorFromString(@"setForeground:");
        SEL sB = NSSelectorFromString(@"setBackgrounded:");
        SEL sR = NSSelectorFromString(@"setDeactivationReasons:");
        if (hasI && [mutable respondsToSelector:sI]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(mutable, sI, wantIface);
        if (hasD && [mutable respondsToSelector:sD]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(mutable, sD, wantDev);
        if (hasF && [mutable respondsToSelector:sF]) ((void (*)(id, SEL, BOOL))objc_msgSend)(mutable, sF, YES);
        if (hasB && [mutable respondsToSelector:sB]) ((void (*)(id, SEL, BOOL))objc_msgSend)(mutable, sB, NO);
        if (hasR && [mutable respondsToSelector:sR]) ((void (*)(id, SEL, unsigned long long))objc_msgSend)(mutable, sR, 0);

        _lastReconcileTime = now;
        _reconcileStreak++;
        sSLReconcileBypass = YES;
        @try {
            if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:completion:)]) {
                [scene updateSettings:mutable withTransitionContext:nil completion:nil];
            } else if ([scene respondsToSelector:@selector(updateSettings:withTransitionContext:)]) {
                [scene updateSettings:mutable withTransitionContext:nil];
            }
        } @finally {
            sSLReconcileBypass = NO;
        }
        if (_reconcileLogCount < 24) {
            _reconcileLogCount++;
            SLLog(@"[host] 定向校正 interface=%ld→%ld device=%ld→%ld fg=%d→%d bg=%d→%d reasons=%llu→%llu gen=%lu",
                  (long)curI, (long)wantIface, (long)curD, (long)wantDev,
                  (int)curF, 1, (int)curB, 0, curR, 0ULL, (unsigned long)_generation);
        }
    } @catch (NSException *e) {
        sSLReconcileBypass = NO;
        SLLog(@"[host] 定向校正异常: %@", e.reason);
    }
}

- (void)pollHostedOrientationForGeneration:(NSUInteger)gen {
    if (gen != _generation || _orientationPollSeq != gen ||
        _state == SLHostStateIdle || _state == SLHostStateReleasing || !_scene) return;
    [self observeHostedOrientationForGeneration:gen];
    // v0.1.134：横屏态主动自检 —— 原来只靠 %hook updateSettings 被动触发校正，
    // 钩子没覆盖到（或额度用光）时 settings 会永久停在竖屏，浮窗横着、App 内容竖着。
    if (_state == SLHostStateLive && _hostedLandscape && SLOrientationIsConcrete(_hostedOrientation)) {
        UIInterfaceOrientation eff = SLHostedClientOrientation(_scene);
        if (SLOrientationIsConcrete(eff) && !UIInterfaceOrientationIsLandscape(eff)) {
            static NSUInteger sSelfCheckLog = 0;
            if (sSelfCheckLog < 8) {
                sSelfCheckLog++;
                SLLog(@"[host] 横屏态自检 期望横=%ld 场景实报=%ld（App 内容可能仍竖屏）⇒ 重钉 settings gen=%lu",
                      (long)_hostedOrientation, (long)eff, (unsigned long)gen);
            }
        }
        [self reconcileHostedSettingsForScene:_scene];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self pollHostedOrientationForGeneration:gen];
    });
}

#pragma mark - v0.1.136 手动「画面转 90°」兜底（自动判定已撤）

/// v0.1.135 曾用「读 layer frame 判 App 是否真转」自动兜底，真机日志里 layerManager.layers
/// 的 frame 恒为 0x0（presenter 宿主路径拿不到），判定必假 ⇒ 所有 App（含本来正常的哔哩哔哩）
/// 都被强行自转。v0.1.136 撤掉自动判定，改成横屏宽条上的手动按钮，由用户自己决定要不要转。

/// 按 _canvasRotation 重新摆放/旋转宿主栈里的画面视图。
/// 只动子视图、不动 stack 自身 bounds —— 否则 SLWindow 会以为画布又变回竖屏。
- (void)applyHostedCanvasRotation {
    UIView *stack = _currentSceneStack;
    if (!stack || stack.subviews.count == 0) return;
    CGSize canvas = [self slCanvasSize];
    if (_canvasRotation == 0 || !_hostedLandscape) {
        for (UIView *sub in stack.subviews) {
            sub.transform = CGAffineTransformIdentity;
            sub.frame = (CGRect){ CGPointZero, canvas };
        }
        return;
    }
    // 旋转 90° 后要正好填满横屏画布：竖屏原生 390x844 转过来是 844x390，等比 scale 恒为 1
    CGSize portrait = SLHostedCanvasFrame(NO).size;
    CGFloat scale = MAX(canvas.width / MAX(portrait.height, 1.0), canvas.height / MAX(portrait.width, 1.0));
    if (scale <= 0.01) scale = 1.0;
    CGSize fit = CGSizeMake(round(portrait.width * scale), round(portrait.height * scale));
    // 横屏朝向：LandscapeLeft ⇒ 设备左转（home 在左）⇒ 顺时针 90°；LandscapeRight ⇒ 逆时针 90°
    CGFloat angle = (_canvasRotation > 0) ? (CGFloat)M_PI_2 : (CGFloat)-M_PI_2;
    CGPoint center = CGPointMake(canvas.width / 2.0, canvas.height / 2.0);
    for (UIView *sub in stack.subviews) {
        sub.transform = CGAffineTransformIdentity;
        sub.bounds = (CGRect){ CGPointZero, fit };
        sub.center = center;
        sub.transform = CGAffineTransformMakeRotation(angle);
    }
}

- (NSInteger)canvasRotation {
    return _canvasRotation;
}

#pragma mark - v0.1.151 分屏自适应画布

/// 当前会话的宿主画布尺寸：分屏覆盖优先，其余按横竖浮窗的规范画布。
- (CGSize)slCanvasSize {
    if (!_hostedLandscape && _splitCanvasSize.width > 1.0 && _splitCanvasSize.height > 1.0) {
        return _splitCanvasSize;
    }
    return SLHostedCanvasFrame(_hostedLandscape).size;
}

- (CGRect)slCanvasFrame {
    return (CGRect){ CGPointZero, [self slCanvasSize] };
}

/// 把宿主栈/画面视图按当前画布尺寸摆一次并重发（只换尺寸，不重建、不重挂 presenter）。
- (void)relayoutHostStackForCanvas {
    CGSize c = [self slCanvasSize];
    UIView *stack = _currentSceneStack;
    if (!stack) return;
    stack.transform = CGAffineTransformIdentity;
    stack.autoresizingMask = UIViewAutoresizingNone;
    stack.frame = (CGRect){ CGPointZero, c };
    for (UIView *sub in stack.subviews) {
        sub.transform = CGAffineTransformIdentity;
        sub.autoresizingMask = UIViewAutoresizingNone;
        sub.frame = (CGRect){ CGPointZero, c };
    }
    if (_currentKeyboardStack) {
        _currentKeyboardStack.frame = (CGRect){ CGPointZero, c };
        for (UIView *sub in _currentKeyboardStack.subviews) {
            sub.frame = (CGRect){ CGPointZero, c };
        }
    }
    [self publishStack:stack keyboardStack:_currentKeyboardStack generation:_generation];
}

/// v0.1.151：双窗上下分屏 ⇒ 每窗的画布按槽位等比缩放（宽恒为规范宽度，高按槽位比例收窄），
/// 场景 frame 一并下发，App 会按这个「短屏」视口自己重排铺满卡片宽度；CGSizeZero ⇒ 回规范画布。
- (void)setSplitCanvas:(CGSize)size {
    [self setSplitCanvas:size kick:YES];
}

- (void)setSplitCanvas:(CGSize)size kick:(BOOL)kick {
    BOOL has = (size.width > 1.0 && size.height > 1.0);
    CGSize want = has ? size : CGSizeZero;
    if (fabs(want.width - _splitCanvasSize.width) < 0.5 && fabs(want.height - _splitCanvasSize.height) < 0.5) return;
    CGSize old = _splitCanvasSize;
    CGSize base = SLHostedCanvasFrame(_hostedLandscape).size;
    _splitCanvasSize = want;
    SLLog(@"[host] 分屏画布 %.0fx%.0f ⇒ %.0fx%.0f gen=%lu",
          old.width > 1.0 ? old.width : base.width,
          old.width > 1.0 ? old.height : base.height,
          [self slCanvasSize].width, [self slCanvasSize].height, (unsigned long)_generation);
    if (_state != SLHostStateLive || !_scene) return;
    if (_hostedLandscape) return;   // 横屏宽条态走自己的画布（844x390），分屏画布不掺和
    CGRect fr = has ? (CGRect){ CGPointZero, size } : SLCanonicalSceneFrame();
    SLUpdateSceneSettingsFramed(_scene, YES, _hostedOrientation, fr);
    [self relayoutHostStackForCanvas];
    // v0.1.164：QQ 这类聊天 App 在 UIKeyboardWillHide 之后会按自己缓存的 844 高再排一次
    // （输入框落回 y≈800 被短槽位裁掉、tableView contentOffset 错乱出现上方空白）。
    // 同尺寸重复下发 settings.frame 是 no-op（见 kickHostedCanvasLayoutForGeneration 注释），
    // 必须给一次真实高度变化再还原，远端 Scene 才会真的重排回短屏视口。
    if (has) {
        sSLSplitCanvasEverUsed = YES;
        if (kick) {
            __weak typeof(self) ws = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [ws sl_kickCanvasContract:want tag:@"分屏画布重排踢"];
            });
        }
    }
    (void)old;
}

/// v0.1.164：给远端 Scene 一次真实尺寸扰动（-10pt 高度，0.10s 后还原）再重发宿主栈，
/// 强制 App 重跑一遍布局契约。仅轻微高度变化，不切方向、不重建 presenter。
- (void)sl_kickCanvasContract:(CGSize)target tag:(NSString *)tag {
    if (_state != SLHostStateLive || !_scene || _hostedLandscape) return;
    if (target.width < 1.0 || target.height < 40.0) return;
    NSUInteger gen = _generation;
    CGRect fr = (CGRect){ CGPointZero, target };
    CGRect nudge = (CGRect){ CGPointZero, CGSizeMake(target.width, target.height - 10.0) };
    SLUpdateSceneSettingsFramed(_scene, YES, _hostedOrientation, nudge);
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLSceneSession *ss = ws;
        if (!ss || gen != ss->_generation || ss->_state != SLHostStateLive || !ss->_scene) return;
        if (!CGSizeEqualToSize([ss slCanvasSize], target)) return;
        SLUpdateSceneSettingsFramed(ss->_scene, YES, ss->_hostedOrientation, fr);
        [ss relayoutHostStackForCanvas];
        SLLog(@"[host] %@ ⇒ %.0fx%.0f gen=%lu", tag, target.width, target.height, (unsigned long)gen);
    });
}

/// v0.1.137：给远端 scene 一次**真实**的尺寸变化再摆回来（竖↔横互换一下）。
/// 真机日志显示：手动点旋转按钮、第三下回到「原样」画面就正常了 —— 说明缺的不是旋转角度，
/// 而是宿主视图尺寸真变化了一次（同尺寸重复赋 frame 是 no-op，不会触发远端重新布局）。
/// 只动宿主视图的 frame，不重建、不重挂 presenter（v0.1.104 的抖音丢渲染面问题不复现）。
- (void)kickHostedCanvasLayoutForGeneration:(NSUInteger)gen landscape:(BOOL)landscape {
    if (gen != _generation || _state != SLHostStateLive || !_scene || !_currentSceneStack) return;
    if (_hostedLandscape != landscape) return;
    UIView *stack = _currentSceneStack;
    if (stack.subviews.count == 0) return;
    CGSize target = SLHostedCanvasFrame(landscape).size;
    CGSize flip = SLHostedCanvasFrame(!landscape).size;
    for (UIView *sub in stack.subviews) {
        sub.transform = CGAffineTransformIdentity;
        sub.autoresizingMask = UIViewAutoresizingNone;
        sub.frame = (CGRect){ CGPointZero, flip };
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != _generation || _state != SLHostStateLive || _currentSceneStack != stack) return;
        if (_hostedLandscape != landscape) return;
        CGSize c = SLHostedCanvasFrame(landscape).size;
        for (UIView *sub in stack.subviews) {
            sub.transform = CGAffineTransformIdentity;
            sub.autoresizingMask = UIViewAutoresizingNone;
            sub.frame = (CGRect){ CGPointZero, c };
        }
        [self applyHostedCanvasRotation];
        SLLog(@"[host] 画布重排踢 ⇒ %.0fx%.0f（先翻 %.0fx%.0f 再翻回）横=%d 旋转=%ld gen=%lu",
              c.width, c.height, flip.width, flip.height, (int)landscape,
              (long)_canvasRotation, (unsigned long)gen);
        (void)target;
    });
}

/// v0.1.143：手动「退出横屏」第一步 —— **只把竖屏契约写给 App，不切画布**，
/// 等 App 自己回竖屏（它报 `方向变化 ⇒ 1` 时窗口会走和 App 自带退出完全同一条路）；
/// 超时兜底直接通知窗口切竖屏（App 一直不肯回竖屏时）。
/// v0.1.145：超时 0.45s → 1.6s —— v0.1.144 日志：B 站 `20:52:00.366` 点退出，App 到 `04.962`
/// 才自己报 effective 竖屏，0.45s 兜底在 App 还没转竖时就把画布切成 390x844（结果它全屏按钮点不动）。
- (void)requestHostedPortraitExit {
    if (_state != SLHostStateLive || !_scene || !_hostedLandscape) return;
    _pendingPortraitExit = YES;
    _portraitGateLogged = NO;
    _portraitContractWritten = YES;   // v0.1.146：这次写过了，窗口切画布时别再写第二遍
    _portraitExitSeq++;               // v0.1.147：每次点按钮一个代次（旧定时器不得替新请求收尾）
    NSUInteger seq = _portraitExitSeq;
    SLLog(@"[host] 只手写竖屏契约（不切画布）⇒ 等 App 自己回竖屏，最多等 1.6s gen=%lu",
          (unsigned long)_generation);
    SLUpdateSceneSettings(_scene, YES, UIInterfaceOrientationPortrait);
    NSUInteger gen = _generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // v0.1.147：必须比对代次 —— v0.1.146 日志 21:50:05.343：`只手写竖屏契约` 后 33ms 就来
        // 「1.6s 超时」，因为它是**上一次**点击（50:03.720）留下的定时器，只因 `_pendingPortraitExit`
        // 又被新点击置成 YES 就替新请求回了滚，浮窗瞬间从 1 弹回 3。
        if (gen != _generation || !_pendingPortraitExit || seq != _portraitExitSeq) return;
        _pendingPortraitExit = NO;
        if (_state != SLHostStateLive || !_hostedLandscape) return;
        NSUInteger mk = SLHostedClientMask(_scene);
        BOOL lockLandscape = (mk != 0) &&
            (mk & ((1u << UIInterfaceOrientationPortrait) |
                   (1u << UIInterfaceOrientationPortraitUpsideDown))) == 0;
        if (lockLandscape) {
            // v0.1.146：App 仍「只支持横屏」（哔哩哔哩全屏播放器就是这样锁的）⇒ 它根本没退全屏。
            // 硬把画布切成竖卡只会留下半坏状态（App 横屏全屏被旋转成竖的、全屏按钮点不动），
            // 所以这里把契约回滚成横屏，浮窗保持横屏宽条（App 内容照常可操作，用它自己的退出键）。
            _manualPortraitSticky = NO;
            _portraitContractWritten = NO;
            SLClearManualPortraitGrace();   // v0.1.147：别让回声 effective=1 又被宽限期判成竖屏
            SLLog(@"[host] 手动退出 1.6s 超时：App 仍锁死横屏全屏（mask=%lu）⇒ 不硬切竖卡，回滚横屏契约（请用 App 自带退出全屏）gen=%lu",
                  (unsigned long)mk, (unsigned long)gen);
            SLUpdateSceneSettings(_scene, YES, _hostedOrientation);
            return;
        }
        SLLog(@"[host] 手动退出横屏 1.6s 超时（App 没自己回竖屏）⇒ 兜底通知窗口切竖屏 gen=%lu",
              (unsigned long)gen);
        id<SLSceneHostDelegate> d = self.delegate;
        if ([d respondsToSelector:@selector(sceneHost:didObserveHostedOrientation:bundleId:generation:)]) {
            [d sceneHost:self didObserveHostedOrientation:UIInterfaceOrientationPortrait
                bundleId:_activeBundleId generation:gen];
        }
    });
}

/// 手动循环：原样 ⇒ 顺时针 90° ⇒ 逆时针 90° ⇒ 原样
- (NSInteger)cycleHostedCanvasRotation {
    if (!_hostedLandscape || !_scene) return 0;
    NSInteger next = (_canvasRotation == 0) ? 1 : ((_canvasRotation > 0) ? -1 : 0);
    _canvasRotation = next;
    [self applyHostedCanvasRotation];
    // v0.1.137：把这次手动选择记住 —— 该 App 下次自己进全屏时自动套用，不必再手点
    SLRememberCanvasRotation(_activeBundleId, next);
    CGSize cs = [self slCanvasSize];
    SLLog(@"[host] 手动画面旋转 ⇒ %@ 画布=%.0fx%.0f 子视图=%lu gen=%lu",
          next == 0 ? @"原样（App 自己转）" : (next > 0 ? @"顺时针 90°" : @"逆时针 90°"),
          cs.width, cs.height, (unsigned long)_currentSceneStack.subviews.count,
          (unsigned long)_generation);
    return next;
}

/// 宿主浮窗切入/退出横屏：只改托管 scene 的 orientation contract + 宿主画布尺寸，不改系统方向。
- (void)setHostedLandscape:(BOOL)landscape orientation:(UIInterfaceOrientation)orientation {
    if (landscape && !SLOrientationIsConcrete(orientation)) orientation = UIInterfaceOrientationLandscapeRight;
    if (!landscape) orientation = UIInterfaceOrientationPortrait;
    BOOL changed = (landscape != _hostedLandscape) || (orientation != _hostedOrientation);
    if (!_scene || !changed) return;
    _pendingPortraitExit = NO;   // v0.1.143：真开始切画布了，超时兜底取消
    // v0.1.138：从「旋转显示」状态切画布时，先在**当前画布**上把 transform 摘掉，
    // 下一轮 runloop 再改画布尺寸。v0.1.137 真机日志：旋转着退出横屏时主线程卡了 1.76s
    // （26.363 退出 → 28.123 才有下一条日志，0.35s 收尾块也拖到 28.139）——
    // 顶着 90° transform 的宿主视图同时改 transform 和尺寸，把远端同步重排全压在一帧里。
    if (_canvasRotation != 0 && _currentSceneStack.subviews.count > 0) {
        SLLog(@"[host] 切换画布前先拆旋转 ⇒ 0（分两轮：先复位 transform，再改画布尺寸）gen=%lu",
              (unsigned long)_generation);
        _canvasRotation = 0;
        [self applyHostedCanvasRotation];   // 仍用旧的 _hostedLandscape，只做复位
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setHostedLandscape:landscape orientation:orientation];
        });
        return;
    }
    _hostedLandscape = landscape;
    _hostedOrientation = orientation;

    SLLog(@"[host] 托管场景横竖切换 ⇒ %@ orientation=%ld（仅托管 scene，系统仍竖屏）gen=%lu",
          landscape ? @"横屏浮窗" : @"竖屏浮窗", (long)orientation, (unsigned long)_generation);
    // v0.1.137：切进横屏时套用「这个 App 上次手动校好的旋转」（0=原样）
    _canvasRotation = landscape ? SLRememberedCanvasRotation(_activeBundleId) : 0;
    if (landscape && _canvasRotation != 0) {
        SLLog(@"[host] 套用记住的画面旋转 %@ ⇒ %ld",
              _activeBundleId ?: @"?", (long)_canvasRotation);
    }
    // v0.1.135：对齐 FloatSplit 切换后 0.35s 收尾（只重发现有栈 + 对齐画布，不重建宿主视图、不写 settings）
    NSUInteger settleGen = _generation;
    BOOL settleLandscape = landscape;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (settleGen != _generation || _state != SLHostStateLive || !_scene ||
            _hostedLandscape != settleLandscape || !_currentSceneStack) return;
        CGSize c = [self slCanvasSize];
        _currentSceneStack.frame = (CGRect){ CGPointZero, c };
        for (UIView *sub in _currentSceneStack.subviews) {
            sub.transform = CGAffineTransformIdentity;   // v0.1.137：先清残留旋转再摆位
            sub.frame = _currentSceneStack.bounds;
        }
        [self applyHostedCanvasRotation];
        [self publishStack:_currentSceneStack keyboardStack:_currentKeyboardStack generation:settleGen];
        SLLog(@"[host] 横竖切换收尾重发栈 画布=%.0fx%.0f 横=%d gen=%lu",
              c.width, c.height, (int)_hostedLandscape, (unsigned long)settleGen);
    });
    if (!landscape && _portraitContractWritten) {
        // v0.1.146：手动退出那条路（requestHostedPortraitExit）已经写过竖屏契约了，
        // 这里再写一次就是「同一帧两次 updateSettings」。对照组（21:22:48.272 App 自带退出）只写了
        // 一次（48.277），而 Slip 退出那条路写了两次（02.597 + 02.623）—— 抖音视频黑就是被这次多余
        // 的写入打断的（它的播放器在退出全屏转场中不能再收到一次方向变更）。
        _portraitContractWritten = NO;
        SLLog(@"[host] 竖屏契约已写过 ⇒ 不再重复写第二次（对齐 App 自带退出只收一次）gen=%lu",
              (unsigned long)_generation);
    } else {
        _portraitContractWritten = NO;
        SLUpdateSceneSettings(_scene, YES, orientation);
    }
    // v0.1.137：切完 0.5s / 1.2s 各踢一次「真尺寸变化」重排 —— 等价于用户手动点旋转按钮
    // （v0.1.136 光标：点三下回到「原样」画面就正常了，说明缺的是给远端 scene 的一次真实 size 变化，
    //   而不是转了多少度）。落点用同一套 applyHostedCanvasRotation，手动校准照样生效。
    // v0.1.140：**只在进横屏时踢**。退出横屏时把宿主视图翻成 844x390 再翻回，等于告诉远端 App
    // 「窗口又变横了」—— 真机日志（v0.1.139）里两处症状都对得上：
    //   · 抖音 18:45:18.247 手动退出 → 20.969 自己又 `方向变化 ⇒ 3`（mask=8 preferred=3），
    //     用户看到的就是退出全屏后画面卡着、又跳回全屏（8 轮循环）；
    //   · 哔哩哔哩 18:46:38.033 手动退出后 mask 一直停在 8（App 还在全屏播放器里）→ App 状态错乱，
    //     全屏按钮点不了。退出时本来就有 844x390→390x844 的真实尺寸变化，不需要再补踢。
    if (landscape) {
        for (NSNumber *delay in @[ @0.50, @1.20 ]) {
            NSUInteger kGen = _generation;
            BOOL kLandscape = landscape;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self kickHostedCanvasLayoutForGeneration:kGen landscape:kLandscape];
            });
        }
    } else {
        SLLog(@"[host] 退出横屏 不踢画布重排（避免把 App 又推回横屏）gen=%lu",
              (unsigned long)_generation);
    }

    CGRect canvasFrame = SLHostedCanvasFrame(landscape);
    CGSize canvas = canvasFrame.size;
    // v0.1.104 / v0.1.119：横竖切换只改画布尺寸，不重建、不重挂宿主视图。
    // 抖音这类把视频画面挂在独立 context 的播放器会在宿主视图重建时丢掉渲染面：
    // 横屏（App 自己在做全屏转场、会重建播放视图）看起来正常，退出全屏回竖屏后却一直「加载中」，
    // 必须滑到下一个视频重建播放器才恢复。原地改 frame/bounds 复用同一批宿主视图。
    UIView *live = _currentSceneStack;
    if (live && live.subviews.count > 0) {
        // v0.1.137：先清残留旋转再摆位（v0.1.136 只清了 _canvasRotation，子视图的 transform 会留下来）
        live.transform = CGAffineTransformIdentity;
        live.frame = canvasFrame;
        for (UIView *sub in live.subviews) {
            sub.transform = CGAffineTransformIdentity;
            sub.frame = (CGRect){ CGPointZero, canvas };
        }
        UIView *kb = _currentKeyboardStack;
        if (kb && kb.subviews.count > 0) {
            kb.frame = canvasFrame;
            for (UIView *sub in kb.subviews) sub.frame = (CGRect){ CGPointZero, canvas };
        } else {
            kb = SLBuildKeyboardStack(_scene, canvas);
        }
        _currentKeyboardStack = kb;
        SLLog(@"[host] 横竖切换 复用宿主视图（不重挂） 画布=%.0fx%.0f 主视图=%lu gen=%lu",
              canvas.width, canvas.height, (unsigned long)live.subviews.count, (unsigned long)_generation);
        [self publishStack:live keyboardStack:kb generation:_generation];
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
            return;
        }
    }
    _currentSceneStack = stack;
    _currentKeyboardStack = SLBuildKeyboardStack(_scene, canvas);
    [self publishStack:stack keyboardStack:_currentKeyboardStack generation:_generation];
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
    // v0.1.140：KVO 这条路也必须守 v0.1.138 的 presenter 抢跑闸 ——
    // 真机日志 18:46:07：抖音开窗 84ms 就被 layer KVO 直接 tryPublish 成 Live（闸只加在
    // pollLayersForGeneration 里，被 KVO 绕过了）⇒ presenter 永远拿不到 ⇒ 退回拼层路径，
    // `sceneStack 构造 main=1/2` + `主栈=重挂` 两次，抖音「退出全屏卡加载/得滑一下」复现。
    // 这里只挡不推进计数：pollLayers 的 0.08s 重试链会接上，闸开后再由它发布。
    if (!_presenterResolved && _presenterWaitPolls < 25) {
        if (!_kvoGateLogged) {
            _kvoGateLogged = YES;
            SLLog(@"[host] layer KVO 来早了 ⇒ 同样等 presenter（KVO 侧不发布）gen=%lu",
                  (unsigned long)_generation);
        }
        return;
    }
    // v0.1.186：KVO 是在「改属性的那个线程」同步回调的（FBSceneLayerManager.layers 常由 FBS 侧线程改），
    // 不能直接建 UIView / addSubview / 改窗口内容 —— 统一切到主线程再发布（同文件其它钩子早就这么做了）。
    // tryPublishFromLayersForGeneration: 内部会再校验 gen，防陈旧回调。
    NSUInteger gen = _generation;
    if ([NSThread isMainThread]) {
        [self tryPublishFromLayersForGeneration:gen];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self tryPublishFromLayersForGeneration:gen];
        });
    }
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

/// v0.1.116：即时方向检测分发（纯读 clientSettings，绝不改 scene settings）
- (void)clientSettingsDidUpdateForScene:(id)scene {
    if (!scene) return;
    for (SLSceneSession *s in [_sessions copy]) {
        [s checkHostedOrientationNowForScene:scene];
    }
}

/// v0.1.117：FBScene updateSettings 后分发（仅 Live 横屏态做窄范围定向校正）
- (void)settingsDidUpdateForScene:(id)scene {
    if (!scene) return;
    for (SLSceneSession *s in [_sessions copy]) {
        [s reconcileHostedSettingsForScene:scene];
    }
}

@end

/// v0.1.116：由 %hook FBScene client:didUpdateClientSettings: 调用（纯读，不改 settings）。
/// 异步回主队列，避免在 FBS 回调线程上做 UI / 窗口操作。
void SLHostedSceneClientSettingsDidUpdate(id scene) {
    if (!scene) return;
    id sc = scene;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SLSceneHost shared] clientSettingsDidUpdateForScene:sc];
    });
}

/// v0.1.117：由 %hook FBScene updateSettings:withTransitionContext:(completion:) 调用。
/// 绝不在 FBS 回调线程内联改 settings / 抛异常：原样 %orig 后再异步回主队列做窄范围校正。
void SLHostedSceneSettingsDidUpdate(id scene) {
    if (!scene || sSLReconcileBypass) return;
    static NSUInteger sHookLogCount = 0;
    if (sHookLogCount < 8) {
        sHookLogCount++;
        @try {
            SEL sSel = NSSelectorFromString(@"settings");
            id st = [scene respondsToSelector:sSel] ? ((id (*)(id, SEL))objc_msgSend)(scene, sSel) : nil;
            SEL gI = NSSelectorFromString(@"interfaceOrientation");
            long iface = (st && [st respondsToSelector:gI])
                ? ((long (*)(id, SEL))objc_msgSend)(st, gI) : -1;
            SLLog(@"[host] updateSettings 钩子进入 iface=%ld scene=%@", iface, scene);
        } @catch (NSException *e) {
            SLLog(@"[host] updateSettings 钩子诊断异常: %@", e.reason);
        }
    }
    id sc = scene;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SLSceneHost shared] settingsDidUpdateForScene:sc];
    });
}

