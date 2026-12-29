#import "SLFanMenu.h"
#import "SLConfig.h"

static const NSInteger SLFanMaxItems = 6;
static const CGFloat SLFanSpanDegrees = 84.0;
static const CGFloat SLFanSafeDegrees = 3.0;
static const CGFloat SLFanBaseShortEdge = 400.0;
static const CGFloat SLFanBaseRadius = 242.0;
static const CGFloat SLFanIconDiameter = 46.0;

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
    [[UIColor.blackColor colorWithAlphaComponent:0.62] setFill];
    [sector fill];
    [[UIColor.whiteColor colorWithAlphaComponent:0.18] setStroke];
    sector.lineWidth = 1.0;
    [sector stroke];

    // 起手亮弧提示：与屏幕圆角同心，可在设置里关掉
    if (SLSettingBool(@"arcHint", YES)) {
        CGFloat hintR = SLTriggerArcRadius() - SLTriggerArcWidth() * 0.5;
        CGFloat h0 = (left ? -SLFanSafeDegrees : (-180.0 + SLFanSafeDegrees)) * M_PI / 180.0;
        CGFloat h1 = (left ? -(SLFanSafeDegrees + SLFanSpanDegrees)
                           : (-180.0 + SLFanSafeDegrees + SLFanSpanDegrees)) * M_PI / 180.0;
        UIBezierPath *hint = [UIBezierPath bezierPathWithArcCenter:self.cornerCenter
                                                            radius:hintR
                                                        startAngle:h0 endAngle:h1 clockwise:cw];
        [[UIColor.whiteColor colorWithAlphaComponent:0.72] setStroke];
        hint.lineWidth = 4.0;
        hint.lineCapStyle = kCGLineCapRound;
        [hint stroke];
    }

    // 扇区应用图标（首字方块 + 名称）
    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        NSDictionary *item = self.items[i];
        CGPoint c = [self centerForIndex:i];
        BOOL sel = (i == self.selectedIndex);
        CGFloat side = sel ? SLFanIconDiameter + 8.0 : SLFanIconDiameter;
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
        [glyph drawInRect:CGRectInset(box, 0, (side - 30.0) / 2.0)
           withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:sel ? 25.0 : 21.0 weight:UIFontWeightMedium],
                             NSForegroundColorAttributeName: UIColor.whiteColor,
                             NSParagraphStyleAttributeName: ps }];

        NSString *shortName = name.length > 5 ? [name substringToIndex:5] : name;
        CGRect labelRect = CGRectMake(c.x - 44.0, CGRectGetMaxY(box) + 3.0, 88.0, 16.0);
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
    NSUInteger _generation;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // v0.1.84：切后台 / 锁屏 / 系统弹层抢焦点时兜底收起，避免扇形残留在屏幕上。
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

/// 扇形应用：收藏 → 默认目标 → 最近目标 → 常用 App 兜底，最多 6 项。
/// v0.1.84：按 bundleID 单点查显示名（含系统 App），不再全表扫 SLInstalledApps
/// （原实现既卡主线程 ~0.3s，又因只含 User App 导致默认只剩 1 项）。
- (NSArray<NSDictionary *> *)fanItems {
    NSArray<NSString *> *favorites = SLFavorites();
    NSSet<NSString *> *favSet = [NSSet setWithArray:favorites];
    NSMutableArray<NSString *> *bids = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    void (^add)(NSString *) = ^(NSString *bid) {
        if (bid.length == 0 || [seen containsObject:bid]) return;
        [seen addObject:bid];
        [bids addObject:bid];
    };
    for (NSString *bid in favorites) add(bid);
    add(SLTargetBundleId());
    add(SLLastTargetBundleId());
    for (NSString *bid in @[ @"com.apple.mobilesafari", @"com.apple.Preferences",
                             @"com.apple.MobileSMS", @"com.apple.music",
                             @"com.apple.camera", @"com.apple.AppStore",
                             @"com.apple.Maps", @"com.apple.Notes",
                             @"com.apple.calculator", @"com.apple.Photos",
                             @"com.apple.mobilephone", @"com.apple.MobileAddressBook",
                             @"com.apple.reminders", @"com.apple.mobiletimer",
                             @"com.apple.VoiceMemos", @"com.apple.Health" ]) {
        add(bid);
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (NSString *bid in bids) {
        if (out.count >= SLFanMaxItems) break;
        NSString *name = SLAppNameForBundleId(bid);
        if (!name && ![favSet containsObject:bid]) continue;   // 未安装且非收藏 ⇒ 跳过
        [out addObject:@{ @"bid": bid, @"name": name ?: bid }];
    }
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
    // v0.1.84：兜底看门狗——若手势串异常丢失 Ended（被系统打断等），6s 后自动收起，绝不残留。
    __weak SLFanMenu *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SLFanMenu *ss = weakSelf;
        if (!ss || ss->_generation != gen || !ss->_window) return;
        SLLog(@"[fan] 超时自动收起（未收到手势结束）");
        [ss dismiss];
    });
}

- (NSString *)updateWithPoint:(CGPoint)point {
    if (!_view || _view.items.count == 0) return nil;
    NSInteger idx = -1;
    CGFloat enterR = SLFanIconDiameter * 0.95;
    CGFloat keepR = SLFanIconDiameter * 1.30;
    // 参考 Flyna：先看上一个高亮项是否仍在「保持半径」内（滞回，防边界抖动），否则取最近且在「进入半径」内的项。
    if (_selectedIndex >= 0 && _selectedIndex < (NSInteger)_view.items.count) {
        CGPoint pc = [_view centerForIndex:_selectedIndex];
        if (hypot(point.x - pc.x, point.y - pc.y) <= keepR) idx = _selectedIndex;
    }
    if (idx < 0) {
        CGFloat best = CGFLOAT_MAX;
        NSInteger bestIdx = -1;
        for (NSInteger i = 0; i < (NSInteger)_view.items.count; i++) {
            CGPoint c = [_view centerForIndex:i];
            CGFloat d = hypot(point.x - c.x, point.y - c.y);
            if (d < best) { best = d; bestIdx = i; }
        }
        if (bestIdx >= 0 && best <= enterR) idx = bestIdx;
    }
    if (idx != _selectedIndex) {
        _selectedIndex = idx;
        _view.selectedIndex = idx;
        [_view setNeedsDisplay];
        _selectedBundleId = (idx >= 0) ? _view.items[idx][@"bid"] : nil;
        if (idx >= 0) {
            SLLog(@"[fan] 滑选 %@ (%@) 槽=%ld", _view.items[idx][@"name"], _selectedBundleId, (long)idx);
        } else {
            SLLog(@"[fan] 滑出扇区 ⇒ 取消高亮");
        }
    }
    return _selectedBundleId;
}

- (NSString *)selectedBundleId {
    return _selectedBundleId;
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
