# 轻窗 Slip（PoC · v0.1.3）

iOS 16 roothide / arm64e 单会话可交互小窗。只注入 SpringBoard，不向目标 App 注入任何代码。

## 已拍板的第一版参数

| 项 | 值 |
|---|---|
| 唤出 | 屏幕**左下角 / 右下角** 64×80pt 区域内上滑；或 `notify_post("com.yxh41.slip.open")` |
| 窗口数量 | 同时只开一个（新开先关旧） |
| 默认形态 | 9:16 居中浮卡 → 0.45s 后自动吸附**右下角** 156pt 宽挂靠 |

## 本版（PoC）范围

只验证生死线：**SpringBoard 层 FBScene 托管能否稳定拿到连续画面与触摸**。

- 目标 App 默认 `com.apple.mobilesafari`；改目标写纯文本 bundleID 到
  `/var/jb/var/mobile/Library/Preferences/com.yxh41.slip.target`（无引号、可无换行）。
- 挂靠态点顶部 grabber 恢复居中浮卡；拖 grabber 到左/右下角吸附；grabber 上滑关闭。
- 卡片外区域完全穿透（自定义窗口铺满屏，但 `hitTest:` 只认卡片矩形）。
- 诊断日志：`/var/jb/var/mobile/Library/Preferences/Slip-Diagnostic.log`（512KB 滚动截断）。

## 明确不做（后续版本）

选择器与收藏、收纳条、全屏交还、键盘视口事务、QuickPanel 联动动作、设置页、双窗口、自由缩放。

## 私有 API 纪律

`SLPrivate.h` 只声明最小签名，全部调用点先 `respondsToSelector` + `@try`，失败只记日志并 fail-safe；
`FBScene` settings 用 `mutableSettings.mutableCopy` → `updateSettings:withTransitionContext:`。
参考实现：`mlgm66/PullOver-X`（会话状态机与 generation）、`doimty/flyme-multitasking-ios`（原生 Host + Scene 视口）、
`mszhangopopop/gracesplit`（收纳条形态）。

## 逐版记录

- **v0.1.1**：修主屏安全闸门误判。`SLInteractionBlocked()` 原先把
  `-_accessibilityFrontMostApplication` 取到非 nil 当成「前台有 App」，但真机主屏上
  它返回的是 SpringBoard 自己（`com.apple.springboard`）⇒ 恒判阻塞、触发层 `hitTest:` 恒 nil，
  上滑完全没反应。改用 `SLFrontBundleId()` 取 `bundleIdentifier` / `displayIdentifier`，
  仅在它非 `com.apple.springboard` 时阻塞。
- **v0.1.2**：修「成功触发一次后再也触发不到」+ 手势难触发。
  - 根因一（闸门）：开窗后 `launchApplicationWithIdentifier` 把托管 App 带到前台，
    `SLInteractionBlocked()` 对「前台≠SpringBoard」一律阻塞 ⇒ 窗口未关期间触发区恒 nil。
    新增 `SLHostedBundleId()`，只放行「前台正是 Slip 当前托管的那个 App」；
    挂靠态再触发同目标把卡片拉回居中浮卡；换目标仍走新开先关旧。
  - 根因二（手感/冲突）：旧触发层是满屏透明视图靠 `hitTest:` 抢 58×65pt 触摸，
    既吞掉下角 Dock 图标点击，又只在 pan `Ended` 判 `t.y<-55 && v.y<-200`，
    容易被主屏滚动/系统手势先取消。改为识别器挂在主屏 window 上
    （`cancelsTouchesInView=NO`、`delaysTouchesEnded=NO`、允许同时识别），
    触发区 64×80pt，    `Changed` 阶段满足 `t.y<-48 && v.y<-120` 或 `t.y<-72` 即命中；
    并补 `下角触摸落脚` / `闸门阻塞` / `未达阈值` 诊断日志（没到落脚=触摸没进识别器；到落脚没命中=看后两行）。
- **v0.1.3**：修冷启动空窗（v0.1.2 日志：首次打开 4s 一直 `sceneStack 构造 main=0`、没到 `LIVE`，
  用户拖了下卡片就关了；二次打开 0.5s 即 `LIVE`）。
  旧 `activateScene` 在无 layer 时每 0.25s 重入，每次都 `updateSettings:foreground` +
  `enableHosting` + 重装 KVO，4s 刷 13 轮，日志噪声大且可能跟 App 提交首批 layer 打架。
  改为 settings / hosting / KVO 每轮会话只做一次；等 layer 时只读 `layerManager.layers`
  退避轮询（0.15s 起、0.6s 封顶，仅在首轮打一条 `等 KVO/退避重试`），KVO 去掉 Prior 只处理变更后通知，
  且等 layer 期间（Activating）也能由 KVO 直接推成 LIVE。

## 真机验证清单

1. 安装 deb 后 respring，看诊断日志出现 `Slip 0.1.3 ctor`、`[trigger] 已挂到 SBHomeScreenView`。
2. 主屏右下角上滑，日志应依次出现 `下角触摸落脚` → `下角上滑命中` →
   `open` → `launchApplicationWithIdentifier` → `命中 scene` → `settings foreground=1` →
   （冷启动 App 首批 layer 未到时会有一条 `暂无可渲染 layer，等 KVO/退避重试`）→
   `sceneStack 构造 main=N` → `LIVE` → `已装入 sceneStack`。
   - 连上滑没任何新日志：触摸没进识别器（看是否锁屏/前台非主屏，或其它窗口覆盖）。
   - 有 `落脚` 无 `命中`：看是 `闸门阻塞` 还是 `未达阈值`（后者带 translation/velocity）。
   - 冷启动首次打开 Safari 可能要等几秒才有 layer，`LIVE` 前卡片是空白的，属正常等待，别急着关。
3. 观察右下角 156pt 卡片是否显示 Safari 实时画面、能否滚动/点击。
4. 点顶部 grabber 恢复居中；上滑 grabber 收起，日志出现 `close`。
5. 挂靠态（窗口未关）在左下角再上滑：应出现 `同目标再触发 ⇒ 浮卡居中`。
6. 若日志停在 `暂无可渲染 layer` 或 `10s 内未拿到可用 FBScene`，说明 iOS 16.5 下该托管路径不通，
   先停，不堆功能掩盖。
