#import "SLRadialPreview.h"
#import "SLRadial.h"
#import "SLConfig.h"
#import "SLFanMenu.h"
#import <math.h>
#import <string.h>

/// v0.1.89：底角手势「识别范围」可视化。
/// 画的东西与真实手势/菜单同一套数值：触发范围四分之一圆（蓝）、命中环带（橙，菜单半径 ± 命中范围）、
/// 菜单终态图标落位（圆的直径 = 真实图标直径）。视图只读设置，滑条一改就 refresh 重画。
/// v0.1.90：同一套画法再给「真实屏幕角落叠加层」用（整屏 1:1、不压暗、两侧按设置一起画）。
@implementation SLRadialRangePreviewView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
        self.opaque = NO;
        self.userInteractionEnabled = YES;
        self.dimBackdrop = YES;
        self.drawEnabledSides = NO;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                             action:@selector(handleTap)];
        [self addGestureRecognizer:tap];
    }
    return self;
}

- (void)handleTap {
    if (self.tapHandler) self.tapHandler();
}

- (void)refresh {
    [self setNeedsDisplay];
}

/// 当前生效的一侧（默认左；左被关掉就看右）
- (BOOL)previewLeft {
    return SLCornerLeftEnabled() || !SLCornerRightEnabled();
}

- (NSInteger)previewCountLeft:(BOOL)left {
    NSInteger pins = (NSInteger)SLRadialActivePins(left).count;
    NSInteger count = pins + (SLRadialHideMore() ? 0 : 1);
    if (count > SLRadialMaxSlots) count = SLRadialMaxSlots;
    if (count < 1) count = 1;
    return count;
}

/// 画某一个角落的整套范围：① 屏幕两条边；② 橙色命中环带；③ 蓝色触发区四分之一圆；④ 图标落位。
/// left=YES 画左下角（直角在视图左下）＝NO 画右下角。scale=1 即真实尺寸。
- (void)drawCornerLeft:(BOOL)left
                bounds:(CGRect)b
                screen:(CGSize)screen
                corner:(CGPoint)corner
                 scale:(CGFloat)scale
                   ctx:(CGContextRef)ctx {
    if (scale <= 0.01) return;
    NSInteger count = [self previewCountLeft:left];
    CGFloat menuR = 0.0, iconD = 0.0, px = 1.0;
    // 固定 8 格（= SLRadialMaxSlots），不用 extern const 作长度，避免退化成 VLA
    CGPoint centers[8];
    memset(centers, 0, sizeof(centers));
    SLRadialPreviewGeometry(left, count, screen, &menuR, &iconD, &px, centers, 8);

    CGFloat trigger = SLCornerTriggerRange();
    CGFloat hit = SLRadialHitRange();
    CGFloat dir = left ? 1.0 : -1.0;   // 水平方向：左角朝右铺，右角朝左铺

    UIColor *blue = [UIColor systemBlueColor];
    UIColor *orange = [UIColor systemOrangeColor];
    UIColor *edge = [UIColor labelColor];

    // ① 屏幕两条边（从直角往屏内延伸的 L 形）
    CGFloat edgeLenH = MIN(screen.width * scale, b.size.width * 2.0);
    CGFloat edgeLenV = MIN(screen.height * scale, b.size.height * 2.0);
    CGContextSaveGState(ctx);
    CGContextSetLineWidth(ctx, self.fullScreen ? 3.0 : 2.0);
    CGContextSetStrokeColorWithColor(ctx, [edge colorWithAlphaComponent:0.55].CGColor);
    CGContextMoveToPoint(ctx, corner.x, corner.y);
    CGContextAddLineToPoint(ctx, corner.x + dir * edgeLenH, corner.y);
    CGContextMoveToPoint(ctx, corner.x, corner.y);
    CGContextAddLineToPoint(ctx, corner.x, corner.y - edgeLenV);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);

    // ② 命中环带：菜单半径 ± 命中范围（橙色淡填充 + 内外沿虚线）
    CGFloat rOut = (menuR + hit) * scale;
    CGFloat rIn = MAX(0.0, menuR - hit) * scale;
    CGFloat a0 = left ? -M_PI / 2.0 : -M_PI;      // 上
    CGFloat a1 = left ? 0.0 : -M_PI / 2.0;        // 该角朝屏内的水平方向
    if (rOut > 1.0) {
        UIGraphicsPushContext(ctx);
        UIBezierPath *band = [UIBezierPath bezierPathWithArcCenter:corner radius:rOut
                                                          startAngle:a0 endAngle:a1 clockwise:YES];
        [band addArcWithCenter:corner radius:rIn startAngle:a1 endAngle:a0 clockwise:NO];
        [band closePath];
        [[orange colorWithAlphaComponent:0.14] setFill];
        [band fill];
        // 内外沿（虚线）
        for (NSNumber *rr in @[ @(rOut), @(rIn) ]) {
            if (rr.doubleValue <= 0.5) continue;
            UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:corner radius:rr.doubleValue
                                                             startAngle:a0 endAngle:a1 clockwise:YES];
            CGFloat dash[2] = { 4.0, 4.0 };
            [arc setLineDash:dash count:2 phase:0.0];
            arc.lineWidth = 1.0;
            [[orange colorWithAlphaComponent:0.85] setStroke];
            [arc stroke];
        }
        UIGraphicsPopContext();
    }

    // ③ 触发区：以屏幕直角为圆心的四分之一圆（蓝色淡填充 + 描边）
    CGFloat rT = trigger * scale;
    if (rT > 1.0) {
        UIGraphicsPushContext(ctx);
        UIBezierPath *zone = [UIBezierPath bezierPathWithArcCenter:corner radius:rT
                                                          startAngle:a0 endAngle:a1 clockwise:YES];
        [zone addLineToPoint:corner];
        [zone closePath];
        [[blue colorWithAlphaComponent:0.18] setFill];
        [zone fill];
        UIBezierPath *zoneEdge = [UIBezierPath bezierPathWithArcCenter:corner radius:rT
                                                              startAngle:a0 endAngle:a1 clockwise:YES];
        zoneEdge.lineWidth = self.fullScreen ? 2.5 : 1.6;
        [[blue colorWithAlphaComponent:0.9] setStroke];
        [zoneEdge stroke];
        UIGraphicsPopContext();
    }

    // ④ 菜单终态落位：每格按真实图标直径画圆（「更多」画三点）
    CGPoint pivot = CGPointMake(left ? 0.0 : screen.width, screen.height);
    for (NSInteger i = 0; i < count; i++) {
        CGPoint rel = CGPointMake((centers[i].x - pivot.x) * scale, (centers[i].y - pivot.y) * scale);
        CGPoint c = CGPointMake(corner.x + rel.x, corner.y + rel.y);
        CGFloat d = MAX(6.0, iconD * scale);
        CGRect box = CGRectMake(c.x - d / 2.0, c.y - d / 2.0, d, d);
        BOOL isMore = (!SLRadialHideMore()) && (i == count - 1);
        UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:box];
        [[UIColor tertiarySystemFillColor] setFill];
        [circle fill];
        circle.lineWidth = 1.0;
        [[[UIColor labelColor] colorWithAlphaComponent:0.35] setStroke];
        [circle stroke];
        if (isMore) {
            CGFloat dotR = MAX(0.8, d * 1.75 / 24.0 * 0.6);
            CGFloat spacing = d * 7.125 / 24.0 * 0.6;
            [[UIColor labelColor] setFill];
            for (NSInteger off = -1; off <= 1; off++) {
                CGRect dr = CGRectMake(c.x + off * spacing - dotR, c.y - dotR, dotR * 2.0, dotR * 2.0);
                [[UIBezierPath bezierPathWithOvalInRect:dr] fill];
            }
        }
    }
}

- (void)drawRect:(CGRect)rect {
    CGRect b = self.bounds;
    if (b.size.width < 20.0 || b.size.height < 20.0) return;

    // v0.1.122：全屏叠加层已旋转到逻辑画布，用自身 bounds（逻辑屏 844×390）；设置页内预览仍用竖屏屏尺寸
    CGSize screen = self.fullScreen ? self.bounds.size : [UIScreen mainScreen].bounds.size;
    if (screen.width < 1.0 || screen.height < 1.0) return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;

    if (self.fullScreen) {
        // 整屏模式：暗底可选（真实角落叠加层不压暗，直接压在设置页上）
        if (self.dimBackdrop) {
            [[UIColor colorWithWhite:0.0 alpha:0.62] setFill];
            UIRectFill(b);
        }
    } else {
        UIBezierPath *card = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(b, 0.5, 0.5)
                                                           cornerRadius:12.0];
        [[UIColor secondarySystemBackgroundColor] setFill];
        [card fill];
    }

    if (!self.fullScreen) {
        // ── 设置页表头缩略示意图：单侧、等比缩放到盒子里，右侧写字 ──
        BOOL left = [self previewLeft];
        NSInteger count = [self previewCountLeft:left];
        CGFloat menuR = 0.0, iconD = 0.0, px = 1.0;
        CGPoint centers[8];
        memset(centers, 0, sizeof(centers));
        SLRadialPreviewGeometry(left, count, screen, &menuR, &iconD, &px, centers, 8);
        CGFloat trigger = SLCornerTriggerRange();
        CGFloat hit = SLRadialHitRange();
        // 从屏幕直角量起需要的最大半径：触发圆 与 命中环带外沿 取大
        CGFloat need = MAX(MAX(trigger, menuR + hit), 40.0);
        CGFloat textW = MIN(158.0, b.size.width * 0.46);
        CGFloat box = MIN(b.size.width - textW - 20.0, b.size.height - 12.0);
        box = MAX(box, 64.0);
        CGFloat scale = box / need;
        CGPoint corner = left ? CGPointMake(12.0, b.size.height - 8.0)
                              : CGPointMake(12.0 + box, b.size.height - 8.0);
        [self drawCornerLeft:left bounds:b screen:screen corner:corner scale:scale ctx:ctx];

        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.lineBreakMode = NSLineBreakByTruncatingTail;
        UIFont *f1 = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightMedium];
        UIFont *f2 = [UIFont systemFontOfSize:10.0];
        UIColor *blue = [UIColor systemBlueColor];
        UIColor *orange = [UIColor systemOrangeColor];
        UIColor *cText = [UIColor labelColor];
        UIColor *cDim = [UIColor secondaryLabelColor];
        NSString *l1 = [NSString stringWithFormat:@"触发范围 %.0fpt", trigger];
        NSString *l2 = [NSString stringWithFormat:@"命中范围 %.0fpt", hit];
        NSString *l3 = [NSString stringWithFormat:@"菜单半径 %.0fpt · 图标 %.0fpt", menuR, iconD];
        CGFloat tx = b.size.width - textW - 4.0;
        CGFloat tw = b.size.width - tx - 10.0;
        CGFloat ty = 14.0;
        [l1 drawInRect:CGRectMake(tx, ty, tw, 16.0)
        withAttributes:@{ NSFontAttributeName: f1, NSForegroundColorAttributeName: blue,
                          NSParagraphStyleAttributeName: ps }];
        [@"角区四分之一圆" drawInRect:CGRectMake(tx, ty + 17.0, tw, 14.0)
                        withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cDim,
                                          NSParagraphStyleAttributeName: ps }];
        [l2 drawInRect:CGRectMake(tx, ty + 38.0, tw, 16.0)
        withAttributes:@{ NSFontAttributeName: f1, NSForegroundColorAttributeName: orange,
                          NSParagraphStyleAttributeName: ps }];
        [@"半径 ± 该值即命中" drawInRect:CGRectMake(tx, ty + 55.0, tw, 14.0)
                           withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cDim,
                                             NSParagraphStyleAttributeName: ps }];
        [l3 drawInRect:CGRectMake(tx, ty + 78.0, tw, 16.0)
        withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cText,
                          NSParagraphStyleAttributeName: ps }];
        NSString *hint = [NSString stringWithFormat:@"缩放 %.0f%% · 点此全屏预览 ›", scale * 100.0];
        [hint drawInRect:CGRectMake(tx, CGRectGetHeight(b) - 26.0, tw, 16.0)
          withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cDim,
                            NSParagraphStyleAttributeName: ps }];
        return;
    }

    // ── 整屏 1:1 模式：按设置决定画一侧还是两侧（真实角落叠加层画两侧） ──
    BOOL sides[2];
    NSInteger ns = 0;
    if (self.drawEnabledSides) {
        if (SLCornerLeftEnabled()) sides[ns++] = YES;
        if (SLCornerRightEnabled()) sides[ns++] = NO;
        if (ns == 0) sides[ns++] = YES;
    } else {
        sides[ns++] = [self previewLeft];
    }
    for (NSInteger i = 0; i < ns; i++) {
        BOOL left = sides[i];
        CGPoint corner = left ? CGPointMake(0.0, b.size.height) : CGPointMake(b.size.width, b.size.height);
        [self drawCornerLeft:left bounds:b screen:screen corner:corner scale:1.0 ctx:ctx];
    }

    CGFloat trigger = SLCornerTriggerRange();
    CGFloat hit = SLRadialHitRange();
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    UIFont *f1 = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightMedium];
    UIFont *f2 = [UIFont systemFontOfSize:12.0];
    UIColor *blue = [UIColor systemBlueColor];
    UIColor *orange = [UIColor systemOrangeColor];
    UIColor *cText = [UIColor labelColor];
    UIColor *cDim = [UIColor secondaryLabelColor];

    if (!self.dimBackdrop) {
        // 真实角落叠加层：不写大标题，只在每个生效角落写一行「触发 / 命中」（带小底衬托）
        for (NSInteger i = 0; i < ns; i++) {
            BOOL left = sides[i];
            CGFloat menuR = 0.0, iconD = 0.0, px = 1.0;
            CGPoint centers[8];
            memset(centers, 0, sizeof(centers));
            SLRadialPreviewGeometry(left, [self previewCountLeft:left], screen, &menuR, &iconD, &px, centers, 8);
            NSString *lab = [NSString stringWithFormat:@"触发 %.0f · 命中 %.0f · 半径 %.0f", trigger, hit, menuR];
            NSMutableParagraphStyle *pl = [[NSMutableParagraphStyle alloc] init];
            pl.alignment = left ? NSTextAlignmentLeft : NSTextAlignmentRight;
            CGRect lr = left ? CGRectMake(14.0, b.size.height - 30.0, 230.0, 16.0)
                             : CGRectMake(b.size.width - 244.0, b.size.height - 30.0, 230.0, 16.0);
            UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(lr, -7.0, -4.0)
                                                           cornerRadius:8.0];
            [[UIColor colorWithWhite:0.0 alpha:0.58] setFill];
            [pill fill];
            [lab drawInRect:lr withAttributes:@{ NSFontAttributeName:
                                                     [UIFont monospacedDigitSystemFontOfSize:11.0
                                                                                        weight:UIFontWeightMedium],
                                                 NSForegroundColorAttributeName: [UIColor whiteColor],
                                                 NSParagraphStyleAttributeName: pl }];
        }
        return;
    }

    // 弹窗 1:1 预览：标题 + 汇总 + 图例
    CGFloat menuR = 0.0, iconD = 0.0, px = 1.0;
    CGPoint centers[8];
    memset(centers, 0, sizeof(centers));
    BOOL firstLeft = sides[0];
    SLRadialPreviewGeometry(firstLeft, [self previewCountLeft:firstLeft], screen, &menuR, &iconD, &px, centers, 8);
    NSString *l1 = [NSString stringWithFormat:@"触发范围 %.0fpt", trigger];
    NSString *l2 = [NSString stringWithFormat:@"命中范围 %.0fpt", hit];
    NSString *l3 = [NSString stringWithFormat:@"菜单半径 %.0fpt · 图标 %.0fpt", menuR, iconD];
    NSString *title = (ns >= 2) ? @"实际范围预览（1:1）· 左右两角 · 点任意处关闭"
                                : [NSString stringWithFormat:@"实际范围预览（1:1）· %@角 · 点任意处关闭",
                                   firstLeft ? @"左下" : @"右下"];
    [title drawInRect:CGRectMake(16.0, 56.0, b.size.width - 32.0, 22.0)
       withAttributes:@{ NSFontAttributeName: f1, NSForegroundColorAttributeName: cText,
                         NSParagraphStyleAttributeName: ps }];
    NSString *sub = [NSString stringWithFormat:@"%@ ｜ %@ ｜ %@", l1, l2, l3];
    [sub drawInRect:CGRectMake(16.0, 82.0, b.size.width - 32.0, 20.0)
     withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cDim,
                       NSParagraphStyleAttributeName: ps }];
    [[blue colorWithAlphaComponent:0.9] setFill];
    UIRectFill(CGRectMake(16.0, 110.0, 10.0, 10.0));
    [@"触发区（四分之一圆）" drawInRect:CGRectMake(32.0, 106.0, 200.0, 18.0)
                          withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cDim }];
    [[orange colorWithAlphaComponent:0.85] setFill];
    UIRectFill(CGRectMake(16.0, 130.0, 10.0, 10.0));
    [@"命中环带（半径 ± 命中范围）" drawInRect:CGRectMake(32.0, 126.0, 260.0, 18.0)
                                withAttributes:@{ NSFontAttributeName: f2, NSForegroundColorAttributeName: cDim }];
}

@end
