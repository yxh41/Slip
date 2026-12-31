#import "SLRadialCornerOverlay.h"
#import "SLRadialPreview.h"
#import "SLRadial.h"
#import "SLConfig.h"

@implementation SLRadialCornerOverlay {
    UIWindow *_window;
    SLRadialRangePreviewView *_view;
}

+ (instancetype)shared {
    static SLRadialCornerOverlay *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLRadialCornerOverlay alloc] init]; });
    return s;
}

- (BOOL)showing {
    return _window && !_window.hidden;
}

/// 找当前前台活跃的 UIWindowScene（与 SLAppSettings 同一套取法）
- (UIWindowScene *)activeScene {
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    return scene;
}

- (void)show {
    if ([self showing]) {
        [self refresh];
        return;
    }
    UIWindowScene *scene = [self activeScene];
    // 层次：设置窗口是 StatusBar+2，卡片窗是 StatusBar+1.0/1.2 ⇒ 这里取 StatusBar+5，压在上面
    _window = [[UIWindow alloc] initWithWindowScene:scene];
    _window.frame = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    _window.windowLevel = UIWindowLevelStatusBar + 5.0;
    _window.backgroundColor = [UIColor clearColor];
    _window.opaque = NO;
    // 不接收任何触摸：触摸事件直接落到下面的设置页
    _window.userInteractionEnabled = NO;

    UIViewController *vc = SLCreateStageViewController();   // v0.1.122：逻辑画布控制器
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.userInteractionEnabled = NO;
    _window.rootViewController = vc;
    // v0.1.122：真横屏时把根视图换成逻辑画布（844×390）并旋转铺满竖屏窗口
    SLApplyDisplayLogicalOrientation(vc.view, _window.bounds.size);

    SLRadialRangePreviewView *pv = [[SLRadialRangePreviewView alloc] initWithFrame:vc.view.bounds];
    pv.fullScreen = YES;         // 1:1 真实尺寸
    pv.dimBackdrop = NO;         // 不压暗，直接贴在真实屏幕上
    pv.drawEnabledSides = YES;   // 触发位置开了哪侧就画哪侧（左右都开就两角都画）
    pv.userInteractionEnabled = NO;
    pv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    pv.backgroundColor = [UIColor clearColor];
    pv.opaque = NO;
    [vc.view addSubview:pv];
    _view = pv;

    _window.hidden = NO;
    [_view refresh];
    SLLog(@"[radial] 真实角落范围叠加层 显示 触发=%.0f 命中=%.0f 左=%d 右=%d",
          SLCornerTriggerRange(), SLRadialHitRange(),
          (int)SLCornerLeftEnabled(), (int)SLCornerRightEnabled());
}

- (void)refresh {
    if (![self showing]) return;
    [_view refresh];
}

- (void)hide {
    if (!_window) return;
    _window.hidden = YES;
    _window.rootViewController = nil;
    _window = nil;
    _view = nil;
    SLLog(@"[radial] 真实角落范围叠加层 隐藏");
}

@end
