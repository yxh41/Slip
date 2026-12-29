#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// v0.1.87（照抄 Hoerire/Free 的「底角手势」）：设置项、取值范围与默认值一并对齐 Free 的
/// ModulePreferences / RadialShimmer / RadialScreens，键名用 Slip 自己的扁平命名。

/// 底角应用最多固定几项（Free: MAX_PINNED_APPS = 7；菜单里另有常驻「更多」格 ⇒ 最多 8 格）
extern const NSInteger SLRadialMaxPins;
/// 菜单总槽位上限（固定项 + 更多）
extern const NSInteger SLRadialMaxSlots;

/// 「启用交互」：关闭后底角手势全部停用（配置保留）。默认开。
BOOL SLRadialEnabled(void);
/// 「保持挂起」：松手后菜单留在屏幕上等点选（点空白关闭）。默认关。
BOOL SLRadialKeepOpen(void);
/// 「隐藏更多」：圆盘里不再显示「更多」入口，只保留应用格。
BOOL SLRadialHideMore(void);

/// 「触发位置」：左右下角 / 仅左下角 / 仅右下角
BOOL SLCornerLeftEnabled(void);
BOOL SLCornerRightEnabled(void);
/// 触发位置文案（0 左右下角 / 1 仅左下 / 2 仅右下）
NSInteger SLCornerSideMode(void);
void SLSetCornerSideMode(NSInteger mode);

/// 「触发范围」24~160pt，默认 84（圆心在屏幕直角、半径即该值的四分之一圆）
CGFloat SLCornerTriggerRange(void);
/// 「命中范围」40~220pt，默认 100（以菜单原点为圆心、菜单半径 ± 该值的环带）
CGFloat SLRadialHitRange(void);
/// 「图标大小」32~56pt，默认 44
CGFloat SLRadialIconSize(void);
/// 「菜单大小」70~140%，默认 100
CGFloat SLRadialRadiusPercent(void);
/// 「背景遮罩」-100~100，默认 0（负值压暗、正值模糊）
NSInteger SLRadialBackdropLevel(void);
/// 「展开时长」/「收回时长」100~1000ms，默认 380 / 500
CGFloat SLRadialExpandMs(void);
CGFloat SLRadialRetractMs(void);

/// 「选中特效」流光的参数（Free: RadialShimmer）
typedef NS_ENUM(NSInteger, SLShimmerField) {
    SLShimmerSpeed = 0,        // 扫掠速度 度/秒，0~600，默认 210
    SLShimmerArcAlpha,         // 弧亮度 %，0~100，默认 55
    SLShimmerArcWidth,         // 弧宽 %（内边距的百分比），20~200，默认 90
    SLShimmerArcGap,           // 弧间隙 %，0~200，默认 55
    SLShimmerGlowAlpha,        // 外发光强度 %，0~100，默认 18
    SLShimmerGlowRadius,       // 外发光半径 %（图标直径），40~160，默认 85
    SLShimmerSelectScale,      // 选中放大 %，0~40，默认 0
    SLShimmerSelectPush,       // 选中外顶 %（图标直径），0~40，默认 5
    SLShimmerFieldCount
};
/// 「启用特效」：选中项外沿的白色光圈、星头与运动轨迹（一直转）。默认关。
BOOL SLRadialShimmerEnabled(void);
NSInteger SLShimmerValue(SLShimmerField field);
void SLSetShimmerValue(SLShimmerField field, NSInteger value);
/// 各字段取值范围（给设置页滑条用）
NSInteger SLShimmerMin(SLShimmerField field);
NSInteger SLShimmerMax(SLShimmerField field);
/// 字段名（设置页行标题）
NSString *SLShimmerTitle(SLShimmerField field);

/// 「场景屏蔽」：横屏模式（默认开）/ 游戏模式（默认开）/ 拉起键盘（默认关）时暂停底角手势
BOOL SLPauseInLandscape(void);
BOOL SLPauseInGameMode(void);
BOOL SLPauseInKeyboard(void);
void SLSetPauseInLandscape(BOOL on);
void SLSetPauseInGameMode(BOOL on);
void SLSetPauseInKeyboard(BOOL on);

/// 「底角应用」分组：默认组（group 1，沿用原收藏文件）/ 第二组（group 2）
/// 第二组生效位置：0 禁用 / 1 左侧 / 2 右侧（默认 0）
NSInteger SLRadialGroup2Side(void);
void SLSetRadialGroup2Side(NSInteger side);
NSString *SLRadialGroup2SideTitle(void);
NSArray<NSString *> *SLRadialPins(NSInteger group);
BOOL SLRadialPinToggle(NSString *bundleId, NSInteger group);
void SLRadialPinSet(NSArray<NSString *> *list, NSInteger group);
/// 该侧角落实际使用的固定项（按第二组生效位置决定）
NSArray<NSString *> *SLRadialActivePins(BOOL left);

/// 「场景屏蔽」是否命中（横屏 / 拉起键盘等），命中则本次不接管手势
BOOL SLCornerGesturePaused(BOOL *outLandscape, BOOL *outKeyboard);
/// SpringBoard 键盘显隐（Tweak.xm 挂 UIKeyboardWillShow/Hide 后喂进来）
void SLRadialNoteKeyboard(BOOL up);

#ifdef __cplusplus
}
#endif
