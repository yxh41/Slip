#import "SLWindow.h"
#import "SLConfig.h"
#import "SLSceneHost.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>

typedef NS_ENUM(NSInteger, SLWindowState) {
    SLWindowStateFloat = 0,
    SLWindowStateDockedRight,
    SLWindowStateDockedLeft,
};

// v0.1.15：卡外悬浮胶囊改为卡片顶部一体条（贴在卡片顶内侧，像卡片自己的标题/把手区）。
// 高度按画布状态栏 47/844 比例随卡片缩放，夹在 24~34pt：浮卡 34pt、挂靠 24pt。
static const CGFloat SLChromeMinHeight = 24.0;
static const CGFloat SLChromeMaxHeight = 34.0;
static const CGFloat SLStatusBarCanvasRatio = 47.0 / 844.0;

#pragma mark - 卡片（整屏画布等比缩放呈现面）

/// 🔴 v0.1.4：旧版把 sceneStack 直接塞进卡片 bounds（156x338），宿主视图被压扁/裁切，
/// 内容与可见窗口对不上、点按坐标也错位 ⇒ 「内容不按小窗来、不好操作」。
/// 现在卡片内保留一块与场景同尺寸（390x844）的逻辑画布，App 按整屏布局；
/// 画布整体等比缩放到卡片（float ~0.72、dock ~0.40），内容完整可见，
/// 触摸坐标经 UIKit 变换自动映射回逻辑坐标。
@interface SLCardView : UIView
@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *loadingLabel;
- (instancetype)initWithFrame:(CGRect)frame canvasSize:(CGSize)canvasSize;
- (void)setLoading:(BOOL)loading;
@end

@implementation SLCardView {
    BOOL _loading;
}

- (instancetype)initWithFrame:(CGRect)frame canvasSize:(CGSize)canvasSize {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.98];
        self.layer.cornerRadius = 24.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.35;
        self.layer.shadowRadius = 18.0;
        self.layer.shadowOffset = CGSizeMake(0, 6);
        self.clipsToBounds = YES;

        _sceneContainer = [[UIView alloc] initWithFrame:(CGRect){ CGPointZero, canvasSize }];
        _sceneContainer.backgroundColor = [UIColor blackColor];
        _sceneContainer.clipsToBounds = YES;
        [self addSubview:_sceneContainer];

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

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutCanvas];
    [self layoutLoading];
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

- (void)layoutCanvas {
    if (!_sceneContainer) return;
    CGSize canvas = _sceneContainer.bounds.size;
    CGSize card = self.bounds.size;
    if (canvas.width < 1.0 || canvas.height < 1.0 || card.width < 1.0 || card.height < 1.0) return;
    _sceneContainer.transform = CGAffineTransformIdentity;
    _sceneContainer.center = CGPointMake(card.width / 2.0, card.height / 2.0);
    _sceneContainer.transform = CGAffineTransformMakeScale(card.width / canvas.width,
                                                           card.height / canvas.height);
}
@end

#pragma mark - 卡片顶部不可见操作区（v0.1.16：常驻控件全部撤掉）

/// 🔴 v0.1.15 的一体条虽然贴进卡片，但渐变底在浅色页面上仍显出一条「灰层」，× 圆钮也像外挂件。
/// v0.1.16：卡片表面默认零多余元素——顶部只留一块不可见操作区（高度按画布状态栏 47/844 夹 24~34pt）：
///   拖动 = 移动卡片；点按 = 切 浮卡↔挂靠；上滑 = 收起交还全屏；
///   长按 0.35s = 显形一枚白 × 深色圆钮（3s 自动隐去），点它 = 纯关闭。
@interface SLGrabberView : UIView
@property (nonatomic, strong) UIButton *closeButton;
- (void)setCloseVisible:(BOOL)visible animated:(BOOL)animated;
@end

@implementation SLGrabberView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = YES;

        _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _closeButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        _closeButton.tintColor = [UIColor whiteColor];
        _closeButton.alpha = 0.0;
        _closeButton.hidden = YES;
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration configurationWithPointSize:11.0 weight:UIImageSymbolWeightSemibold];
        UIImage *xmark = [UIImage systemImageNamed:@"xmark" withConfiguration:cfg];
        if (xmark) {
            [_closeButton setImage:xmark forState:UIControlStateNormal];
        } else {
            // 无 SF Symbol 时退回字符 ×，保证显形后能关
            [_closeButton setTitle:@"×" forState:UIControlStateNormal];
            _closeButton.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
            [_closeButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        }
        [self addSubview:_closeButton];
    }
    return self;
}

- (void)setCloseVisible:(BOOL)visible animated:(BOOL)animated {
    if (visible) _closeButton.hidden = NO;
    [UIView animateWithDuration:(animated ? 0.16 : 0.0)
                     animations:^{
        self->_closeButton.alpha = visible ? 1.0 : 0.0;
    } completion:^(BOOL finished) {
        if (!visible) self->_closeButton.hidden = YES;
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    if (s.width < 1.0 || s.height < 1.0) return;
    CGFloat btn = MIN(30.0, MAX(22.0, round(s.height - 2.0)));
    _closeButton.frame = CGRectMake(s.width - btn - 6.0, round((s.height - btn) / 2.0), btn, btn);
    _closeButton.layer.cornerRadius = btn / 2.0;
}
@end

#pragma mark - SLWindow

static NSString *SLWindowStateName(SLWindowState st) {
    switch (st) {
        case SLWindowStateDockedRight: return @"右下挂靠";
        case SLWindowStateDockedLeft: return @"左下挂靠";
        default: return @"居中浮卡";
    }
}

@implementation SLWindow {
    SLCardView *_card;
    SLGrabberView *_grabberHost;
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
    // v0.1.14：触摸认领诊断（前 2 次打日志，证明卡片内触摸没穿透）
    NSUInteger _hitLogCount;
    // v0.1.16：长按显形关闭钮的自动隐去序号
    NSUInteger _closeRevealSeq;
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

        CGSize canvas = SLSceneCanvasSize();
        CGSize floatSize = SLCardFloatSize();
        _card = [[SLCardView alloc] initWithFrame:(CGRect){ CGPointZero, floatSize } canvasSize:canvas];
        _card.center = CGPointMake(self.bounds.size.width / 2.0, self.bounds.size.height / 2.0);
        [vc.view addSubview:_card];

        // v0.1.15：顶部一体条与卡片同为 root view 子视图，几何由 handleHostFrameForCardFrame: 贴到卡片顶内侧。
        _grabberHost = [[SLGrabberView alloc] initWithFrame:CGRectZero];
        [vc.view addSubview:_grabberHost];

        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberPan:)];
        [_grabberHost addGestureRecognizer:pan];
        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberTap:)];
        [tap requireGestureRecognizerToFail:pan];
        [_grabberHost addGestureRecognizer:tap];
        // v0.1.16：长按顶部显形关闭钮（平时不显示任何常驻控件）；短按松手时 longPress 先失败，tap 不延迟。
        UILongPressGestureRecognizer *longPress =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleGrabberLongPress:)];
        longPress.minimumPressDuration = 0.35;
        longPress.allowableMovement = 12.0;
        [_grabberHost addGestureRecognizer:longPress];
        [tap requireGestureRecognizerToFail:longPress];
        [_grabberHost.closeButton addTarget:self
                                     action:@selector(handleCloseTap:)
                           forControlEvents:UIControlEventTouchUpInside];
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

/// v0.1.15：一体条贴在卡片顶内侧（整宽 × 状态栏比例高度），不再悬空在卡片上方。
- (CGFloat)chromeHeightForCardFrame:(CGRect)cf {
    CGFloat h = round(cf.size.height * SLStatusBarCanvasRatio);
    return MIN(SLChromeMaxHeight, MAX(SLChromeMinHeight, h));
}

- (CGRect)handleHostFrameForCardFrame:(CGRect)cf {
    return CGRectMake(CGRectGetMinX(cf), CGRectGetMinY(cf), cf.size.width, [self chromeHeightForCardFrame:cf]);
}

// 窗口铺满整屏但只在卡片可视矩形内认领触摸（顶部一体条就在卡片顶内侧，不再有卡外区域），
// 其余区域以及关闭动画期间一律穿透。🔴 v0.1.14：关闭动画期间不认领。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!_open || _closing || self.hidden || !self.userInteractionEnabled) return nil;
    CGPoint local = [self convertPoint:point toView:self.rootViewController.view];
    if (!CGRectContainsPoint([self visualCardFrame], local)) return nil;
    if (_hitLogCount < 2) {
        _hitLogCount++;
        SLLog(@"[window] 触摸认领 于=卡片");
    }
    return [super hitTest:point withEvent:event];
}

#pragma mark - 尺寸

- (CGRect)floatFrame {
    CGSize s = self.bounds.size;
    CGSize f = _card.bounds.size;
    return CGRectMake(round((s.width - f.width) / 2.0), round((s.height - f.height) / 2.0),
                      f.width, f.height);
}

- (CGRect)dockFrame:(SLWindowState)side {
    CGSize s = self.bounds.size;
    CGSize canvas = SLSceneCanvasSize();
    CGFloat w = SLDockedWidth();
    // 与场景画布同比例：156pt 宽 ⇒ 高 156 * 844/390 ≈ 338，整屏内容铺满不裁切。
    CGFloat h = round(w * canvas.height / canvas.width);
    CGFloat margin = 10.0;
    CGFloat bottom = s.height - 34.0;   // Home 条上方
    CGFloat x = (side == SLWindowStateDockedLeft) ? margin : (s.width - w - margin);
    return CGRectMake(x, bottom - h, w, h);
}

/// 把卡片摆到目标视觉矩形：卡片逻辑 bounds 不变，只改 center + 等比 transform（内容随之缩放）。
- (void)applyCardVisualFrame:(CGRect)frame {
    CGSize b = _card.bounds.size;
    CGFloat scale = b.width > 0 ? frame.size.width / b.width : 1.0;
    _card.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    _card.transform = CGAffineTransformMakeScale(scale, scale);
    _grabberHost.frame = [self handleHostFrameForCardFrame:frame];
}

#pragma mark - 开关

- (void)openWithBundleId:(NSString *)bundleId {
    if (bundleId.length == 0) return;
    if (_open && !_closing && [_bundleId isEqualToString:bundleId]) {
        // 同一目标已开着时不再无声返回——挂靠态再触发把卡片拉回居中浮卡，给用户明确反馈。
        _autoDockPending = NO;
        _autoDockSeq++;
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
    [_grabberHost setCloseVisible:NO animated:NO];
    _autoDockPending = YES;
    _autoDockSeq++;
    _loggedContentScale = NO;
    for (UIView *v in _card.sceneContainer.subviews) [v removeFromSuperview];
    _mountedSceneStack = nil;
    _mountedKeyboardStack = nil;
    [_card setLoading:YES];

    [SLSceneHost shared].delegate = self;
    [[SLSceneHost shared] openBundleId:bundleId];

    CGRect f = [self floatFrame];
    self.hidden = NO;
    self.alpha = 0.0;
    _card.center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
    _card.transform = CGAffineTransformMakeScale(0.88, 0.88);
    _grabberHost.frame = [self handleHostFrameForCardFrame:[self visualCardFrame]];
    [UIView animateWithDuration:0.28 delay:0
         usingSpringWithDamping:0.82 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.alpha = 1.0;
        _card.transform = CGAffineTransformIdentity;
        _grabberHost.frame = [self handleHostFrameForCardFrame:f];
    } completion:nil];

    // v0.1.5：自动吸附不再从 open 起算 0.45s（冷启动首批 layer 要约 4s，旧版会把黑卡先吸到右下角）。
    // 改为首个内容帧发布后，再展示 0.45s 浮卡并吸附右下角，见 scheduleAutoDockIfPending。
    SLLog(@"[window] open bundle=%@ 浮卡=%.0fx%.0f 画布=%.0fx%.0f", bundleId,
          f.size.width, f.size.height, SLSceneCanvasSize().width, SLSceneCanvasSize().height);
}

/// 内容首帧就绪后才启动「0.45s 后自动吸附右下角」；若用户此前已点按/拖动胶囊则不再自动吸附。
- (void)scheduleAutoDockIfPending {
    if (!_autoDockPending || !_open || _closing) return;
    _autoDockPending = NO;
    NSUInteger seq = ++_autoDockSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (seq != _autoDockSeq || !_open || _closing || _state != SLWindowStateFloat) return;
        [self animateCardToFrame:[self dockFrame:SLWindowStateDockedRight] state:SLWindowStateDockedRight];
        SLLog(@"[window] 自动吸附 右下角（内容就绪 0.45s）");
    });
}

- (void)close {
    [self closeHandingBack:NO];
}

/// handBack=YES：关窗后把该 App 交还全屏（上滑收起用）。
- (void)closeHandingBack:(BOOL)handBack {
    if (!_open || _closing) return;
    _closing = YES;
    _autoDockPending = NO;
    _autoDockSeq++;
    NSString *handBackBundle = handBack ? [_bundleId copy] : nil;
    SLLog(@"[window] close");
    SLSetHostedBundleId(nil);
    [[SLSceneHost shared] close];
    _bundleId = nil;
    CGFloat cur = hypot(_card.transform.a, _card.transform.c);
    if (cur < 0.01) cur = 1.0;
    [UIView animateWithDuration:0.22
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        self.alpha = 0.0;
        _card.transform = CGAffineTransformMakeScale(cur * 0.9, cur * 0.9);
    } completion:^(BOOL finished) {
        if (!self->_closing) return;
        self->_open = NO;
        self->_closing = NO;
        self.hidden = YES;
        self->_card.transform = CGAffineTransformIdentity;
        self->_grabberHost.frame = CGRectZero;
        self->_state = SLWindowStateFloat;
        for (UIView *v in self->_card.sceneContainer.subviews) [v removeFromSuperview];
        self->_mountedSceneStack = nil;
        self->_mountedKeyboardStack = nil;
        [self->_card setLoading:NO];
        if (handBackBundle.length > 0) {
            SLLog(@"[window] 交还全屏 %@", handBackBundle);
            SLBringBundleToForeground(handBackBundle);
        }
    }];
}

- (void)animateCardToFrame:(CGRect)frame state:(SLWindowState)state {
    BOOL changed = (_state != state);
    _state = state;
    CGSize b = _card.bounds.size;
    CGFloat scale = b.width > 0 ? frame.size.width / b.width : 1.0;
    [UIView animateWithDuration:0.30 delay:0
         usingSpringWithDamping:0.84 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        _card.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        _card.transform = CGAffineTransformMakeScale(scale, scale);
        _grabberHost.frame = [self handleHostFrameForCardFrame:frame];
    } completion:^(BOOL finished) {
        if (changed) {
            SLLog(@"[window] 形态 %@ 可视=%.0fx%.0f 内容比例=%.3f",
                  SLWindowStateName(state), frame.size.width, frame.size.height,
                  frame.size.width / MAX(1.0, SLSceneCanvasSize().width));
        }
    }];
}

#pragma mark - 手势

- (void)handleCloseTap:(UIButton *)button {
    SLLog(@"[window] 点关闭按钮");
    [self hideCloseButton];
    [self close];
}

/// v0.1.16：长按顶部 0.35s 显形关闭钮（3s 自动隐去），平时卡片表面零多余元素。
- (void)handleGrabberLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [_grabberHost setCloseVisible:YES animated:YES];
    SLLog(@"[window] 长按顶部 ⇒ 显形关闭钮");
    NSUInteger seq = ++_closeRevealSeq;
    __weak SLWindow *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        SLWindow *ws = weakSelf;
        if (!ws || seq != ws->_closeRevealSeq) return;
        [ws hideCloseButton];
    });
}

- (void)hideCloseButton {
    _closeRevealSeq++;
    [_grabberHost setCloseVisible:NO animated:YES];
}

- (void)handleGrabberTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    [self hideCloseButton];
    _autoDockPending = NO;
    _autoDockSeq++;
    if (_state == SLWindowStateFloat) {
        [self animateCardToFrame:[self dockFrame:SLWindowStateDockedRight] state:SLWindowStateDockedRight];
        SLLog(@"[window] 点按胶囊 浮卡 → 右下挂靠");
    } else {
        [self animateCardToFrame:[self floatFrame] state:SLWindowStateFloat];
        SLLog(@"[window] 点按胶囊 挂靠 → 居中浮卡");
    }
}

- (void)handleGrabberPan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self hideCloseButton];
        _autoDockPending = NO;
        _autoDockSeq++;
        _dragStartCenter = _card.center;
        _dragVisualSize = [self visualCardFrame].size;
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [pan translationInView:self.rootViewController.view];
        CGPoint c = _dragStartCenter;
        c.x += t.x; c.y += t.y;
        // 不允许拖出屏幕（按当前可视尺寸夹取）
        c.x = MAX(_dragVisualSize.width / 2.0, MIN(self.bounds.size.width - _dragVisualSize.width / 2.0, c.x));
        c.y = MAX(_dragVisualSize.height / 2.0, MIN(self.bounds.size.height - _dragVisualSize.height / 2.0, c.y));
        _card.center = c;
        _grabberHost.frame = [self handleHostFrameForCardFrame:[self visualCardFrame]];
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;

    CGPoint t = [pan translationInView:self.rootViewController.view];
    CGPoint v = [pan velocityInView:self.rootViewController.view];
    // 胶囊上滑快速收起：交还全屏（v0.1.14）
    if (t.y < -80 && v.y < -250) {
        SLLog(@"[window] 上滑收起 ⇒ 交还全屏 %@", _bundleId ?: @"nil");
        [self closeHandingBack:YES];
        return;
    }
    CGRect cur = [self visualCardFrame];
    CGFloat sw = self.bounds.size.width;
    CGFloat sh = self.bounds.size.height;
    // 🔴 v0.1.12：改用「卡片可视矩形到屏幕边的缝」判吸附，不再用中心点屏高百分比。
    // v0.1.11 把下边界提到 70%（844*0.70=590.8pt）后，浮卡（可视高 608pt）中心最高只到 540pt（屏高 64%）
    // ⇒ 浮卡永远够不到吸附线，拖到右下角松手也判「未靠角」被弹回中间（v0.1.11 日志 19 次浮卡拖动全回、
    // 吸附 0 次）。现在：底缝 ≤70pt 且 左/右缝 ≤48pt 即吸附对应角；浮卡居中时左右缝各 54.5pt，不会误吸。
    CGFloat gapLeft = CGRectGetMinX(cur);
    CGFloat gapRight = sw - CGRectGetMaxX(cur);
    CGFloat gapBottom = sh - CGRectGetMaxY(cur);
    BOOL nearRight = gapRight <= 48.0 && gapBottom <= 70.0;
    BOOL nearLeft  = gapLeft <= 48.0 && gapBottom <= 70.0;
    if (nearRight || nearLeft) {
        SLWindowState st = nearRight ? SLWindowStateDockedRight : SLWindowStateDockedLeft;
        [self animateCardToFrame:[self dockFrame:st] state:st];
        SLLog(@"[window] 吸附 %@ 缝=(左%.0f 右%.0f 底%.0f)",
              nearRight ? @"右下角" : @"左下角", gapLeft, gapRight, gapBottom);
    } else {
        CGPoint curMid = CGPointMake(CGRectGetMidX(cur), CGRectGetMidY(cur));
        BOOL moved = hypot(curMid.x - _dragStartCenter.x, curMid.y - _dragStartCenter.y) > 6.0;
        [self animateCardToFrame:[self floatFrame] state:SLWindowStateFloat];
        if (moved) SLLog(@"[window] 松手未靠角 ⇒ 回浮卡 缝=(左%.0f 右%.0f 底%.0f)",
                         gapLeft, gapRight, gapBottom);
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
    // v0.1.8：主机层发布同一个 stack 指针时（仅键盘层变化）不摘主画面，只换键盘层。
    BOOL mainChanged = (stack != _mountedSceneStack || stack.superview != container);
    if (mainChanged) {
        [_mountedSceneStack removeFromSuperview];
        [_mountedKeyboardStack removeFromSuperview];
        _mountedSceneStack = nil;
        _mountedKeyboardStack = nil;
        // 画布保持整屏逻辑尺寸（390x844），由 SLCardView 统一等比缩放到卡片；不再把 stack 压进卡片 bounds。
        stack.frame = container.bounds;
        stack.autoresizingMask = UIViewAutoresizingNone;
        [container addSubview:stack];
        _mountedSceneStack = stack;
    }
    if (keyboardStack != _mountedKeyboardStack || (keyboardStack && keyboardStack.superview != container)) {
        [_mountedKeyboardStack removeFromSuperview];
        _mountedKeyboardStack = nil;
        if (keyboardStack) {
            keyboardStack.frame = container.bounds;
            keyboardStack.autoresizingMask = UIViewAutoresizingNone;
            [container addSubview:keyboardStack];
            _mountedKeyboardStack = keyboardStack;
        }
    }
    // v0.1.14：挂靠态弹键盘时自动切回居中浮卡（156 宽挂靠里键盘小到点不准，输入框也只剩一条缝）。
    if (keyboardStack && _state != SLWindowStateFloat) {
        _autoDockPending = NO;
        _autoDockSeq++;
        [self animateCardToFrame:[self floatFrame] state:SLWindowStateFloat];
        SLLog(@"[window] 键盘弹出 ⇒ 挂靠切浮卡");
    }
    [_card setLoading:NO];
    if (!_loggedContentScale) {
        _loggedContentScale = YES;
        CGRect cf = [self visualCardFrame];
        CGSize canvas = container.bounds.size;
        SLLog(@"[window] 内容缩放 画布=%.0fx%.0f → 卡片=%.0fx%.0f 比例=%.3f",
              canvas.width, canvas.height, cf.size.width, cf.size.height,
              cf.size.width / MAX(1.0, canvas.width));
        [self scheduleAutoDockIfPending];
    }
    SLLog(@"[window] 已装入 sceneStack gen=%lu 主栈=%@ 键盘=%@", (unsigned long)generation,
          mainChanged ? @"重挂" : @"复用", keyboardStack ? @"有" : @"无");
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
    // 0.1.10 补快速轻扫：高速向上但位移不大（如 t.y=-36, v.y=-736）也算命中，避免「滑了没反应」。
    // 0.1.13 补「短距中速」：v0.1.12 日志里 11:07:23 首次上滑 t=(-17,-30) v=(-156,-248) 被拒
    // （t.y>-28 且 v.y>-450 ⇒ fastFlick 不中；t.y>-48 ⇒ 第二条也不中），只差在「手指抬得早」。
    BOOL fastFlick = (t.y < -28.0 && v.y < -450.0 && fabs(t.x) < fabs(t.y) * 1.8);
    BOOL shortPush = (t.y < -26.0 && v.y < -180.0 && fabs(t.x) < fabs(t.y) * 1.8);
    BOOL upEnough = fastFlick || shortPush || (t.y < -48.0 && v.y < -120.0) || (t.y < -72.0 && fabs(t.x) < fabs(t.y) * 1.5);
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
