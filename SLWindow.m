#import "SLWindow.h"
#import "SLConfig.h"
#import "SLSceneHost.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, SLWindowState) {
    SLWindowStateFloat = 0,
    SLWindowStateDockedRight,
    SLWindowStateDockedLeft,
};

@interface SLCardView : UIView
@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UIView *grabber;
@end

@implementation SLCardView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
        self.layer.cornerRadius = 24.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.35;
        self.layer.shadowRadius = 18.0;
        self.layer.shadowOffset = CGSizeMake(0, 6);
        self.clipsToBounds = YES;

        _sceneContainer = [[UIView alloc] initWithFrame:self.bounds];
        _sceneContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _sceneContainer.clipsToBounds = YES;
        [self addSubview:_sceneContainer];

        // 44pt 热区，视觉只有 4pt 细条，不挡 App 内容
        _grabber = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 44.0)];
        _grabber.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _grabber.backgroundColor = [UIColor clearColor];
        _grabber.userInteractionEnabled = YES;
        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 14, 36, 4)];
        bar.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        bar.layer.cornerRadius = 2.0;
        bar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.65];
        [_grabber addSubview:bar];
        [self addSubview:_grabber];
    }
    return self;
}
@end

@implementation SLWindow {
    SLCardView *_card;
    SLWindowState _state;
    NSString *_bundleId;
    BOOL _open;
    BOOL _closing;
    CGPoint _dragStartCenter;
    CGRect _dragStartFrame;
    BOOL _autoDockScheduled;
}

+ (instancetype)shared {
    static SLWindow *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLWindow alloc] init]; });
    return s;
}

- (instancetype)init {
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
        self.windowLevel = UIWindowLevelAlert + 1;
        self.backgroundColor = [UIColor clearColor];
        self.hidden = YES;
        self.userInteractionEnabled = YES;

        UIViewController *vc = [[UIViewController alloc] initWithNibName:nil bundle:nil];
        vc.view.backgroundColor = [UIColor clearColor];
        self.rootViewController = vc;

        _card = [[SLCardView alloc] initWithFrame:[self floatFrame]];
        [vc.view addSubview:_card];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberPan:)];
        [_card.grabber addGestureRecognizer:pan];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberTap:)];
        [tap requireGestureRecognizerToFail:pan];
        [_card.grabber addGestureRecognizer:tap];
    }
    return self;
}

// 窗口铺满整屏但只在卡片矩形内认领触摸，其余区域完全穿透给 SpringBoard / 其他 App。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled) return nil;
    CGPoint local = [self convertPoint:point toView:self.rootViewController.view];
    if (!CGRectContainsPoint(_card.frame, local)) return nil;
    return [super hitTest:point withEvent:event];
}

#pragma mark - 几何

- (CGRect)floatFrame {
    CGSize s = self.bounds.size;
    CGSize f = SLCardFloatSize();
    return CGRectMake(round((s.width - f.width) / 2), round((s.height - f.height) / 2), f.width, f.height);
}

- (CGRect)dockFrame:(SLWindowState)side {
    CGSize s = self.bounds.size;
    CGFloat w = SLDockedWidth();
    CGFloat h = round(w * 16.0 / 9.0);
    CGFloat margin = 10.0;
    CGFloat bottom = s.height - 34.0;   // Home 条上方
    CGFloat x = (side == SLWindowStateDockedLeft) ? margin : (s.width - w - margin);
    return CGRectMake(x, bottom - h, w, h);
}

#pragma mark - 开关

- (void)openWithBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    if (_open && !_closing && [_bundleId isEqualToString:bundleId]) {
        // 🔴 v0.1.2：同一目标已开着时不再无声返回——挂靠态再触发把卡片拉回居中浮卡，给用户明确反馈。
        _autoDockScheduled = NO;
        if (_state != SLWindowStateFloat) {
            [self animateCardToFrame:[self floatFrame] state:SLWindowStateFloat];
            SLLog(@"[window] 同目标再触发 ⇒ 浮卡居中 %@", bundleId);
        } else {
            SLLog(@"[window] 同目标再触发（已在浮卡）%@", bundleId);
        }
        return;
    }
    if (_open) [self close];

    _bundleId = [bundleId copy];
    SLSetHostedBundleId(_bundleId);
    _open = YES;
    _closing = NO;
    _state = SLWindowStateFloat;
    _autoDockScheduled = YES;

    [SLSceneHost shared].delegate = self;
    [[SLSceneHost shared] openBundleId:bundleId];

    self.hidden = NO;
    self.alpha = 0.0;
    _card.frame = [self floatFrame];
    _card.transform = CGAffineTransformMakeScale(0.88, 0.88);
    [UIView animateWithDuration:0.28 delay:0
         usingSpringWithDamping:0.82 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.alpha = 1.0;
        _card.transform = CGAffineTransformIdentity;
    } completion:nil];

    // 用户拍板：9:16 + 右下角挂靠。先居中展示 0.45s，再吸附右下角。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!_autoDockScheduled || !_open || _closing || _state != SLWindowStateFloat) return;
        _autoDockScheduled = NO;
        [self animateCardToFrame:[self dockFrame:SLWindowStateDockedRight] state:SLWindowStateDockedRight];
    });
    SLLog(@"[window] open bundle=%@", bundleId);
}

- (void)close {
    if (!_open || _closing) return;
    _closing = YES;
    _autoDockScheduled = NO;
    SLLog(@"[window] close");
    SLSetHostedBundleId(nil);
    [[SLSceneHost shared] close];
    _bundleId = nil;
    [UIView animateWithDuration:0.22
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.alpha = 0.0;
        _card.transform = CGAffineTransformMakeScale(0.90, 0.90);
    } completion:^(BOOL finished) {
        if (!self->_closing) return;
        self->_open = NO;
        self->_closing = NO;
        self.hidden = YES;
        self->_card.transform = CGAffineTransformIdentity;
        for (UIView *v in self->_card.sceneContainer.subviews) [v removeFromSuperview];
    }];
}

- (void)animateCardToFrame:(CGRect)frame state:(SLWindowState)state {
    _state = state;
    [UIView animateWithDuration:0.28 delay:0
         usingSpringWithDamping:0.82 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ _card.frame = frame; }
                     completion:nil];
}

#pragma mark - 手势

- (void)handleGrabberTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (_state == SLWindowStateFloat) {
        // 浮卡态上滑关闭在 pan 里判定；点 grabber 不动
        return;
    }
    _autoDockScheduled = NO;
    [self animateCardToFrame:[self floatFrame] state:SLWindowStateFloat];
    SLLog(@"[window] 挂靠 → 居中浮卡");
}

- (void)handleGrabberPan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        _autoDockScheduled = NO;
        _dragStartCenter = _card.center;
        _dragStartFrame = _card.frame;
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [pan translationInView:self.rootViewController.view];
        CGPoint c = _dragStartCenter;
        c.x += t.x; c.y += t.y;
        // 不允许拖出屏幕
        c.x = MAX(_card.frame.size.width / 2, MIN(self.bounds.size.width - _card.frame.size.width / 2, c.x));
        c.y = MAX(_card.frame.size.height / 2 + 20, MIN(self.bounds.size.height - _card.frame.size.height / 2 - 20, c.y));
        _card.center = c;
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;

    CGPoint t = [pan translationInView:self.rootViewController.view];
    CGPoint v = [pan velocityInView:self.rootViewController.view];
    // 上滑快速收起（PoC 阶段先关闭，全屏交还在后续版本）
    if (t.y < -80 && v.y < -250) {
        [self close];
        return;
    }
    CGPoint c = _card.center;
    CGFloat sw = self.bounds.size.width;
    CGFloat sh = self.bounds.size.height;
    // 靠近右下 / 左下角 ⇒ 吸附挂靠（先缩到 156pt 再落位）
    BOOL nearRight = c.x > sw * 0.62 && c.y > sh * 0.55;
    BOOL nearLeft  = c.x < sw * 0.38 && c.y > sh * 0.55;
    if (nearRight || nearLeft) {
        SLWindowState st = nearRight ? SLWindowStateDockedRight : SLWindowStateDockedLeft;
        [self animateCardToFrame:[self dockFrame:st] state:st];
        SLLog(@"[window] 吸附 %@", nearRight ? @"右下角" : @"左下角");
    } else {
        [self animateCardToFrame:[self floatFrame] state:SLWindowStateFloat];
    }
}

#pragma mark - SLSceneHostDelegate

- (void)sceneHost:(SLSceneHost *)host
 didPublishSceneStack:(UIView *)stack
      keyboardStack:(UIView *)keyboardStack
           bundleId:(NSString *)bundleId
         generation:(NSUInteger)generation {
    if (!_open || ![_bundleId isEqualToString:bundleId]) return;
    UIView *container = _card.sceneContainer;
    for (UIView *v in container.subviews) [v removeFromSuperview];
    stack.frame = container.bounds;
    stack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [container addSubview:stack];
    if (keyboardStack) {
        keyboardStack.frame = container.bounds;
        keyboardStack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [container addSubview:keyboardStack];
    }
    SLLog(@"[window] 已装入 sceneStack gen=%lu", (unsigned long)generation);
}

- (void)sceneHost:(SLSceneHost *)host
     didFailBundleId:(NSString *)bundleId
              reason:(NSString *)reason
          generation:(NSUInteger)generation {
    if (!_open || ![_bundleId isEqualToString:bundleId]) return;
    SLLog(@"[window] 托管失败 %@", reason);
    [self close];
}

@end

#pragma mark - 左右下角触发层

static BOOL SLPointInTriggerCorner(CGPoint p, CGSize size) {
    CGFloat w = SLTriggerZoneWidth();
    CGFloat h = SLTriggerZoneHeight();
    BOOL left  = (p.x >= 0.0 && p.x <= w && p.y >= size.height - h && p.y <= size.height);
    BOOL right = (p.x >= size.width - w && p.x <= size.width && p.y >= size.height - h && p.y <= size.height);
    return left || right;
}

@interface SLTriggerView () <UIGestureRecognizerDelegate>
@end

@implementation SLTriggerView {
    UIPanGestureRecognizer *_pan;
    __weak UIView *_recognizerHost;
    BOOL _fired;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        // 🔴 v0.1.2：旧版靠满屏视图 hitTest 抢下角触摸，会吞掉 Dock 图标点击，也容易被上层/别的手势压住。
        // 现在本视图只当几何标记（userInteractionEnabled=NO + hitTest 恒 nil），
        // 识别器挂到主屏 window 上：子视图照常收触摸，pan 与主屏滚动/系统/其他插件手势同时识别。
        self.userInteractionEnabled = NO;
        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleTriggerPan:)];
        _pan.maximumNumberOfTouches = 1;
        _pan.cancelsTouchesInView = NO;
        _pan.delaysTouchesEnded = NO;
        _pan.delegate = self;
    }
    return self;
}

- (void)attachRecognizerToHostView:(UIView *)hostView {
    UIView *target = hostView.window ?: hostView;
    if (!target || _recognizerHost == target) return;
    if (_pan.view) [_pan.view removeGestureRecognizer:_pan];
    [target addGestureRecognizer:_pan];
    _recognizerHost = target;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}

#pragma mark - UIGestureRecognizerDelegate

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != _pan) return YES;
    if (self.hidden || !self.window) return NO;
    CGPoint p = [g locationInView:self];
    if (!SLPointInTriggerCorner(p, self.bounds.size)) return NO;
    _fired = NO;
    SLLog(@"[trigger] 下角触摸落脚 (%.0f, %.0f) 区=%.0fx%.0f", p.x, p.y, SLTriggerZoneWidth(), SLTriggerZoneHeight());
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

#pragma mark - 上滑判定

- (void)handleTriggerPan:(UIPanGestureRecognizer *)pan {
    UIGestureRecognizerState st = pan.state;
    if (st == UIGestureRecognizerStateBegan) {
        _fired = NO;
        return;
    }
    if (st != UIGestureRecognizerStateChanged && st != UIGestureRecognizerStateEnded &&
        st != UIGestureRecognizerStateCancelled) return;
    if (_fired) return;
    if (SLInteractionBlocked()) {
        if (st != UIGestureRecognizerStateChanged) {
            SLLog(@"[trigger] 闸门阻塞（前台非主屏且非 Slip 托管 App / 锁屏）state=%ld", (long)st);
        }
        return;
    }
    CGPoint t = [pan translationInView:self];
    CGPoint v = [pan velocityInView:self];
    // 0.1.2 放宽 + 提前判定：手指还在屏上（Changed）满足也算命中，不必等 Ended（等 Ended 常已被系统手势 cancel）。
    BOOL upEnough = (t.y < -48.0 && v.y < -120.0) || (t.y < -72.0 && fabs(t.x) < fabs(t.y) * 1.5);
    if (!upEnough) {
        if (st != UIGestureRecognizerStateChanged) {
            SLLog(@"[trigger] 未达阈值 state=%ld translation=(%.0f, %.0f) v=(%.0f, %.0f)", (long)st, t.x, t.y, v.x, v.y);
        }
        return;
    }
    _fired = YES;
    SLLog(@"[trigger] 下角上滑命中 translation=(%.0f, %.0f) v=(%.0f, %.0f) state=%ld",
          t.x, t.y, v.x, v.y, (long)st);
    [[SLWindow shared] openWithBundleId:SLTargetBundleId()];
}

@end
