#import "SLFanMenu.h"
#import "SLConfig.h"
#import <objc/message.h>

static const NSInteger SLFanMaxItems = 6;          // 5 个收藏应用 + 1 个「更多」
static const NSInteger SLFanMaxApps = 5;
static const CGFloat SLFanSpanDegrees = 84.0;
static const CGFloat SLFanSafeDegrees = 3.0;
static const CGFloat SLFanBaseShortEdge = 400.0;
static const CGFloat SLFanBaseRadius = 242.0;
static const CGFloat SLFanIconDiameter = 44.0;      // 对齐 Free 基准 44dp

/// v0.1.85（对齐 Hoerire/Free）：真实 App 图标（圆形裁切）；取不到时退回首字方块。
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
        // 旧式两参数重载兜底（个别系统版本只留这个）
        SEL sel2 = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:");
        if ([UIImage respondsToSelector:sel2]) {
            img = ((id (*)(id, SEL, id, int))objc_msgSend)([UIImage class], sel2, bid, 3);
        }
    }
    if (![img isKindOfClass:[UIImage class]]) img = nil;
    if (img) sCache[bid] = img;
    return img;
}

@interface SLFanMenuView : UIView
@property (nonatomic, strong) NSArray<NSDictionary *> *items;
@property (nonatomic, assign) BOOL leftCorner;
@property (nonatomic, assign) CGPoint cornerCenter;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, readonly) CGFloat iconRadius;
- (CGPoint)centerForIndex:(NSInteger)idx;
- (CGFloat)angleForIndex:(NSInteger)idx;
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

- (CGFloat)iconRadius {
    CGFloat shortEdge = MIN(self.bounds.size.width, self.bounds.size.height);
    if (shortEdge <= 0.0) shortEdge = 390.0;
    return SLFanBaseRadius * (shortEdge / SLFanBaseShortEdge);
}

- (CGFloat)angleForIndex:(NSInteger)idx {
    CGFloat n = MAX(1, (CGFloat)self.items.count);
    CGFloat step = SLFanSpanDegrees / n;
    if (self.leftCorner) {
        return -(SLFanSafeDegrees + (idx + 0.5) * step);          // UIKit 坐标：-3°(贴底边) → -87°(贴左边)
    }
    return -180.0 + SLFanSafeDegrees + (idx + 0.5) * step;        // 右下角镜像
}

- (CGPoint)centerForIndex:(NSInteger)idx {
    CGFloat rad = [self angleForIndex:idx] * M_PI / 180.0;
    CGFloat r = [self iconRadius];
    return CGPointMake(self.cornerCenter.x + r * cos(rad),
                       self.cornerCenter.y + r * sin(rad));
}

/// v0.1.86：把手指位置换算成「扇区内角度偏移」（0°=贴底边一侧的起点，跨度=贴侧边一侧的终点）。
/// 与 angleForIndex 同一套角度约定，滑选用它做扇区命中，不再依赖「离图标中心多近」。
- (CGFloat)spanOffsetForPoint:(CGPoint)p {
    CGFloat ang = atan2(p.y - self.cornerCenter.y, p.x - self.cornerCenter.x) * 180.0 / M_PI;
    if (self.leftCorner) return (-SLFanSafeDegrees) - ang;              // -3° → -87°
    return ang - (-180.0 + SLFanSafeDegrees);                           // -177° → -93°
}

/// v0.1.85：Free 的「更多」入口——渐变圆盘 + 横排三点（比例取自 40dp 圆盘内 24dp 图标）。
- (void)drawMoreItemAt:(CGPoint)c diameter:(CGFloat)diameter {
    CGFloat r = diameter / 2.0;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx || r <= 0.0) return;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = { 1, 1, 1, 0.26,  1, 1, 1, 0.10 };
    CGFloat locs[2] = { 0.0, 1.0 };
    CGGradientRef grad = CGGradientCreateWithColorComponents(space, comps, locs, 2);
    CGContextSaveGState(ctx);
    CGContextAddArc(ctx, c.x, c.y, r, 0, M_PI * 2.0, 0);
    CGContextClip(ctx);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(c.x, c.y - r), CGPointMake(c.x, c.y + r), 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(grad);
    CGColorSpaceRelease(space);

    CGFloat dotR = diameter * (1.75 / 24.0 * 0.6);
    CGFloat spacing = diameter * (7.125 / 24.0 * 0.6);
    [[UIColor.whiteColor colorWithAlphaComponent:0.95] setFill];
    for (NSInteger off = -1; off <= 1; off++) {
        UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:
            CGRectMake(c.x + off * spacing - dotR, c.y - dotR, dotR * 2.0, dotR * 2.0)];
        [dot fill];
    }
}

- (void)drawRect:(CGRect)rect {
    if (self.items.count == 0) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    BOOL left = self.leftCorner;
    CGFloat rIcon = [self iconRadius];
    CGFloat rOut = rIcon + 44.0;
    CGFloat rIn = MAX(36.0, rIcon - 96.0);
    CGFloat a0 = (left ? -SLFanSafeDegrees : (-180.0 + SLFanSafeDegrees)) * M_PI / 180.0;
    CGFloat a1 = (left ? -(SLFanSafeDegrees + SLFanSpanDegrees)
                       : (-180.0 + SLFanSafeDegrees + SLFanSpanDegrees)) * M_PI / 180.0;
    BOOL cw = !left;

    // 扇形底板
    UIBezierPath *sector = [UIBezierPath bezierPath];
    [sector addArcWithCenter:self.cornerCenter radius:rOut startAngle:a0 endAngle:a1 clockwise:cw];
    [sector addArcWithCenter:self.cornerCenter radius:rIn startAngle:a1 endAngle:a0 clockwise:!cw];
    [sector closePath];
    [[UIColor.blackColor colorWithAlphaComponent:0.55] setFill];
    [sector fill];
    [[UIColor.whiteColor colorWithAlphaComponent:0.18] setStroke];
    sector.lineWidth = 1.0;
    [sector stroke];

    // v0.1.86：起手亮弧提示已按要求移除（不再绘制同心亮弧）。

    // 各格：真实图标（圆形裁切）/ 「更多」三点圆盘；仅选中项显示名称
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSDictionary *item = self.items[i];
        CGPoint c = [self centerForIndex:i];
        BOOL sel = (i == self.selectedIndex);
        BOOL isMore = [item[@"kind"] isEqualToString:@"more"];
        CGFloat side = sel ? SLFanIconDiameter + 8.0 : SLFanIconDiameter;
        NSString *name = item[@"name"] ?: item[@"bid"] ?: @"?";

        if (isMore) {
            [self drawMoreItemAt:c diameter:side];
        } else {
            UIImage *icon = SLFanIconForBundleId(item[@"bid"]);
            if (icon) {
                CGRect box = CGRectMake(c.x - side / 2.0, c.y - side / 2.0, side, side);
                UIBezierPath *clip = [UIBezierPath bezierPathWithOvalInRect:box];
                CGContextSaveGState(ctx);
                [clip addClip];
                [icon drawInRect:box];
                CGContextRestoreGState(ctx);
            } else {
                CGRect box = CGRectMake(c.x - side / 2.0, c.y - side / 2.0, side, side);
                UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:side * 0.24];
                [[UIColor.whiteColor colorWithAlphaComponent:0.18] setFill];
                [tile fill];
                NSString *glyph = name.length > 0 ? [name substringToIndex:1].uppercaseString : @"?";
                NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
                ps.alignment = NSTextAlignmentCenter;
                [glyph drawInRect:CGRectInset(box, 0, (side - 30.0) / 2.0)
                   withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:sel ? 25.0 : 21.0 weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: UIColor.whiteColor,
                                     NSParagraphStyleAttributeName: ps }];
            }
        }
        if (sel) {
            UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:
                CGRectMake(c.x - side / 2.0 - 3.0, c.y - side / 2.0 - 3.0, side + 6.0, side + 6.0)];
            [[UIColor systemBlueColor] setStroke];
            ring.lineWidth = 2.5;
            [ring stroke];
        }
        if (sel) {
            NSString *shortName = name.length > 6 ? [name substringToIndex:6] : name;
            NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
            ps.alignment = NSTextAlignmentCenter;
            [shortName drawInRect:CGRectMake(c.x - 48.0, c.y + side / 2.0 + 5.0, 96.0, 16.0)
                   withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium],
                                     NSForegroundColorAttributeName: UIColor.whiteColor,
                                     NSParagraphStyleAttributeName: ps }];
        }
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
    NSUInteger _generation;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // 切后台 / 锁屏 / 系统弹层抢焦点时兜底收起，避免扇形残留在屏幕上。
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
    SLLog(@"[fan] 系统状态变化 ⇒ 自动收起");
    [self dismiss];
}

+ (instancetype)shared {
    static SLFanMenu *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[SLFanMenu alloc] init]; });
    return s;
}

/// v0.1.85：扇形 = 收藏应用（最多 5 个）+ 固定最后一格「更多」（三点圆盘）。
/// 没有任何收藏时只有「更多」一格 —— 即默认划出来就是三个圆点。
- (NSArray<NSDictionary *> *)fanItems {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *bid in SLFavorites()) {
        if (out.count >= SLFanMaxApps) break;
        NSString *name = SLAppNameForBundleId(bid);
        [out addObject:@{ @"kind": @"app", @"bid": bid, @"name": name ?: bid }];
    }
    [out addObject:@{ @"kind": @"more", @"name": @"更多" }];
    return out;
}

- (void)showLeftCorner:(BOOL)left center:(CGPoint)center {
    [self dismiss];
    _generation++;
    NSUInteger gen = _generation;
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
    SLLog(@"[fan] 展开 角=%@ 圆心=(%.0f,%.0f) 半径=%.0fpt 项=%lu",
          left ? @"左下" : @"右下", center.x, center.y, _view.iconRadius,
          (unsigned long)_view.items.count);
    // 兜底看门狗——若手势串异常丢失 Ended（被系统打断等），6s 后自动收起，绝不残留。
    __weak SLFanMenu *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLFanMenu *ss = weakSelf;
        if (!ss || ss->_generation != gen || !ss->_window) return;
        SLLog(@"[fan] 超时自动收起（未收到手势结束）");
        [ss dismiss];
    });
}

/// v0.1.86：滑选改为「扇区角度命中」——手指离开角落死区后，只要方向落在某格的扇区内
/// 就选中该格，不再要求手指精确落在图标那颗小圆里（旧逻辑要求 44×0.95/1.30pt 内，
/// 真机上手指拖到扇面中部往往够不到图标中心，日志里完全没有 `[fan] 滑选`）。
- (NSString *)updateWithPoint:(CGPoint)point {
    if (!_view || _view.items.count == 0) return nil;
    NSInteger n = (NSInteger)_view.items.count;
    CGFloat R = [_view iconRadius];
    CGFloat dist = hypot(point.x - _view.cornerCenter.x, point.y - _view.cornerCenter.y);
    CGFloat u = [_view spanOffsetForPoint:point];
    CGFloat step = SLFanSpanDegrees / (CGFloat)n;
    // 半径死区：太靠角落不选（起手微动不误选）；已有选中时阈值更低（滞回）
    CGFloat enterDist = MAX(48.0, R * 0.30);
    CGFloat keepDist = MAX(34.0, R * 0.20);
    // 角度容差：默认 ±0.65 格，已有选中时放宽到 ±0.80 格，并封顶防「偏到别的方向还粘着」；
    // 只有一格（没收藏，仅「更多」）时放宽到整片扇面，怎么划都算命中。
    CGFloat enterTol = MIN(step * 0.65, (n == 1) ? 42.0 : 30.0);
    CGFloat keepTol = MIN(step * 0.80, (n == 1) ? 48.0 : 36.0);

    NSInteger nearest = -1;
    CGFloat nearestOff = CGFLOAT_MAX;
    for (NSInteger i = 0; i < n; i++) {
        CGFloat centerU = ((CGFloat)i + 0.5) * step;
        CGFloat off = fabs(u - centerU);
        if (off < nearestOff) { nearestOff = off; nearest = i; }
    }
    BOOL hadSel = (_selectedIndex >= 0 && _selectedIndex < n);
    NSInteger idx = -1;
    if (hadSel) {
        // 先看上一个高亮项是否仍在「保持容差/保持半径」内（滞回，防边界抖动）
        CGFloat keepU = ((CGFloat)_selectedIndex + 0.5) * step;
        if (fabs(u - keepU) <= keepTol && dist >= keepDist) idx = _selectedIndex;
    }
    if (idx < 0 && nearest >= 0 && nearestOff <= enterTol && dist >= enterDist) idx = nearest;

    if (idx != _selectedIndex) {
        _selectedIndex = idx;
        _view.selectedIndex = idx;
        [_view setNeedsDisplay];
        _selectedBundleId = (idx >= 0) ? _view.items[idx][@"bid"] : nil;
        if (idx >= 0) {
            SLLog(@"[fan] 滑选 %@ (%@) 槽=%ld", _view.items[idx][@"name"] ?: @"?",
                  _selectedBundleId ?: @"更多", (long)idx);
        } else {
            SLLog(@"[fan] 滑出扇区 ⇒ 取消高亮");
        }
    }
    return _selectedBundleId;
}

- (NSString *)selectedBundleId {
    return _selectedBundleId;
}

/// v0.1.85：选中项是否为「更多」入口（三点圆盘）。
- (BOOL)selectedIsMore {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_view.items.count) return NO;
    return [_view.items[_selectedIndex][@"kind"] isEqualToString:@"more"];
}

- (void)dismiss {
    _generation++;
    if (_window) {
        _window.hidden = YES;
        _window = nil;
    }
    _view = nil;
    _selectedBundleId = nil;
    _selectedIndex = -1;
}

@end
