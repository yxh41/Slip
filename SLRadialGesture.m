#import "SLRadialGesture.h"
#import "SLRadial.h"
#import "SLConfig.h"
#import <math.h>

/// Free: AdaptiveCornerGestureConfig —— 阈值取「系统 touchSlop 的倍数」与「固定 dp」的较大值。
/// iOS 没有公开 touchSlop，取固定 dp 下限（Android 常见 touchSlop ≈ 8dp，算出来正好等于这三个下限）。
/// v0.1.88：真机日志里接管时 inward 只有 14~16pt（正卡在 14 阈值上），有的手指甚至拉不出来 ⇒
/// 阈值下调一档（10/3/8），仍远高于误触抖动（iOS 上单指抖动 ≤3pt）。
static const CGFloat SLInwardThreshold = 10.0;    // Free 14dp ⇒ v0.1.88 取 10pt
static const CGFloat SLUpwardThreshold = 3.0;     // Free 4dp ⇒ v0.1.88 取 3pt
static const CGFloat SLReverseTolerance = 8.0;    // max(touchSlop, 8dp)

/// Free: CornerGestureEngine 常量
static const CGFloat SLBacktrackFactor = 3.0;     // 判定期间允许的反向余量倍数
/// v0.1.88：Free 的 3.0 会拒掉「从角落往上拉得比较陡」的正常手势（日志 downward/inward ≈ 2.6 都快被拒），
/// 放宽到 5.0：仍挡住几乎纯垂直的系统上滑（inward < 1/5 upward），但斜着往上拉都能接管。
static const CGFloat SLVerticalUpwardRatio = 5.0;
/// v0.1.88：0.25 → 0.18，顺手接纳「几乎水平往里拉」的起手（底部角落没有进度条类冲突）。
static const CGFloat SLMinUpwardRatio = 0.18;

static BOOL sSLRadialSystemChannelActive = NO;

void SLRadialSetSystemChannelActive(BOOL active) { sSLRadialSystemChannelActive = active; }
BOOL SLRadialSystemChannelActive(void) { return sSLRadialSystemChannelActive; }

CGFloat SLRadialPullInwardThreshold(void) { return SLInwardThreshold; }
CGFloat SLRadialPullUpwardThreshold(void) { return SLUpwardThreshold; }
CGFloat SLRadialPullMinUpwardRatio(void) { return SLMinUpwardRatio; }
CGFloat SLRadialPullMaxUpwardRatio(void) { return SLVerticalUpwardRatio; }

/// 未达标的原因（nil = 达标）：判定与 Free 完全一致，只是把结论拆出来给日志用。
NSString *SLRadialPullBlockReasonText(CGFloat inward, CGFloat upward) {
    if (inward < SLInwardThreshold) return @"内拉不足";
    if (upward < SLUpwardThreshold) return @"上拉不足";
    if (upward > inward * SLVerticalUpwardRatio) return @"太陡（近似系统上滑）";
    if (upward < inward * SLMinUpwardRatio) return @"太平（近似横向拖动）";
    return nil;
}

/// Free: CornerGestureEngine.looksLikeCornerPull —— 只有「斜向」滑出才算角区手势。
BOOL SLRadialPullSatisfied(CGFloat inward, CGFloat upward) {
    return SLRadialPullBlockReasonText(inward, upward) == nil;
}

BOOL SLRadialHitCorner(CGPoint p, CGSize size, BOOL *outLeft) {
    if (size.width <= 0.0 || size.height <= 0.0) return NO;
    CGFloat radius = SLCornerTriggerRange();
    // v0.1.91：真机贴最底/最边起手时坐标可能略超出屏幕（y>height 或 x<0），
    // 旧逻辑 fromBottom<0 直接拒绝 ⇒ 必须离角落一点才拉得出来。这里先钳到屏幕内再判。
    CGFloat x = MAX(0.0, MIN(size.width, p.x));
    CGFloat y = MAX(0.0, MIN(size.height, p.y));
    CGFloat fromBottom = size.height - y;
    if (fromBottom > radius) return NO;
    if (SLCornerLeftEnabled() && hypot(x, fromBottom) <= radius) {
        if (outLeft) *outLeft = YES;
        return YES;
    }
    CGFloat fromRight = size.width - x;
    if (SLCornerRightEnabled() && hypot(fromRight, fromBottom) <= radius) {
        if (outLeft) *outLeft = NO;
        return YES;
    }
    return NO;
}

@implementation SLRadialGestureRecognizer {
    UITouch *_tracked;      // 只跟随发起手势的那根手指（多指误触的其余手指一律忽略）
    CGPoint _down;          // 按下点
    BOOL _left;             // 所属角
    BOOL _claimed;          // 是否已经接管（对应 Free 的 isClaimed）
    CGFloat _lastInward;    // 诊断：最后一次位移（松手/取消时打出来，真机才知道卡在哪一条）
    CGFloat _lastUpward;
    BOOL _loggedBlock;      // 同一次手势里「还没达标」的原因只打一条，避免刷屏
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
    _lastInward = 0.0;
    _lastUpward = 0.0;
    _loggedBlock = NO;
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
    _lastInward = 0.0;
    _lastUpward = 0.0;
    _loggedBlock = NO;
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
    _lastInward = inward;
    _lastUpward = upward;
    if (!_claimed) {
        // 判定期间反向余量（Free: reverseTolerance * BACKTRACK_FACTOR）以内不取消
        CGFloat slack = SLReverseTolerance * SLBacktrackFactor;
        if (inward < -slack || upward < -slack) {
            SLLog(@"[arc] 反向位移超余量 (inward=%.0f upward=%.0f) ⇒ 交还系统", inward, upward);
            _tracked = nil;
            self.state = UIGestureRecognizerStateFailed;
            return;
        }
        if (!SLRadialPullSatisfied(inward, upward)) {
            // 仍可能是「斜向」拉出的前几帧：保持 Armed，继续观察，不接管。
            // 位移已经明显（>24pt）还卡着 ⇒ 打一条原因，真机日志能直接看出是哪一条卡住。
            if (!_loggedBlock && (fabs(inward) > 24.0 || fabs(upward) > 24.0)) {
                _loggedBlock = YES;
                SLLog(@"[arc] 明显示意但未达标 inward=%.0f upward=%.0f ⇒ %@（阈值 %.0f/%.0f 比例 %.2f~%.2f）",
                      inward, upward, SLRadialPullBlockReasonText(inward, upward),
                      SLInwardThreshold, SLUpwardThreshold,
                      SLMinUpwardRatio, SLVerticalUpwardRatio);
            }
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
        // 诊断：按下后在角区里动过、但没达标就松手（下一版据此再调阈值）
        SLLog(@"[arc] 未达标就松手 inward=%.0f upward=%.0f ⇒ 原样交还", _lastInward, _lastUpward);
        self.state = UIGestureRecognizerStateFailed;         // 只按了一下 / 不是斜向拉出 ⇒ 原样交还
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    BOOL had = _claimed;
    _tracked = nil;
    _claimed = NO;
    if (had) {
        SLLog(@"[arc] 触摸被系统取消（已接管）inward=%.0f upward=%.0f", _lastInward, _lastUpward);
        self.state = UIGestureRecognizerStateCancelled;
    } else {
        SLLog(@"[arc] 触摸被系统取消（未接管）inward=%.0f upward=%.0f ⇒ 这次没拉出来", _lastInward, _lastUpward);
        self.state = UIGestureRecognizerStateFailed;
    }
}

@end
