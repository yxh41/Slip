#import <UIKit/UIKit.h>

/// v0.1.87（照抄 Hoerire/Free 底角手势 / RadialOverlay + RadialGeometry + RadialIconGeometry）：
/// 扇形菜单对外接口。
@interface SLFanMenu : NSObject

+ (instancetype)shared;

/// 在屏菜单的「保持挂起」点选提交回调（bid=nil 表示「更多」）
@property (nonatomic, copy) void (^commitHandler)(NSString *bundleId, BOOL isMore);

/// 展开菜单（手势 Began）：left=左下角；point=当前手指位置（立刻做一次命中判定）
- (void)showLeftCorner:(BOOL)left atPoint:(CGPoint)point;
/// 手势移动 ⇒ 更新选中格（Free: RadialGeometry.selection，环带 + 最近格）
- (void)updateWithPoint:(CGPoint)point;

/// 当前选中格（-1 = 未命中）
@property (nonatomic, readonly) NSInteger selectedIndex;
@property (nonatomic, readonly) BOOL selectedIsMore;
@property (nonatomic, readonly) NSString *selectedBundleId;
/// 入场是否已放行（progress ≥ 0.6）；保持挂起时用来判断松手要不要提交
@property (nonatomic, readonly) BOOL entrySettled;
/// 菜单是否在屏幕上（含收回动画中）
@property (nonatomic, readonly) BOOL isShowing;
/// v0.1.192：距最近一次触摸交互（展开/跟手移动/点选）的秒数 —— 看门狗区分「正常长滑选」与「事件被吞挂死」用
@property (nonatomic, readonly) CFTimeInterval secondsSinceLastInteraction;
/// 展开/收回动画进度（诊断用）
@property (nonatomic, readonly) CGFloat progress;

/// v0.1.127：最近一次选中的格心（逻辑屏坐标）——浮窗从手势起点弹出动画用；has=NO 表示本次未选中过
@property (nonatomic, readonly) CGPoint lastSlotCenter;
/// v0.1.128：选中 App 圆形图标当前绘制直径（逻辑屏 pt；配合 lastSlotCenter 让浮窗从图标里弹出）
@property (nonatomic, readonly) CGFloat lastSlotDiameter;
@property (nonatomic, readonly) BOOL hasLastSlotCenter;

/// v0.1.128：提交前抓一份选中图标的实际绘制几何（圆心 + 直径），供开窗入场动画从图标里弹出
- (void)captureSelectedIcon;

/// 保留菜单在屏幕上等待点选（Free: RadialKeepOpen），并清掉当前选中格
- (void)holdOpenClearingSelection;
/// 收回菜单（带动画）
- (void)retract;
/// 立刻收起（无动画，兜底用）
- (void)dismissNow;

@end

/// v0.1.89：给设置页「识别范围」示意图用的几何快照——与真实菜单同一套算法（不另写一份），
/// 便于滑条拖动时实时重绘。outCenters 为屏幕坐标（左上原点），按 index 顺序填 count 个格心。
void SLRadialPreviewGeometry(BOOL left, NSInteger count, CGSize screen,
                             CGFloat *outRadius, CGFloat *outIconDiameter, CGFloat *outPx,
                             CGPoint *outCenters, NSInteger maxCenters);
