#import "SLRadialGesture.h"
#import "SLRadial.h"
#import "SLConfig.h"
#import <math.h>

/// Free: AdaptiveCornerGestureConfig —— 阈值取「系统 touchSlop 的倍数」与「固定 dp」的较大值。
/// iOS 没有公开 touchSlop，取固定 dp 下限（Android 常见 touchSlop ≈ 8dp，算出来正好等于这三个下限）。
static const CGFloat SLInwardThreshold = 14.0;    // max(touchSlop * 1.75, 14dp)
static const CGFloat SLUpwardThreshold = 4.0;     // max(touchSlop * 0.50, 4dp)
static const CGFloat SLReverseTolerance = 8.0;    // max(touchSlop, 8dp)

/// Free: CornerGestureEngine 常量
static const CGFloat SLBacktrackFactor = 3.0;     // 判定期间允许的反向余量倍数
static const CGFloat SLVerticalUpwardRatio = 3.0; // upward 超过 inward 的 3 倍 ⇒ 纯垂直上滑，不接管
static const CGFloat SLMinUpwardRatio = 0.25;     // upward 不足 inward 的 25% ⇒ 几乎水平，不接管

BOOL SLRadialHitCorner(CGPoint p, CGSize size, BOOL *outLeft) {
    if (size.width <= 0.0 || size.height <= 0.0) return NO;
    CGFloat radius = SLCornerTriggerRange();
    CGFloat fromBottom = size.height - p.y;
    // Free: if (fromBottom < 0f || fromBottom > radius) return null
    if (fromBottom < 0.0 || fromBottom > radius) return NO;
    if (SLCornerLeftEnabled() && p.x >= 0.0 && hypot(p.x, fromBottom) <= radius) {
        if (outLeft) *outLeft = YES;
        return YES;
    }
    CGFloat fromRight = size.width - p.x;
    if (SLCornerRightEnabled() && fromRight >= 0.0 && hypot(fromRight, fromBottom) <= radius) {
        if (outLeft) *outLeft = NO;
        return YES;
    }
    return NO;
}

/// Free: CornerGestureEngine.looksLikeCornerPull —— 只有「斜向」滑出才算角区手势。
static BOOL SLLooksLikeCornerPull(CGFloat inward, CGFloat upward) {
    if (inward < SLInwardThreshold) return NO;
    if (upward < SLUpwardThreshold) return NO;
    if (upward > inward * SLVerticalUpwardRatio) return NO;
    if (upward < inward * SLMinUpwardRatio) return NO;
    return YES;
}

@implementation SLRadialGestureRecognizer {
    UITouch *_tracked;      // 只跟随发起手势的那根手指（多指误触的其余手指一律忽略）
    CGPoint _down;          // 按下点
    BOOL _left;             // 所属角
    BOOL _claimed;          // 是否已经接管（对应 Free 的 isClaimed）
}

- (instancetype)initWithTarget:(id)target action:(SEL)action {
    self = [super initWithTarget:target action:action];
    if (self) {
        // 接管那一刻起取消送往视图的触摸（等价于 Free 抢流），判定期间不阻挡任何输入。
        self.cancelsTouchesInView = YES;
        self.delaysTouchesBegan = NO;
        self.delaysTouchesEnded = NO;
    }
    return self;
}

- (BOOL)leftCorner { return _left; }
- (CGPoint)downPoint { return _down; }
- (BOOL)claimed { return _claimed; }

- (void)reset {
    [super reset];
    _tracked = nil;
    _claimed = NO;
}

- (CGPoint)locationInView:(UIView *)view {
    if (_tracked) return [_tracked locationInView:view];
    return [super locationInView:view];
}

#pragma mark - 触摸

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    if (_tracked) return;                                   // 多指：只认第一根
    UITouch *t = touches.anyObject;
    UIView *host = self.view;
    if (!t || !host) return;
    CGPoint p = [t locationInView:host];
    // 「启用交互」关闭 ⇒ 底角手势全部停用（配置保留）
    if (!SLRadialEnabled()) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    // 场景屏蔽（横屏 / 拉起键盘）：本次完全不参与
    if (SLCornerGesturePaused(NULL, NULL)) {
        SLLog(@"[arc] 场景屏蔽命中（横屏/键盘）⇒ 本次不接管");
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    BOOL left = NO;
    if (!SLRadialHitCorner(p, host.bounds.size, &left)) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    // Free: down() 只记住起点与角侧，仍处于 Armed ⇒ 触摸照常下发（PassThrough）
    _tracked = t;
    _down = p;
    _left = left;
    _claimed = NO;
    SLLog(@"[arc] 角区按下 (%.0f,%.0f) 角=%@ 触发范围=%.0fpt（未接管，等斜向拉出）",
          p.x, p.y, left ? @"左下" : @"右下", SLCornerTriggerRange());
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (!_tracked) return;
    if (![touches containsObject:_tracked]) return;          // 非跟踪手指：忽略，绝不取消主手势
    UIView *host = self.view;
    if (!host) return;
    CGPoint p = [_tracked locationInView:host];
    CGFloat inward = _left ? (p.x - _down.x) : (_down.x - p.x);
    CGFloat upward = _down.y - p.y;
    if (!_claimed) {
        // 判定期间反向余量（Free: reverseTolerance * BACKTRACK_FACTOR）以内不取消
        CGFloat slack = SLReverseTolerance * SLBacktrackFactor;
        if (inward < -slack || upward < -slack) {
            SLLog(@"[arc] 反向位移超余量 (inward=%.0f upward=%.0f) ⇒ 交还系统", inward, upward);
            _tracked = nil;
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        if (!SLLooksLikeCornerPull(inward, upward)) {
            // 仍可能是「斜向」拉出的前几帧：保持 Armed，继续观察，不接管
            return;
        }
        _claimed = YES;
        SLLog(@"[arc] 斜向拉出达标 inward=%.0f upward=%.0f ⇒ 接管", inward, upward);
        self.state = UIGestureRecognizerStateBegan;
        return;
    }
    self.state = UIGestureRecognizerStateChanged;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    if (!_tracked) {
        if (self.state == UIGestureRecognizerStatePossible) self.state = UIGestureRecognizerStateFailed;
        return;
    }
    if (![touches containsObject:_tracked]) return;          // 非跟踪手指抬起：忽略
    _tracked = nil;
    if (_claimed) {
        _claimed = NO;
        self.state = UIGestureRecognizerStateEnded;
    } else {
        self.state = UIGestureRecognizerStateFailed;         // 只按了一下 / 不是斜向拉出 ⇒ 原样交还
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    BOOL had = _claimed;
    _tracked = nil;
    _claimed = NO;
    self.state = had ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateFailed;
}

@end
