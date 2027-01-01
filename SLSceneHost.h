#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class SLSceneSession;

/// v0.1.35 D4：host 参数改为 id —— 每个窗口一条 SLSceneSession 会话，窗口按 host 归属于自己的回调。
@protocol SLSceneHostDelegate <NSObject>
/// 场景画面已可发布：stack 为可放进卡片的主画面视图，keyboardStack 为键盘层容器（可为 nil）
- (void)sceneHost:(id)host
 didPublishSceneStack:(UIView *)stack
      keyboardStack:(UIView *)keyboardStack
           bundleId:(NSString *)bundleId
         generation:(NSUInteger)generation;
- (void)sceneHost:(id)host
     didFailBundleId:(NSString *)bundleId
              reason:(NSString *)reason
          generation:(NSUInteger)generation;
@optional
/// v0.1.102：读到托管 App 自己上报的方向变化（优酷点全屏播放 ⇒ 横屏）。
/// orientation 为具体 UIInterfaceOrientation；系统方向不变。
- (void)sceneHost:(id)host
 didObserveHostedOrientation:(UIInterfaceOrientation)orientation
                bundleId:(NSString *)bundleId
               generation:(NSUInteger)generation;
@end

/// v0.1.35 D4：单个托管会话（一个窗口一条会话，独立 scene / layer stack / generation）。
@interface SLSceneSession : NSObject
@property (nonatomic, weak) id<SLSceneHostDelegate> delegate;
@property (nonatomic, readonly, copy) NSString *activeBundleId;
@property (nonatomic, readonly) NSUInteger generation;
- (void)openBundleId:(NSString *)bundleId;
/// v0.1.102：切换托管场景方向契约与画布（横屏浮窗 ⇄ 竖屏浮窗）。
/// 只写托管 scene settings 的 interfaceOrientation/deviceOrientation，系统仍竖屏。
- (void)setHostedLandscape:(BOOL)landscape orientation:(UIInterfaceOrientation)orientation;
/// v0.1.151：双窗上下分屏的自适应画布 —— 按槽位等比下发短屏 frame，让 App 自己重排铺满卡片宽度；
/// CGSizeZero 表示回规范整屏画布（390x844）。
- (void)setSplitCanvas:(CGSize)size;
/// v0.1.166b：kick=NO ⇒ 换画布后不补 0.30s 的尺寸扰动重排踢（接缝轻扫直接换位用，避免换位后 0.3s 内容再抖一下）
- (void)setSplitCanvas:(CGSize)size kick:(BOOL)kick;
/// v0.1.165：真·尺寸扰动踢一次宿主重排（同尺寸重复下发 settings.frame 是 no-op）。
- (void)sl_kickCanvasContract:(CGSize)target tag:(NSString *)tag;
/// v0.1.136：手动「画面转 90°」兜底（v0.1.135 的自动判定已撤）。
/// 读当前模式：0 = 原样（默认，App 自己转）／1 = 顺时针 90°／-1 = 逆时针 90°
- (NSInteger)canvasRotation;
/// 手动循环切换 原样 ⇒ 顺时针 90° ⇒ 逆时针 90° ⇒ 原样，返回切换后的模式
- (NSInteger)cycleHostedCanvasRotation;
/// v0.1.140：用户手动点了「退出横屏」⇒ 进入竖屏锁定（不再信「唯一 mask」兜底的横屏判定，
/// 直到 App 真的回到只竖屏界面并稳定 1.5s）。哔哩哔哩退出全屏后 mask 长期停在 8，
/// 靠 12s 宽限期不够 —— 一过期浮窗就被弹回横屏宽条。
- (void)noteManualPortraitChoice;
/// v0.1.143：手动「退出横屏」第一步 —— 只写竖屏契约、不切画布，
/// 等 App 自己报竖屏后走和 App 自带退出全屏同一条路；0.45s 超时兜底。
- (void)requestHostedPortraitExit;
- (void)close;
/// v0.1.70：同名 App 全屏去重关窗专用 —— 只解除保护并释放 presenter/宿主视图，
/// 不把 scene 改回后台（此时系统已把同名 App 全屏激活，改后台会黑屏）。
- (void)closeKeepingApplication;
/// 受保护 scene 被系统销毁时由管理器逐一询问：只处理「本会话 scene 已失效」的那一条。
- (void)handleProtectedSceneDidDie;
@end

/// v0.1.35 D4：多会话管理器（双窗口各一条会话互不干扰）。
@interface SLSceneHost : NSObject
+ (instancetype)shared;
/// 为窗口开一条新会话；同 bundleId 的旧会话先关掉，避免同一 App 双份宿主视图。
- (SLSceneSession *)openSessionForBundleId:(NSString *)bundleId
                                  delegate:(id<SLSceneHostDelegate>)delegate;
- (void)closeSession:(SLSceneSession *)session;
/// v0.1.70：去重关窗 —— 同 closeSession:，但会话只释放宿主不把 scene 改后台。
- (void)closeSessionKeepingApplication:(SLSceneSession *)session;
/// v0.1.6：钩子发现受保护 FBScene 被系统销毁时调用；逐会话判定并让其窗口 fail-close，避免留黑卡。
- (void)protectedSceneDidDie;
@end

/// v0.1.116：FBScene client:didUpdateClientSettings: 即时方向检测入口（纯读，不改 settings）。
/// v0.1.117：FBScene updateSettings 后通知（仅 Live 横屏态做窄范围定向校正，不内联改 FBS settings）。
#ifdef __cplusplus
extern "C" {
#endif
void SLHostedSceneClientSettingsDidUpdate(id scene);
void SLHostedSceneSettingsDidUpdate(id scene);
/// v0.1.139：用户手动点了「退出横屏」⇒ 开 12s 竖屏宽限期（期内 App 自报 effective 竖屏即判竖屏，
/// 不被陈旧的「只能横屏」mask 拽回横屏宽条）。
void SLNoteManualPortraitChoice(void);
/// v0.1.147：手动退出被回滚（App 锁死横屏）后撤销 12s 宽限期，避免回声把浮卡切成竖卡。
void SLClearManualPortraitGrace(void);
#ifdef __cplusplus
}
#endif

/// v0.1.14：把 App 交还全屏（上滑收起小窗后调用）。
void SLBringBundleToForeground(NSString *bundleId);
