#import "SLFanMenu.h"
#import "SLConfig.h"

static const NSInteger SLFanMaxItems = 6;
static const CGFloat SLFanInnerRadius = 72.0;
static const CGFloat SLFanOuterRadius = 238.0;
static const CGFloat SLFanIconRadius = 174.0;
static const CGFloat SLFanSpanDegrees = 96.0;
static const CGFloat SLFanStartDegrees = 4.0;

@interface SLFanMenuView : UIView
@property (nonatomic, strong) NSArray<NSDictionary *> *items;
@property (nonatomic, assign) BOOL leftCorner;
@property (nonatomic, assign) CGPoint cornerCenter;
@property (nonatomic, assign) NSInteger selectedIndex;
@end

@implementation SLFanMenuView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        _selectedIndex = -1;
    }
    return self;
}

- (CGFloat)angleForIndex:(NSInteger)idx {
    CGFloat step = SLFanSpanDegrees / MAX(1, (CGFloat)self.items.count);
    CGFloat a = SLFanStartDegrees + (idx + 0.5) * step;
    return self.leftCorner ? a : (180.0 - a);
}

- (CGPoint)pointForAngle:(CGFloat)deg radius:(CGFloat)r {
    CGFloat rad = deg * M_PI / 180.0;
    return CGPointMake(self.cornerCenter.x + r * cos(rad),
                       self.cornerCenter.y - r * sin(rad));
}

- (void)drawRect:(CGRect)rect {
    if (self.items.count == 0) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    BOOL left = self.leftCorner;
    CGFloat a0 = (left ? -SLFanStartDegrees : -(180.0 - SLFanStartDegrees)) * M_PI / 180.0;
    CGFloat a1 = (left ? -(SLFanStartDegrees + SLFanSpanDegrees) : -(180.0 - SLFanStartDegrees - SLFanSpanDegrees)) * M_PI / 180.0;
    BOOL cw = !left;

    // 扇形底板
    UIBezierPath *sector = [UIBezierPath bezierPath];
    [sector addArcWithCenter:self.cornerCenter radius:SLFanOuterRadius startAngle:a0 endAngle:a1 clockwise:cw];
    [sector addArcWithCenter:self.cornerCenter radius:SLFanInnerRadius startAngle:a1 endAngle:a0 clockwise:!cw];
    [sector closePath];
    [[UIColor.blackColor colorWithAlphaComponent:0.62] setFill];
    [sector fill];
    [[UIColor.whiteColor colorWithAlphaComponent:0.18] setStroke];
    sector.lineWidth = 1.0;
    [sector stroke];

    // 起手亮弧提示：与屏幕圆角同心，可在设置里关掉
    if (SLSettingBool(@"arcHint", YES)) {
        CGFloat hintR = SLFanInnerRadius - 14.0;
        UIBezierPath *hint = [UIBezierPath bezierPathWithArcCenter:self.cornerCenter
                                                             radius:hintR
                                                         startAngle:a0 endAngle:a1 clockwise:cw];
        [[UIColor.whiteColor colorWithAlphaComponent:0.72] setStroke];
        hint.lineWidth = 4.0;
        hint.lineCapStyle = kCGLineCapRound;
        [hint stroke];
    }

    // 扇区应用图标（首字母方块 + 名称）
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSDictionary *item = self.items[i];
        CGFloat deg = [self angleForIndex:i];
        CGPoint c = [self pointForAngle:deg radius:SLFanIconRadius];
        BOOL sel = (i == self.selectedIndex);
        CGFloat side = sel ? 54.0 : 46.0;
        CGRect box = CGRectMake(c.x - side / 2.0, c.y - side / 2.0, side, side);
        UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:side * 0.24];
        UIColor *fill = sel ? [UIColor systemBlueColor]
                            : [UIColor.whiteColor colorWithAlphaComponent:0.18];
        [fill setFill];
        [tile fill];
        [[UIColor.whiteColor colorWithAlphaComponent:sel ? 0.95 : 0.28] setStroke];
        tile.lineWidth = sel ? 2.0 : 0.8;
        [tile stroke];

        NSString *name = item[@"name"] ?: item[@"bid"] ?: @"?";
        NSString *glyph = name.length > 0 ? [name substringToIndex:1].uppercaseString : @"?";
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        [glyph drawInRect:CGRectInset(box, 0, (side - 28.0) / 2.0)
           withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:sel ? 24.0 : 20.0 weight:UIFontWeightMedium],
                             NSForegroundColorAttributeName: UIColor.whiteColor,
                             NSParagraphStyleAttributeName: ps }];

        NSString *shortName = name.length > 5 ? [name substringToIndex:5] : name;
        CGRect labelRect = CGRectMake(c.x - 42.0, CGRectGetMaxY(box) + 3.0, 84.0, 16.0);
        [shortName drawInRect:labelRect
              withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.0],
                                NSForegroundColorAttributeName: UIColor.whiteColor,
                                NSParagraphStyleAttributeName: ps }];
    }
}

@end

@implementation SLFanMenu {
    UIWindow *_window;
    SLFanMenuView *_view;
    BOOL _leftCorner;
    CGPoint _center;
    NSString *_selectedBundleId;
    NSInteger _selectedIndex;
}

+ (instancetype)shared {
    static SLFanMenu *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLFanMenu alloc] init]; });
    return s;
}

/// 扇形应用：收藏 → 默认目标 → 最近目标 → 常用 App 兜底，最多 6 项。
- (NSArray<NSDictionary *> *)fanItems {
    NSArray<NSDictionary *> *installed = SLInstalledApps();
    NSMutableDictionary<NSString *, NSString *> *names = [NSMutableDictionary dictionary];
    for (NSDictionary *app in installed) {
        if (app[@"bid"] && app[@"name"]) names[app[@"bid"]] = app[@"name"];
    }
    NSMutableArray<NSString *> *bids = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSString *> *(^add)(NSString *) = ^NSMutableArray<NSString *> *(NSString *bid) {
        if (bid.length > 0 && ![seen containsObject:bid]) {
            [seen addObject:bid];
            [bids addObject:bid];
        }
        return bids;
    };
    for (NSString *bid in SLFavorites()) add(bid);
    add(SLTargetBundleId());
    add(SLLastTargetBundleId());
    for (NSString *bid in @[ @"com.apple.mobilesafari", @"com.apple.Preferences",
                             @"com.apple.MobileSMS", @"com.apple.music",
                             @"com.apple.camera", @"com.apple.AppStore",
                             @"com.apple.Maps", @"com.apple.Notes",
                             @"com.apple.calculator", @"com.apple.Photos" ]) {
        if (names[bid]) add(bid);
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *bid in bids) {
        if (out.count >= SLFanMaxItems) break;
        [out addObject:@{ @"bid": bid, @"name": names[bid] ?: bid }];
    }
    return out;
}

- (void)showLeftCorner:(BOOL)left center:(CGPoint)center {
    [self dismiss];
    UIWindowScene *scene = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (!scene) scene = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) { scene = ws; break; }
    }
    CGRect bounds = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    _window = [[UIWindow alloc] initWithWindowScene:scene];
    _window.frame = bounds;
    _window.windowLevel = UIWindowLevelStatusBar + 3.0;
    _window.backgroundColor = [UIColor clearColor];
    _window.userInteractionEnabled = NO;

    _view = [[SLFanMenuView alloc] initWithFrame:bounds];
    _view.leftCorner = left;
    _view.cornerCenter = center;
    _view.items = [self fanItems];
    _view.selectedIndex = -1;
    [_window addSubview:_view];
    _window.hidden = NO;   // 不占 keyWindow，触摸照常进主屏 window 的 pan 识别器
    _leftCorner = left;
    _center = center;
    _selectedIndex = -1;
    _selectedBundleId = nil;
    SLLog(@"[fan] 展开 角=%@ 圆心=(%.0f,%.0f) 项=%lu", left ? @"左下" : @"右下",
          center.x, center.y, (unsigned long)_view.items.count);
}

- (NSString *)updateWithPoint:(CGPoint)point {
    if (!_view || _view.items.count == 0) return nil;
    CGFloat dx = point.x - _center.x;
    CGFloat dy = _center.y - point.y;   // 向上为正
    CGFloat dist = hypot(dx, dy);
    NSInteger idx = -1;
    if (dist >= SLFanInnerRadius - 18.0 && dist <= SLFanOuterRadius + 18.0 && dy >= -12.0) {
        CGFloat ang = atan2(dy, dx) * 180.0 / M_PI;
        CGFloat step = SLFanSpanDegrees / (CGFloat)_view.items.count;
        CGFloat best = CGFLOAT_MAX;
        for (NSInteger i = 0; i < (NSInteger)_view.items.count; i++) {
            CGFloat ca = _leftCorner ? (SLFanStartDegrees + (i + 0.5) * step)
                                     : (180.0 - SLFanStartDegrees - (i + 0.5) * step);
            CGFloat delta = fabs(ang - ca);
            if (delta < best) { best = delta; idx = i; }
        }
        if (best > step * 0.5 + 6.0) idx = -1;
    }
    if (idx != _selectedIndex) {
        _selectedIndex = idx;
        _view.selectedIndex = idx;
        [_view setNeedsDisplay];
        _selectedBundleId = (idx >= 0) ? _view.items[idx][@"bid"] : nil;
        if (idx >= 0) {
            SLLog(@"[fan] 滑选 %@ (%@) 扇区=%ld", _view.items[idx][@"name"], _selectedBundleId, (long)idx);
        }
    }
    return _selectedBundleId;
}

- (NSString *)selectedBundleId {
    return _selectedBundleId;
}

- (void)dismiss {
    if (_window) {
        _window.hidden = YES;
        _window = nil;
    }
    _view = nil;
    _selectedBundleId = nil;
    _selectedIndex = -1;
}

@end
