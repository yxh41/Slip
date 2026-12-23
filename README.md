# 轻窗 Slip（PoC · v0.1.0）

iOS 16 roothide / arm64e 单会话可交互小窗。只注入 SpringBoard，不向目标 App 注入任何代码。

## 已拍板的第一版参数

| 项 | 值 |
|---|---|
| 唤出 | 屏幕**左下角 / 右下角** 58×65pt 区域内上滑；或 `notify_post("com.yxh41.slip.open")` |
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

## 真机验证清单

1. 安装 deb 后 respring，看诊断日志出现 `Slip 0.1.0 ctor`。
2. 主屏右下角上滑，日志应依次出现 `open` → `launchApplicationWithIdentifier` → `命中 scene` →
   `sceneStack 构造 main=N` → `LIVE` → `已装入 sceneStack`。
3. 观察右下角 156pt 卡片是否显示 Safari 实时画面、能否滚动/点击。
4. 点顶部 grabber 恢复居中；上滑 grabber 收起，日志出现 `close`。
5. 若日志停在 `暂无可渲染 layer` 或 `10s 内未拿到可用 FBScene`，说明 iOS 16.5 下该托管路径不通，
   先停，不堆功能掩盖。
