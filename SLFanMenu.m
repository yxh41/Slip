#import "SLFanMenu.h"
#import "SLConfig.h"
#import "SLRadial.h"
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <string.h>

#pragma mark - Free 常量（RadialGeometry / RadialIconGeometry / RadialEntryMotion / RadialRules）

static const CGFloat SLRadialSpanDeg = 84.0;            // SPAN_DEGREES
static const CGFloat SLRadialSafeDeg = 3.0;             // SAFE_DEGREES
static const CGFloat SLRadialBaseRadiusDp = 242.0;      // BASE_RADIUS_DP
static const CGFloat SLRadialBaseShortEdgeDp = 400.0;   // BASE_SHORT_EDGE_DP
static const CGFloat SLRadialBaseIconDp = 44.0;         // BASE_ICON_DIAMETER_DP
static const CGFloat SLRadialBaseItemPaddingDp = 3.25;  // BASE_ITEM_PADDING_DP
static const CGFloat SLRadialItemMinGapDp = 5.0;        // ITEM_MIN_GAP_DP
static const CGFloat SLRadialOvershootDp = 6.0;         // HORIZONTAL_OVERSHOOT_DP
static const NSTimeInterval SLRadialSelectSec = 0.2;    // SELECTION_DURATION_MILLIS
static const CGFloat SLRadialSettleFraction = 0.6;      // RadialEntryTiming.SETTLE_FRACTION
static const NSTimeInterval SLRadialGraceSec = 0.18;    // RadialHitRules.OPEN_GRACE_MS

// 更多圆盘（ColorOS 17 工具栏溢出按钮的测量比例）
static const CGFloat SLMoreDotRadiusFrac = 1.75 / 24.0 * 0.6;
static const CGFloat SLMoreDotSpacingFrac = 7.125 / 24.0 * 0.6;

// 流光（RadialShimmerGeometry / RadialMeteorTail）
static const CGFloat SLShimmerRingAlpha = 0.32;
static const CGFloat SLShimmerRingWidthScale = 0.62;
static const CGFloat SLShimmerMinWidth = 1.2;
static const CGFloat SLShimmerStarRadiusScale = 0.40;
static const CGFloat SLShimmerMinStarRadius = 1.4;
static const CGFloat SLShimmerStarGlowScale = 1.5;
static const CGFloat SLShimmerStarGlowAlpha = 0.55;
static const CGFloat SLShimmerBreathFloor = 0.78;
static const CGFloat SLShimmerBreathAmp = 0.22;
static const CGFloat SLShimmerSweepDeg = 220.0;
static const NSInteger SLShimmerSegments = 20;

#pragma mark - 缓动（Free 的 CubicMotionCurve 采样）

static CGFloat SLCubicBezier(CGFloat x, CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2) {
    if (x <= 0.0) return 0.0;
    if (x >= 1.0) return 1.0;
    CGFloat t = x;
    for (int i = 0; i < 8; i++) {
        CGFloat mt = 1.0 - t;
        CGFloat xt = 3.0 * mt * mt * t * x1 + 3.0 * mt * t * t * x2 + t * t * t;
        CGFloat dx = xt - x;
        if (fabs(dx) < 1e-5) break;
        CGFloat d = 3.0 * mt * mt * x1 + 6.0 * mt * t * (x2 - x1) + 3.0 * t * t * (1.0 - x2);
        if (fabs(d) < 1e-6) break;
        t -= dx / d;
        if (t < 0.0) t = 0.0;
        if (t > 1.0) t = 1.0;
    }
    CGFloat mt = 1.0 - t;
    return 3.0 * mt * mt * t * y1 + 3.0 * mt * t * t * y2 + t * t * t;
}

/// 展开曲线：0.30/0.05/0.62/1.40（末段越过 1 再落回，像被拉开的软带）
static CGFloat SLEaseExpand(CGFloat t) {
    return SLCubicBezier(t, 0.30, 0.05, 0.62, 1.40);
}

/// 收回曲线：0.4/0/1/1（缓起快收）
static CGFloat SLEaseRetract(CGFloat t) {
    return SLCubicBezier(t, 0.40, 0.00, 1.00, 1.00);
}

/// 选中曲线：0.32/0/0.22/1
static CGFloat SLEaseSelect(CGFloat t) {
    return SLCubicBezier(t, 0.32, 0.00, 0.22, 1.00);
}

#pragma mark - 布局（Free: RadialIconGeometry.fit + RadialGeometry.layout）

typedef struct {
    CGFloat radius;
    CGFloat iconDiameter;
    CGFloat itemPadding;
    CGFloat px;
    CGFloat enterRadius;
    CGPoint pivot;
    NSInteger count;
    BOOL left;
} SLRadialLayout;

static SLRadialLayout SLRadialMakeLayout(CGSize screen, BOOL left, NSInteger count) {
    SLRadialLayout L;
    memset(&L, 0, sizeof(L));
    if (screen.width <= 2.0 || screen.height <= 2.0) return L;
    count = MAX(1, MIN(count, SLRadialMaxSlots));
    // 每 base-dp 折合的物理点：屏幕短边 / 400
    CGFloat perBaseDp = MIN(screen.width, screen.height) / SLRadialBaseShortEdgeDp;
    if (perBaseDp <= 0.0) perBaseDp = 1.0;
    CGFloat iconDp = SLRadialIconSize();
    if (iconDp < 24.0) iconDp = 24.0;
    if (iconDp > 72.0) iconDp = 72.0;
    // 相邻两格在圆弧上的弦长必须 ≥「图标直径 + 缝隙」⇒ 反推最小半径
    CGFloat stepRad = SLRadialSpanDeg / (CGFloat)count * M_PI / 180.0;
    CGFloat crowded = (iconDp + SLRadialItemMinGapDp) / (2.0 * sin(stepRad / 2.0));
    CGFloat grown = SLRadialBaseRadiusDp + (iconDp - SLRadialBaseIconDp) / 2.0;
    CGFloat base = MAX(grown, crowded);
    CGFloat percent = SLRadialRadiusPercent();
    if (percent < 60.0) percent = 60.0;
    if (percent > 150.0) percent = 150.0;
    CGFloat radiusDp = MAX(base * percent / 100.0, crowded);
    // 外缘含回弹与选中外圈：超出屏幕时整体等比缩小
    CGFloat outerDp = radiusDp + iconDp * 1.05 / 2.0 + SLRadialBaseItemPaddingDp + SLRadialOvershootDp;
    CGFloat outerPx = outerDp * perBaseDp;
    CGFloat shrink = MIN(1.0, MIN(screen.width / outerPx, screen.height / outerPx));
    CGFloat px = perBaseDp * shrink;
    L.radius = radiusDp * px;
    L.iconDiameter = iconDp * px;
    L.itemPadding = SLRadialBaseItemPaddingDp * px;
    L.px = px;
    // 命中半径按设置页「命中范围」直算（pt），不跟随布局缩放
    L.enterRadius = SLRadialHitRange();
    L.pivot = CGPointMake(left ? 0.0 : screen.width, screen.height);
    L.count = count;
    L.left = left;
    return L;
}

/// Free: RadialGeometry.layout 的槽位角度（0 号槽贴底边，留给「更多」）
static CGFloat SLRadialSlotDegrees(BOOL left, CGFloat position, CGFloat sector) {
    if (left) return -SLRadialSafeDeg - position * sector;
    return -180.0 + SLRadialSafeDeg + position * sector;
}

/// 第 index 格（list 顺序：应用在前、更多在最后）的落位；slot = count-1-index
static CGPoint SLRadialCellCenter(SLRadialLayout L, NSInteger index) {
    if (L.count <= 0) return L.pivot;
    CGFloat sector = SLRadialSpanDeg / (CGFloat)L.count;
    NSInteger slot = L.count - 1 - index;
    CGFloat deg = SLRadialSlotDegrees(L.left, (CGFloat)slot + 0.5, sector);
    CGFloat rad = deg * M_PI / 180.0;
    return CGPointMake(L.pivot.x + cos(rad) * L.radius, L.pivot.y + sin(rad) * L.radius);
}

#pragma mark - 图标

/// v0.1.85：真实 App 图标（私有 API + 两参数重载兜底），结果按 bundleID 缓存。
static UIImage *SLFanIconForBundleId(NSString *bid) {
    if (bid.length == 0) return nil;
    static NSMutableDictionary<NSString *, UIImage *> *sCache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sCache = [NSMutableDictionary dictionary]; });
    UIImage *cached = sCache[bid];
    if (cached) return cached;
    UIImage *img = nil;
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:sel]) {
        img = ((id (*)(id, SEL, id, int, CGFloat))objc_msgSend)([UIImage class], sel, bid, 3, 0.0);
    }
    if (![img isKindOfClass:[UIImage class]]) {
        SEL sel2 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:");
        if ([UIImage respondsToSelector:sel2]) {
            img = ((id (*)(id, SEL, id, int))objc_msgSend)([UIImage class], sel2, bid, 3);
        }
    }
    if (![img isKindOfClass:[UIImage class]]) img = nil;
    if (img) sCache[bid] = img;
    return img;
}

#pragma mark - 绘制视图

@interface SLFanMenuView : UIView
@property (nonatomic, strong) NSArray<NSDictionary *> *items;
@property (nonatomic, assign) SLRadialLayout layout;
@property (nonatomic, assign) CGFloat progress;          // 0..1（展开可略超 1 做回弹）
@property (nonatomic, assign) NSInteger selectedIndex;   // -1 无
@property (nonatomic, assign) CGFloat selectProgress;    // 0..1 选中反馈
@property (nonatomic, assign) CGFloat shimmerAngle;      // 度
- (CGPoint)centerForIndex:(NSInteger)index progress:(CGFloat)progress;
@end

@implementation SLFanMenuView

- (CGPoint)centerForIndex:(NSInteger)index progress:(CGFloat)progress {
    CGPoint cell = SLRadialCellCenter(self.layout, index);
    CGFloat grow = progress;
    if (grow < 0.0) grow = 0.0;
    CGFloat dx = cell.x - self.layout.pivot.x;
    CGFloat dy = cell.y - self.layout.pivot.y;
    // 选中项沿半径向外顶（Free: selectedPush = ringProgress * iconDiameter * pushPercent/100）
    CGFloat push = 0.0;
    if (index == self.selectedIndex && self.selectProgress > 0.0) {
        push = self.selectProgress * self.layout.iconDiameter * SLShimmerValue(SLShimmerSelectPush) / 100.0;
    }
    CGFloat len = hypot(dx, dy);
    CGFloat ux = len > 0.5 ? dx / len : 0.0;
    CGFloat uy = len > 0.5 ? dy / len : 0.0;
    // 回弹：整圈按展开进度横向外扩一点点（Free: horizontalOvershootPx）
    CGFloat over = SLRadialOvershootDp * self.layout.px * MIN(1.0, MAX(0.0, grow));
    return CGPointMake(self.layout.pivot.x + dx * grow + ux * push * grow + over,
                       self.layout.pivot.y + dy * grow + uy * push * grow);
}

- (void)drawMorePlateAt:(CGPoint)c diameter:(CGFloat)diameter alpha:(CGFloat)alpha {
    CGFloat r = diameter / 2.0;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx || r <= 0.0) return;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = { 1, 1, 1, 0.26, 1, 1, 1, 0.10 };
    CGFloat locs[2] = { 0.0, 1.0 };
    CGGradientRef grad = CGGradientCreateWithColorComponents(space, comps, locs, 2);
    CGContextSaveGState(ctx);
    CGContextAddArc(ctx, c.x, c.y, r, 0, M_PI * 2.0, 0);
    CGContextClip(ctx);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(c.x, c.y - r), CGPointMake(c.x, c.y + r), 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(grad);
    CGColorSpaceRelease(space);
    CGFloat dotR = diameter * SLMoreDotRadiusFrac;
    CGFloat spacing = diameter * SLMoreDotSpacingFrac;
    [[UIColor.whiteColor colorWithAlphaComponent:0.95 * alpha] setFill];
    for (NSInteger off = -1; off <= 1; off++) {
        UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:
            CGRectMake(c.x + off * spacing - dotR, c.y - dotR, dotR * 2.0, dotR * 2.0)];
        [dot fill];
    }
}

/// 流光外发光（radial gradient）
- (void)drawShimmerGlowCenter:(CGPoint)c diameter:(CGFloat)diameter ringProgress:(CGFloat)ring alpha:(CGFloat)alpha {
    CGFloat R = diameter * SLShimmerValue(SLShimmerGlowRadius) / 100.0;
    CGFloat ga = SLShimmerValue(SLShimmerGlowAlpha) / 100.0 * ring * alpha;
    if (R <= 0.0 || ga <= 0.005) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = { 1, 1, 1, ga, 1, 1, 1, 0.0 };
    CGFloat locs[2] = { 0.0, 1.0 };
    CGGradientRef grad = CGGradientCreateWithColorComponents(space, comps, locs, 2);
    CGContextDrawRadialGradient(ctx, grad, c, 0.0, c, R, 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(space);
}

/// 流光常亮光圈 + 流星尾迹 + 星头
- (void)drawShimmerTrailCenter:(CGPoint)c diameter:(CGFloat)diameter scale:(CGFloat)scale
                  ringProgress:(CGFloat)ring alpha:(CGFloat)alpha {
    CGFloat pad = self.layout.itemPadding;
    CGFloat arcRadius = diameter / 2.0 + pad * scale * SLShimmerValue(SLShimmerArcGap) / 100.0;
    CGFloat arcWidth = MAX(1.0, pad * scale * SLShimmerValue(SLShimmerArcWidth) / 100.0);
    CGFloat arcAlpha = ring * alpha * SLShimmerValue(SLShimmerArcAlpha) / 100.0;
    if (arcRadius <= 0.0 || arcAlpha <= 0.005) return;

    CGFloat breath = SLShimmerBreathFloor
        + SLShimmerBreathAmp * sin(self.shimmerAngle * M_PI / 180.0);
    CGFloat ringAlpha = arcAlpha * SLShimmerRingAlpha * breath;
    CGFloat ringWidth = MAX(SLShimmerMinWidth, arcWidth * SLShimmerRingWidthScale);
    [[UIColor.whiteColor colorWithAlphaComponent:ringAlpha] setStroke];
    UIBezierPath *ringPath = [UIBezierPath bezierPathWithArcCenter:c radius:arcRadius
                                                          startAngle:0 endAngle:M_PI * 2.0 clockwise:YES];
    ringPath.lineWidth = ringWidth;
    [ringPath stroke];

    CGFloat head = self.shimmerAngle + SLShimmerSweepDeg;
    for (NSInteger step = 0; step < SLShimmerSegments; step++) {
        CGFloat near = (CGFloat)step / (CGFloat)SLShimmerSegments;
        CGFloat far = (CGFloat)(step + 1) / (CGFloat)SLShimmerSegments;
        CGFloat tail = 1.0 - near;
        CGFloat segAlpha = arcAlpha * tail * tail;
        if (segAlpha <= 0.01) continue;
        CGFloat widthLoad = 0.15 + far;
        CGFloat sweep = SLShimmerSweepDeg * (far - near) + 0.6;
        CGFloat startDeg = head - SLShimmerSweepDeg * far;
        CGFloat width = MAX(SLShimmerMinWidth, arcWidth * widthLoad * 0.5);
        [[UIColor.whiteColor colorWithAlphaComponent:segAlpha] setStroke];
        UIBezierPath *seg = [UIBezierPath bezierPathWithArcCenter:c radius:arcRadius
                                                         startAngle:startDeg * M_PI / 180.0
                                                           endAngle:(startDeg + sweep) * M_PI / 180.0
                                                          clockwise:YES];
        seg.lineWidth = width;
        seg.lineCapStyle = kCGLineCapRound;
        [seg stroke];
    }

    // 星头（五角星）
    CGFloat starR = MAX(SLShimmerMinStarRadius, arcWidth * SLShimmerStarRadiusScale);
    CGFloat rad = head * M_PI / 180.0;
    CGPoint hc = CGPointMake(c.x + arcRadius * cos(rad), c.y + arcRadius * sin(rad));
    UIBezierPath *glow = [UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(hc.x - starR * SLShimmerStarGlowScale, hc.y - starR * SLShimmerStarGlowScale,
                   starR * SLShimmerStarGlowScale * 2.0, starR * SLShimmerStarGlowScale * 2.0)];
    [[UIColor.whiteColor colorWithAlphaComponent:arcAlpha * SLShimmerStarGlowAlpha] setFill];
    [glow fill];
    UIBezierPath *star = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i < 10; i++) {
        CGFloat rr = (i % 2 == 0) ? starR : starR * 0.42;
        CGFloat a = rad + (CGFloat)i * M_PI / 5.0 - M_PI / 2.0;
        CGPoint pt = CGPointMake(hc.x + rr * cos(a), hc.y + rr * sin(a));
        if (i == 0) [star moveToPoint:pt];
        else [star addLineToPoint:pt];
    }
    [star closePath];
    [[UIColor.whiteColor colorWithAlphaComponent:arcAlpha] setFill];
    [star fill];
}

- (void)drawRect:(CGRect)rect {
    if (self.items.count == 0 || self.layout.radius <= 0.0) return;
    CGFloat progress = MAX(0.0, self.progress);
    CGFloat grow = MIN(1.0, progress);
    if (grow <= 0.001) return;
    CGFloat alpha = MIN(1.0, grow * 1.6);
    BOOL shimmerOn = SLRadialShimmerEnabled();

    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSDictionary *item = self.items[i];
        BOOL isMore = [item[@"kind"] isEqualToString:@"more"];
        CGPoint c = [self centerForIndex:i progress:progress];
        BOOL sel = (i == self.selectedIndex);
        CGFloat ring = sel ? self.selectProgress : 0.0;
        // 选中放大：只作用于被选中的那一格
        CGFloat selScale = 1.0 + SLShimmerValue(SLShimmerSelectScale) / 100.0 * ring;
        CGFloat diameter = self.layout.iconDiameter * selScale;

        if (shimmerOn && sel && ring > 0.0) {
            [self drawShimmerGlowCenter:c diameter:diameter ringProgress:ring alpha:alpha];
        }
        if (isMore) {
            [self drawMorePlateAt:c diameter:diameter alpha:alpha];
        } else {
            UIImage *icon = SLFanIconForBundleId(item[@"bid"]);
            if (icon) {
                CGRect box = CGRectMake(c.x - diameter / 2.0, c.y - diameter / 2.0, diameter, diameter);
                CGContextRef ctx = UIGraphicsGetCurrentContext();
                UIBezierPath *clip = [UIBezierPath bezierPathWithOvalInRect:box];
                CGContextSaveGState(ctx);
                [clip addClip];
                [icon drawInRect:box blendMode:kCGBlendModeNormal alpha:alpha];
                CGContextRestoreGState(ctx);
            } else {
                // 取不到图标时退回首字方块（正常不会走到）
                CGRect box = CGRectMake(c.x - diameter / 2.0, c.y - diameter / 2.0, diameter, diameter);
                UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:diameter * 0.24];
                [[UIColor.whiteColor colorWithAlphaComponent:0.18 * alpha] setFill];
                [tile fill];
            }
        }
        if (shimmerOn && sel && ring > 0.0) {
            [self drawShimmerTrailCenter:c diameter:diameter scale:selScale ringProgress:ring alpha:alpha];
        }
    }
}

@end

#pragma mark - 菜单本体

@implementation SLFanMenu {
    UIWindow *_window;
    UIView *_dimView;
    UIVisualEffectView *_blurView;
    SLFanMenuView *_view;
    NSArray<NSDictionary *> *_items;
    SLRadialLayout _layout;
    BOOL _left;
    BOOL _showing;
    BOOL _retracting;
    BOOL _heldOpen;
    CFTimeInterval _showStart;
    CFTimeInterval _retractStart;
    CFTimeInterval _selectStart;
    CFTimeInterval _shownAt;
    CGFloat _progress;
    CGFloat _selectProgress;
    NSInteger _selectedIndex;
    NSUInteger _generation;
    CADisplayLink *_link;
    UITapGestureRecognizer *_tap;
}

+ (instancetype)shared {
    static SLFanMenu *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLFanMenu alloc] init]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _selectedIndex = -1;
        for (NSString *name in @[ UIApplicationDidEnterBackgroundNotification,
                                  UIApplicationWillResignActiveNotification ]) {
            [[NSNotificationCenter defaultCenter] addObserver:self
                                                     selector:@selector(onSystemHide)
                                                         name:name
                                                       object:nil];
        }
    }
    return self;
}

- (void)onSystemHide {
    if (!_window) return;
    SLLog(@"[radial] 系统状态变化 ⇒ 立即收起");
    [self dismissNow];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_link invalidate];
}

#pragma mark - 状态读取

- (NSInteger)selectedIndex { return _selectedIndex; }
- (BOOL)isShowing { return _showing; }
- (CGFloat)progress { return _progress; }

- (NSString *)selectedBundleId {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_items.count) return nil;
    return _items[_selectedIndex][@"bid"];
}

- (BOOL)selectedIsMore {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_items.count) return NO;
    return [_items[_selectedIndex][@"kind"] isEqualToString:@"more"];
}

- (BOOL)entrySettled {
    if (!_showing) return NO;
    if (_retracting) return NO;
    return _progress >= SLRadialSettleFraction;
}

#pragma mark - 展开 / 收回

- (NSArray<NSDictionary *> *)buildItems:(BOOL)left {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *bid in SLRadialActivePins(left)) {
        if ((NSInteger)out.count >= SLRadialMaxPins) break;
        NSString *name = SLAppNameForBundleId(bid) ?: bid;
        [out addObject:@{ @"kind": @"app", @"bid": bid, @"name": name }];
    }
    if (!SLRadialHideMore()) {
        [out addObject:@{ @"kind": @"more", @"name": @"更多" }];
    }
    if (out.count == 0) {
        // 「隐藏更多」+ 没有任何固定项 ⇒ 菜单没有可选项，用「更多」兜底免得空菜单
        [out addObject:@{ @"kind": @"more", @"name": @"更多" }];
    }
    return out;
}

- (void)ensureWindow:(BOOL)left size:(CGSize)size {
    UIWindowScene *scene = [self activeScene];
    if (scene) _window = [[UIWindow alloc] initWithWindowScene:scene];
    else _window = [[UIWindow alloc] initWithFrame:(CGRect){ CGPointZero, size }];
    _window.frame = (CGRect){ CGPointZero, size };
    _window.windowLevel = UIWindowLevelStatusBar + 3.0;
    _window.backgroundColor = [UIColor clearColor];
    _window.userInteractionEnabled = NO;

    NSInteger level = SLRadialBackdropLevel();
    if (level != 0) {
        if (level < 0) {
            _dimView = [[UIView alloc] initWithFrame:_window.bounds];
            _dimView.backgroundColor = [UIColor blackColor];
            _dimView.userInteractionEnabled = NO;
            [_window addSubview:_dimView];
        } else {
            _blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
            _blurView.frame = _window.bounds;
            _blurView.userInteractionEnabled = NO;
            [_window addSubview:_blurView];
            _dimView = [[UIView alloc] initWithFrame:_window.bounds];
            _dimView.backgroundColor = [UIColor blackColor];
            _dimView.userInteractionEnabled = NO;
            [_window addSubview:_dimView];
        }
    }
    _view = [[SLFanMenuView alloc] initWithFrame:_window.bounds];
    _view.backgroundColor = [UIColor clearColor];
    _view.userInteractionEnabled = NO;
    _view.items = _items;
    _view.layout = _layout;
    _view.selectedIndex = -1;
    [_window addSubview:_view];
    _window.hidden = NO;
}

- (UIWindowScene *)activeScene {
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
    }
    return scene;
}

- (void)applyBackdropForProgress:(CGFloat)progress {
    NSInteger level = SLRadialBackdropLevel();
    if (level == 0) return;
    CGFloat p = MIN(1.0, MAX(0.0, progress));
    CGFloat smooth = p * p * (3.0 - 2.0 * p);          // Free: RadialBackdropCurve.smoothStep
    CGFloat amount = MIN(1.0, fabs((double)level) / 100.0) * smooth;
    if (level < 0) {
        _dimView.alpha = amount * 0.55;
        _blurView.alpha = 0.0;
    } else {
        _blurView.alpha = amount * 0.95;
        _dimView.alpha = amount * 0.18;
    }
}

- (void)showLeftCorner:(BOOL)left atPoint:(CGPoint)point {
    [self dismissNow];
    _generation++;
    _left = left;
    _items = [self buildItems:left];
    CGSize size = [UIScreen mainScreen].bounds.size;
    UIWindowScene *scene = [self activeScene];
    if (scene) size = scene.coordinateSpace.bounds.size;
    _layout = SLRadialMakeLayout(size, left, (NSInteger)_items.count);
    [self ensureWindow:left size:size];
    _showing = YES;
    _retracting = NO;
    _heldOpen = NO;
    _progress = 0.0;
    _selectProgress = 0.0;
    _selectedIndex = -1;
    _showStart = CACurrentMediaTime();
    _shownAt = _showStart;
    [self startLink];
    [self applyBackdropForProgress:0.0];
    SLLog(@"[radial] 展开 角=%@ 半径=%.0fpt 图标=%.0fpt 命中=%.0fpt 项=%lu 位置=%.0f/%.0f 目标=%.0f%% 时长=%.0fms 遮罩=%ld 保持=%d 隐藏更多=%d",
          left ? @"左下" : @"右下", _layout.radius, _layout.iconDiameter, _layout.enterRadius,
          (unsigned long)_items.count, _layout.pivot.x, _layout.pivot.y,
          SLRadialRadiusPercent(), SLRadialExpandMs(), (long)SLRadialBackdropLevel(),
          SLRadialKeepOpen(), SLRadialHideMore());
    [self updateWithPoint:point];
}

- (void)holdOpenClearingSelection {
    if (!_showing) return;
    _heldOpen = YES;
    _selectedIndex = -1;
    _selectProgress = 0.0;
    _view.selectedIndex = -1;
    _view.selectProgress = 0.0;
    [_view setNeedsDisplay];
    _shownAt = CACurrentMediaTime();
    // 保持挂起：菜单窗口接管点选（点空白关闭，点图标提交）
    _window.userInteractionEnabled = YES;
    _view.userInteractionEnabled = YES;
    if (!_tap) {
        _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        _tap.cancelsTouchesInView = YES;
    }
    if (_tap.view != _view) [_view addGestureRecognizer:_tap];
    [self startLink];
    SLLog(@"[radial] 保持挂起：菜单留在屏幕等点选（静默 %.0fms）", SLRadialGraceSec * 1000.0);
}

- (void)handleTap:(UITapGestureRecognizer *)tap {
    if (!_showing || !_heldOpen) return;
    if (tap.state != UIGestureRecognizerStateEnded) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _shownAt < SLRadialGraceSec) {
        SLLog(@"[radial] 点选落在静默窗口内 ⇒ 忽略");
        return;
    }
    CGPoint p = [tap locationInView:_view];
    // 点选命中：progress 固定按 1 判（Free: tapEnterRadius + progress 1）
    _progress = 1.0;
    [self updateWithPoint:p];
    if (_selectedIndex >= 0) {
        NSString *bid = [self selectedBundleId];
        BOOL isMore = [self selectedIsMore];
        SLLog(@"[radial] 点选 %@ (%@)", isMore ? @"更多" : (_items[_selectedIndex][@"name"] ?: @"?"), bid ?: @"更多");
        [self dismissNow];
        if (self.commitHandler) self.commitHandler(bid, isMore);
    } else {
        SLLog(@"[radial] 点空白 ⇒ 关闭");
        [self dismissNow];
    }
}

- (void)retract {
    if (!_showing) return;
    if (_retracting) return;
    _retracting = YES;
    _heldOpen = NO;
    _retractStart = CACurrentMediaTime();
    if (_tap && _tap.view) [_tap.view removeGestureRecognizer:_tap];
    _window.userInteractionEnabled = NO;
    _view.userInteractionEnabled = NO;
    [self startLink];
}

- (void)dismissNow {
    _generation++;
    _showing = NO;
    _retracting = NO;
    _heldOpen = NO;
    _selectedIndex = -1;
    _selectProgress = 0.0;
    _progress = 0.0;
    [_link invalidate];
    _link = nil;
    if (_tap && _tap.view) [_tap.view removeGestureRecognizer:_tap];
    if (_window) {
        _window.hidden = YES;
        _window = nil;
    }
    _view = nil;
    _blurView = nil;
    _dimView = nil;
    _items = nil;
}

#pragma mark - 帧驱动

- (void)startLink {
    if (_link) return;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopLink {
    [_link invalidate];
    _link = nil;
}

- (void)tick {
    if (!_showing || !_view) {
        [self stopLink];
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    BOOL needsFrame = NO;

    if (_retracting) {
        CGFloat dur = SLRadialRetractMs() / 1000.0;
        CGFloat t = dur > 0.0 ? (CGFloat)((now - _retractStart) / dur) : 1.0;
        if (t >= 1.0) {
            [self dismissNow];
            return;
        }
        _progress = 1.0 - SLEaseRetract(MIN(1.0, MAX(0.0, t)));
        needsFrame = YES;
    } else {
        CGFloat dur = SLRadialExpandMs() / 1000.0;
        CGFloat t = dur > 0.0 ? (CGFloat)((now - _showStart) / dur) : 1.0;
        CGFloat eased = SLEaseExpand(MIN(1.0, MAX(0.0, t)));
        if (eased > 1.15) eased = 1.15;
        _progress = (t >= 1.0) ? 1.0 : eased;
        if (t < 1.0) needsFrame = YES;
    }

    // 选中反馈 0→1（200ms）
    if (_selectedIndex >= 0 && _selectProgress < 1.0) {
        CGFloat st = (CGFloat)((now - _selectStart) / SLRadialSelectSec);
        _selectProgress = SLEaseSelect(MIN(1.0, MAX(0.0, st)));
        needsFrame = YES;
    } else if (_selectedIndex < 0 && _selectProgress > 0.0) {
        _selectProgress = 0.0;
    }

    // 流光相位（启用特效且选中时一直转）
    BOOL shimmerActive = SLRadialShimmerEnabled() && _selectedIndex >= 0 && _selectProgress > 0.0;
    if (shimmerActive) {
        NSInteger speed = SLShimmerValue(SLShimmerSpeed);
        _view.shimmerAngle = fmod(now * (double)speed, 360.0);
        needsFrame = YES;
    }

    _view.progress = _progress;
    _view.selectedIndex = _selectedIndex;
    _view.selectProgress = _selectProgress;
    [self applyBackdropForProgress:_progress];
    [_view setNeedsDisplay];

    // 全部收敛且没有流光在转 ⇒ 不再占用渲染循环（保持挂起时长期留着也不耗电）
    if (!needsFrame && !shimmerActive && !_retracting) [self stopLink];
}

#pragma mark - 命中（Free: RadialGeometry.selection）

- (NSInteger)selectionForPoint:(CGPoint)p grow:(CGFloat)progress {
    if (_layout.radius <= 0.0 || _layout.count <= 0) return -1;
    CGFloat grow = MIN(1.0, MAX(0.0, progress));
    if (grow <= 0.0) return -1;
    // 环带：距菜单原点落在「半径 ± 命中范围」内即命中（不要求滑到图标上）
    CGFloat offRing = hypot(p.x - _layout.pivot.x, p.y - _layout.pivot.y) - _layout.radius * grow;
    if (fabs(offRing) > _layout.enterRadius * grow) return -1;
    // 再按角度方向取最近的一格（格子坐标随展开进度从原点缩放）
    NSInteger best = -1;
    CGFloat bestD = CGFLOAT_MAX;
    for (NSInteger i = 0; i < _layout.count; i++) {
        CGPoint cell = SLRadialCellCenter(_layout, i);
        CGPoint drawn = CGPointMake(_layout.pivot.x + (cell.x - _layout.pivot.x) * grow,
                                    _layout.pivot.y + (cell.y - _layout.pivot.y) * grow);
        CGFloat d = hypot(p.x - drawn.x, p.y - drawn.y);
        if (d < bestD) { bestD = d; best = i; }
    }
    return best;
}

- (void)updateWithPoint:(CGPoint)point {
    if (!_showing || !_view || _items.count == 0) return;
    NSInteger idx = [self selectionForPoint:point grow:_progress];
    if (idx == _selectedIndex) return;
    _selectedIndex = idx;
    if (idx >= 0) {
        _selectStart = CACurrentMediaTime();
        _selectProgress = 0.0;
        [self startLink];
        BOOL isMore = [self selectedIsMore];
        SLLog(@"[radial] 滑选 %@ (%@) 槽=%ld", isMore ? @"更多" : (_items[idx][@"name"] ?: @"?"),
              [self selectedBundleId] ?: @"更多", (long)idx);
    } else {
        _selectProgress = 0.0;
        SLLog(@"[radial] 滑出扇区 ⇒ 取消高亮");
    }
    _view.selectedIndex = _selectedIndex;
    _view.selectProgress = _selectProgress;
    [_view setNeedsDisplay];
}

@end
