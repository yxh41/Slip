#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SL_VERSION "0.1.193"

/// 外部唤起通知名（可在越狱终端 `notifyutil -p com.yxh41.slip.open` 触发）
#define SL_OPEN_NOTIFICATION "com.yxh41.slip.open"
#define SL_CLOSE_NOTIFICATION "com.yxh41.slip.close"
#define SL_SETTINGS_NOTIFICATION "com.yxh41.slip.settings"
/// v0.1.137：把「当前全屏的 App」收成浮窗（QuickPanel 快捷面板按钮 → notify_post）
#define SL_FLOAT_FRONT_NOTIFICATION "com.yxh41.slip.floatFrontmost"
/// v0.1.168：把「当前全屏的 App」直接收成右上角悬挂小窗（QuickPanel「Slip 右上悬挂」）
#define SL_DOCK_TOPRIGHT_FRONT_NOTIFICATION "com.yxh41.slip.dockTopRightFrontmost"
/// v0.1.168：分屏会话中弹 App 选择器替换上分屏 App（QuickPanel「Slip 换上分屏」）
#define SL_REPLACE_TOP_SPLIT_NOTIFICATION "com.yxh41.slip.replaceTopSplit"

/// 诊断日志（同时落盘 + NSLog，便于真机抓）
void SLLog(NSString *fmt, ...);

/// v0.1.118~122：滑选触觉反馈（对齐 GraceSplit gsHaptic）
/// 常驻 UIImpactFeedbackGenerator(Light)：仅扇形滑选 App/更多时震；松手打开不震。
/// v0.1.122：底角手势达标触发的 Medium 震动已移除（SLSlCornerFeedback 一并删除）。
void SLSlSelectionFeedback(void);
/// v0.1.126：点按把手触发悬挂的触觉反馈（Medium；拖动/移动到边缘悬挂不调用 ⇒ 不震）
void SLSlDockTapFeedback(void);

/// v0.1.122：真屏幕横屏（系统显示方向 3/4）适配（对齐 FloatSplit DisplayRotationMode）
/// 返回 0=竖屏；3/4=真横屏（FBInterfaceOrientationService，取不到时退回前台 scene.interfaceOrientation）。
NSInteger SLDisplayRotationMode(void);
/// SpringBoard 场景竖屏尺寸（iPhone 竖屏 390×844）。
CGSize SLDisplayPortraitSize(void);
/// 逻辑屏尺寸：竖屏 = 竖屏尺寸；真横屏 = 转置（844×390，宽>高）。
CGSize SLDisplayLogicalSize(void);
/// 竖屏窗口坐标 → 逻辑屏坐标（真横屏旋转映射，同 FloatSplit PortraitPointToLogical）。
CGPoint SLDisplayLogicalPointFromWindowPoint(CGPoint p);
/// 给全屏 rootView 套上逻辑画布几何：bounds=逻辑尺寸、center=窗口中心、按方向旋转 ±90°（幂等）。
void SLApplyDisplayLogicalOrientation(UIView *rootView, CGSize windowSize);
/// v0.1.122：逻辑画布控制器工厂。UIKit 重排根视图后会在 viewDidLayoutSubviews 里自动校正旋转；
/// 竖屏下等同普通 UIViewController / UINavigationController。
UIViewController *SLCreateStageViewController(void);
UINavigationController *SLCreateStageNavigationController(UIViewController *root);

/// 本次要托管的目标 App。读 ~/Library/Preferences/com.yxh41.slip.target 纯文本，
/// 未配置时默认 Safari。写目标时只写这一行 bundleID，不带引号与换行也行。
NSString *SLTargetBundleId(void);

/// v0.1.70：当前前台 App 的 bundleID（SBMainWorkspace.frontmostApplication 优先，
/// 取不到再兜底 UIApplication._accessibilityFrontMostApplication）。取不到返回 nil。
/// 供 SLWindow 的「同名 App 全屏重开 ⇒ 关闭小窗」监控使用（参考 flyme 0.35s 轮询）。
NSString *SLFrontmostAppBundleId(void);

/// v0.1.71：SpringBoard 当前显示布局（系统全屏前台）是否包含该 bundleID 的场景元素。
/// 🔴 不能用 frontmostApplication 判「同名 App 全屏重开」：小窗是我们用 presenter 叠在
/// SpringBoard 之上、不改系统显示布局，但 launchApplicationWithIdentifier 后前台 App
/// 就已经是目标 App；只有用户从图标/多任务真正全屏打开时，系统布局元素才切到目标 App。
BOOL SLFrontLayoutHasBundleId(NSString *bundleId);
/// v0.1.71：当前显示布局元素标识摘要（诊断日志用；取不到布局状态返回 nil）。
NSString *SLFrontLayoutSummary(void);

/// v0.1.24（C 批）：记住最近一次打开的目标；收藏与已安装 App 列表
void SLRememberTarget(NSString *bundleId);
NSString *SLLastTargetBundleId(void);
/// v0.1.126：记住上次悬挂位置（右下/左下/右上/左上），点按把手悬挂时回到上次位置
void SLRememberDockState(NSString *stateKey);
NSString *SLLastDockState(void);
NSArray<NSString *> *SLFavorites(void);
BOOL SLToggleFavorite(NSString *bundleId);
NSArray<NSDictionary *> *SLInstalledApps(void);
/// v0.1.84：按 bundleID 取显示名（含系统 App，不走 User 过滤）；取不到返回 nil
NSString *SLAppNameForBundleId(NSString *bundleId);
/// v0.1.130：真实 App 图标（私有 API + 按 bundleID 缓存，扇形菜单与弹窗网格共用）；取不到返回 nil
UIImage *SLAppIconForBundleId(NSString *bundleId);
/// v0.1.133：设置页行图标 —— 28×28 圆角方块（tint 16% 底）+ 居中 SF Symbol（tint 实色）；符号取不到回退成圆点
UIImage *SLSettingsGlyph(NSString *symbolName, UIColor *tint);
/// v0.1.133：设置页「应用行」图标 —— 取真实 App 图标缩到 28×28；取不到回退成符号方块
UIImage *SLAppRowIcon(NSString *bundleId, NSString *fallbackSymbol, UIColor *tint);
/// v0.1.130：最近打开（最多 8 条，最新在前；纯文本 com.yxh41.slip.recent），弹窗「最近」分段用
void SLRememberRecentApp(NSString *bundleId);
NSArray<NSString *> *SLRecentApps(void);
/// v0.1.84：全部应用（含系统 App，按名称排序），收藏添加页用
NSArray<NSDictionary *> *SLAllApps(void);

/// v0.1.30（D2）：设置项键值存储（com.yxh41.slip.settings，纯文本 key=value）
NSString *SLSettingString(NSString *key, NSString *fallback);
BOOL SLSettingBool(NSString *key, BOOL fallback);
void SLSetSettingString(NSString *key, NSString *value);
void SLSetSettingBool(NSString *key, BOOL value);
void SLResetSettings(void);

/// 设置默认目标（同时写 target 与 last，角落上滑立即打开它）
void SLSetDefaultTarget(NSString *bundleId);

/// v0.1.31（D3）：卡片自由缩放。cardScale 存 com.yxh41.slip.settings（字符串小数，0.60~1.35）。
/// 浮卡与挂靠尺寸都按同一比例等比缩放，画布模型不变（整屏画布等比缩放到卡片）。
extern const CGFloat SLCardScaleMin;
extern const CGFloat SLCardScaleMax;
CGFloat SLCardScale(void);
void SLSetCardScale(CGFloat scale);
/// v0.1.36（P0-5）：每窗独立比例，存 cardScale0 / cardScale1；0 表示未单独设置 ⇒ 跟随默认档位 cardScale。
/// 拉伸只改本窗（SLSetCardScaleForSlot），设置页改档位（SLSetCardScale）会清掉两窗独立比例统一跟随。
CGFloat SLCardScaleForSlot(NSInteger slot);
void SLSetCardScaleForSlot(NSInteger slot, CGFloat scale);

/// v0.1.73：浮窗卡片圆角（逻辑 pt，0~60，默认 24；最大 60）。
/// 存 com.yxh41.slip.settings 键 cornerRadius（"0" 是合法直角，不能用 <=0 判缺省）。
extern const CGFloat SLCardCornerRadiusMin;
extern const CGFloat SLCardCornerRadiusMax;
CGFloat SLCardCornerRadius(void);
void SLSetCardCornerRadius(CGFloat radius);

/// v0.1.93：浮窗外围柔和阴影强度（0~100%，默认 30% = 不太显眼的一圈柔光阴影；0 = 关闭）。
/// 存 com.yxh41.slip.settings 键 cardShadow，改动立即作用到已打开的小窗。
extern const CGFloat SLCardShadowLevelMin;
extern const CGFloat SLCardShadowLevelMax;
CGFloat SLCardShadowLevel(void);
void SLSetCardShadowLevel(CGFloat level);

/// v0.1.102：竖屏下托管 App 自己进入横屏（如视频全屏播放）时，浮窗自动变横屏宽条。
/// 只改托管 scene 的 orientation contract 与 Slip 自己的卡片，不改系统方向。
/// 存 com.yxh41.slip.settings 键 videoLandscape，默认开。
BOOL SLVideoLandscapeEnabled(void);
void SLSetVideoLandscapeEnabled(BOOL enabled);

/// v0.1.179（移植回 v0.1.103 的能力）：临时抑制系统「设置→通用→画中画→自动启动画中画」
/// （SpringBoard 偏好 `SBAllowAutoPIP`）。抖音/哔哩哔哩全屏视频在「退桌面 / 上滑悬挂」那一刻会请求
/// 自动 PiP，与 Slip 收成小窗撞车；只在 Slip 自己收窗这段时间临时关掉，之后延时恢复用户原值，
/// 手动点 App 内画中画按钮不受影响。存 com.yxh41.slip.settings 键 suppressAutoPiP，默认开。
BOOL SLSuppressAutoPiPEnabled(void);
void SLSetSuppressAutoPiPEnabled(BOOL enabled);
void SLSlSetAutoPIPSuppressed(BOOL suppress);
void SLSlScheduleAutoPIPRestore(void);
/// 退桌面开小窗用：立刻抑制 + 2.5s 后恢复（覆盖模拟 Home 的整段转场与失败重试）
void SLSlSuppressAutoPiPForDismiss(void);

/// v0.1.137：每个 App 记住用户上次手动选的画面旋转（0=原样 1=顺时针90° -1=逆时针90°）。
/// 存纯文本 com.yxh41.slip.canvasRotation，每行 `bundleID=值`；下次进横屏自动套用，不必再手点。
NSInteger SLRememberedCanvasRotation(NSString *bundleId);
void SLRememberCanvasRotation(NSString *bundleId, NSInteger mode);

/// 场景逻辑画布尺寸：App 始终按整屏（竖屏 390x844）布局并渲染，
/// 卡片只是等比缩放呈现面（v0.1.4：内容随小窗整体缩放，不再裁切错位）。
CGSize SLSceneCanvasSize(void);
/// v0.1.102：横屏浮窗态的托管画布（844x390，与竖屏画布互换长短边）。
CGSize SLVideoLandscapeCanvasSize(void);
/// v0.1.102：横屏浮窗可视尺寸（宽 94% 屏宽，按真实横屏画布比例推导高度，居中）。
CGSize SLVideoLandscapeCardSize(void);

/// 居中浮卡尺寸（与画布同比例，按当前窗口场景计算）
CGSize SLCardFloatSize(void);
/// 挂靠态宽度（右下角，高按画布比例推）
CGFloat SLDockedWidth(void);

/// 安全闸门：锁屏可见 / 前台不是 SpringBoard 且不是 Slip 自己托管的 App 时返回 YES
BOOL SLInteractionBlocked(void);

/// Slip 当前托管的 bundleID 集合（v0.1.35 D4：双窗口各记一个）。
/// 🔴 开窗后托管 App 会被带到前台，闸门必须放行它们，否则打开一次后触发层永久失效。
void SLHostedAddBundleId(NSString *bid);
void SLHostedRemoveBundleId(NSString *bid);
BOOL SLIsHostedBundleId(NSString *bid);

/// v0.1.6 场景保护：Slip 开窗期间保持托管 App 的 FBScene 为前台活跃，
/// 用户打开其他 App 时不让 SpringBoard 把它降级/回收 layer（否则小窗直接变黑）。
/// v0.1.35 D4：多场景槽位（双窗口两条 scene 同时受保护）。
/// Tweak 里的 UIApplicationSceneDeactivationManager 钩子会调用 SLIsProtectedScene /
/// SLPatchProtectedSceneSettings；场景销毁时由 SBDeviceApplicationSceneHandle 钩子清理（传该场景）。
void SLProtectScene(id scene);
void SLClearProtectedScene(id sceneOrNil);
BOOL SLIsProtectedScene(id object);
id SLProtectedScene(void);
void SLPatchProtectedSceneSettings(id settings);
/// 记一次“降级管理器命中受保护场景”（前 3 次）；reasons==0 也记，用于确认钩子真的被调到。
void SLLogProtectedHit(unsigned long long reasons);
/// 记一次降级钩子进入（前 2 次，任意场景），用于确认钩子已装上且在工作。
void SLLogDeactivationHookEntry(id scene, BOOL isProtected, unsigned long long reasons);

#ifdef __cplusplus
}
#endif
