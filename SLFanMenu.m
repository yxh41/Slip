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
static const CGFloat SLRadialRetractStart = 0.88;       // RadialEntryTiming.RETRACT_START_PROGRESS

// v0.1.88：手感增强（Free: RadialItemPlacement）—— 手指拉伸 + Dock 隆起
static const CGFloat SLRadialDockReach = 2.2;           // DOCK_REACH（以图标直径为单位）
static const CGFloat SLRadialDockLiftDp = 8.0;          // DOCK_LIFT_DP（最大外移 dp）
static const CGFloat SLRadialDockGateStart = 0.85;      // DOCK_GATE_START_PROGRESS
static const CGFloat SLRadialDockGateSpan = 0.15;       // DOCK_GATE_PROGRESS_SPAN
static const CGFloat SLRadialStretchGlobal = 0.04;      // STRETCH_GLOBAL
static const CGFloat SLRadialStretchDirectional = 0.06; // STRETCH_DIRECTIONAL
static const CGFloat SLRadialStretchFalloff = 0.75;     // STRETCH_FALLOFF
static const CGFloat SLRadialStretchMaxDp = 6.0;        // STRETCH_MAX_DP
/// Dock 圆心跟随手指的弹簧（Free: spring(dampingRatio = 0.55, stiffness = 520)）
static const CGFloat SLRadialDockStiffness = 520.0;
static const CGFloat SLRadialDockDamping = 0.55;
/// v0.1.88：命中滞回（Free 的 keepRadius 默认 0 ⇒ 手指停在环带边缘时「滑选/滑出」抖）；
/// 取命中范围的 0.5 当保持圈：仍在这一格附近就不换不丢。
static const CGFloat SLRadialKeepRangeFrac = 0.5;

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

/// v0.1.88：图标缩放回弹曲线：0.25/1.32/0.5/1（Free: RadialEntryMotion.springEase）
/// 中间控制点 1.32 ⇒ 采样值越过 1 再落回，起手 0.9 倍的小图标到末端轻微冲过头。
static CGFloat SLEaseSpring(CGFloat t) {
    return SLCubicBezier(t, 0.25, 1.32, 0.50, 1.00);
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

/// v0.1.89：设置页预览用几何快照（复用上面的布局算法，设置改了立刻反映）
void SLRadialPreviewGeometry(BOOL left, NSInteger count, CGSize screen,
                             CGFloat *outRadius, CGFloat *outIconDiameter, CGFloat *outPx,
                             CGPoint *outCenters, NSInteger maxCenters) {
    SLRadialLayout L = SLRadialMakeLayout(screen, left, count);
    if (outRadius) *outRadius = L.radius;
    if (outIconDiameter) *outIconDiameter = L.iconDiameter;
    if (outPx) *outPx = L.px;
    for (NSInteger i = 0; outCenters && i < maxCenters && i < L.count; i++) {
        outCenters[i] = SLRadialCellCenter(L, i);
    }
}

#pragma mark - 图标

/// v0.1.85：真实 App 图标（私有 API + 两参数重载兜底），结果按 bundleID 缓存。
/// v0.1.130：实现提到 SLConfig（SLAppIconForBundleId），这里只做转发，弹窗网格共用同一份缓存。
static UIImage *SLFanIconForBundleId(NSString *bid) {
    return SLAppIconForBundleId(bid);
}

#pragma mark - 绘制视图：一帧形变与落位（Free: RadialRingDeformation / RadialItemPlacement）

/// 一帧内整圈共用的形变参数：只取决于手指位置与展开进度，与具体哪一格无关。
typedef struct {
    CGFloat overshootPx;      // 入场横向过冲（sample 恒 0，保留字段与 Free 对齐）
    CGFloat fingerAngle;      // 手指相对菜单原点的角度（弧度）
    CGFloat proximity;        // 手指贴近圆弧的程度（0..1）
    CGFloat globalStretch;    // 整圈共用的外扩比例
    CGFloat dockInfluence;    // Dock 隆起影响半径（px）
    CGFloat dockGate;         // 隆起闸门（0..1）：展开进度不足 85% 时恒 0
    CGFloat px;               // 每 base-dp 折合点数
    CGFloat maxStretchPx;     // 单格外扩硬上限（px）
} SLRadialDeform;

/// 一格落位：圆心、绘制缩放比例与缩放后的直径。
typedef struct {
    CGPoint center;
    CGFloat scale;
    CGFloat diameter;
} SLRadialPose;

@interface SLFanMenuView : UIView
@property (nonatomic, strong) NSArray<NSDictionary *> *items;
@property (nonatomic, assign) SLRadialLayout layout;
@property (nonatomic, assign) CGFloat radialProgress;        // 展开半径进度（可略超 1 做回弹）
@property (nonatomic, assign) CGFloat iconScale;             // 0.9 → 1（带回弹过冲）
@property (nonatomic, assign) CGPoint finger;                // 原始手指位置（拉伸强度/方向）
@property (nonatomic, assign) CGPoint dock;                  // 弹簧平滑后的手指位置（隆起圆心）
@property (nonatomic, assign) BOOL fingerActive;             // 有没有手指在参与形变
@property (nonatomic, strong) NSArray<NSNumber *> *rings;    // 每格选中进度 0..1（与控制器共用同一份可变数组，逐帧读）
@property (nonatomic, assign) CGFloat shimmerAngle;          // 度
// v0.1.129：提交交接动画（选中图标压感回弹 + 留驻 + 光环破壳，与浮窗弹出配对）
@property (nonatomic, assign) BOOL handoffActive;
@property (nonatomic, assign) CGFloat handoffT;                 // 交接开始后的秒数
@property (nonatomic, assign) NSInteger handoffIndex;
@property (nonatomic, assign) CGPoint handoffCenter;
@property (nonatomic, assign) CGFloat handoffDiameter;
- (void)drawIconHandoff;
- (SLRadialPose)poseForIndex:(NSInteger)index;
@end

@implementation SLFanMenuView

- (SLRadialDeform)deformWithProgress:(CGFloat)rawProgress {
    SLRadialDeform d;
    memset(&d, 0, sizeof(d));
    SLRadialLayout L = self.layout;
    d.px = L.px;
    CGFloat ring = MAX(L.radius, 1.0);
    CGFloat fdx = self.finger.x - L.pivot.x;
    CGFloat fdy = self.finger.y - L.pivot.y;
    d.fingerAngle = atan2(fdy, fdx);
    if (self.fingerActive) {
        // 拉伸强度只看手指离圆弧有多近：落在弧线上最大，走向圆心或滑出圆环平滑收敛到 0
        CGFloat dist = hypot(fdx, fdy);
        CGFloat off = fabs(dist / ring - 1.0) / SLRadialStretchFalloff;
        d.proximity = MIN(1.0, MAX(0.0, 1.0 - off));
        d.dockGate = MIN(1.0, MAX(0.0, (rawProgress - SLRadialDockGateStart) / SLRadialDockGateSpan));
    }
    d.globalStretch = 1.0 + SLRadialStretchGlobal * d.proximity;
    d.dockInfluence = L.iconDiameter * SLRadialDockReach;
    d.maxStretchPx = SLRadialStretchMaxDp * L.px;
    return d;
}

- (SLRadialPose)poseForIndex:(NSInteger)index {
    SLRadialPose pose;
    memset(&pose, 0, sizeof(pose));
    SLRadialLayout L = self.layout;
    if (L.radius <= 0.0 || index < 0 || index >= (NSInteger)self.items.count) return pose;
    CGFloat raw = self.radialProgress;
    SLRadialDeform d = [self deformWithProgress:raw];
    CGFloat local = MIN(1.0, MAX(0.0, raw));
    CGPoint cell = SLRadialCellCenter(L, index);
    CGFloat ivx = cell.x - L.pivot.x;
    CGFloat ivy = cell.y - L.pivot.y;
    CGFloat itemRadius = MAX(hypot(ivx, ivy), 1.0);
    // 拉伸：整圈按贴近程度外扩，正对手指的那一格再额外外推（观感是手指拉起一角，不是整块等比放大）
    CGFloat itemAngle = atan2(ivy, ivx);
    CGFloat facing = MAX(0.0, cos(itemAngle - d.fingerAngle));
    CGFloat rawStretch = d.globalStretch * (1.0 + SLRadialStretchDirectional * facing * facing * d.proximity);
    CGFloat extra = (rawStretch - 1.0) * itemRadius;
    CGFloat stretch = (extra > d.maxStretchPx) ? (1.0 + d.maxStretchPx / itemRadius) : rawStretch;
    CGFloat ux = ivx / itemRadius;
    CGFloat uy = ivy / itemRadius;
    // Dock 隆起：以弹簧平滑后的手指为圆心，越近抬得越高，弧两端保持不动
    CGFloat dockDistance = hypot(cell.x - self.dock.x, cell.y - self.dock.y);
    CGFloat dockFalloff = d.dockInfluence > 0.5
        ? MIN(1.0, MAX(0.0, 1.0 - dockDistance / d.dockInfluence)) : 0.0;
    CGFloat ringP = (index < (NSInteger)self.rings.count)
        ? MIN(1.0, MAX(0.0, [self.rings[index] doubleValue])) : 0.0;
    CGFloat emphasis = MAX(ringP, dockFalloff * dockFalloff);
    CGFloat dockLift = SLRadialDockLiftDp * d.px * emphasis * d.dockGate;
    // 选中项沿半径向外顶（比例由「选中外顶」设置控制，只有选中的那一格）
    CGFloat push = ringP * L.iconDiameter * SLShimmerValue(SLShimmerSelectPush) / 100.0;
    CGFloat radialOffset = push + dockLift;
    pose.center = CGPointMake(
        L.pivot.x + ivx * local * stretch + ux * radialOffset * local + d.overshootPx * local,
        L.pivot.y + ivy * local * stretch + uy * radialOffset * local);
    // 选中放大：只作用于被选中的那一格，邻格不放大
    CGFloat emphasisScale = 1.0 + SLShimmerValue(SLShimmerSelectScale) / 100.0 * ringP;
    pose.scale = self.iconScale * emphasisScale;
    pose.diameter = L.iconDiameter * pose.scale;
    return pose;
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
    if (self.radialProgress <= 0.001 && !self.handoffActive) return;
    // v0.1.88：入场期间图标恒定不透明（Free: RadialOverlay 画布 —— 半透明叠高速位移会出残影）
    CGFloat alpha = 1.0;
    BOOL shimmerOn = SLRadialShimmerEnabled();

    for (NSInteger i = 0; i < (NSInteger)self.items.count; i++) {
        if (self.handoffActive && i == self.handoffIndex) continue;   // v0.1.129：选中图标交给交接层画
        NSDictionary *item = self.items[i];
        BOOL isMore = [item[@"kind"] isEqualToString:@"more"];
        SLRadialPose pose = [self poseForIndex:i];
        CGPoint c = pose.center;
        CGFloat diameter = pose.diameter;
        CGFloat ring = (i < (NSInteger)self.rings.count)
            ? MIN(1.0, MAX(0.0, [self.rings[i] doubleValue])) : 0.0;

        if (shimmerOn && ring > 0.0) {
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
        if (shimmerOn && ring > 0.0) {
            [self drawShimmerTrailCenter:c diameter:diameter scale:pose.scale ringProgress:ring alpha:alpha];
        }
    }
    if (self.handoffActive) [self drawIconHandoff];
}

/// v0.1.129：选中图标交接 —— 压感回弹（1→0.90→1.08）后缩小淡出，同时一圈光环从图标边缘扩散到卡片大小
- (void)drawIconHandoff {
    if (self.handoffIndex < 0 || self.handoffIndex >= (NSInteger)self.items.count) return;
    CGFloat t = MAX(0.0, self.handoffT);
    CGPoint c = self.handoffCenter;
    CGFloat d0 = self.handoffDiameter;
    if (d0 < 4.0) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    // ① 光环破壳：0~0.30s 从图标半径扩到约 2.4×图标直径，透明度 0.55→0
    if (t <= 0.30) {
        CGFloat u = MIN(1.0, t / 0.30);
        CGFloat e = 1.0 - (1.0 - u) * (1.0 - u);           // ease-out
        CGFloat r0 = d0 * 0.5;
        CGFloat r1 = d0 * 2.4;
        CGFloat r = r0 + (r1 - r0) * e;
        CGFloat ringAlpha = 0.55 * (1.0 - u);
        CGFloat lw = 1.2 + 3.3 * (1.0 - u);
        [[UIColor.whiteColor colorWithAlphaComponent:ringAlpha] setStroke];
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(c.x - r, c.y - r, r * 2.0, r * 2.0)];
        ring.lineWidth = lw;
        [ring stroke];
    }
    // ② 图标：0~0.05s 压感下压 → 0.05~0.13s 回弹过冲 → 0.13~0.24s 缩小淡出
    if (t <= 0.24) {
        CGFloat sc = 1.0;
        CGFloat a = 1.0;
        if (t < 0.05) {
            CGFloat u = t / 0.05;
            sc = 1.0 - 0.10 * (1.0 - (1.0 - u) * (1.0 - u));
        } else if (t < 0.13) {
            CGFloat u = (t - 0.05) / 0.08;
            CGFloat e = 1.0 - (1.0 - u) * (1.0 - u);
            sc = 0.90 + 0.18 * e;
        } else {
            CGFloat u = MIN(1.0, (t - 0.13) / 0.11);
            sc = 1.08 - 0.38 * u;
            a = 1.0 - u;
        }
        NSDictionary *item = self.items[self.handoffIndex];
        UIImage *icon = SLFanIconForBundleId(item[@"bid"]);
        CGFloat d = d0 * sc;
        CGRect box = CGRectMake(c.x - d / 2.0, c.y - d / 2.0, d, d);
        if (icon) {
            CGContextSaveGState(ctx);
            UIBezierPath *clip = [UIBezierPath bezierPathWithOvalInRect:box];
            [clip addClip];
            [icon drawInRect:box blendMode:kCGBlendModeNormal alpha:a];
            CGContextRestoreGState(ctx);
        } else {
            UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:d * 0.24];
            [[UIColor.whiteColor colorWithAlphaComponent:0.18 * a] setFill];
            [tile fill];
        }
    }
}

@end

#pragma mark - 菜单本体

@implementation SLFanMenu {
    UIWindow *_window;
    UIView *_stage;          // v0.1.122：逻辑画布容器（真横屏时整体旋转 ±90°）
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
    CFTimeInterval _shownAt;
    CFTimeInterval _lastFrame;
    // v0.1.88：入场拆成「线性进度」，绘制时再取半径曲线与缩放曲线（Free: RadialEntryMotion.sample）
    CGFloat _linear;             // 线性入场/退场进度 0..1
    CGFloat _retractFrom;        // 收起起播进度（跳过入场末段平尾）
    CGFloat _progress;           // 半径径向进度（可略超 1 做回弹）
    CGFloat _iconScale;          // 图标缩放 0.9 → 1（带回弹过冲）
    // v0.1.88：手指形变（拉伸 + Dock 隆起）
    CGPoint _finger;             // 原始手指位置
    CGPoint _dock;               // 弹簧平滑后的手指位置
    CGPoint _dockVel;            // 弹簧速度（pt/s）
    BOOL _fingerActive;
    // v0.1.88：逐格选中环（Free: itemRings 各自 200ms 过渡）
    NSMutableArray<NSNumber *> *_rings;
    NSMutableArray<NSNumber *> *_ringFrom;
    NSMutableArray<NSNumber *> *_ringTarget;
    CFTimeInterval _ringStart;
    NSInteger _selectedIndex;
    CGPoint _lastSlotCenter;       // v0.1.127：最近选中格心（逻辑屏坐标）
    CGFloat _lastSlotDiameter;     // v0.1.128：选中圆形图标绘制直径（逻辑屏 pt）
    BOOL _hasLastSlotCenter;
    NSUInteger _generation;
    CADisplayLink *_link;
    UITapGestureRecognizer *_tap;
    NSTimer *_idleGuardTimer;    // v0.1.191：无交互兜底——松手事件被系统吞掉时菜单会挂驻，5s 自动收起
    CFTimeInterval _lastInteraction;   // v0.1.192：最近一次触摸交互时刻（看门狗交互感知用）
    // v0.1.129：选中图标交接动画（提交松手后图标压感回弹 + 留驻 + 光环破壳）
    BOOL _handoffArmed;         // captureSelectedIcon 置位，retract 消费
    BOOL _handoffActive;        // 当前正在播交接动画
    NSInteger _handoffIndex;
    CFTimeInterval _handoffStart;
    CGPoint _handoffCenter;
    CGFloat _handoffDiameter;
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
- (CGPoint)lastSlotCenter { return _lastSlotCenter; }
- (CGFloat)lastSlotDiameter { return _lastSlotDiameter; }
- (BOOL)hasLastSlotCenter { return _hasLastSlotCenter; }

- (void)captureSelectedIcon {
    if (!_view || _selectedIndex < 0 || _selectedIndex >= (NSInteger)_items.count) return;
    if ([_items[_selectedIndex][@"kind"] isEqualToString:@"more"]) return;   // 「更多」不是圆形图标
    SLRadialPose pose = [_view poseForIndex:_selectedIndex];
    if (pose.diameter < 4.0) return;
    _lastSlotCenter = pose.center;
    _lastSlotDiameter = pose.diameter;
    _hasLastSlotCenter = YES;
    // v0.1.129：顺带备好图标交接动画（圆心/直径与浮窗弹出同源）
    _handoffArmed = YES;
    _handoffIndex = _selectedIndex;
    _handoffCenter = pose.center;
    _handoffDiameter = pose.diameter;
    SLLog(@"[radial] 选中图标几何 心=(%.0f,%.0f) 直径=%.0f", pose.center.x, pose.center.y, pose.diameter);
}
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
    // v0.1.88：按线性入场进度判（Free: 时间预算走到 60% 就放行），不再拿半径曲线值凑
    return _linear >= SLRadialSettleFraction;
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
    CGRect winFrame = scene ? scene.coordinateSpace.bounds : (CGRect){ CGPointZero, SLDisplayPortraitSize() };
    if (scene) _window = [[UIWindow alloc] initWithWindowScene:scene];
    else _window = [[UIWindow alloc] initWithFrame:winFrame];
    _window.frame = winFrame;
    _window.windowLevel = UIWindowLevelStatusBar + 3.0;
    _window.backgroundColor = [UIColor clearColor];
    _window.userInteractionEnabled = NO;
    // v0.1.122：所有菜单图层放进逻辑画布容器（bounds = 逻辑屏尺寸），真横屏时整体旋转 ±90°
    _stage = [[UIView alloc] initWithFrame:(CGRect){ CGPointZero, size }];
    _stage.backgroundColor = [UIColor clearColor];
    _stage.userInteractionEnabled = NO;
    [_window addSubview:_stage];
    SLApplyDisplayLogicalOrientation(_stage, _window.bounds.size);

    NSInteger level = SLRadialBackdropLevel();
    if (level != 0) {
        if (level < 0) {
            _dimView = [[UIView alloc] initWithFrame:_stage.bounds];
            _dimView.backgroundColor = [UIColor blackColor];
            _dimView.userInteractionEnabled = NO;
            [_stage addSubview:_dimView];
        } else {
            _blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
            _blurView.frame = _stage.bounds;
            _blurView.userInteractionEnabled = NO;
            [_stage addSubview:_blurView];
            _dimView = [[UIView alloc] initWithFrame:_stage.bounds];
            _dimView.backgroundColor = [UIColor blackColor];
            _dimView.userInteractionEnabled = NO;
            [_stage addSubview:_dimView];
        }
    }
    _view = [[SLFanMenuView alloc] initWithFrame:_stage.bounds];
    _view.backgroundColor = [UIColor clearColor];
    _view.userInteractionEnabled = NO;
    _view.items = _items;
    _view.layout = _layout;
    _view.radialProgress = 0.0;
    _view.iconScale = 0.9;                 // Free: 起步 0.9 倍，末端回弹到 1
    _view.rings = _rings;
    _view.fingerActive = NO;
    [_stage addSubview:_view];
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
    // v0.1.122：真横屏时按逻辑屏（844×390）做菜单几何，窗口内容器整体旋转
    CGSize size = SLDisplayLogicalSize();
    _layout = SLRadialMakeLayout(size, left, (NSInteger)_items.count);
    _showing = YES;
    _retracting = NO;
    _heldOpen = NO;
    _linear = 0.0;
    _retractFrom = 1.0;
    _progress = 0.0;
    _iconScale = 0.9;
    _selectedIndex = -1;
    _hasLastSlotCenter = NO;   // v0.1.127：新一次手势重新记录选中格心
    _lastSlotDiameter = 0.0;   // v0.1.128
    _handoffArmed = NO;        // v0.1.129
    _handoffActive = NO;
    // 手指形变：起点就是按下点，弹簧从静止起步
    _finger = point;
    _dock = point;
    _dockVel = CGPointZero;
    _fingerActive = YES;
    _rings = [NSMutableArray array];
    _ringFrom = [NSMutableArray array];
    _ringTarget = [NSMutableArray array];
    for (NSUInteger i = 0; i < _items.count; i++) {
        [_rings addObject:@0.0];
        [_ringFrom addObject:@0.0];
        [_ringTarget addObject:@0.0];
    }
    [self ensureWindow:left size:size];
    _showStart = CACurrentMediaTime();
    _shownAt = _showStart;
    _lastFrame = _showStart;
    _ringStart = _showStart;
    [self startLink];
    [self applyBackdropForProgress:0.0];
    SLLog(@"[radial] 展开 角=%@ 半径=%.0fpt 图标=%.0fpt 命中=%.0fpt 项=%lu 位置=%.0f/%.0f 目标=%.0f%% 时长=%.0fms 遮罩=%ld 保持=%d 隐藏更多=%d",
          left ? @"左下" : @"右下", _layout.radius, _layout.iconDiameter, _layout.enterRadius,
          (unsigned long)_items.count, _layout.pivot.x, _layout.pivot.y,
          SLRadialRadiusPercent(), SLRadialExpandMs(), (long)SLRadialBackdropLevel(),
          SLRadialKeepOpen(), SLRadialHideMore());
    [self updateWithPoint:point];
    [self armIdleGuard];   // v0.1.191：展开即武装无交互兜底
}

- (void)holdOpenClearingSelection {
    if (!_showing) return;
    [self cancelIdleGuard];   // v0.1.191：保持挂起是「等点选」语义，不受无交互兜底影响
    _lastInteraction = CACurrentMediaTime();   // v0.1.192：挂起瞬间也算交互
    _heldOpen = YES;
    _selectedIndex = -1;
    [self applySelectionRingsToIndex:-1];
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
    _lastInteraction = CACurrentMediaTime();   // v0.1.192：点选也算交互心跳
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
        [self captureSelectedIcon];
        if (_handoffArmed) {   // v0.1.129：点选 App 也走收回+图标交接；「更多」仍立即收起弹窗
            [self retract];
        } else {
            [self dismissNow];
        }
        if (self.commitHandler) self.commitHandler(bid, isMore);
    } else {
        SLLog(@"[radial] 点空白 ⇒ 关闭");
        [self dismissNow];
    }
}

- (void)retract {
    if (!_showing) return;
    if (_retracting) return;
    [self cancelIdleGuard];   // v0.1.191：正常收起 ⇒ 撤兜底
    _retracting = YES;
    _heldOpen = NO;
    _retractStart = CACurrentMediaTime();
    // v0.1.88：跳过入场曲线末段的平尾（Free: RETRACT_START_PROGRESS = 0.88）——
    // 从 1.0 起收时前一两百毫秒图标几乎不动，看起来像卡了一下才收。
    _retractFrom = (_linear > SLRadialRetractStart) ? SLRadialRetractStart : _linear;
    if (_retractFrom < 0.0) _retractFrom = 0.0;
    if (_tap && _tap.view) [_tap.view removeGestureRecognizer:_tap];
    _window.userInteractionEnabled = NO;
    _view.userInteractionEnabled = NO;
    // v0.1.129：选中 App 提交 ⇒ 同时开播图标交接动画（其余图标照常收回，选中图标留驻回弹 + 光环扩散）
    if (_handoffArmed && _handoffIndex >= 0 && _handoffIndex < (NSInteger)_items.count &&
        ![_items[_handoffIndex][@"kind"] isEqualToString:@"more"] && _handoffDiameter > 4.0) {
        _handoffArmed = NO;
        _handoffActive = YES;
        _handoffStart = _retractStart;
        _view.handoffIndex = _handoffIndex;
        _view.handoffCenter = _handoffCenter;
        _view.handoffDiameter = _handoffDiameter;
        _view.handoffT = 0.0;
        _view.handoffActive = YES;
        SLLog(@"[radial] 图标交接动画 圆心=(%.0f,%.0f) 直径=%.0f 收回=%.0fms",
              _handoffCenter.x, _handoffCenter.y, _handoffDiameter, SLRadialRetractMs());
    } else {
        _handoffArmed = NO;
    }
    [self startLink];
}

- (void)dismissNow {
    [self cancelIdleGuard];   // v0.1.191：正常关闭 ⇒ 撤兜底
    _generation++;
    _showing = NO;
    _retracting = NO;
    _heldOpen = NO;
    _selectedIndex = -1;
    _linear = 0.0;
    _progress = 0.0;
    _iconScale = 0.9;
    _handoffArmed = NO;
    _handoffActive = NO;
    _handoffIndex = -1;
    if (_view) _view.handoffActive = NO;
    _rings = nil;
    _ringFrom = nil;
    _ringTarget = nil;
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

/// 逐格选中环：目标改变的格从当前值按选中曲线过渡到新目标（Free: CornerRadialSelectionRings，200ms）
- (void)applySelectionRingsToIndex:(NSInteger)index {
    if (_rings.count == 0) return;
    for (NSInteger i = 0; i < (NSInteger)_rings.count; i++) {
        CGFloat cur = [_rings[i] doubleValue];
        _ringFrom[i] = @(cur);
        _ringTarget[i] = @((i == index) ? 1.0 : 0.0);
    }
    _ringStart = CACurrentMediaTime();
    [self startLink];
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

#pragma mark - v0.1.191 无交互兜底

/// 展开或手指移动时（重新）武装 5s 兜底计时器：若松手事件被系统吞掉（finish 没执行），
/// 菜单会一直挂驻在屏幕上 ⇒ 到点强制收起。跟手期间每次移动都会重置，不会误伤正常手势。
- (void)armIdleGuard {
    _lastInteraction = CACurrentMediaTime();   // v0.1.192：展开/跟手移动都经过这里 ⇒ 即交互心跳
    [_idleGuardTimer invalidate];
    _idleGuardTimer = [NSTimer timerWithTimeInterval:5.0 target:self selector:@selector(idleGuardFired) userInfo:nil repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:_idleGuardTimer forMode:NSRunLoopCommonModes];
}

- (void)cancelIdleGuard {
    [_idleGuardTimer invalidate];
    _idleGuardTimer = nil;
}

- (void)idleGuardFired {
    _idleGuardTimer = nil;
    if (!_showing || _retracting) return;
    SLLog(@"[radial] 兜底 无交互超时 ⇒ 强制收起扇形（松手事件可能被系统吞掉）");
    [self retract];
}

/// v0.1.192：看门狗用——距最近一次触摸交互的秒数
- (CFTimeInterval)secondsSinceLastInteraction {
    if (_lastInteraction <= 0.0) return CGFLOAT_MAX;
    return CACurrentMediaTime() - _lastInteraction;
}

- (void)tick {
    if (!_showing || !_view) {
        [self stopLink];
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat dt = now - _lastFrame;
    if (dt < 0.0) dt = 0.0;
    if (dt > 0.1) dt = 0.1;
    _lastFrame = now;
    BOOL needsFrame = NO;

    if (_retracting) {
        // 收起：把线性进度按「收回时长」线性退回 0，绘制再套入场曲线 ⇒ 沿各自轨迹缩回底角
        // （Free: CornerRadialRetractAnimation，LinearEasing）
        CGFloat dur = SLRadialRetractMs() / 1000.0;
        CGFloat t = dur > 0.0 ? (CGFloat)((now - _retractStart) / dur) : 1.0;
        if (t >= 1.0) {
            // v0.1.129：图标交接未播完（光环最多 0.30s）就再留一会儿，避免半截截断
            if (_handoffActive && (now - _handoffStart) < 0.32) {
                _linear = 0.0;
            } else {
                [self dismissNow];
                return;
            }
        } else {
            _linear = _retractFrom * (1.0 - MIN(1.0, MAX(0.0, t)));
        }
        needsFrame = YES;
    } else {
        // 入场：线性推进（Free 是 380ms 线性 tween，曲线交给绘制时采）
        CGFloat dur = SLRadialExpandMs() / 1000.0;
        CGFloat t = dur > 0.0 ? (CGFloat)((now - _showStart) / dur) : 1.0;
        _linear = (t >= 1.0) ? 1.0 : MIN(1.0, MAX(0.0, t));
        if (t < 1.0) needsFrame = YES;
    }
    CGFloat clamped = MIN(1.0, MAX(0.0, _linear));
    _progress = SLEaseExpand(clamped);                    // 半径展开进度（末段可越过 1 再落回）
    _iconScale = 0.9 + 0.1 * SLEaseSpring(clamped);       // 图标 0.9 → 1（带回弹过冲）

    // Dock 隆起圆心：弹簧追手指（Free: spring(dampingRatio 0.55, stiffness 520)），
    // 阻尼比小于 1 ⇒ 指针扫过时图标先过冲再回落。
    if (_fingerActive) {
        const CGFloat k = SLRadialDockStiffness;
        const CGFloat c = 2.0 * SLRadialDockDamping * sqrt(SLRadialDockStiffness);
        NSInteger steps = (NSInteger)ceil(dt * 240.0);
        if (steps < 1) steps = 1;
        if (steps > 12) steps = 12;
        CGFloat h = dt / (CGFloat)steps;
        for (NSInteger s = 0; s < steps; s++) {
            CGFloat ax = -k * (_dock.x - _finger.x) - c * _dockVel.x;
            CGFloat ay = -k * (_dock.y - _finger.y) - c * _dockVel.y;
            _dockVel.x += ax * h;
            _dockVel.y += ay * h;
            _dock.x += _dockVel.x * h;
            _dock.y += _dockVel.y * h;
        }
        if (fabs(_dock.x - _finger.x) > 0.05 || fabs(_dock.y - _finger.y) > 0.05 ||
            fabs(_dockVel.x) > 0.5 || fabs(_dockVel.y) > 0.5) needsFrame = YES;
    }

    // 逐格选中环（200ms，按选中曲线）
    if (_rings.count > 0) {
        CGFloat rt = (CGFloat)((now - _ringStart) / SLRadialSelectSec);
        CGFloat e = SLEaseSelect(MIN(1.0, MAX(0.0, rt)));
        for (NSInteger i = 0; i < (NSInteger)_rings.count; i++) {
            CGFloat from = [_ringFrom[i] doubleValue];
            CGFloat target = [_ringTarget[i] doubleValue];
            _rings[i] = @(from + (target - from) * e);
            if (rt < 1.0 && fabs(target - from) > 0.001) needsFrame = YES;
        }
    }

    // 流光相位（启用特效且有一格亮着时一直转）
    BOOL shimmerActive = NO;
    if (SLRadialShimmerEnabled()) {
        for (NSNumber *r in _rings) {
            if (r.doubleValue > 0.01) { shimmerActive = YES; break; }
        }
    }
    if (shimmerActive) {
        NSInteger speed = SLShimmerValue(SLShimmerSpeed);
        _view.shimmerAngle = fmod(now * (double)speed, 360.0);
        needsFrame = YES;
    }

    _view.radialProgress = _progress;
    _view.iconScale = _iconScale;
    _view.finger = _finger;
    _view.dock = _dock;
    _view.fingerActive = _fingerActive;
    // v0.1.129：图标交接时间轴（0~0.32s）
    if (_handoffActive) {
        CGFloat ht = (CGFloat)(now - _handoffStart);
        _view.handoffT = ht;
        _view.handoffActive = (ht < 0.32) && _retracting;
        if (ht >= 0.34) _handoffActive = NO;
        else needsFrame = YES;
    } else {
        _view.handoffActive = NO;
    }
    [self applyBackdropForProgress:_linear];     // Free 取线性入场进度（曲线内部自己平滑）
    [_view setNeedsDisplay];

    // 全部收敛且没有流光在转 ⇒ 不再占用渲染循环（保持挂起时长期留着也不耗电）
    if (!needsFrame && !shimmerActive && !_retracting) [self stopLink];
}

#pragma mark - 命中（Free: RadialGeometry.selection）

- (NSInteger)selectionForPoint:(CGPoint)p grow:(CGFloat)progress {
    if (_layout.radius <= 0.0 || _layout.count <= 0) return -1;
    CGFloat grow = MIN(1.0, MAX(0.0, progress));
    if (grow <= 0.0) return -1;
    // v0.1.88：保持圈（Free 的 keepsPrevious，keepRadius 由 0 改成命中范围的 0.5）——
    // 手里还按着的那一格附近不换不丢，消掉真机日志里「滑选 ⇄ 滑出扇区」的高频抖动。
    if (_selectedIndex >= 0 && _selectedIndex < _layout.count) {
        CGPoint prevCell = SLRadialCellCenter(_layout, _selectedIndex);
        CGPoint prevDrawn = CGPointMake(_layout.pivot.x + (prevCell.x - _layout.pivot.x) * grow,
                                        _layout.pivot.y + (prevCell.y - _layout.pivot.y) * grow);
        CGFloat keepR = _layout.enterRadius * SLRadialKeepRangeFrac * grow;
        if (hypot(p.x - prevDrawn.x, p.y - prevDrawn.y) <= keepR) return _selectedIndex;
    }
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
    // v0.1.88：手指位置驱动拉伸与 Dock 隆起（Free: updateGesture 里同步写 fingerX/Y）
    _finger = point;
    _fingerActive = YES;
    [self armIdleGuard];   // v0.1.191：跟手移动不断重置兜底计时
    [self startLink];
    NSInteger idx = [self selectionForPoint:point grow:_progress];
    if (idx == _selectedIndex) {
        [_view setNeedsDisplay];
        return;
    }
    _selectedIndex = idx;
    if (idx >= 0 && idx < _layout.count) {
        // v0.1.127：逻辑屏坐标，开窗从这里弹出；v0.1.128：补上静止态外顶位置与圆形图标直径
        CGPoint c = SLRadialCellCenter(_layout, idx);
        CGPoint iv = CGPointMake(c.x - _layout.pivot.x, c.y - _layout.pivot.y);
        CGFloat len = hypot(iv.x, iv.y);
        CGFloat push = _layout.iconDiameter * SLShimmerValue(SLShimmerSelectPush) / 100.0;
        if (len > 0.5) {
            c.x += iv.x / len * push;
            c.y += iv.y / len * push;
        }
        _lastSlotCenter = c;
        _lastSlotDiameter = _layout.iconDiameter * (1.0 + SLShimmerValue(SLShimmerSelectScale) / 100.0);
        _hasLastSlotCenter = YES;
    }
    [self applySelectionRingsToIndex:idx];
    if (idx >= 0) {
        BOOL isMore = [self selectedIsMore];
        SLSlSelectionFeedback();   // v0.1.118：滑选 App 时轻震（PullOver-X selectionChanged）
        SLLog(@"[radial] 滑选 %@ (%@) 槽=%ld", isMore ? @"更多" : (_items[idx][@"name"] ?: @"?"),
              [self selectedBundleId] ?: @"更多", (long)idx);
    } else {
        SLLog(@"[radial] 滑出扇区 ⇒ 取消高亮");
    }
    [_view setNeedsDisplay];
}

@end
