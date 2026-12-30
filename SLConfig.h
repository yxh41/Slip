#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SL_VERSION "0.1.111"

/// 外部唤起通知名（可在越狱终端 `notifyutil -p com.yxh41.slip.open` 触发）
#define SL_OPEN_NOTIFICATION "com.yxh41.slip.open"
#define SL_CLOSE_NOTIFICATION "com.yxh41.slip.close"
#define SL_SETTINGS_NOTIFICATION "com.yxh41.slip.settings"

/// 诊断日志（同时落盘 + NSLog，便于真机抓）
void SLLog(NSString *fmt, ...);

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
NSArray<NSString *> *SLFavorites(void);
BOOL SLToggleFavorite(NSString *bundleId);
NSArray<NSDictionary *> *SLInstalledApps(void);
/// v0.1.84：按 bundleID 取显示名（含系统 App，不走 User 过滤）；取不到返回 nil
NSString *SLAppNameForBundleId(NSString *bundleId);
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

/// v0.1.103：上滑停驻收成小窗期间临时抑制系统「自动启动画中画」（com.apple.springboard 的 SBAllowAutoPIP），
/// 避免抖音等全屏视频在上滑悬挂时同时弹出系统画中画；手势结束后延迟恢复原值（不影响手动点画中画按钮）。
/// 存 com.yxh41.slip.settings 键 suppressAutoPiP，默认开。
BOOL SLSuppressAutoPiPEnabled(void);
void SLSetSuppressAutoPiPEnabled(BOOL enabled);
void SLSlSetAutoPIPSuppressed(BOOL suppress);
void SLSlScheduleAutoPIPRestore(void);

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
/// v0.1.108：托管 scene 方向契约（线程安全）。会话切换横竖时写入，FBScene updateSettings 钩子
/// 按契约把每次场景更新都改写成「前台 + 零降级 + 竖屏规范 frame + 目标 interfaceOrientation」。
void SLSetProtectedSceneOrientation(id scene, UIInterfaceOrientation orientation);
BOOL SLProtectedSceneOrientationFor(id scene, UIInterfaceOrientation *outOrientation);
/// v0.1.109：会话进入 Live（首次发布画面）后才对 FBScene 设置钩子「上膛」，
/// 避免冷启动/打开浮窗阶段被强制改写 settings 干扰系统建 scene（打开浮窗秒关根因）。
void SLSetProtectedSceneLive(id scene, BOOL live);
BOOL SLProtectedSceneIsLive(id scene);
/// v0.1.108：把方向契约写进一份可变 scene settings（frame/interfaceOrientation/deviceOrientation/映射）。
void SLApplyHostedSettingsContract(id settings, UIInterfaceOrientation orientation);
/// v0.1.108：降级管理器 / amendSceneSettings 钩子用：基础保护 + 方向契约。
void SLPatchHostedSceneSettings(id scene, id settings);
/// v0.1.108：FBScene updateSettings 钩子用：非受保护 scene 原样返回，受保护 scene 返回改写后的可变副本。
id SLPatchHostedSceneSettingsCopy(id scene, id settings);
/// v0.1.108：Slip 自己写 settings 时绕过上面的强制钩子（避免自触发/重复改写）。
void SLHostedForceBypassPush(void);
void SLHostedForceBypassPop(void);
BOOL SLHostedForceBypassed(void);
/// 记一次“降级管理器命中受保护场景”（前 3 次）；reasons==0 也记，用于确认钩子真的被调到。
void SLLogProtectedHit(unsigned long long reasons);
/// 记一次降级钩子进入（前 2 次，任意场景），用于确认钩子已装上且在工作。
void SLLogDeactivationHookEntry(id scene, BOOL isProtected, unsigned long long reasons);

#ifdef __cplusplus
}
#endif
