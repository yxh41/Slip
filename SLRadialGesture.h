#import <UIKit/UIKit.h>

/// v0.1.87：照抄 Hoerire/Free 的 `gesture/Gesture.kt`（CornerGestureEngine + CornerTriggerRegion）。
///
/// 状态机与 Free 一一对应：
///   Idle → Armed（按下落在角区四分之一圆内，只记住起点/角侧，**不接管输入**）
///        → Revealing（「斜向」拉出达到阈值：inward ≥ 10pt、upward ≥ 3pt、upward ∈ [0.18, 5]×inward）
///        → Selecting → Committing / Cancelling
/// 纯垂直上滑（回桌面）与几乎水平的内向拖动（进度条/横滑列表）都不接管，交还系统。
@interface SLRadialGestureRecognizer : UIGestureRecognizer

/// 本次手势所属角（Began 之后有效）：YES = 左下角
@property (nonatomic, assign, readonly) BOOL leftCorner;
/// 这次角手势的按下点（触发层的坐标）
@property (nonatomic, assign, readonly) CGPoint downPoint;
/// 是否已被本次手势接管（Began..Ended 之间为 YES）
@property (nonatomic, assign, readonly) BOOL claimed;

/// 角区命中判定（对齐 Free 的 CornerTriggerRegion.detectSide）：圆心取**屏幕直角**，
/// 半径取设置项「触发范围」（默认 84pt）；左右侧各自受「触发位置」开关约束。
BOOL SLRadialHitCorner(CGPoint p, CGSize size, BOOL *outLeft);

@end
