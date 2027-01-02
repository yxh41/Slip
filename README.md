# 轻窗 Slip（PoC · v0.1.198）

iOS 16 roothide / arm64e 单会话可交互小窗。只注入 SpringBoard，不向目标 App 注入任何代码。

## 已拍板的第一版参数

| 项 | 值 |
|---|---|
| 唤出 | **v0.1.87 底角手势照抄 Hoerire/Free（v0.1.88 放宽判定 + 抢流 + 手感对齐）**：屏幕**左下角 / 右下角直角处**（圆心=屏幕直角、半径=「触发范围」默认 84pt 的四分之一圆）按下**斜向**拉出（**v0.1.88 起** inward ≥10pt、upward ≥3pt 且 upward ∈ [0.18, 5]×inward，纯垂直上滑与近水平拖动一律不接管；底角触发区由 `_UISystemGestureManager` 的保护识别器**认领**，系统主屏上滑不再抢走起手）⇒ 扇形菜单展开（**v0.1.88 手感**：手指拉伸 + Dock 隆起 + 图标 0.9→1 回弹 + 逐格选中环 + 命中 0.5 滞回），滑选松手开小窗。几何/命中/动画/设置全部对齐 Free：半径 `242 × 短边/400`、跨度 84°、安全角 3°、0 号槽贴底边留给「更多」、命中为「半径 ± 命中范围」环带 + 最近格、展开 380ms / 收回 500ms、保持挂起、隐藏更多、背景遮罩、选中特效流光、底角应用两组；设置入口在快捷面板「Slip 设置」按钮或 `notify_post("com.yxh41.slip.settings")`；另有 `notify_post("com.yxh41.slip.open")` / `com.yxh41.slip.close` |
| 窗口数量 | **最多同时 2 个（v0.1.35 D4 双窗口）**：同目标再触发/再选 ⇒ 聚焦已有窗口并恢复；两槽都占 ⇒ 关掉最早打开的那个 |
| 默认形态 | 与场景画布同比例（390:844）居中浮卡 → **内容首帧就绪后**展示 0.45s 再自动吸附**右下角**挂靠（**v0.1.38 起固定最小尺寸、v0.1.40 再缩到 72×156**，不随 cardScale 变）；**v0.1.39 四角都能悬挂**：右下 / 左下 / 右上 / 左上 |
| 内容呈现 | App 始终按整屏 390×844 布局，卡片内整屏画布**等比缩放**铺满卡片（完整可见、不裁切、触摸自动对齐）；卡片大小 60%~135% 可调（**v0.1.34 卡片外侧双底角圆弧拉伸手柄（浮卡显示、挂靠隐藏）** / 设置页档位），只影响浮卡尺寸（**v0.1.38 挂靠固定最小尺寸；v0.1.40 更小 72×156**） |
| 加载反馈 | 首批 layer 未到时卡片居中显示转圈 +「正在打开…」，不提前吸到角落变黑卡 |
| 切 App | 开窗期间保护托管场景保持前台活跃（deactivationReasons=0），打开其他 App 时小窗继续显示原 App 而不是变黑；关窗解除保护 |
| 操作 | 卡片表面零常驻控件：顶部 56pt + 6pt 容差可见细拉条 不可见操作区，拖动=移动/吸附、点按=切 浮卡↔挂靠、上滑=收起交还全屏 |

## 本版（PoC）范围

只验证生死线：**SpringBoard 层 FBScene 托管能否稳定拿到连续画面与触摸**。

- 目标 App 默认 `com.apple.mobilesafari`；下角长按打开选择器选 App / 收藏 / 搜索，
  最近一次目标记在 `com.yxh41.slip.last`；也可写纯文本 bundleID 到 `com.yxh41.slip.target` 手动指定（优先级低于 last）。
- **设置页（v0.1.30 D2）**：选择器右上角「设置」或通知 `com.yxh41.slip.settings` 进入。
  默认目标选择、默认打开形态（居中浮卡/右下挂靠/左下挂靠）、自动吸附/下扫收起/点按切形态开关、
  收藏管理（取消收藏）、恢复默认设置；配置写 `com.yxh41.slip.settings`（`key=value` 文本）。
- **双窗口（v0.1.35 D4 / v0.1.36 P0 打磨）**：最多 2 个窗口同时托管 2 个 App（活跃窗层级 1001.2、非活跃 1001.0，触摸卡片即切活跃）；
  每个窗口一条独立会话（scene / layer stack / generation 全隔离），两条 scene 同时在多场景保护名单里；
  同目标再触发 ⇒ 聚焦已有窗口（细条恢复 / 挂靠拉回浮卡），新目标 ⇒ 占空闲槽，两槽都占 ⇒ 关最早开的再开；
  各窗口独立拖动/挂靠/收纳/缩放/关闭；外部 `com.yxh41.slip.close` 关闭全部窗口。
- 无 × 按钮：卡外把手（**v0.1.37 加粗加长 32×4.5 白线；v0.1.71 加长到 44×4.5；v0.1.72 间距 2→-4pt 几乎贴卡片；v0.1.73 加长到 60×4.5、默认放卡片下方；v0.1.74 只有底缝 <36pt（几乎贴底）才翻到上方；v0.1.75 平衡快滑门槛、圆弧弧度跟随浮窗圆角、悬挂卡支持四向滑动切角**，无胶囊底；拖动抓住时放大提亮、翻面时从卡片边缘探出）可拖动/点按切形态/双击关闭/**快速上滑关闭/快速下滑全屏**（v0.1.71）；
  单击延迟 0.30s、双击窗口 0.40s。收纳态右侧细条 8×96，点按恢复、上滑交还全屏。
  **v0.1.40：悬挂（挂靠四角）态不显示把手、不操作卡片内 App**（触摸不进 App），整张缩略卡点一下即恢复居中浮卡（可操作态）；
  **v0.1.45：悬挂态盖透明交互盾（参考 flyme `floatingDockInteractionShield`），`UITapGestureRecognizer` 直接挂在盾上**（盾 = 卡片 + 四周 10pt 手指容差；UIKit 原生命中即回浮卡，10pt 外仍穿透）。
  **v0.1.46：交互盾自己接 touch-down（`SLDockShieldView -touchesBegan:`）**，悬挂态 `hitTest:` 无条件判给盾（不看 superHit），按下瞬间就回浮卡。
  **v0.1.47：悬挂态点按下沉到窗口 `sendEvent:`**——任何摸到本窗口的触摸按坐标直接认（卡片本体 + 12pt 手指容差），按下即回浮卡并吞掉整串触摸；附 `悬挂窗口事件` 日志看落点。
  **v0.1.48：卡内触摸被托管 scene/更高层窗口抢走** ⇒ 在 SpringBoard `UIApplication sendEvent:` 总入口再加一道全局拦截，且悬挂态禁用托管 scene 栈交互。
  **v0.1.49：点击悬挂卡恢复浮窗时吞掉该手指点击串（位移 <15pt），不再触发托管 App 的 tap（如抖音暂停）**。
  **v0.1.50：连 Began 一起吞（指针 + 0.30s 时间窗兜底），彻底阻断触摸进托管 App 远程 scene**。
  **v0.1.51：悬挂点按屏蔽期按住托管 scene 交互直到手指抬起**（`setDockedTapHostTouchBlocked:`），整串触摸无条件吞到抬手、1.00s 时间窗兜底，解掉「恢复动画同步重开 scene 交互 + 抬手漏事件」导致的抖音暂停/播放。
  **v0.1.52：对齐 flyme `transitionFloatingWindowToCentered` → `setFloatingApplicationInputBlocked:YES`**——恢复浮卡动画全程保持 `_dockShield` 盖住整卡 + 直接禁用 `_UIContextLayerHostView` 本身交互，动画 completion 才解除。
  **v0.1.53：对齐 flyme `hostViewForSceneHandle` 的宿主通道**——改用 `[scene uiPresentationManager] → createPresenterWithIdentifier: → presentationView` 作为宿主视图，替换手拼 `_UIContextLayerHostView initWithSceneLayer:`，使远程触摸转发走系统 presenter、遵守 `userInteractionEnabled`；原 `FBSceneHostManager` 仅作 1s 超时兜底。
  **v0.1.54：对齐 flyme `registerGlobalCornerGesture` 的系统手势仲裁层**——把 `cancelsTouchesInView=YES` 的识别器注册到 `_UISystemGestureManager`，在触摸分发给前台 App 之前认领，这才是掐断抖音单击的真正层级。
  **v0.1.55：对齐 flyme `homeDockGesture` + OPPO 小窗**——独立透明窗只截屏幕底部中段 56pt，静止按压 0.25s + 上滑 ≥40pt ⇒ 把当前全屏前台 App 收成居中浮卡小窗（不自动吸附）+ 右上角常驻悬挂提示「拖至此处小窗」，拖入松手即悬挂右上角；快速上滑仍回主屏。
  **v0.1.56：修 v0.1.55 上滑停驻无效果**——手势窗层级 1000.5→**1001.5**（高于全屏 App 宿主与 Slip 卡片窗、低于选择器/控制中心），在 `SpringBoard.applicationDidFinishLaunching` +0.8s 与 scene bounds 有效后才建窗并持续校正中段条；hitTest/触摸加诊断日志。
  **v0.1.57：上滑停驻按真机日志放宽参数 + 前台识别加兜底**——判定区 56→**100pt** 高（对齐 flyme）、静止按压 0.25→**0.15s**、确认前容差 8→**26pt**（起手 8~24pt 位移不再被误判让给系统）；前台 App 取值加第③兜底「FBSceneManager 活跃 App 场景解析 bundleID」；按压确认后松手未达阈值也留痕。
  **v0.1.58：抢在系统主屏手势之前确认**——v0.1.57 真机日志两次 `触摸 Began` 后既无 `长按确认` 也无 `移动 ≥26pt`，说明 0.15s 内触摸已被系统取消/抬手；确认缩到 **0.06s**（60ms 内位移 <26pt 即 Began 压住系统手势），并给确认前松手/触摸被取消/确认未成立加日志。
  **v0.1.59：只在桌面有效果 → 层级抬到 `Alert+90`(2090) + 撤掉误把桌面当有前台 App 的场景兜底**——对齐 flyme `homeDockWindow` 层级压过全屏 App 宿主窗口，并用 `SLHomeDockOverlayWindowVisible()` 排除选择器/设置页(1002)与控制中心(1080)。
  **v0.1.60：改用系统原生上滑悬停（不自定义截触摸）**——全屏 App 底部中段原生上滑 ≥90pt 后手指停住不放手 ⇒ 右上角出现占位提示框，同一手指继续移入该框松手即直接悬挂右上角；其余情况交还系统正常回主屏。
  **v0.1.61：停驻判定改 0.05s 定频采样 + 0.10s 窗口漂移 ≤14pt**——v0.1.60 每次 Moved 都重排 `dispatch_after`，手指微抖动/持续上报触摸事件时计时器永远不成立（10 次起手仅 1 次成功）；改用独立 0.05s 定时采样器维护最近 3 个触摸点（跨 0.10s），不再受 Moved 频率影响，确认时也不再重查会因系统转场变 nil 的 `frontmostApplication`。
  **v0.1.62：修热启动挂靠黑卡「正在打开…」**——App 已在后台、scene/layer 已就绪时 `openBundleId:` 会在 `openSessionForBundleId:` 返回前同步回调 delegate，此时 `_session` 未赋值被 `host != _session` 丢弃；新增 `slAcceptSession:bundleId:` 认领正在打开的会话；并给上滑停驻补全 `观察结束 峰值/末次/事件数/相位` 诊断。
  **v0.1.63：合并双事件流的上滑轨迹 + 把手命中/拖动诊断**——真机日志出现 3ms 内同坐标重复 `观察起手`，说明 SpringBoard 的系统手势网关为同一根手指分发两份不同 `UITouch`；改按轨迹坐标认同一根手指（忽略重复 Began、Moved/Ended 跟随当前有上报的那根），不再因存活检查重置绑错触摸；把手容差 12→16pt，补 `把手单击` / `把手拖动开始` 诊断。
  **v0.1.64：前台 App 下圆弧/把手被系统主屏手势抢走**——用户确认「打开其他 App 时恢复浮窗后圆弧没反应，把手也能动但没桌面好操作，回桌面圆弧正常」；把浮卡把手/圆弧/细条命中区纳入 `_UISystemGestureManager` 保护识别器（只抢在系统主屏手势之前仲裁，`cancelsTouchesInView=NO` 不吞触摸），让完整 Moved/Ended 到达 `_cornerPan` / `_topPan`。
  **v0.1.65：停驻确认放宽到 0.06s + 速度门限**——真机日志里大量 `达阈值` 后 48~97ms 就松手，0.10s 窗口来不及确认；改为 0.02s 定频 × 3 样本（0.06s）、漂移 ≤10pt 且窗口内上移 ≤6pt，短停顿也能弹占位框，持续快速上滑仍不误弹。
  **v0.1.67：上滑停驻的最终触发改为「系统 App 卡片接触右上角占位框，松手才悬挂」**——上滑停住出占位框后，系统把当前 App 缩成的跟手卡片（读 SpringBoard switcher 卡片视图的 presentationLayer 真实矩形）与占位框相交即就绪并高亮「松手悬挂」，松手才真正悬挂；不松手把卡片移开（不再接触）就绪状态立刻解除，松手时交还系统正常回主屏——不再要求手指精确拖进占位框。
  **v0.1.66：上滑停驻改由 `_UISystemGestureManager` 仲裁层接管**——按 App 统计确认次数与 Moved 事件数完全对应（确认全 ≥16、未确认全 ≤14），瓶颈是系统手势提前取消触摸而非灵敏度；新识别器平时保持 Possible 只观察轨迹，确认停住那一刻才 `activateLock` 进 Began 压住系统主屏手势锁定后续 Moved/Ended，快速上滑仍照常回主屏。
  **v0.1.69：上滑悬停「松手即悬挂」（不再读卡片接触）+ 同 App 只留一个实例**——① 阈值 90→60pt，悬停确认（「指示条上方一点」上滑停住 0.06s）即就绪、占位框直接高亮「松手悬挂」，删除 v0.1.67 的 switcher 卡片矩形识别（无需当前 App 缩成卡片）；② 托管 scene 收到零降级（`reasons==0`）= 同名 App 被全屏重新激活 ⇒ 自动关掉该 App 的悬挂小窗（开窗 2.5s 宽限期内的系统过场调用忽略）。
  **v0.1.70：修 SpringBoard 安全模式 + 移除底部中段上滑停驻 + 圆弧手柄收口**——① 撤掉 v0.1.69 在场景降级钩子里同步关窗（重入 scene 更新会把 SpringBoard 带进安全模式）与底部中段上滑停驻触发（正常回主屏太容易误触）；同 App 去重参考 flyme 改为 0.35s 主线程轮询前台 App，关小窗只释放宿主、不把已全屏的 App 改回后台；② 圆弧距卡片 3→1pt、静置 3s 自动隐藏 / 触摸唤醒、近边隐藏阈值 44→20pt。
**v0.1.71：恢复全屏 App 上滑悬停悬挂（收紧防误触）+ 圆弧/把手收口 + 把手上滑关闭/下滑全屏 + 同 App 去重改用系统显示布局**——① 恢复 `SLHomeSwipeSystemGestureRecognizer` 上滑停驻与右上角占位框，确认条件收紧为「上滑 ≥80pt + 0.26s 停稳（13×0.02s 采样）」；② 圆弧 `SLCornerGripGap` 1→**-4pt**、静置 3s 隐藏加 0.28s 淡出缩小过渡；③ 横条把手白线 32→**44×4.5**、间距 6→**2pt**、容器 64→76；把手上/下滑快滑改为「**上滑离手关闭小窗 / 下滑离手交还全屏**」；④ 同 App 去重改用 SpringBoard 显示布局（`SBMainWorkspace.currentLayoutState.elements`）判断同名 App 是否被系统全屏打开。
- **自由缩放（v0.1.34 D3 → v0.1.39）**：卡片**外侧左下角 + 右下角各一枚圆弧拉伸手柄**（**v0.1.38 半径 24pt、线粗 5pt 圆头**，
  距卡片角 3pt（**v0.1.70：1pt；v0.1.71：-4pt 紧贴圆角**）悬在卡片外，不占卡片内容，**静态 3s 淡出缩小隐藏、触摸浮卡再出现**），**只在浮卡态显示**（挂靠四角、收纳细条时隐藏），
  **浮卡自由移动靠近屏幕左/右边缘 ≤44pt（**v0.1.70：20pt**）时只显示远离边缘那一枚圆弧**（近左边缘只显右弧、近右边缘只显左弧），
  **v0.1.39：浮卡快贴近屏幕底部（底缝 ≤44pt；**v0.1.70：20pt**）时两枚圆弧都不显示**（底角弧会挤到 Home 条/屏边）；
  出现带 Q 弹缩放（**v0.1.37：0.30→1.36→0.90→1.10→1.0 + 弧线描边画出 + 从卡片角旋转甩出 + 淡入**）、按住鼓起 1.30 + 投影加深、松手弹性回弹（**v0.1.40：只有抓的那一侧回弹，另一侧不再跟着播动画**）；
  按住拖动直接等比缩放（60%~135%，同时不超过屏宽）：拖右下角以左上角为锚点、拖左下角以右上角为锚点，松手记住；
  命中区 40×40（卡片角内 12pt + 卡外 28pt）。
  设置页「窗口大小」可选 紧凑 75% / 标准 100% / 大 115% / 特大 130%，并可关闭「角落拉伸手柄」。
  比例存 `com.yxh41.slip.settings` 的 `cardScale`；只作用浮卡尺寸。**v0.1.38：挂靠（悬挂角落）固定最小尺寸（v0.1.40 起 72×156 = 156×46%）**，画布模型不变。
- 卡片外区域完全穿透（自定义窗口铺满屏，但 `hitTest:` 只认 胶囊 ∪ 卡片可视矩形）。
- 诊断日志：`/var/jb/var/mobile/Library/Preferences/Slip-Diagnostic.log`（512KB 滚动截断）。

## 下一批排期（D 批，按此顺序推进）

1. **D1 收纳条（v0.1.28 已完成）**：小窗收进侧边细条、点按恢复，不占卡片区；复用现有 `SLWindowState` 与胶囊命中区。
2. **D2 设置页（v0.1.30 已完成）**：默认目标/收藏管理、默认形态、自动吸附与手势开关，减少靠发版调参。
3. **D3 自由缩放（v0.1.34 已完成）**：等比尺寸档 / 卡片外侧双底角圆弧拉伸手柄（仅浮卡显示），保持 `SLSceneCanvasSize()` 整屏画布等比缩放模型不变。
4. **D4 双窗口（v0.1.35 已完成）**：单会话 → 最多 2 窗口多会话 + generation 隔离 + 多场景保护槽位。
5. **最终统一打磨**：吸附阈值、点按/双击节奏、挂靠态手感一次收口（按用户要求「最终完成版后再来优化」）。

**明确不做**：卡片内按小窗宽度重新布局的 App 适配（本插件只注入 SpringBoard，无法改目标 App 内部布局，
只能保持整屏画布等比缩放）；QuickPanel 联动动作（跨插件依赖，暂不引入）。

## 私有 API 纪律

`SLPrivate.h` 只声明最小签名，全部调用点先 `respondsToSelector` + `@try`，失败只记日志并 fail-safe；
`FBScene` settings 用 `mutableSettings.mutableCopy` → `updateSettings:withTransitionContext:`。
参考实现：`mlgm66/PullOver-X`（会话状态机与 generation）、`doimty/flyme-multitasking-ios`（原生 Host + Scene 视口）、
`mszhangopopop/gracesplit`（收纳条形态）。

## 逐版记录

- **v0.1.198**：**「更多」选择器过滤没有图标的系统 App + 无图标负缓存**
  - **背景**：v0.1.197 把 `applicationType` 放行到 `System` 后，`allApplications` 里的隐形系统组件/占位项（无图标）也会出现在列表里，网格里是一格空白。
  - **修复（SLConfig.m）**：`SLInstalledApps()` 对 `applicationType == System` 的条目要求 `SLAppIconForBundleId(bid) != nil`，取不到图标直接跳过（记 `noIcon` 计数）；User App 不预查图标、行为不变；日志改为 `[config] 已安装 App 列表 count=%lu（含 User+System，滤掉无图标 %lu）`。
  - **负缓存**：`SLAppIconForBundleId` 增加 `sIconMiss` 集合，取不到图标的 bundleID 记下来，后续调用直接返回 nil，避免列表构建/单元格渲染/设置页重复打图标服务。
  - **验收**：① 扇形「更多」里设置、天气、相机、Safari 等有图标的系统桌面 App 照常可见；空白无图标的系统项消失；② 日志出现 `滤掉无图标 N`；③ 收藏/最近/设置目标列表/搜索正常，无图标项不再出现。
- **v0.1.197**：**P1 冷启动横屏 App 分屏坍塌（开窗首 0.3s 不翻转宿主）+「更多」选择器补回系统桌面 App（设置/天气等）**
  - **P1 根因**：195 日志实证 —— 分屏占位选「抖音极速版」冷启动：scene 一进 LIVE 首帧就报横屏（mask=24 / effective=3），`observeHostedOrientationForGeneration:` 因为 `_lastClientOrientation` 初值 Unknown（不是 Portrait）跳过了「竖→横 0.17s 复看确认」，同毫秒回调窗口 `sl_setVideoLandscape:YES` ⇒ 给刚建好的受保护 scene 写横屏契约 ⇒ 0.23s 后 `[keeper] 受保护 scene 被系统销毁` ⇒ `[window] 托管失败` ⇒ `[split] 退出分屏 视觉框已丢 ⇒ 兜底居中浮卡`（分屏塌成单浮卡）。
  - **修复（SLSceneHost.m）**：① 新增 `_liveSince`（首次进 Live 记 `CFAbsoluteTimeGetCurrent()`，`openBundleId:` / `close` 清零）；② `observeHostedOrientationForGeneration:` 判定出横屏时若 `now - _liveSince < 0.30` ⇒ 直接忽略（不记 `_lastClientOrientation`、不回调窗口、不写宿主契约），记 `[host] 开窗首 0.3s 不翻转宿主 ⇒ 忽略横屏上报 …`，并 `dispatch_after` 到 0.31s 再判一次（既有 0.25s 轮询也会重看）；③ 冷启动首报横屏（`_lastClientOrientation == Unknown`）与「竖→横」一样先走 0.17s 复看确认，不一次采样就翻转；④ `openBundleId:` 顺带清 `_pendingLandscapeOrientation/_pendingLandscapeSince` 防跨会话残留。
  - **系统 App 缺失根因**：`SLInstalledApps()` 按 `applicationType` 只保留 `User`，系统桌面 App（Settings/Weather/Camera… 类型为 `System`）全被滤掉；「更多」与设置目标列表都用它（收藏添加页用的 `SLAllApps()` 没过滤所以那边看得到）。修复（SLConfig.m）：类型白名单改为 `User` + `System`，仍排除 Hidden/Internal/Placeholder 等隐形组件；日志补后缀 `（含 User+System）`。
  - **验收**：① 分屏占位选抖音极速版等冷启动/首帧横屏 App：首 0.3s 不再写横屏契约、scene 不被销毁、分屏不塌；0.3s 后若 App 仍报横屏则按既有路径进混合双窗（0.17s 复看确认后翻转）；② 正常 App 进分屏/浮卡、视频 App 手动进全屏、手动退出横屏、抖音/B 站横竖切换复看防抖全部不变；③ 底角扇形「更多」与设置目标列表出现设置、天气、相机、Safari 等系统桌面 App，点开正常；收藏/最近/搜索正常工作。
- **v0.1.196**：**长按接缝把手替换分屏 App —— 上半/下半分段选择 + 复用分屏会话原地换 App**
  - **交互**：分屏会话（等分或混合双窗，布局生效且未让位）中，**长按接缝把手 ~0.45s（按住不拖）** ⇒ 轻震动（Medium）⇒ 居中弹出选择器：标题「替换分屏 App」+ 顶部 **上半 / 下半** 分段（默认预选**最近活跃那半**），下方照常搜索/收藏/最近/全部选 App；点遮罩/✕/下滑取消，什么都不动。选中后**原位替换**所选半区的 App，另一扇 App、分屏比例、上下互换状态全部保持不变。
  - **触发路径双通道**：① App 前台（系统手势通道）：`globalControlBeganAtPoint:` 识别 `SLControlKindSplitSeam` 时起 0.45s `dispatch_after` 定时器（代次 `sSLSplitLongPressSeq` 在开始拖动/松手/新手势时递增作废），到点仍按住且未拖动（`!sSLGlobalCtlDriving && !sSLSplitSeamDragged`）才弹；② 桌面（本地触摸）：接缝命中视图加 `UILongPressGestureRecognizer`（0.45s / 12pt 容差，`tap requireGestureRecognizerToFail:`），全局通道在跑时让位给全局定时器，两路都有 `picker.isShowing` 互斥。长按触发后松手不再走点按语义（`sl_splitResetRatio` 跳过，比例不回 0.50、`sl_splitResetRatio`/`sl_splitSeamPan`/`sl_splitSeamTap` 在选择器打开期间也直接忽略）。
  - **Picker 扩展**：`SLAppPicker` 新增 `showForReplacingSplitHalf:` + `onPickSplitApp(bid,name,half)`；`SLAppGridController` 加 `halfChooser/halfInitial`，在标题下多排一行「上半/下半」分段（`layoutContent` 顺延 34pt），切换有轻震动与日志；既有 `showForReplacingTopSplit`（QuickPanel「换上分屏」）语义不变。
  - **替换逻辑泛化**：`replaceTopSplitAppWithBundleId:` 改为 `replaceSplitAppWithBundleId:half:`（0 上半 / 1 下半）——按 `_splitSlot`（混合态也按视觉上下标）找目标窗，找不到按 `sSLSplitSwapped` 物理槽兜底；同半区已是该 App 跳过、另一扇已是该 App 忽略（避免同 App 双份宿主）；清键盘/视频横屏状态后复用原会话 `openBundleId:` + `setSplitCanvas:kick:NO` + `sl_refreshSplitLayout:NO`（混合态替换视频窗后自然回等分）。QuickPanel 旧入口改走 `half:0`。
  - **验收**：① 等分分屏长按接缝把手 0.45s 弹「替换分屏 App」面板，分段默认预选最近活跃那半；选 App 后该半原位换新 App，另一扇/比例/换位（轻扫交换后）不变，松手比例不回 0.50；② 切换「下半」再选 ⇒ 只换下半；选到另一扇已开的 App ⇒ 忽略并日志；③ 混合双窗长按接缝同样可用，替换视频窗后回等分；④ 点按接缝仍回 0.50、拖动/左右轻扫/混合态上滑退出/拖进关闭区全都不受长按影响；⑤ App 前台（全局通道）与桌面（本地）两条路径都能弹，不重复弹。
- **v0.1.195**：**边角修复包（外部审查报告 v2 第二批）—— 占位比例跟随（S5）+ TopInset 缓存 TTL（S6）+ 混合 clamp 保底（S4）+ 换位动画收窄（S7）+ 接缝手势改绑类（S8）+ 看门狗简化（N1）+ 设置缓存只读契约（N3）+ CI 版本正则加固（N4）**
  - **S5 占位槽位跟随存盘比例**：`sl_applySplitPendingForWindow` 上半屏占位硬编码 0.5 求解，选中第 2 个 App 后 refresh 走 `SLSplitCurrentRatio()` 重排 ⇒ 存盘比例 ≠0.5 时上半屏预览跳一下。改为占位即用 `SLSplitCurrentRatio()` 求解，占位几何 = 双窗终态几何。
  - **S6 TopInset 缓存加 5s TTL**：v0.1.154 的 `SLSplitTopInsetForScreen` 按逻辑屏尺寸缓存永不失效，状态栏高度会话中途变化（刘海 App 进出等）后分屏顶部让位错位。加 5s TTL：过期重算（每 5s 一次 connectedScenes 遍历），拖动每帧仍走缓存，不回退性能收益。
  - **S4 混合求解 clamp 保底（纯防御）**：`SLSplitSolveMixedLayout` 在极端小 `avail`（<210pt）时 `vh = avail - 120` 会算出 <90 甚至负的视频窗高。保底 `avail = MAX(avail, 210)` + `vh = MAX(90, MIN(vh, avail-120))`；正常 390x844（avail≈741）触发不了。
  - **S7 换位只清自家动画**：`sl_splitSwipeSwap` 里对卡片 layer `removeAllAnimations` 会连键盘/横屏视频路径挂在同一 layer 的在飞动画一起打断。改为只清 `slSwapPosition/slSwapBounds/slSwapTransform` 三个自家 key（键盘/视频路径入口处的全清保留——那里语义就是「清场重排」）。
  - **S8 接缝手势 target 改绑类**：接缝视图是静态单例、跨会话复用，pan/tap target 却绑在首个创建时的宿主实例上。改绑 `SLWindow` 类方法，`sl_splitSeamPan:`/`sl_splitSeamTap:` 内部每次从槽 0 现取宿主做坐标基准，不持有旧对象。
  - **S9 数组尺寸用 SLMaxWindows**：`sl_splitSwipeSwap` 的 `swWin/swPos/swBounds/swTf/swValid` 从魔数 `[2]` 改为 `[SLMaxWindows]`（写入上限仍 `swCount < 2`，换位语义只对两扇成立；纯消除魔数耦合，实际尺寸相同）。
  - **N1 看门狗简化 + 192 心跳退役**：滚动锁看门狗不再依赖交互心跳判断「正常长滑选」——扇形在屏（`sSlArcFanActive && isShowing`）即无限顺延：滚动锁本来就是角手势期间的设计意图、fan 永不永久挂驻由 191 idleGuard（5s）保证、holdOpen 时滚动早已解锁。`SLFanMenu` 的 `_lastInteraction`/`secondsSinceLastInteraction` 全链路退役（唯一读者就是看门狗）。
  - **N3 设置缓存只读契约**：`SLReadSettings` 返回类型收窄为 `NSDictionary`（编译期堵住未来调用方直接改返回字典引入竞态）。不改逐次 copy：写入方 `mutableCopy` 副本 + 整体失效重建的纪律下，读者持旧指针是一致快照，逐次 copy 会把 v0.1.186 消掉的读路径分配（drawRect 每帧 25~30 次）加回来。
  - **N4 CI 版本正则加固**：README 标题版本提取从「整行匹配 `# 轻窗 Slip（PoC · …）`」改为 `sed -n '1s/.*v\([0-9][0-9.]*\).*/\1/p'`，标题文案再改也不空取。
  - **清理（P2-1 残余）**：删 `_dockSwallowTouch` 死字段（`__unsafe_unretained UITouch`，全仓无任何非 nil 赋值，sendEvent 分支恒假）。
  - **验收**：① 存盘比例改 0.30/0.70 后上滑停驻触发分屏占位，上半屏预览高度即最终比例、选中第 2 个 App 后不跳变；② 分屏接缝拖动/轻扫/点按/混合态上滑退出全链路正常（194 日志回归项）；③ 角手势扇形正常展开滑选、正常松手/holdOpen/超时收起后桌面不卡滚动；④ 分屏弹键盘铺满再收回、横屏视频混合窗进出正常；⑤ CI 版本校验三处一致通过。
- **v0.1.194**：**分屏稳定性包 —— 修混合分屏抢触摸（S1）+ 布局自愈（S2）+ 接缝取消误关窗（S3）+ 分屏期间底角手势暂停（S10）**
  - **S1 混合分屏抢触摸（外部审查 P1）**：`sl_controlWindowForPoint` / `hasSlipControlAtPoint` 的横屏分支在 `cornerGripsVisible`（唯一带 `!_splitActive` 的门）**之前**返回 ⇒ 混合分屏里横屏视频窗漏过门：顶部把手能被全局通道拖出槽位（`_splitActive` 仍 YES，把手/圆弧全收着，布局错位）、隐藏的转屏按钮照样能中（点了画面莫名转 90°）。修复：两处命中判定在横屏分支前加 `_splitActive ⇒ continue`（接缝命中在循环前已拦截，不误伤）。
  - **S2 布局自愈（外部审查 P1，与 S1 配对）**：`sl_refreshSplitLayout` 的 `needs` 之前只比「求解输入」（比例/屏尺寸/槽矩形/槽标记），不比实际卡框 ⇒ 任何旁路把卡片挪离槽位（S1 拖走 / 动画残影 / `applyCardVisualFrame:` 旁路）都判 `needs=NO`，0.35s 守护 tick 也拉不回，卡永久停在错位处。修复：逐窗算期望槽位（与落位同逻辑，混合态也校验 `_splitSlot`），比对 `visualCardFrame` 偏差 >1pt 或槽标记不符 ⇒ `slotMismatch` 纳入 `needs`，外部位移在下一 tick 自动拉回；suspended（键盘/横屏让位）时本函数提前 return，不干扰让位几何。
  - **S3 接缝取消误关窗（外部审查 P2）**：全局通道与本地 pan 对手势 Cancelled 都走 `sl_splitDragEnded` ⇒ 拖接缝进顶/底关闭区时来电/控制中心/通知横幅取消，会直接关掉那一扇 App 并交还全屏。修复：新增 `sl_splitDragCancelled` 放弃分支（两处调用点接入）——清 `closeIntent`/`stretch`、比例 cache 清掉回落存盘值（拖动中的实时比例只在内存 `sSLSplitRatioCache`，不写盘）、白条回弹 + 清关闭区视觉，不关窗不存比例。
  - **S10 分屏期间底角手势暂停（拍板项）**：分屏时下半屏是 App 画面，左/右下角整块被扇形手势抢（还 `cancelsTouchesInView`），扇形选中走 `openOrFocusBundleId:` 两槽已满会挤掉分屏一扇。修复：`SLWindow` 新增 `+splitGestureActiveForRadial`（`sSLSplitApplied && !sSLSplitSuspended`），`SLCornerGesturePaused` 开头询问、分屏期间直接暂停（`SLRadialGesture` 本地路径与系统通道两处调用点都生效）。
  - **验收**：① 混合分屏拖视频卡顶部把手不再拖出槽位（0.35s 内被拉回）、点击视频卡上方状态栏区域不再触发转 90°；② 等分/混合分屏里手动位移卡片（如有旁路）下一 tick 自动归位；③ 拖接缝到关闭区时来电/下拉控制中心，恢复后不关窗、比例还原；④ 分屏期间左/右下角滑不出扇形、下半屏 App 角落交互正常；⑤ 退出分屏后底角手势恢复。
- **v0.1.193**：**修滚动锁缓存对账不完备 —— 对账全扫那一刻被外部禁用的容器会漏进缓存（最多 7 轮起手桌面跟手翻页）**
  - **根因（代码审查 + 复检确认）**：v0.1.190 缓存全扫入缓存的条件是 `(homePage || pagingEnabled) && scrollEnabled`；某容器在对账全扫那一刻恰被外部禁用（系统过渡动画/其他 tweak 短暂锁滚动，`scrollEnabled=NO`）就进不了缓存；之后外部解锁恢复，缓存命中路径（只锁缓存里的容器）拿不到它 ⇒ 该容器漏锁。每 8 次起手强制全扫会自愈，漏锁窗口最多 7 轮；窗口数不变时反复出现。另：命中路径不复查 `homePage/pagingEnabled`，容器条件被系统改掉后会「多锁」（无害，解锁恢复，不改）。
  - **修复（Tweak.xm `SLSlArcLockHomeScroll`）**：入缓存与锁定解耦——全扫时「`homePage || pagingEnabled`」即入缓存（不管当时 `scrollEnabled`），锁定动作独立判 `sv.scrollEnabled` 才置 NO 并进 `lockedScrolls`。缓存集 = 条件集，任何时序下命中路径都能覆盖全部满足条件的容器；外部锁着的容器入缓存但不重复锁、解锁路径不碰它（不在 `lockedScrolls`）。
  - **验收**：① 角手势期间桌面不跟手翻页、角落图标照常可点（回归 v0.1.171 行为）；② 连续多次角手势（含跨翻页/开通知中心后再试）滚动锁稳定；③ 上滑停驻、扇形滑选不受影响。
- **v0.1.192**：**修看门狗误伤长滑选导致的扇形挂驻（真机日志定位）+ CI 文件名截断修复**
  - **真机日志根因链（v0.1.190 日志）**：用户在扇形里正常滑选 4s+（反复挑 App）→ 角滚动锁看门狗（v0.1.188）按「最多 2 轮顺延 = 4.5s」假设强制清态（`[arc] 看门狗 ⇒ 强制解锁主屏滚动`）→ `sSlArcFanActive` 被清 → 用户松手时 `SLSlArcFinish` 因 `!sSlArcFanActive` 直接 return → **扇形既不提交也不收起，挂驻在屏上**，只能重新滑新扇形覆盖。看门狗「正常手势不会拖这么久」的假设被真机推翻。
  - **修复（Tweak.xm）**：① 看门狗改**交互感知**——扇形在屏且最近 2s 内有触摸交互（展开/跟手移动/点选都是心跳，SLFanMenu 新增 `secondsSinceLastInteraction`）⇒ 正常长滑选，重置计数无限顺延；只有真正无交互挂死才走原 2 轮 + 清态；② 清态时若扇形还挂在屏上 ⇒ 一并 `retract`（原版只清标志不收画面）；③ `SLSlArcFinish` 松手兜底——`!sSlArcFanActive` 但菜单还在屏 ⇒ 记日志并强制收起。
  - **修复（CI）**：publish job 里 THEOS 打包对三位版本号截断文件名（0.1.190/191 都变 `0.1.90`，两版文件名撞车）→ 改用 `dpkg-deb -f` 读 control 真实版本显式重命名 deb。
  - **验收**：① 扇形里慢速滑选 5~10s 再松手，正常提交/收起，不再挂驻；② 无交互挂驻场景 5s 兜底收起（v0.1.191）+ 看门狗清态兜底；③ 桌面翻页锁正常；④ ci-deb 分支 deb 文件名带正确三位版本号。
- **v0.1.191**：**扇形挂驻兜底 + 移除 [perf] 埋点（干净版）**
  - **真机埋点对比结论（v0.1.190 vs v0.1.189）**：上滑停驻常态扫描 18.8~31.4ms → **窄扫 2.24~2.75ms**（扫过视图 ~1340 → 126，~12 倍）；缓存命中校验 0.02~0.08ms；角区起手缓存命中 **0.07~0.13ms**（全扫 1.16~5.46ms）。优化达标，埋点（三处 `[perf]` 限次日志）全部移除。
  - **扇形挂驻兜底（SLFanMenu）**：真机反馈「扇形滑出后几秒不选会一直停在屏幕上，只能重新滑新扇形」（用户未开启保持挂起）。正常松手未选中应走 retract 收起 ⇒ 判断为松手事件（Ended）被系统吞掉、finish 未执行。新增**无交互兜底计时器**：展开/跟手移动时武装 5s 计时（`_idleGuardTimer`，每次移动重置），到点仍展示且未在收起 ⇒ 强制 retract 并记日志 `[radial] 兜底 无交互超时`；正常收起/关闭/保持挂起（等点选语义不受影响）都会撤销计时器。
  - **验收**：① 底角滑出扇形后不选择，~5s 自动收起；② 正常滑选/点选/保持挂起行为不变；③ 日志不再出现 `[perf]`；④ 上滑停驻流畅度维持 v0.1.190 水平。
- **v0.1.190**：**扫描缓存落地（P1-4/P1-5 第 2 步）—— 基于真机埋点数字的两级缓存**
  - **真机埋点基线（v0.1.189）**：上滑停驻全窗口扫描 **18.8~31.4ms**（~1340 视图 × 50 窗口，超 2 帧预算）⇒ 缓存失效那一帧必卡；缓存命中校验 0.02~0.18ms；角区起手全树遍历 1.34~1.84ms（~3000 视图）。
  - **上滑停驻 窗口级缓存**：命中后记下所在窗口（weak），缓存失效重扫时**先只扫该窗口**（<1ms），未命中再回退全扫（搜索逻辑同一套，只改顺序不改判定）。新增埋点 `[perf] 上滑停驻 上次窗口扫描`。
  - **角区起手 weak 表缓存**：锁过的滚动容器存 NSHashTable weakObjectsHashTable，命中（容器全部仍挂 window 且窗口数没变）直接锁，跳过全树遍历；窗口数变化 / 每 8 次起手强制全扫对账。新增埋点 `[perf] 角区起手 锁滚动(缓存)`。
  - **验收**：① 上滑停驻全流程（悬停确认/右上占位/分屏占位）正常，日志里 `上次窗口扫描` 大量出现且耗时 <<30ms；② 角手势正常锁滚动、桌面翻页恢复；③ `[perf]` 前后对比发回。
- **v0.1.189**：**扫描耗时埋点版（P1-4/P1-5 优化的基线，只加日志不改行为）**
  - 三处 `[perf]` 限次埋点，真机跑一轮拿数字再决定缓存优化力度：
    - `[perf] 上滑停驻 全窗口扫描 耗时=…ms 扫过=…视图 窗口=… 命中=…`（前 12 次）
    - `[perf] 上滑停驻 缓存命中 校验耗时=…ms`（PresentationRect 变换链成本，前 10 次）
    - `[perf] 角区起手 锁滚动遍历 耗时=…ms 遍历=…视图 锁住=…个滚动容器 窗口=…`（前 8 次）
  - **验收**：① 功能行为与 v0.1.188 完全一致（纯日志）；② 上滑停驻 + 底角起手各操作一轮，把 `[perf]` 行发回来。
- **v0.1.188**：**低风险加固包 —— 滚动锁看门狗 + CI 版本一致性校验 + CI 权限收窄**
  - **P2-8 滚动锁看门狗**（Tweak.xm）：角手势锁住主屏滚动后，若手势被系统整段吞掉（handler 一次都没被调用），桌面会一直不能翻页。现在锁定即武装 1.5s 看门狗：仍在跟踪/扇形展开 ⇒ 顺延（最多 2 轮）；否则强制清态 + 解锁并记日志。正常路径走 SLSlArcReset ⇒ 到点时锁已释放，看门狗空转。
  - **P3-3 CI 版本一致性校验**：build 前先比对 `SLConfig.h SL_VERSION` / `control Version` / `README 标题` 三处，不一致直接 fail（人工同步易漏）。
  - **P3-1 CI 权限收窄**：顶层 `permissions: contents: write` 撤掉，build job 只读；发布 ci-deb 分支拆成独立 `publish` job（`needs: build`，仅 push main 触发）单独授写权限 —— PR/fork 不再带写 token。
  - **验收**：① CI 绿（版本校验过、publish 正常出 deb）；② 角手势中断后桌面 4.5s 内必恢复翻页；③ 功能全量回归正常。
- **v0.1.187**：**修 v0.1.186 注销手势同步注册导致的开机安全模式 —— %ctor 必须保持 dispatch_async(main)**
  - **真机崩溃日志（iPhone13,3 / iOS 16.4.1）**：SpringBoard 启动即 SIGABRT 进安全模式。栈：`Slip %ctor` → `SLSlRegisterSystemGesture` → `+[_UISystemGestureManager sharedInstance]` → `-[_UISystemGestureManager init]` 抛 NSException（dyld 初始化阶段，SpringBoard 尚未完成启动）。
  - **根因**：v0.1.186 采纳审查报告 P2-5 把 `%ctor` 的 `dispatch_async(main)` 改成同步直调 —— 判断反了。`_UISystemGestureManager` 在 dyld 初始化阶段不可初始化，原来的 `dispatch_async(main)` 不是「漏早期触摸」的缺陷，而是等 SpringBoard 启动完成的**必要延迟**。
  - **修复**：回退为 `dispatch_async(dispatch_get_main_queue(), ^{ ... })`，并留注释说明为什么不能同步注册。
  - **保留**：v0.1.186 其余全部修复（KVO 主线程、日志时间戳、设置缓存、粒子数、递归锁、场景匹配、数组长度、calloc 判空、弱引用等）不受影响。
  - **验收**：① 重启/ldrestart 后 SpringBoard 正常进桌面（不再安全模式）；② 底角手势、悬浮、设置等全功能正常。
- **v0.1.186**：**按代码审查报告落地一批稳定性/性能修复**
  - **P0**：
    - **KVO 回调切主线程**（SLSceneHost.m `observeValueForKeyPath:`）：不再在 FBS 侧线程直接建 UIView/改窗口内容，非主线程统一 `dispatch_async(main)` 再发布（gen 重校验）。
    - **SLLog 时间戳线程安全**（SLConfig.m）：弃用锁外懒初始化的 NSDateFormatter，改 `gettimeofday + localtime_r` 手拼 HH:mm:ss.SSS，无共享可变状态。
    - **手势状态机弹窗收尾**（Tweak.xm `handleDockGesture:`）：应用选择器显示期间的 return 改为「先强制收尾在途手势」（控制区/悬挂串/扇形跟踪/桌面滚动锁全部复位），不再吞掉 Changed/Ended 留残留。
  - **P1**：
    - **设置读缓存**（SLConfig.m `SLReadSettings`）：首读驻留内存、写盘/重置失效，消除扇形菜单 drawRect 每帧 25~30 次 fopen+parse（60fps 每秒 1500+ 次读盘 → 0）。
    - **尘粒消散粒子数 2800 → 1200**（SLWindow.m）：视觉几乎无差，每帧 CGContextDrawImage 少 ~57%。
  - **P2**：
    - 保护锁改 **PTHREAD_MUTEX_RECURSIVE**（消除锁内消息发送回灌导致的同线程死锁）；`SLClearProtectedScene` 解锁前先取值再记日志。
    - `SLFindScene` 场景匹配收紧为 `sceneID:<bid>-`，排除扩展/小组件场景误抓。
    - `%ctor` 手势注册 `dispatch_async` → 主线程直调 / 非主线程 `dispatch_sync`（不漏启动早期触摸）。
    - `slots[2]`/`wins[2]` → `[SLMaxWindows]`；`calloc` 判空；`sSlHomeSwipeTouch` 改 `__weak`；删除死变量 `sSlDockClaimedTouch`。
  - **验收**：① 打开/关闭浮窗、底角手势、上滑停驻、设置改项后即时生效；② 全屏 App 开浮窗无闪黑（v0.1.185 快照占位回归）；③ 扇形菜单滑动手感不变但不再每帧读盘。
- **v0.1.185**：**修「缩小前还是会闪一下」—— 真凶是整屏盖上了黑底「正在打开…」loading 占位，改用整屏快照当盖屏占位**
  - **真机反馈（v0.1.184）**：缩放前还是会闪一下。→ 提供录屏视频逐帧分析。
  - **逐帧定位**：录屏在 4 次 live-cover 处均有 ~200ms 的整屏暗帧（亮度 196→72），抽帧看是**黑底「正在打开…」转圈占位铺满全屏**——v0.1.184 修掉了淡入闪黑和层级闪黑，但盖屏块之前 `setLoading:YES` 的加载占位还在：盖屏（t+0）→ 黑底转圈整屏 ~0.11s → 内容装上 → 缩。这段就是「缩小前闪一下」。
  - **修复**：盖屏占位改用**当前屏幕快照**（复用 v0.1.179 的 `SLCaptureScreenGhostView()`），塞进卡片内容区（390x844 与快照逐像素一致）：
    - 盖屏瞬间画面零变化（快照 = 刚才的屏幕），loading 转圈不再显示（抓屏失败才回退转圈）。
    - 真内容装好 ⇒ 首帧钩子撤快照换真内容（`live-cover 内容直出`）；关窗时清理残留快照。
    - 期间退桌面在快照下完成，看起来就像 App 一直停在那，随后原地缩成浮窗。
  - **验收**：全屏 App 触发开窗 ⇒ 全程无任何闪黑/占位帧，画面从「App 全屏」无缝变成「同一个画面在缩」。
- **v0.1.184**：**修「缩小前闪一下」+ 去掉「下拉全屏的黑色透明」**
  - **真机反馈（v0.1.183）**：缩小前闪一下，然后再缩小成浮窗；下拉全屏时的黑色透明也去掉一下。
  - **闪黑两处根因与修复**：
    - ① **内容淡入闪黑**：内容装入时 `sceneContainer.alpha 0→1` 淡入 0.20s —— live-cover 盖屏期间等于整屏黑一下再淡入。⇒ live-cover 下跳过淡入，内容装好直接亮出（`live-cover 内容直出`）。
    - ② **退桌面转场从盖子上方闪出**：系统退桌面转场窗在 Slip 常规层级(1001.x)之上，盖屏卡压不住它。⇒ 盖屏期间把窗口抬到 **StatusBar+3**（与整屏虚像同层），开始缩时 `refreshWindowLevels` 恢复常规层级。
  - **去掉展开黑垫**：`_morphBackdrop` 纯黑垫不再创建/淡入（跟手下滑、松手展开两处全去）—— 展开时直接露出底下桌面，真实全屏接管后自然顶替。所有残留引用均为 nil 守卫，无行为影响。
  - **保留不变**：live-cover 主链路（整屏盖住 → 盖着退桌面 → 0.32s 落位 → 0.40s 缩入）、整屏虚像（fsGhost）、画中画抑制、v0.1.127 手感缩入参数。
  - **验收**：① 全屏 App 触发开窗 ⇒ 盖屏→缩全程无闪黑（缩小前不再闪一下）；② 把手下滑展开全屏 ⇒ 不再有黑色半透明垫，桌面自然露出后由 App 顶替；③ 其余路径（淡入、上滑收拢等）行为不变。
- **v0.1.183**：**live-cover 原地缩 —— 卡片先整屏盖住屏幕，把「退桌面」藏在盖子后面，首帧就绪再从整屏缩成浮窗**
  - **真机反馈（v0.1.182）**：还是不一样，怎么得退回桌面，是因为给快捷面板加了按钮又动画的原因吗？
  - **根因澄清**：退桌面**与快捷面板按钮无关**。v0.1.95 起，目标 App 是全屏前台时必须先退回桌面（模拟 Home）再开窗 —— FBScene 的 scene 层只能显示在一处，被 Slip 卡片抓走后系统全屏画面就黑了（v0.1.168→169 修过）。快捷面板按钮（v0.1.137/168）只是走同一条入口，不是退桌面出现的原因。
  - **方案（live-cover）**：不再「先退桌面再开窗」，改为**卡片先以整屏几何盖上屏幕**（真内容/占位、alpha 1、圆角 0）→ `openSessionForBundleId:` 抓走 scene 层那一瞬间屏幕上就是整屏卡 ⇒ 不露黑 → 首帧就绪后**盖着退桌面**（画中画抑制照常）→ 0.32s 落位 → 从整屏缩成浮窗/右上角。视觉上就是原地缩，全程看不到「缩回桌面 → 再冒出来」。
  - **改动**：
    - 新增设置键 **`liveCover`（默认 1=开）**；关闭则回到 v0.1.182 的自然路径（退桌面 → 0.94 屏高淡入缩入）。
    - `openWithBundleId:` 全屏闸门：`liveCover` 开 ⇒ 直接开窗不退桌面不虚像；`dockTopRightFrontmostApp:` 全屏分支同样分流。
    - `sl_openWithBundleId:`：在抓层**之前**插入整屏覆盖块（makeKeyAndVisible + activateWindowSlot + 整屏几何）；公共段 `alpha=0` 加 `!_liveCoverFlow` 守卫；分支 ② 拆三分支（live-cover / 有虚像 / 卡片自缩）。
    - 新增 `sl_liveCoverRevealIfNeeded`（幂等）：盖着退桌面 → `SLDismissSettleDelay`(0.32s) → `sl_startPendingFullscreenShrinkIfNeeded`；1.2s 兜底补退桌面；0.6s 兜底 reveal（首帧迟迟不来也照常退）。
    - 首帧钩子分流：live-cover 下缩只由 reveal 的落位定时器触发，二次首帧绝不提前缩。
    - 关窗清理 `_liveCoverFlow/_liveCoverRevealed`。
  - **保留不变**：v0.1.182 自然路径（`liveCover=0` 时完整可用）、整屏虚像全套（`fsGhost=1`）、自动画中画抑制（`suppressAutoPiP`）、速度门槛 480、经典缩放入场、快捷面板浮窗不自动吸附等。
  - **验收**：① 全屏 App（QQ/抖音）手势/快捷面板触发 ⇒ 画面原地缩成浮窗/右上角，全程无「缩回桌面再出来」、无黑闪；② 抖音全屏悬挂不弹画中画；③ `liveCover=0` 时回到 v0.1.182 手感。
- **v0.1.182**：**全屏缩入动画参数按用户点名回到 v0.1.127 手感 —— 0.94 倍屏高起始 + 淡入 + 0.40s，弹簧放软（damping 0.85、初速 0）**
  - **真机反馈（v0.1.181）**：之前是不是逆放大的方式？→ 是。→ 就按 v0.1.127 那版，弹簧放软点、时长放回 0.40s。
  - **改动（② 分支）**：
    - 起点：正好整屏 → **0.94 倍屏高**（v0.1.127 原始值）。
    - **加回淡入**：`alpha 0 → 1` 与缩放同走（0.40s）。
    - 时长 **0.38s → 0.40s**；弹簧放软：`damping 0.88 → 0.85`、`initialSpringVelocity 0`（柔和收住，无过冲）。
    - **保留**：内容门控（首帧就绪 / 0.22s 兜底才起动画 ⇒ 缩的是真内容不是黑占位）、圆角 0 → 卡片圆角、有虚像时（`fsGhost=1`）虚像缩接管路径不变。
  - **验收**：① 全屏 App 手势/快捷面板触发 ⇒ 系统退桌面后，卡片以 0.94 屏高淡入并 0.40s 柔和缩入浮窗/右上角；② 无黑占位、无过冲回弹。
- **v0.1.181**：**整屏虚像（快照）默认关闭，回到自然路径**；画中画抑制等修复全部保留
  - **真机反馈（v0.1.180）**：快照这种体验还是不如之前的系统自然的。
  - **改动**：`SLGhostShow()` 入口加设置键 **`fsGhost`（默认 0=关闭）** —— 关闭后完全回到 v0.1.178 的自然路径：**系统自己把 App 缩回桌面（真实动画，无冻结画面）** → 0.32s 落位等待 → 卡片内容就绪后从整屏缩成小窗（真内容、无淡入、无过冲、圆角 0 → 卡片圆角）。
  - **保留不变**：① 快照代码与看门狗整体保留（设置键 `fsGhost=1` 可随时重新启用，防冻屏三件套照常生效）；② **自动画中画抑制**（v0.1.179 移植回来的 `SBAllowAutoPIP` 临时抑制，抖音全屏上滑悬挂 / 快捷面板悬挂不再弹画中画）；③ 下滑全屏速度门槛 480、快捷面板浮窗停在浮卡不自动吸附、设置页淡入、经典缩放入场等全部保留。
  - **验收**：① 全屏 App 手势/快捷面板触发 ⇒ 看到的是系统自然的退桌面动画，随后浮窗/悬挂小窗从整屏缩入（无冻结帧、无残留）；② 抖音全屏上滑悬挂仍不弹系统画中画；③ 想再试快照方案时改 `fsGhost=1` 即可。
- **v0.1.180**：**修「快捷面板悬挂冻在整屏快照那一帧不消失」—— 虚像看门狗 + 早退分支撤像 + 关窗竞态重试；抓快照前先收掉 Slip 浮层（消除手势残留）**
  - **真机反馈（v0.1.179）**：① 快捷面板点悬挂，会停留在全屏快照那一帧一直存在，得再触发一次手势才能破局；② 快照里会有手势残留。
  - **先回答「以前怎么可以、现在怎么得用快照」**：v0.1.94 及更早 Slip 是直接把全屏 App 的 scene 抓进卡片、**不退桌面**，所以「原地缩」天然成立 —— 代价是系统全屏宿主与卡片同时显示同一 App（全屏+浮窗双份）、底部退桌面后还黑屏（v0.1.169 的教训）。v0.1.95 起改成**必须先把 App 退回桌面**再开窗，那一下系统转场就看得见了；要把这半秒盖住，唯一可靠的办法就是退桌面前抓一张整屏快照盖在最上层 —— 这是架构约束，不是退化。快照本身只活 ~0.5s（盖上 → 缩 → 落位即撤）。
  - **卡死根因（三条，任何一条都会把虚像留在屏上）**：
    1. `sl_openWithBundleId:` 的「同目标已开着」早退分支**不进任何开窗动画、也不撤虚像**（v0.1.179 只在非全屏分支才撤）；
    2. 复用槽位时上一扇的 `close` 动画（约 0.3s）还没走完，`sl_startPendingFullscreenShrinkIfNeeded` 一看 `_closing=YES` 就把等待状态和虚像**直接吃掉**返回，之后不再有人触发缩放；
    3. 没有任何兜底：只要上面任一条发生，虚像就永远盖在屏幕上（`userInteractionEnabled=NO`，只能靠再触发一次别的操作把它顶掉 —— 正是用户看到的「得用手势破局」）。
  - **改动**：
    - **看门狗**：`SLGhostShow()` 盖上后起 2.0s 定时器，届时虚像还在（没等到缩放接管/没被正常撤下）⇒ 强制 `SLGhostRemove()` 并打日志 `整屏虚像 看门狗超时 ⇒ 强制撤下`；正常撤下会作废看门狗序号。
    - **同目标早退分支**撤虚像（`SLGhostRemove()`）。
    - **关窗竞态**：`_closing=YES` 时不再吃掉等待状态，改为 0.1s 轮询重试直到 close 收尾；窗口真的没了（`!_open`）才放弃并撤虚像；虚像已被看门狗撤掉时自动退回「卡片自己从整屏缩」的兜底。
    - **手势残留**：抓快照前先把 Slip 自己还在屏上的浮层即时收掉 —— 扇形菜单 `dismissNow`、右上占位框/分屏占位 `showTopRightDockHint:NO / showSplitDockHint:NO`（都是即时隐藏，无动画）⇒ 不会被冻进快照。
  - **验收**：① 快捷面板点「右上悬挂」（当前全屏 App）⇒ 虚像原地缩进右上角后消失，**即使哪条路出岔子也不会超过 2s**；② 扇形手势触发全屏 App 开浮窗 ⇒ 快照里不再有扇形菜单/占位框残影；③ 反复快速触发（悬挂→浮窗→悬挂）不会出现冻屏；④ 卡死场景若复现，日志会有 `整屏虚像 看门狗超时 ⇒ 强制撤下`，请把这行连同前后日志发我。
- **v0.1.179**：**「全屏 App 原地缩成浮窗」（整屏虚像过渡，不再先缩回桌面再冒出来）+ 修回抖音全屏悬挂/快捷面板悬挂触发系统画中画**
  - **真机反馈（v0.1.178）**：① 怎么不是原地缩成浮窗，是缩回桌面、再出来成浮窗？② 之前的一个问题：抖音全屏上滑悬挂又会触发画中画了，用快捷面板的悬挂也一样。
  - **根因 ①（为什么必须先退桌面）**：目标就是当前全屏 App 时，Slip 必须先把 App 退回桌面 —— 否则系统全屏宿主与 Slip 卡片会同时显示同一个 App（v0.1.95~98 的既有约束）。于是观感只能是「App 缩回桌面 → 停顿 → 又冒出一张整屏卡再缩」。光改卡片动画解决不了，因为那一下「退桌面」本身就看得见。
  - **改动 ①（整屏虚像）**：退桌面**之前**先抓一张整屏快照盖在最上层（`SLGhostShow()`：独立 `UIWindow`，`UIWindowLevelStatusBar + 3`，与卡片同一套逻辑画布，`userInteractionEnabled = NO` 不吃触摸；快照优先 `UIScreen.snapshotViewAfterScreenUpdates:`，兜底 `_UICreateScreenUIImage()`）。
    - 系统「退桌面」转场全程被虚像盖住 → 用户看到的是 App 还在原地的静止画面；
    - 卡片内容首帧就绪（或 0.22s 兜底）后，**虚像从整屏原地缩到目标位**（0.38s / damping 0.88 / 初速 0，无过冲；圆角 0 → 卡片圆角）；桌面只在虚像缩小的过程中从后面露出来；
    - 虚像落位那一刻真卡片接管（位置/尺寸/圆角完全一致 ⇒ 看不出切换），随后 `SLGhostRemove()` 撤虚像；卡片无虚像时仍走 v0.1.178 的「卡片自己在整屏位缩」兜底。
    - 有虚像时落位等待从 0.32s 降到 0.08s（转场已被盖住，不用等它收尾）⇒ 缩动画立刻接上。
    - 清理：关窗 / 全屏退场超时 / 非该分支开窗 / 抓取失败都会撤虚像，杜绝残留在屏上。
  - **根因 ②（画中画又回来了）**：v0.1.103 那套「临时抑制系统自动画中画（`SBAllowAutoPIP`）」在 **v0.1.114 回到 v0.1.102 基线时被整体去掉**（README 当时写明「明确不包含 v0.1.103~111」），所以抖音全屏一退桌面/一上滑悬挂就会请求自动 PiP；快捷面板的悬挂走 `SLDismissFullscreenForSmallWindow`（模拟 Home）更是必然触发。
  - **改动 ②（移植回来 + 覆盖新路径）**：`SLConfig` 补回 `SLSuppressAutoPiPEnabled / SLSlSetAutoPIPSuppressed / SLSlScheduleAutoPIPRestore`（键 `suppressAutoPiP` 默认开，写 `com.apple.springboard` 的 `SBAllowAutoPIP`，结束恢复用户原值/删键），新增 `SLSlSuppressAutoPiPForDismiss()` = 立刻抑制 + 2.5s 后恢复。
    - `Tweak.xm`：上滑停驻「悬停确认」处 `SLSlSetAutoPIPSuppressed(YES)`，`SLSlResetHomeSwipe` 里 `SLSlScheduleAutoPIPRestore()`（与原 v0.1.103 一致）。
    - `SLDismissFullscreenForSmallWindow` 开头统一 `SLSlSuppressAutoPiPForDismiss()` ⇒ **全屏 App 手势开窗、快捷面板「浮窗」「右上悬挂」、选择器选中**全部覆盖。
  - **验收**：① 全屏抖音/QQ 手势触发（或快捷面板点浮窗/悬挂）⇒ 屏幕**不闪回桌面**，整屏画面原地顺滑缩成浮窗/缩进右上角；② 抖音全屏上滑悬挂不再额外弹出系统画中画小窗，快捷面板悬挂同样不弹；③ 手动点 App 内画中画按钮仍正常；④ 目标不在全屏时行为不变。
- **v0.1.178**：**「全屏 App 缩成小窗」动画重做 —— 正好整屏起缩、等内容首帧、无淡入无过冲**
  - **真机反馈（v0.1.177）**：比如当前全屏 App 是 QQ，手势触发 QQ，动画应该是缩成浮窗啊，丝滑、顺滑。
  - **根因**：目标就是当前全屏 App 时走 ②「全屏逆放大」，但它有三处不像「缩成浮窗」：① 起点只有 **0.94 倍屏高**（凭空冒出一块比屏略小的大卡，不是「App 在缩」）；② `self.alpha = 0` ⇒ **淡入**，观感是「淡入一块新画面」而不是「同一个画面在缩」；③ 弹簧 `damping 0.80 / 初速 0.18` 带**过冲回弹**，且开窗立刻起动画 —— 那时场景层还没挂上，缩的是**加载占位**（黑卡）。
  - **改动（v0.1.178 ② 分支整块重写）**：
    - 起点 `scale = 屏高 / 画布高` ⇒ **正好整屏**，圆角 `0` 平滑收到 `SLCardCornerRadius()`（整屏无圆角 → 卡片圆角）。
    - **去淡入**：卡片先以 alpha 0 停在整屏位，**等内容首帧就绪那一刻直接亮出来**再缩（`didPublishSceneStack` 首帧块调用 `sl_startPendingFullscreenShrinkIfNeeded`，0.22s 兜底超时照样开始，幂等）；`alpha = 1.0` 立即生效。
    - 弹簧改 `0.38s / damping 0.88 / 初速 0`（**无过冲**），`BeginFromCurrentState | AllowUserInteraction`。
    - 分支顺序：`分屏 → 整屏缩成小窗 → 经典缩放 → 悬挂缩角 → 起点弹出 → 通用弹性入场` ⇒ **只要目标是当前全屏 App（手势 / 选择器 / 快捷面板浮窗、悬挂都算），一律走这条缩成小窗**；只有目标不在全屏（例如在桌面点快捷面板按钮）才走 0.88 缩放弹出。
    - 新增静态标记 `sSLNextOpenShrinkFromFullscreen`：快捷面板「右上悬挂」自己退了桌面（`_dockHintWanted=YES` 跳过退场闸门）⇒ 补上 `_openFromFullscreen`，悬挂也能从整屏缩进右上角。
    - 开窗开头清 `_pendingFullscreenShrink`，避免上一次的等待状态/定时器影响换分支后的新开窗。
  - **验收**：① 全屏 QQ 里手势触发 QQ ⇒ 画面从整屏（圆角 0）**无过冲顺滑缩成浮窗**，中途不出现黑卡、不淡入；② 快捷面板点「Slip 浮窗」/「Slip 右上悬挂」（当前全屏 App）⇒ 同样整屏缩成浮窗 / 缩进右上角；③ 目标不在全屏时仍是 0.88→1.0 缩放弹出；④ 扇形/选择器的图标起点弹出、上滑停驻的 `dockMorph`、分屏直入都不变。
- **v0.1.177**：**开窗/悬挂入场动画回到「丝滑缩放」—— 快捷面板按钮不再从整块大卡缩过来**
  - **真机反馈（v0.1.176）**：动画能是丝滑的缩放吗？我记得之前是这种动画，打开浮窗、悬挂等情况。
  - **根因**：v0.1.127 起入口动画被升级成三条「大跨度变形」：② 全屏逆放大（起点是 0.94 倍屏高的黑卡）、`dockMorph`（起点是整屏矩形）、③ 通用弹性入场（0.82 倍 + 上移 14pt + damping 0.72 过冲）。而快捷面板的浮窗/悬挂按钮都是「先退桌面再开窗」⇒ 必然落到 ② 或 `dockMorph`：一块接近整屏的**空卡**缩小，观感是「一大块缩小」而不是熟悉的「卡片弹一下出现」；③ 那套还带上移过冲，也不够丝滑。
  - **改动**：
    - 新增经典缩放分支 ④：`0.88 → 1.0`、**0.28s**、`damping 0.82`、`initialSpringVelocity 0`、**无位移偏移**、`alpha 0→1`（就是 v0.1.34 那套手感），卡片在**最终位置**缩放出现。
    - 新增静态标记 `sSLNextOpenClassicZoom`（消费进 `_classicZoomOpen`）：快捷面板「Slip 浮窗」（`openFloatCardFromExternal:`）与「Slip 右上悬挂」（`dockTopRightFrontmostApp:` 两处开窗）都置位 ⇒ 这两个按钮不再走 ② / `dockMorph`，一律经典缩放。
    - 通用入场分支（其它非手势/非起点入口）同步回调为同一套参数（0.88 / 0.28s / 0.82 / 无位移），去掉 14pt 上移与 0.72 过冲。
    - 保留不变：底角扇形/选择器的图标起点弹出（①）、系统上滑停驻的真实卡片矩形 `dockMorph`、全屏退桌面的 ②（非按钮入口走）、0.32s `SLDismissSettleDelay`。
  - **验收**：① 快捷面板点「Slip 浮窗」⇒ 浮卡在原位 0.88→1.0 轻轻弹一下出现（不再是大黑卡缩小）；② 快捷面板点「Slip 右上悬挂」⇒ 右上角小卡原位缩放弹出（不再从整屏缩进右上角）；③ 扇形手势/选择器/上滑停驻动画保持原样；④ 浮窗仍不自动吸附右下角（v0.1.176）。
- **v0.1.176**：**快捷面板「Slip 浮窗」打开就停在浮卡（不再 0.45s 后自动吸附右下角）+ 其他入口转场压动画排查 + 设置页补入场淡入**
  - **真机反馈（v0.1.175）**：① 快捷面板打开的浮窗会自动吸附悬挂右下角，这个不用，打开浮窗就浮窗就行；② 再查查其他按钮有没有被转场压住的动画。
  - **根因 ①（自动吸附）**：v0.1.125 只把「底角手势」排除在自动吸附外（`_autoDockPending` 里 `!gestureOpen`），QuickPanel 的 `floatFrontmost` 走的是 `openOrFocusBundleId:`（`fromCornerGesture:NO`）⇒ `gestureOpen=NO` ⇒ 内容首帧就绪后 0.45s 自动 `animateCardToFrame:dockFrame(DockedRight)`，也就是用户看到的「自己吸到右下角」。
  - **修复 ①**：新增 `openFloatCardFromExternal:`（`SLWindow.h` 暴露）+ 静态标记 `sSLNextOpenFloatOnly`，在 `openWithBundleId:` 消费进 `_floatOnlyOpen`（全屏退桌面要异步等一轮，标记必须跟着窗活到真正开窗）。效果：**强制 `startState = Float`（忽略 openMode）+ `_autoDockPending = NO`**；快捷面板的浮窗按钮改调它。其余入口（扇形手势、选择器、上滑停驻、`notify open`）行为不变。
  - **排查 ②（其他入口的动画有没有被系统转场压住）**：
    - 所有「先退桌面再开窗」的入口（扇形手势选中、App 选择器选中、快捷面板三个开窗按钮、`notify open`）都收敛到同一个 `SLDismissFullscreenForSmallWindow` + `sl_waitFullscreenExitFor*` 闸门 ⇒ **v0.1.175 加的 0.32s `SLDismissSettleDelay` 已覆盖全部**，不是只有那两个按钮。
    - 扇形手势/上滑停驻：手势本身在桌面（目标非全屏前台）⇒ 不走退场闸门，`_openHasOrigin` 图标弹出 与 系统卡片矩形 `dockMorph` 都不受影响。
    - 选择器：自身有 0.26s 入场 / 0.16s 收起；快捷面板的通知是在 `afterHidden` + 0.08s 之后才发（面板 0.22s 收起已结束）⇒ 不可能互相压住。
    - **唯一真缺陷**：快捷面板「Slip 设置」打开的设置页压根没有入场动画（`makeKeyAndVisible` 直接出现，不是被压住而是从来没有）⇒ 补 0.22s 淡入（`SLAppSettings show` 先 `alpha=0` 再动画到 1），与选择器收起 0.16s 交叠成交叉溶解。
  - **验收**：① 快捷面板点「Slip 浮窗」⇒ 浮窗以浮卡出现并**一直停在浮卡**（不吸右下角）；② 快捷面板点「Slip 设置」⇒ 设置页淡入出现；③ 其余入口（扇形手势、选择器、上滑停驻、右上悬挂）动画与吸附行为不变。
- **v0.1.175**：**下滑全屏速度门槛 650→480 + 修「快捷面板触发的浮窗 / 右上悬挂没有入场动画」**
  - **真机反馈（v0.1.174）**：650pt/s 太高，想下拉全屏要甩得很用力，可以调低一点；另外用快捷面板（QuickPanel）的「Slip 浮窗」/「Slip 右上悬挂」按钮触发的窗口完全没有入场动画（直接就出现）。
  - **根因 ①（速度门槛）**：`SLSwipeMorphDownCompleteVelocity = 650.0` 同时作用于「进入跟手」「松手完成」「兜底快滑」三处 —— 650pt/s ≈ 每帧 11pt，属于很短的爆发甩动，正常下拉很难稳定打到。
  - **根因 ②（没动画）**：两个按钮都要先 `SLDismissFullscreenForSmallWindow`（模拟 Home）把全屏 App 退回桌面，再轮询到「App 不再占全屏前台」的**那一刻立刻**开窗。而 App 不再占前台正是系统「缩回桌面」转场刚开始的瞬间 ⇒ Slip 自己的入场动画整段压在系统转场里，肉眼看到的就是「窗口已经在那儿了」。悬挂更糟：按钮路径 `_dockAnimStartRect` 是 `CGRectZero` ⇒ `dockMorph` 判 NO，连「卡片缩进右上角」这条动画都没走，只剩 0.34s 通用弹性入场。
  - **改动**：
    - `SLSwipeMorphDownCompleteVelocity` 650 → **480**（三处判定一致，其余判据不变）。
    - 新增 `SLDismissSettleDelay = 0.32`：全屏退场完成后先等系统转场收尾再开窗（`sl_waitFullscreenExitForBundleId:` / `sl_waitFullscreenExitForDockTopRight:` 两处，带 `sSLOpenWaitSeq` 失效保护）。
    - 新增 `SLDockMorphStartRect()`：外部按钮触发的右上悬挂用「整块逻辑屏」当过渡起点传给 `openFullscreenAppAsSmallWindow:dockedTopRight:fromCardRect:` ⇒ `dockMorph` 命中，和上滑停驻一样走 0.42s 弹簧缩进右上角。
    - 新增开窗动画诊断日志 `[window] 开窗动画 决策 系统动画=… 手势入口=… 有起点=… 全屏缩回=… 停驻=… 悬挂=… 悬挂起点=… ⇒ <走的分支>`。
  - **验收**：① 正常速度向下甩一下（不用很快）就能进放大跟手并松手全屏；慢慢移动浮窗仍只平移不变形；② 快捷面板点「Slip 浮窗」⇒ 当前 App 缩回桌面后浮窗**带 0.40s 逆放大入场**出现；③ 快捷面板点「Slip 右上悬挂」⇒ 卡片从整屏大小**弹簧缩进右上角**（0.42s）；④ 其它入口（底角扇形、上滑停驻、App 选择器）动画手感不变。
- **v0.1.174**：**修「只想慢慢移动浮窗，往下拖也会先变大再弹回」——慢速向下不再进入下拉全屏跟手过程**
  - **真机反馈（v0.1.173）**：有时只是想移动浮窗，慢慢往下拖也会触发「浮窗变大再回弹」那套下拉全屏过程；希望慢速向下只移动浮窗，明确要下拉全屏才进入。
  - **根因**：`sl_swipeMorphBeginIfNeeded:` 向下分支的进入条件 `if (vy < SLSwipeMorphDownMinVelocity && ay < 64.0) return;` —— 位移一旦 ≥64pt 就不再检查速度，慢慢往下挪浮窗也会进入 `_swipeMorphMode=2`（卡片放大/圆角收缩），松手不够速度又弹回。
  - **修复**：向下进入跟手展开必须满足 `vy >= SLSwipeMorphDownCompleteVelocity(650pt/s)` 且 `v.y > 0`（速度向下）、横向速度不占优；删除 `&& ay < 64.0` 三个豁免。慢速向下位移走普通拖动分支，只移动浮窗不变形。
  - **验收**：① 慢慢向下移动浮窗 ⇒ 浮窗跟手平移停在松手位置（不变大、不回弹）；② 明显快速向下甩（≥650pt/s）⇒ 才进入放大跟手并松手全屏；③ 上滑关闭/拖动吸附/分屏等不变。
- **v0.1.173**：**浮窗下滑展开全屏：提高触发速度门槛（慢速移动/慢拉到临界松手不再触发）**
  - **真机反馈（v0.1.171）**：慢慢移动浮窗都能触发下拉全屏，希望提高移速要求才触发。（v0.1.172 的手感大改已按用户要求整体回退，本版只改速度门槛。）
  - **根因**：`sl_swipeMorphFinish:` 的下滑完成判定里，`t.y >= 96`（相对 pan 起点的总位移）和 `p >= 0.55 && dirVel >= -120` 两条都不看速度 ⇒ 慢速往下挪窗 / 慢慢拉到 55% 以上松手都会直接全屏；兜底快滑 `把手快速下滑` 同样带 `t.y > 96` 无速度判据。
  - **改动**：新增 `SLSwipeMorphDownCompleteVelocity = 650.0`（原 360）；下滑完成条件统一为 `dirVel >= 650 && p >= 0.22`（删掉总位移与慢放两条）；兜底快滑改为 `t.y > 48 && v.y > 650`。跟手放大/圆角收缩、黑垫等其余行为保持 v0.1.171 原样。
  - **验收**：① 慢速把浮窗往下拖/慢慢拉到临界再松手 ⇒ 弹回浮窗、不再全屏；② 明显快速向下甩（≥650pt/s 且进度 ≥22%）松手 ⇒ 正常展开全屏；③ 上滑关闭、拖动吸附、分屏等其它手势不变。
- **v0.1.171**：**修「v0.1.170 之后右下角整块点不动（桌面角落图标 / 相册右下角搜索 / 各 App 右下角按钮）」**
  - **根因**：v0.1.170 为阻止主屏翻页，把角区手势的 `cancelsTouchesInView` 在**按下当帧**置 `YES` 且在判定期一直保持 —— 角区里的一切普通点按都被当成手势串取消掉了，图标、App 右下角按钮全都点不动。
  - **修复**：① 撤销角区 `cancelsTouchesInView` 改动，恢复 `dock && !ctrl`（只有悬挂卡吞串、角区不吞）；拖动越过阈值真正接管扇形时仍保留原有的 `cancelsTouchesInView = YES`（只针对已展开的手势串）；② 新增长按按压期间只锁 SpringBoard 自己的滚动容器：`SLSlArcLockHomeScroll(YES/NO)`（遍历 SpringBoard 窗口树，对 `SBIconScrollView` 或 `pagingEnabled` 的 `UIScrollView` 临时 `scrollEnabled = NO`，`SLSlArcReset()` 里统一恢复）——桌面不跟手翻页，而角落点按/App 按钮完全不受影响。
  - **验收**：① 右下角扇形手势照常拉出、桌面不移动；② 桌面右下角 App 图标、相册右下角搜索按钮、各 App 右下角操作全部正常可点；③ 扇形滑选/松开交还、悬挂卡吞串行为不变。
- **v0.1.170**：**修「底角扇形手势触发时主屏桌面跟着一起移动（翻页/图标被拖动）」**
  - **根因（真机录屏）**：底角扇形走系统手势通道 `SLDockSystemGestureRecognizer`。`handleDockGesture:` Began 命中角区后只置 `sSlArcTracking`，**没有当帧设 `cancelsTouchesInView`**——要等手指沿内/上方向拉过判定阈值、`sSlArcClaimed` 置位后才在 Changed 里设 `YES`。判定期间这根手指仍以普通触摸送进 SpringBoard 的 `SBIconScrollView`，手指往内/上拉（扇形展开动作本身就是横向+纵向位移）被主屏当成翻页/拖页，整页图标跟着横移再回弹；录屏里图标列 x 坐标随每次手势在 46~72px 间漂移。且识别器 `minimumPressDuration=0` 起手即 Began，事后补设 `cancelsTouchesInView` 也救不回已经送出去的触摸。
  - **修复**：① `shouldReceiveTouch:` / `gestureRecognizerShouldBegin:` 里 `cancelsTouchesInView = (dock && !ctrl) || radial`，角区按下的**受理当帧**就取消送往桌面视图的触摸串；② `handleDockGesture:` Began 的角区分支再兜底 `g.cancelsTouchesInView = YES`；③ 判定期「反向位移超余量 ⇒ 交还系统」分支复位 `cancelsTouchesInView = NO`（松手路径原本就复位）。桌面 `SBIconScrollView` 拿不到后续 Moved ⇒ 不再翻页/拖动图标。
  - **验收**：① 右下角按下往左上/上方拉出扇形 ⇒ 主屏页面与图标纹丝不动（只出扇形菜单）；② 扇形滑选图标、松手开窗、未达标松手交还均正常；③ 主屏其它区域正常翻页不受影响。
- **v0.1.169**：**修「QuickPanel 右上悬挂后主界面黑屏、没回桌面」**
  - **根因**：`openFullscreenAppAsSmallWindow:dockedTopRight:YES` 会置 `_dockHintWanted=YES`，而 `openWithBundleId:` 把 `_dockHintWanted` 当成「系统手势已收起全屏」的标记，于是跳过 `SLDismissFullscreenForSmallWindow` 退桌面闸门。上滑停驻手势确实由系统收起全屏，但 QuickPanel 按钮触发时系统没收起 —— Slip 直接抓走前台 App 的 scene 挂到右上角，底下既没有桌面也没有真实全屏画面 ⇒ 黑屏。
  - **修复**：新增 `+dockTopRightFrontmostApp:` 作为外部按钮专用入口：① 目标已由某扇 Slip 窗口托管 ⇒ 直接把该窗切到右上角悬挂（`animateCardToFrame:` + `SLRememberLastDockState`），不重开、不模拟 Home；② 目标正全屏前台 ⇒ 先 `SLDismissFullscreenForSmallWindow` 模拟 Home，再 0.05s 轮询系统显示布局与前台，确认真正离开全屏（3s 重试、6s 超时）后才 `openFullscreenAppAsSmallWindow:dockedTopRight:YES` 落右上角；③ 已在桌面 ⇒ 直接挂右上角。`Tweak.xm` 的 `SL_DOCK_TOPRIGHT_FRONT_NOTIFICATION` 改调新入口。日志 `[window] 右上悬挂 当前全屏 ⇒ 先退回桌面再落右上角` / `[window] 右上悬挂 全屏退场完成 ⇒ 落右上角`。
  - **验收**：快捷面板点「Slip 右上悬挂」⇒ 当前 App 挂到右上角，底下正常显示主屏桌面（不再黑屏）；已有浮窗/悬挂窗时点同一按钮 ⇒ 该窗平滑切到右上角。
- **v0.1.168**：**QuickPanel 联动扩展 —— 右上角悬挂 / 替换上分屏 App**
  - **① `com.yxh41.slip.dockTopRightFrontmost`**（QuickPanel 0.1.67「Slip 右上悬挂」）：Slip 收下通知后现取 `SLFrontmostAppBundleId()`，走 `openFullscreenAppAsSmallWindow:dockedTopRight:YES` 直接把当前全屏 App 挂到右上角（跳过浮卡与提示框）。入口先清 `sSLSplitSession/sSLSplitPending` 并对 `SLAppPicker` 收面板（先清 pending 使取消回调空转），避免被分屏 `splitDirect` 分支劫持到上/下槽。日志 `[notify] dockTopRightFrontmost 前台=<bundleID>`。
  - **② `com.yxh41.slip.replaceTopSplit`**（QuickPanel 0.1.67「Slip 换上分屏」）：分屏会话中调用 `+promptReplaceTopSplitApp` 弹 `SLAppPicker`（标题「替换上分屏 App」，新增 `showForReplacingTopSplit` + 通用 `onPickApp` 回调，选中不再固定开到下半屏）。选中后 `+replaceTopSplitAppWithBundleId:` 按 `sSLSplitSwapped` 找当前上槽窗口，**复用同一条 `SLSceneSession` 原地 `openBundleId:`**（generation 递增 ⇒ 新画面淡入），同步更新托管集合/最近记录并清掉键盘/横屏/快照残留，再按上槽短画布下发 `setSplitCanvas:kick:NO` + `sl_refreshSplitLayout:NO`。不关窗、不播粒子消散，下分屏 App、分屏比例、换位状态全部保持不变；目标已在下分屏时拒绝，避免同 App 双份宿主。日志 `[split] 替换上分屏 App 旧 ⇒ 新 槽=<slot>`。
  - **验收**：① 快捷面板点「Slip 右上悬挂」⇒ 当前全屏 App 直接挂右上角；② 上下分屏中点「Slip 换上分屏」⇒ 弹 App 选择器，选中后仅上分屏换成新 App，下分屏不受影响；③ 接缝左右轻扫换位后再替换 ⇒ 替换的仍是视觉上半屏那一扇。
- **v0.1.167c**：**修「分屏占位 App 选择弹窗弹键盘不避让」+「取消占位交还全屏」**
  - **弹窗键盘不避让（真机反馈）**：55 分屏占位时，下方「选择 App」面板铺在指定矩形里（`panelRectOverride` 非空），`layoutPopup` 走分屏占位分支直接 `return`，跳过了下面的 `_kbHeightLimit` 键盘适配 ⇒ 点搜索框弹键盘时面板不避让，键盘盖住搜索框。修复：分屏占位分支同样接入键盘避让——`_kbHeightLimit>0` 时面板高度压缩到 `MIN(h, MAX(_kbHeightLimit,220))`、顶边贴安全区、中心移到 `topPad + h/2`（整体上移到键盘上方）；键盘收起回原矩形中心。与居中态同款逻辑。
  - **取消占位交还全屏（真机反馈）**：分屏占位没选 App 就关掉弹窗（点 ✕ / 点遮罩 / 下滑），此前 `cancelSplitPendingAndCloseWindow` 直接 `[pw close]` 把上半屏 App 关回桌面。改为复用「关一扇 ⇒ 另一扇交还全屏」的已验证路径：置 `sSLSplitCloseToFullscreen = YES` + `sl_refreshSplitLayout:`，goFull 分支先把短画布复位成整屏、再弹簧铺满 + `closeHandingBack:YES` 交还真实全屏。开头的 `if (!sSLSplitPending) return;` 保持，关开关路径（先清 pending 再收面板）仍不会误关窗。
  - **验收**：① 55 分屏占位，点搜索框弹键盘 ⇒ 选择 App 面板整体上移到键盘上方，搜索框完整可见、可输入；收键盘回原位；② 占位中不选 App 直接关掉弹窗 ⇒ 上半屏 App 丝滑铺满交还真实全屏（不是被关掉回桌面）；③ 占位中选中第 2 个 App ⇒ 仍正常转入双窗上下分屏（交还全屏路径不触发）；④ 关分屏开关时关弹窗不误关上半屏 App。
- **v0.1.167b**：**修「两竖窗误进混合双窗」——横屏判据收窄为 `_videoLandscape`**
  - **根因（真机日志 02:47:36.691）**：v0.1.167 的 `sl_splitIsLandscape` 用「卡片逻辑画布宽>高」当横屏窗判据；但等分分屏上半屏短画布是 390×346（宽本就大于高），被误判成横屏 ⇒ `l0(上卡)≠l1(下卡)` 成立 ⇒ 两竖窗被当成「一横一竖」误进混合双窗（形态=2），把上半屏压缩成 374×173 视频卡。`didPublishSceneStack` 里 `stackLandscape||containerLandscape` 同源误判（占位阶段 02:47:34.605 已出现 `混合横屏画布同步`）。
  - **修复**：横屏窗唯一可靠判据是 `_videoLandscape`（用户点「画面转 90°」进入的横屏视频态），删掉画布宽高比 fallback：`sl_splitIsLandscape` 直接 `return _videoLandscape;`；`didPublishSceneStack` 的横屏分支改用 `if (_videoLandscape)` 替代 `stackLandscape||containerLandscape`。两竖窗短画布 390×346 不再误判，等分上下分屏保持形态=1；真正的横屏视频窗（`_videoLandscape=YES`、画布 844×390）仍正确进混合。
  - **验收**：① 两个竖屏 App 分屏 ⇒ 保持等分上下（形态=1），上半屏不被压缩成小视频卡；② 分屏中某窗点「画面转 90°」转横屏 ⇒ 仍正确切成「视频卡上 + 大卡下」混合；③ 占位阶段日志不再出现 `混合横屏画布同步`。日志 `[split] 分屏布局 形态=1` / `[split] 分屏布局 形态=2`。
- **v0.1.167**：**混合双窗（一横一竖）+ 接缝三向手势 + 横屏互通（B2 形态）**
  - **混合双窗**：分屏会话中恰好一扇「横屏窗」、一扇「竖屏窗」时，自动从等分上下分屏（形态=1）切换为混合布局（形态=2）——横屏视频卡 374×173（16:9 等比）在上、竖屏大卡 374×598 在下，缝 10pt。判定 `sl_splitIsLandscape`（`_videoLandscape` 或分屏卡片逻辑画布宽>高）；`SLSplitSolveMixedLayout` 求解混合几何（`SLSplitMixedVideoBaseH` = 卡宽 × 844/390 反比，视频高 clamp ≥90、大卡高 ≥120）。横屏视频窗画布**保持 844×390 不动**（不写分屏短画布 / 不碰 settings / 不补 0.3s 重排踢），大卡画布按大卡槽位自适应短屏（`SLSplitCanvasForSlot`）。等分态仍是形态=1，两横 / 两竖自动回退 V1；占位期横屏仍走 V1 让位规则。
  - **接缝三向手势（混合态）**：① 左右轻扫 = 视频卡与大卡换位（`sl_splitSwipeSwap` 翻转 `sSLSplitSwapped` ⇒ `videoTop` 翻转，复用两窗卡片移动互换动画）；② 上滑（纵向位移>22pt 或纵向速度>240pt/s 且纵向占优、t.y<0）= 退出双窗保留大卡（`sl_splitMixedExitKeepingBig`：关掉横屏视频窗 + `sSLSplitCloseToFullscreen` ⇒ 大卡丝滑交还全屏）；③ 下滑 = 换位（同左右，方向容错）；④ 上下慢拖不改比例，只给 ±8pt 弹性偏移（`SLSplitMixedElasticMax`，`SLSplitSolveMixedLayout` 的 `offset` 参数），松手 `sl_splitMixedOffsetEnded` 回弹。点按接缝在混合态只清弹性偏移、不改比例。全局通道与本地 pan 两路都实现。
  - **横屏互通**：分屏中某窗 `sl_setVideoLandscape:YES` 且存在 peer 且会话中 ⇒ 不再走「视频横屏接管 ⇒ 本窗退出分屏画布」，直接 `_videoLandscape=YES` + `setHostedLandscape:YES` + `sl_refreshSplitLayout:YES` 进入混合布局；`sl_setVideoLandscape:NO` 回等分分屏。混合会话结束但横屏窗仍在横屏态 ⇒ 还原成居中横屏宽条（不再走等分还原）。
  - **键盘收尾**：收键盘回分屏时若两窗一横一竖 ⇒ 按混合几何取槽位，横屏视频窗画布保持 844×390（`kbMixedVideo` 跳过 `setSplitCanvas`），竖屏窗按大卡槽位切短画布；收尾 `_splitSlot` 按 `视频在上?` 判定（`selfLand==videoTop`）。`didPublishSceneStack` 对横屏画布（`stackLandscape||containerLandscape`）只更新画布、不做短画布 stretch 贴位。
  - **开窗直达**：分屏会话开窗 / 占位第 2 窗时，若另一窗已横屏 ⇒ 新竖屏窗直接落混合大卡槽（`SLSplitSolveMixedLayout` 求 `bR`）。
  - **验收**：① 分屏里把某窗转横屏 ⇒ 自动切成「视频卡上 + 大卡下」，视频画面不变形、16:9 比例正确；② 接缝左右轻扫 / 下滑 ⇒ 视频卡与大卡换位（两窗移动互换动画）；③ 接缝上滑 ⇒ 关掉视频窗、大卡丝滑铺满全屏；④ 接缝上下慢拖只轻微弹性位移、松手回弹；⑤ 混合态弹收键盘、退出横屏回等分、退出分屏回浮窗均正常。日志 `[split] 分屏布局 形态=2`、`[split] 混合双窗 ⇒ 横屏视频窗进入分屏`、`[split] 混合态接缝上滑 ⇒ 退出双窗保留大卡`、`[split] 混合横屏画布同步`。
- **v0.1.166c**：**修收键盘弹簧中段 `托管画布切换`（延迟重排踢）+ 换位动画改回「两窗卡片本体移动互换」**
  - **键盘收起残留问题（真机日志 01:54:09.402）**：v0.1.165 收键盘起手提前下发短屏契约，但 `setSplitCanvas:` 默认 `kick:YES` 仍排了 0.30s 后的延迟重排踢；该踢恰落在弹簧中段（+0.40s）重发 Host 栈，此时 `_kbEarlyCanvasSwitch` 已复位、`_splitActive` 已被弹键盘清 NO ⇒ `didPublishSceneStack` 落进普通 else 分支打印 `托管画布切换 ⇒ 390xH 卡片逻辑=281x608` 并改写 `_card.bounds`/`_card.transform`，与弹簧动画竞争。修复：① 键盘过渡三处 `setSplitCanvas`（弹键盘回整屏 / 收键盘提前下发短屏 / 收尾换短屏）一律 `kick:NO`（短屏 frame 本身是真实尺寸变化，App 在弹簧期间已自行重排，无需额外扰动）；② 新增 `_kbReturning` 闸门，收键盘起手置 YES、弹簧到位收尾前清 NO，期间任何 republish 只更新已挂栈、不改卡片几何（沿用 `_kbEarlyCanvasSwitch` 分支）；关窗 / 横屏放大分流 / 重入均清零。
  - **换位动画改回两窗移动互换**：撤回 v0.1.166b 的「快照滑移淡出」。`sl_splitSwipeSwap` 先抓两窗卡片当前呈现值（`presentationLayer` 的 `position/bounds/transform`，中途连扫从动画帧续接），再无动画落到互换终态（画布是否随槽位切换都经由 `applyCardVisualFrame:` 同一终态），最后给两窗 `_card.layer` 显式加 `CABasicAnimation`（position / bounds / transform，0.34s ease-in-out）从旧呈现值移到新槽位。两槽画布宽恒为 390 ⇒ `transform` 缩放相同，仅 bounds 高与 position 插值：卡片本体上下移动、高度同步伸缩到新槽位，无论高差 <12pt（不换画布）还是 >12pt（换画布）都稳定播放；换画布仍走 `kick:!sSLSplitSwapInProgress`（不补 0.3s 重排踢）。
  - **验收**：① 分屏任意比例下接缝左/右轻扫，两窗卡片本体每次都 visibly 从旧槽平滑移到新槽（0.34s）；② 换位后 0.3s 内容不抖；③ 分屏收键盘全程无 `托管画布切换` / `分屏画布重排踢` 日志、弹簧顺滑到位；④ 调比例、拖顶/底关窗、弹收键盘回槽位行为不变。
- **v0.1.166b**：**修「接缝左右轻扫交换上下」动画时有时无（稳定换位过渡）+ 换位后不再触发 0.3s 画布重排抖一下**
  - **根因（真机日志 01:52:23~01:54:39）**：轻扫换位走 `sl_refreshSplitLayout:YES`，但动画分支条件是 `animated && canvasOK`：① 两槽画布高度常差 2~12pt，`allow` 规则（高差 <12 不换画布）把 `canvasOK` 判为 NO ⇒ 落进无动画的 stretch 分支硬切；② 高差 >12 时 `setSplitCanvas` 同步回调 `didPublishSceneStack` 已用 `applyCardVisualFrameStretch` 把模型几何贴到新槽，随后 `UIView animate` 拍到的起点已是终态 ⇒ 同样无动画（只有画布凑巧相等时才有过渡，所以「有时有有时没」）。
  - **修复**：`sl_splitSwipeSwap` 改为「旧画面快照（`sl_makeAspectGhostAtFrame:`）+ 立即无动画落位新布局 + 旧快照 0.32s ease-in-out 从旧槽滑到新槽并淡出」；无论两窗画布是否相等 / 是否换画布都稳定播放；换位期间置 `sSLSplitSwapInProgress`，`sl_refreshSplitLayout:` 调 `setSplitCanvas:kick:NO`（`SLSceneHost` 新增 `setSplitCanvas:kick:`）——v0.1.166 真机日志显示每次换位后 0.30s 双窗各触发一次 `分屏画布重排踢`（`settings.frame` 390xH-10 → 390xH），内容在换位后再抖/闪一下，现已跳过；退出分屏清理残余快照。
  - **附带日志排查**：分屏拖比例/接缝点按/关窗交还全屏/弹收键盘链路日志正常；仅键盘收起时 `setSplitCanvas` 的 0.30s 延迟重排踢仍会在弹簧中段触发一次 `托管画布切换`（被不透明快照盖住、无可见异常，暂未改动）。
  - **验收**：① 任意比例（0.5 / 0.64 / 0.30 等）下接缝左/右轻扫，两窗每次都稳定播 0.32s 滑移淡出换位；② 换位后 0.3s 内内容不再二次抖动（无 `分屏画布重排踢` 日志）；③ 慢拖调比例、拖到顶/底关窗、弹收键盘行为不变。
- **v0.1.166**：**分屏接缝左右轻扫交换上下 + 白条拖动拉长弹性（B1 / B3；为 v0.1.167 混合双窗铺路）**
  - **B1 左右轻扫交换上下**：按在接缝白条上左右快扫（松手横向位移 >22pt 或横向速度 >240pt/s 且位移 >5pt，且横向位移 > 纵向位移）⇒ 两窗上下互换（`sSLSplitSwapped` 持久保持，之后调比例 / 弹收键盘仍按互换后的位置落位）；轻扫期间不改比例、不触发关闭区；慢拖仍是改比例，拖到顶/底仍进入关闭区关窗。交换不改窗口槽位（`_slot`），只换分屏位置（`_splitSlot`：0 上 / 1 下）：`sl_refreshSplitLayout:` 按 `topIdx` 落位、`openWithBundleId:` 直达槽位、键盘全屏返还槽位、关窗目标判定全部改为按「上槽窗口槽位 = `SLSplitTopWindowSlot()`」取位；退出分屏 / 新会话复位为默认（槽 0 上 / 槽 1 下）。日志 `[split] 接缝轻扫左右 ⇒ 交换上下`。
  - **B3 白条拉长弹性**：按住接缝拖动（纵拖调比例或横拖轻扫）时白条随手指位移拉长加粗（44×5 → 最多 62×7.6，封顶不突增），松手 / 轻扫后 0.22s ease-out 回弹回 44×5；关闭区变红配色不变。
  - **验收**：① 分屏里在接缝上左 / 右快扫 ⇒ 两 App 上下互换（0.25s 过渡，互换后继续拖接缝调比例方向正确）；② 慢拖接缝仍只改比例，拖到顶 / 底仍能关窗；③ 拖白条时轻微拉长加粗、松手回弹；④ 交换后弹收键盘仍回到各自（互换后）槽位。日志 `[split] 接缝轻扫左右 ⇒ 交换上下`。
- **v0.1.165**：**收键盘提前下发短屏契约（三项残留问题的共同时序根因）**
  - **根因**：v0.1.162~164 都在收键盘弹簧**到位后（≈0.8s）**才把远端 `settings.frame` 从 390×844 切回短屏；而 QQ 在 `UIKeyboardWillHide` 那一刻看到的仍是 390×844，先按整屏排好输入框/消息列表，0.8s 后被短屏契约推翻再排一次 —— 这一「先按 844 排、再按短屏重排」的迟到切换，同时制造了收键盘那一闪、输入框落到短槽位外、以及内容错位。
  - **修复**：在 `键盘收起 ⇒ 快照缩入分屏槽位` 起手就提前下发 `setSplitCanvas:kbTargetCanvas`（此刻真内容仍被不透明快照盖住、alpha=0，弹簧 from/to 仍按 390×844 计算，`_kbEarlyCanvasSwitch` 禁止同步 `didPublishSceneStack` 改卡片几何），让 App 在整个 0.8s 收缩期间完成短屏重排，快照淡出时真内容已稳定。
  - **顺带修复**：v0.1.164 的「退出分屏画布重排踢」被 `分屏中弹键盘 ⇒ setSplitCanvas:CGSizeZero` 误触发，在弹键盘全屏时多扰动一次 844→834→844；改为只在 `sl_refreshSplitLayout` 真正退出分屏时显式调用。
  - **验收**：① 分屏收键盘内容平滑回槽位无闪；② QQ 输入框留在槽位底部、聊天记录不空白；③ 用完分屏再开浮窗底部完整。日志 `[split] 键盘收起 ⇒ 提前下发短屏契约`。
- **v0.1.164**：**分屏回浮窗底部缺一块 + QQ 输入框消失/聊天空白 —— 真实尺寸扰动重排**
  - **v0.1.163 二次确认为何无效**：它在 0.35s 后重发的是同一个 `settings.frame`，而 `setFrame:` 对远端 Scene 而言同尺寸是 no-op（文件内 `kickHostedCanvasLayoutForGeneration` 已证实），宿主 App 不会重排。
  - **统一修法**：新增 `SLSceneSession -sl_kickCanvasContract:tag:` —— 给远端 `settings.frame` 一次真实高度扰动（-10pt），0.10s 后还原目标高度并重发宿主栈，强制远端 App 重跑布局契约（不切方向、不重建 presenter）。三处触发：① 分屏画布稳定后 0.30s（QQ 收键盘后按缓存 844 高回弹，输入框落到短槽位外 ⇒ 看不见；tableView contentOffset 错乱 ⇒ 上方空白）；② 同会话退出分屏回整屏画布；③ `sSLSplitCanvasEverUsed` 标记下，关一扇交还全屏后新会话以 390×844 LIVE 时补一次（远端仍按短屏安全区布局 ⇒ 浮窗底部工具栏被裁，拖角圆弧缩放触发重排才恢复的根因）。日志 `[host] 分屏画布重排踢` / `退出分屏画布重排踢` / `分屏后浮窗画布重排踢`。
  - **验收**：① 分屏里 QQ 收键盘后输入框留在槽位底部、聊天记录正常；② 用过上下分屏（含接缝关一扇交还全屏）后再用浮窗，底部工具栏完整不缺块，无需拖角恢复。
- **v0.1.163**：**收键盘闪改成自然单层渐显 + 分屏后浮窗底部缺一块（根因修复）+ QQ 类聊天布局短屏二次确认**
  - **收键盘「闪」的自然化**：v0.1.162 仍是「快照 1→0 + 真内容 0→1」交叉淡入 —— 快照是 390×844 全屏内容等比缩入（顶部对齐），真内容是短屏重排后的布局，两套画面交叉溶解且 alpha 曲线相乘先暗一帧再亮回，所以仍会「闪一下」。改为**单层渐显**：真内容始终不透明地藏在黑底不透明快照下，只以 0.26s ease-in-out 平缓淡出快照，画面自然溶出、无暗帧与内容拍跳。日志 `[window] 键盘交接 单层渐显 ⇒ 快照淡出`。
  - **分屏后浮窗底部缺一块（根因）**：接缝拖到底关一扇、`goFull` 交还全屏那条路径直接 `continue`，跳过了退出分屏的 `_mountedSceneStack.frame` 复位；之后再用底角手势重开浮窗，`didPublishSceneStack` 因主栈复用（`mainChanged=NO`）不会重设 `stack.frame`，内容栈仍是分屏短画布 390×H，只占卡片上半、底部缺一块 —— 拖角圆弧缩放触发重排才恢复。修复：`sl_openWithBundleId:` 非分屏开窗与 `goFull` 分支显式复位 `_mountedSceneStack.frame` 到整屏画布；`didPublishSceneStack` 增加与 `mainChanged` 无关的兜底校验，尺寸不一致即拉回（日志 `[window] 画布栈复位`）。
  - **QQ 类聊天布局**：日志显示分屏短画布下发的 `settings.frame` 从 390×844 反复切 390×403/466，QQ 在 `UIKeyboardWillHide` 后按缓存的 844 高再排一次，输入框落回底部被短槽位裁掉、消息列表 contentOffset 错乱出现上方空白。补发一次 0.35s 后的短屏契约确认（带 seq 防抖，日志 `[host] 分屏画布二次确认`），把回弹的宿主布局重新压回分屏视口。
  - **验收**：① 分屏收键盘不再有暗帧/内容拍跳，是快照平缓溶出；② 用完分屏（含接缝关一扇交还全屏）再开浮窗，底部内容完整，无需拖角恢复；③ 分屏里 QQ 收键盘后输入框回到槽位底部可见、聊天记录不空白（纯 App 侧适配，仍受 QQ 自身对 scene frame 变化的响应程度限制）。
- **v0.1.162**：**分屏收键盘「闪」+ 分屏后浮窗底部缺一块**
  - **收键盘闪的根因**：收键盘回分屏槽位的收尾块里，「快照淡出 + 真内容淡入 + 换短画布」三件事挤在同一帧——真内容在宿主还没完成重排、仍是 390×844 旧全屏布局被硬塞进 390×H 短画布的错误帧上就开始淡入，等宿主下一帧重排完又跳回正确内容，这个「旧全屏被裁 → 正确短画布」跳变就是闪。改为：先换短画布（`sl_setCanvasSize` + `_card.bounds` + `_mountedSceneStack.frame` + `setSplitCanvas` 通知宿主），真内容继续被快照盖住、alpha 保持 0；0.15s 等宿主重排完成后，再淡出快照、淡入真内容。
  - **分屏后浮窗底部缺一块的根因**：分屏中弹键盘让位时把 `_preSplitVisualValid = NO` 清了，收键盘回分屏又不恢复，最终退出分屏时 Float 分支 `if (_preSplitVisualValid)` 为假 ⇒ 不恢复视觉框，`_card.transform` 残留收键盘时的非等比 scale（约 1.331/0.646、center 停在槽位）⇒ 浮窗变满宽 + 高仅一半的矮宽条。改为：弹键盘让位**不再清** `_preSplitVisualValid`（进分屏前的浮卡视觉框保留到真正退出分屏）；并在退出分屏 Float 分支补兜底——视觉框已丢时退回居中浮卡。
  - **验收**：① 分屏任一窗收键盘，内容平滑回槽位、无那一瞬的「旧全屏被裁」闪；② 用过分屏（含分屏中收过键盘）后再用浮窗，浮窗是正常居中浮卡、底部内容完整不缺一块。
- **v0.1.161**：**收键盘闪黑 + 分屏后浮窗缺底部 + 分屏占位展开时隐藏右上悬挂框**
  - **收键盘闪一下黑**：收键盘瞬间 scene 的键盘 layer 正在移除/重排，`snapshotViewAfterScreenUpdates:NO` 抓到未提交的旧 backing（瞬时黑）；等比快照改 `afterScreenUpdates:YES` 强制先渲染一帧抓稳定内容，且 clip 底改回黑底（若 remote 内容在 scene 层重建瞬态下短暂透明，露出统一黑底而非透出窗口背景的「半透明黑」闪烁）。
  - **分屏后浮窗缺底部一块**：分屏期间 `_mountedSceneStack` 被设成短画布（390×H），退出分屏复位时只回了卡片 bounds 与 sceneContainer bounds、没回 `_mountedSceneStack.frame`，内容只占顶部 H、底部露黑；退出分屏复位补上 `_mountedSceneStack.frame = 整屏画布`。
  - **分屏占位展开时右上悬挂框仍显示**：上滑悬停同显右上悬挂 + 左上分屏两个占位框，卡片碰到左上分屏框展开成上半屏大槽时右上框还在、两个大框重叠干扰；改为分屏占位展开（splitHot）时隐藏右上悬挂框、移开收回小角标后右上框再出现（恢复时带当前 hot 状态）。
  - **验收**：① 分屏任一窗收键盘无黑闪；② 退出分屏后保留的浮窗内容完整、不缺底部；③ 上滑悬停卡片碰到左上分屏框时右上悬挂框消失、移开后再出现。

- **v0.1.160**：**分屏收键盘/拉回全屏的内容快照改「等比裁切」，彻底消除压扁/拉长变形**
  - **根因**：收键盘（全屏 390×844 → 分屏槽位 374×378）与拉回全屏（374×378 → 390×844）两个过渡都用 `snapshotViewAfterScreenUpdates` 快照 + autoresizing 拉伸（scaleToFill），宽度几乎不变、高度却差一倍多，内容被纵向压扁/拉长，到位换画布后才恢复正常（用户反馈「变直角窗收缩、内容被压扁后图标才正常」「拉回全屏被拉变形后才恢复」）。
  - **收键盘改等比缩入**：新增 `sl_makeAspectGhostAtFrame:contentSize:cornerRadius:` 等比快照——快照按「宽度对齐、顶部对齐、底部裁切」布局（`SL_LayoutAspectContent`），从全屏缩到扁宽槽位时内容始终保持 390:844 宽高比、只裁底部；动画用 `SL_SetAspectGhost` 同步重排（不再是 `csnap.frame = kbTargetSlot` 的 scaleToFill）。
  - **拉回全屏改等比放大**：`closeHandingBack` 的 Expand 分支改用等比快照，放大铺满宽度、顶部对齐，底部由既有黑垫过渡、0.04s 后交还真实全屏；浮卡→全屏因比例一致不受影响。
  - **验收**：① 分屏收键盘内容平滑等比缩入槽位、图标全程不变形；② 拉回全屏内容不再被纵向拉长、放大过程不变形；③ 把手下滑交还全屏（浮卡→全屏）仍无缝。

- **v0.1.159**：**分屏拉全屏改为「交还真实全屏」+ 收键盘改「快照缩入」**
  - **分屏拉全屏不再是浮窗**：v0.1.158 关掉一扇后，另一扇 `animateCardToFrame:` 铺满全屏但仍是浮窗（`374×810`），既不是真全屏、又会盖住后续手势新开的浮窗（日志 `09:47:52 交互盾恢复浮卡 卡={{8,17},{374,810}}`）。改为复用「把手快速下滑交还全屏」的 `closeHandingBack:YES + SLCloseStyleExpand`：快照弹簧铺满 + 0.04s 后交还真实全屏 app，幸存窗关闭、让出整个屏幕。
  - **收键盘更自然（去模糊）**：不再用 0.88 模糊遮瑕盖过渡，改为「内容快照缩入」——收起瞬间抓全屏内容快照，随卡片弹簧缩到分屏槽位，底下真内容先隐、同步换短画布重排；快照到位淡出、淡入已正确重排的分屏内容，无压扁变形、无模糊残留。
  - **快照防泄漏**：新一次键盘过渡前 / 关窗时 / 横屏放大提前返回路径都会清掉快照并恢复内容透明度。
  - **验收**：① 分屏接缝关一扇，另一扇弹簧铺满并交还真实全屏（非浮窗）；② 收键盘内容快照平滑缩入槽位、无压扁无模糊；③ 用过分屏后再手势开浮窗显示完整（不再被巨浮窗盖住）。

- **v0.1.158**：**修复浮卡被整屏基座撑大 + 分屏拉回全屏动画(标记时序) + 拖动遮瑕残留 + 收键盘变形**
  - **手势浮窗几乎满屏**（v0.1.157 回归）：`splitDirect` 改动把非分屏开窗的 `_card.bounds` 从基准浮卡尺寸 `SLCardFloatSize()`(281×608) 误设成画布尺寸(390×844)，`scaledFloatSize` 按整屏基座 × cardScale 再夹到 374×809，几乎占满全屏；改为非分屏开窗 bounds 回到 281×608、`sceneContainer` 保持整屏画布，浮卡按设置比例正常显示。
  - **分屏拉回全屏动画有问题**：`sl_expandSplitToFullscreen` 原本先 `setSplitCanvas:CGSizeZero` 再打 `_splitExpandToFullscreen` 标记，republish 先到、标记后到，`didPublishSceneStack` 的 expandToFull 分支永不触发，只能 0.6s 后走兜底弹簧（日志 `09:22:46.211 兜底弹簧`）；改为**先打标记再切画布**，republish 到来时 expandToFull 分支立即锁矩形 + 弹簧铺满。
  - **模糊残留**：接缝拖到顶/底关闭一扇时 `sl_splitDragEnded` 提前 return，幸存窗 0.68 拖动遮瑕未清；改为该分支先清掉所有窗口遮瑕再关 victim，`sl_expandSplitToFullscreen` 兜底也补一次清理。
  - **收键盘变形**：收起弹簧期间画布仍整屏(390×844)，内容非等比压扁进分屏槽位才在到位后换短画布恢复正常；改为收起时加 0.88 模糊遮瑕盖住过渡、到位换短画布后淡出（弹键盘那条路仍无遮瑕），并保证收尾/兜底都清掉不残留。
  - **退出分屏 bounds 复位**：正常退出分屏时卡片逻辑 bounds 复位回 281×608（分屏期间被设成短画布 390×H），避免后续浮卡按短画布基座计算而缩小变形。
  - **验收**：① 底角手势打开浮卡回到设置比例（不再满屏）；② 接缝关一扇另一扇从原槽位一次弹簧铺满（无 0.6s 停顿）；③ 全程无模糊残留；④ 分屏收键盘无压扁变形。

- **v0.1.157**：**键盘过渡去模糊（几何精确对齐）+ 关一扇铺满全屏改为「等画布切整屏再弹簧」+ 分屏直接入场 + App 选择弹窗键盘适配（搜索框始终可见）**
  - **弹/收键盘不再用模糊**：用户反馈「弹键盘是不是可以不用那个模糊」——弹出时起点视觉矩形精确对齐分屏槽位（`kbFromSplit` 非等比 `CATransform3DMakeScale` 作为弹簧起点，不再清 mask 后先撑到 809pt 再弹），收起时画布保持整屏、非等比弹簧直接落回原槽位、到位才换短画布；全程零遮瑕、零跳变。拖接缝时的 0.68 模糊遮瑕保留（那条路仍需要）。
  - **关一扇 ⇒ 另一扇铺满全屏（消除二次跳变）**：v0.1.156 在画布还是短屏时就启动弹簧（目标几何按短画布算错，随后 republish 又改 bounds ⇒ 中途跳变）；改为 `sl_expandSplitToFullscreen` 先打 `_splitExpandToFullscreen` 标记等画布 republish，`didPublishSceneStack` 的 expandToFull 分支先 `applyCardVisualFrameStretch:` 把视觉矩形锁回原槽位，再从槽位弹簧铺满全屏（带 0.6s 兜底定时器防 republish 未到）。
  - **打开分屏直接入场**：分屏会话中开窗（`splitDirect`）直接以槽位矩形 + 短画布出现（`applyCardVisualFrame:` 落位），不再先弹居中浮卡再跳到分屏。
  - **App 选择弹窗键盘适配**：原实现键盘弹出时面板整体上移最多 200pt，标题行/胶囊搜索框被顶出屏幕外（「想用搜索时看不到搜索框」）；改为压缩面板高度并整体收进「安全区顶 ~ 键盘上沿」之间（`_kbHeightLimit` + 顶边贴安全区），标题与搜索框始终可见，网格部分被键盘遮挡可滚动，收起键盘恢复原尺寸。
  - **验收**：① 分屏弹/收键盘无模糊、无变形、无跳变；② 接缝关掉一扇，另一扇从原槽位一次性丝滑铺满全屏；③ 上滑停顿进分屏时两个 App 直接落在上/下半屏；④ 底角手势「更多」弹窗点搜索，键盘弹出后标题与搜索框仍可见。

- **v0.1.156**：**模糊遮瑕消除键盘过渡闪烁/变形 + 拖接缝内容不再变大 + 关一扇另一扇丝滑全屏**
  - **键盘过渡根因（v0.1.155 日志 `08:02:04.524` / `08:02:08.061`）**：弹键盘时宿主先把画布从 `390x346` 切成 `390x844`，`didPublishSceneStack` 的分屏分支仍按 `_splitCardFrame` 等比（宽度）缩放，卡片瞬间被撑到约 `374x809`（而不是 `374x332`）；收起时提前切短画布又被 `键盘=有` 的 stack 改回 `390x844`，弹簧等比目标同样撑成 `809pt` 高，到位才突变回 `332pt` —— 这就是「洗菜」与分屏窗变形。
  - **修法**：① 画布突变时 `didPublishSceneStack` 改走 `applyCardVisualFrameStretch:`（cover + 圆角 mask 把视觉矩形锁在原槽位）；② 新增模糊遮瑕层 `_splitVeil`（`UIBlurEffectStyleRegular`），弹/收键盘全程 0.88 透明度盖住过渡、收尾 0.18s 淡出；③ 收起弹簧期间画布保持 `390x844`，用**非等比** `targetTransform` 精确落到原分屏槽位，到位后才换短画布并恢复等比（视觉矩形不变，零跳变）。
  - **拖接缝不变大**：新增 `applyCardVisualFrameDrag:`，宽度比例恒定（内容完全不缩放）、只裁可见高度，拖动中两窗同步盖 0.68 模糊遮瑕，松手换一次画布后淡出显示清晰重排。
  - **关一扇 ⇒ 另一扇全屏**：`sSLSplitCloseToFullscreen` 标记接缝关窗，剩余那扇不再还原进分屏前的浮卡/挂靠几何，而是清 mask + 模糊遮瑕下 `animateCardToFrame:` 弹簧铺满全屏。
  - **验收**：① 分屏弹键盘/收键盘全程无高度突变或变形闪烁；② 拖接缝内容不再被放大，松手淡出即清晰；③ 拖接缝关掉一扇，另一扇平滑放大到全屏。

- **v0.1.155**：**小角标起步、向左碰到再展开上半屏预览 + 拖动内容不拉伸 + 键盘一步过渡 + 更远才关窗**
  - **两段式分屏占位**：回到 v0.1.153 与右上角悬挂同尺寸的小角标（`SLSplitHintSmallFrameForBounds`，左上镜像 84×168、18pt 圆角、22pt 图标、「向左分屏」），不再一上来就铺满上半屏；只有卡片中心偏左（<46% 屏宽）、高度缩到 ≤80% 屏高且与小角标相交，才 `setExpanded:YES` 弹性展开为 `SLSplitHintExpandedFrameForBounds` 的上半屏槽位预览（30pt 圆角、34pt 图标、蓝紫高亮、「松手分屏」）；离开则收回小角标。
  - **拖动不变形**：`applyCardVisualFrameStretch:` 不再非等比拉伸卡片；改为等比 `MAX(w/bw, h/bh)` cover 缩放 + 顶部对齐 + `CAShapeLayer` 圆角 mask 把可见区域裁到槽位矩形。拖动中 App 内容比例恒定、只是取景框在动；松手/切回普通布局时 `applyCardVisualFrame:` 清掉 mask 并补画布重排，彻底消除「拖时拉变形、停了才正常」。
  - **键盘动画一步到位**：① 分屏弹键盘不再先瞬间跳回浮卡位，直接从当前槽位弹簧铺满全屏（清 mask、清 `_splitCardFrame`）；② 收起键盘时若分屏会话还在，先把画布切回短屏、弹簧目标直接设为原分屏槽位，不再「先缩成浮卡再跳回分屏」两段跳变。
  - **关窗门槛收远**：`SLSplitCloseGateTop/Bottom` 由 `0.22/0.78` 收到 `0.10/0.90`，超过 0.30~0.70 正常比例后还要再滑约 150pt 才进入关闭区（白条变红 + 待关窗变暗 + 轻震动），防误关。
  - **验收**：① 上滑停顿后左上角是小角标，卡片向左碰到才展开上半屏大预览；② 拖接缝全程内容不拉伸，松手只重排一次；③ 分屏弹键盘从当前槽位直接铺满全屏、收起直接回原槽位；④ 需要拖到接近屏幕顶/底才关窗。

- **v0.1.154**：**占位框按分屏槽位比例绘制 + 更丝滑的拖动/落位 + 修复分屏弹键盘被下层窗挡住**
  - **占位框比例**：v0.1.153 的左上角分屏占位沿用了右上角悬挂的小角标（84×168），拖进去要贴着左上角找很久。现在 `SLSplitHintFrameForBounds` 直接用 `SLSplitSolveLayout(scr, 0.5)` 的**上半屏槽位矩形**（左 8 / 右 8 / 顶状态栏底+6、高度 = 上半槽 ≈ 374×386），与真正分屏的上半屏卡片几何完全一致；`SLDockHintView forSplit:` 配套改成 30pt 圆角、28pt 虚线圆角、34pt 分屏图标、15pt 文案，常态半透明 0.22、碰到变蓝紫 0.44 + 高亮虚线 +「松手分屏」+ 1.06 倍弹性反馈。就绪门槛改成「卡片高度缩到 ≤72% 屏高且与上半槽相交」（避免刚悬停确认、卡片 87% 屏高天然覆盖上半槽就误判就绪）；大分屏占位与小悬挂占位同时命中时按**卡片中心偏向**裁决（偏右悬挂、偏左/居中分屏）；大占位窗口层级设为 `Alert+90`（小悬挂 `Alert+91`），两个框重叠时右上角小框始终清晰可见。
  - **更丝滑 / 更自然**：① `SLSplitTopInsetForScreen` 按逻辑屏尺寸缓存 —— 拖动每帧都调求解器，不再反复遍历 `connectedScenes` 读 `statusBarFrame`；② 松手落位时如果目标画布高度与当前只差 **<12pt** ⇒ **不换画布**，接受 ≤3% 的极轻微拉伸，省掉两份 App 同步重排（小幅度调比例完全不掉帧，大跨度才补一次画布）；③ 拖进关闭区时除白条变红外，待关那扇窗**变暗到 72% + 轻震动**，退出关闭区/松手复原。
  - **修键盘遮挡**：分屏里某扇弹键盘时 v0.1.151 会让它铺满全屏输入，但它的 `windowLevel` 仍按活跃槽排，下面那扇一旦被点到就成了活跃层级（1001.2 > 1001.0）盖在键盘上。现在 `refreshWindowLevels` 把 `_keyboardFullscreen` 窗固定提到 `UIWindowLevelStatusBar + SLWindowLevelActive + 1.0`（仍低于选择器 1002），`activateWindowSlot` 在另一扇全屏输入期间拒绝切换活跃槽，进入/退出键盘全屏（含真横屏放大）都立即刷层级并置 key/恢复常态。
  - **验收**：① 上滑停顿后看到右上角小悬挂框 + **上半屏大分屏框**（比例与真正分屏上卡一致）；把缩小卡片拖向上半屏 ⇒ 大框蓝紫高亮「松手分屏」，松手进分屏；改拖右上角小框 ⇒「松手悬挂」，松手右上角挂靠；② 拖接缝微调比例松手 ⇒ 无 `分屏画布` 重排日志、卡片跟手；大跨度松手只补一次画布；③ 拖到关闭区 ⇒ 白条变红 + 待关那扇变暗 + 轻震动，松手关窗；④ 分屏中在任一扇打开输入框 ⇒ 该窗铺满全屏输入、**另一扇（包括下面那扇）不再盖住键盘**，键盘收起后自动回分屏。

- **v0.1.153**：**上滑停顿：右上角悬挂与左上角分屏占位共存（两个占位框都画出来 + 接触反馈分流）**
  - **v0.1.152 的问题**：分屏开关开着时直接把右上角悬挂占位框禁掉了、松手无条件进分屏 —— 用户要的是**两种操作共用同一个「全屏上滑停顿」手势**，拖到左上角触发分屏、拖到右上角触发悬挂，两个框都要画出来、碰到都要有反馈。
  - **左上角分屏占位框**：`SLDockHintView` 加 `forSplit:` 变体（分屏图标 + 蓝紫高亮底 + 高亮虚线，文案 `拖至此处分屏` → 碰到变 `松手分屏`，同样 1.06 倍弹性放大反馈）；新增独立全穿透窗口 `SLEnsureSplitHintWindow` / `sSLSplitHintWindow` / `sSLSplitHintView`，几何 `SLSplitHintFrameForBounds` 与右上角悬挂占位**等大、等上下边距、左右对称贴左上角**。SLWindow 新增公开接口 `showSplitDockHint:hot:` / `pointInSplitDockHint:` / `splitDockHintFrameInScreen` / `cardRectTouchesSplitDockHint:`（沿用右上角「卡片宽度 ≤ 屏宽 60% 且与占位框外扩 8pt 相交」的就绪门槛）。
  - **共存与分流**：`Tweak.xm` 悬停确认时右上角悬挂占位**照常显示**，仅当 `splitLayout` 开着再一起显示左上角分屏占位；`SLSlHomeSwipeHotAtPoint` 同时返回 `hot`（右上）与 `splitHot`（左上），`SLSlHomeSwipeRefreshHot` 各自维护 `sSlHomeSwipeHot` / `sSlHomeSwipeSplitHot` 并分别刷新两个占位框的高亮；松手**按卡片接触哪个框分流**：左上角 ⇒ `[SLWindow openFullscreenAppAsSplit:]`（App 进上半屏 + 下方选第 2 个 App），右上角 ⇒ 原 `openFullscreenAppAsSmallWindow: dockedTopRight:YES`（直接悬挂右上角，带卡片矩形弹簧过渡），都没碰到 ⇒ 交还系统正常回主屏。`SLSlResetHomeSwipe` / 回落取消 / 两条触发分支统一隐藏两个框。
  - **验收**：① 设置「上滑停顿分屏」打开；② 全屏 App 底部中段上滑停住 ⇒ **同时看到右上角「拖至此处小窗」与左上角「拖至此处分屏」两个占位框**，日志 `显示右上角悬挂占位 + 左上角分屏占位`；③ 把缩小跟手的系统卡片拖向左上角 ⇒ 左上框变蓝紫高亮 +「松手分屏」+ 放大反馈（日志 `卡片接触左上角分屏占位框`），松手进分屏占位与下方 App 选择面板；④ 同样一次上滑改拖向右上角 ⇒ 右上框变亮 +「松手悬挂」，松手直接右上角悬挂小窗（与以前完全一样）；⑤ 停在中间哪个都不碰就松手 ⇒ 正常回主屏、两个框都消失；⑥ 关掉「上滑停顿分屏」开关 ⇒ 只剩右上角悬挂占位，行为与旧版一致。

- **v0.1.152**：**分屏拖动不再卡顿（丝滑）+ 触发改成「全屏 App 上滑停顿」（OPPO 式）+ 拖接缝到顶/底关窗**
  - **卡顿根因（v0.1.151 日志 `02:38:54`~`02:38:56`）**：拖动接缝时每 0.10s 给两窗各写一次 scene frame + 重排宿主栈 + 补画布（`[host] 分屏画布 390x418 ⇒ 390x490`、`[split] 分屏画布同步`），也就是**两份 App 每 0.1s 全量重排一次**，主线程直接被压死。
  - **改法 ①（拖动中不换画布）**：`sSLSplitSeamDragged` 期间**绝不**调 `setSplitCanvas:`，改走新方法 `applyCardVisualFrameStretch:`（按槽位矩形**非等比**缩放卡片，宽度始终铺满、画面短暂纵向跟手）；拖动标记 `sSLSplitCanvasStale` 记「画布还欠一次」，松手（`sl_splitDragEnded` 先把拖动标记清掉）后那一帧才补一次画布并回到 `applyCardVisualFrame:` 等比落位（不拉伸）。拖动中不再节流、不再退回 fit 居中。接缝拖动日志改成「比例没变也走一遍刷新」但只在比例真的变了才打日志。
  - **触发改成 OPPO 式（不再用两扇悬挂窗自动分屏）**：`sl_refreshSplitLayout:` 里 `want` 改成 **`splitLayout 开关 && (sSLSplitSession || sSLSplitPending)`** —— 只有「上滑停顿发起的这一次分屏」才会上下分屏，两扇窗各自摆着不再自动分屏（会话在退出分屏时清掉）。
  - **改法 ②（上滑停顿 ⇒ 上半屏占位 + 下方选第 2 个 App）**：`Tweak.xm` 的悬停确认/松手两处，`splitLayout` 开着时不再出右上角悬挂提示框、`SLSlHomeSwipeRefreshHot` 直接跳过，松手调新入口 `+[SLWindow openFullscreenAppAsSplit:]`：把当前全屏 App 开成 slot 0 窗并置 `sSLSplitSession/sSLSplitPending/sSLSplitPendingSlot`（`_dockHintWanted=YES` 跳过「等全屏退场」那步，`_dockHintActive` 按 `sSLSplitPending` 压掉），0.35s 轮询/开关拨动时 `+sl_applySplitPendingForWindow:animated:` 把它铺成**上半屏**（比例 0.5、短屏画布、`[split] 分屏占位 上半屏=… 下方选 App 区=…`），同时 `[[SLAppPicker shared] showInFrame:下半槽]` 在下方弹出 App 选择面板。
  - **选择器支持「装在指定矩形里」**：`SLAppPicker` 新增 `-showInFrame:`、`onCancel` 回调、`_splitMode/_picked`；`SLAppPickerPopupController` 新增 `panelRectOverride`（面板铺在该矩形里，居中算法绕开）与 `dim`/`blur` 属性（分屏占位时两者隐藏，上半屏那个 App 照常可见）。选中 App ⇒ `_picked=YES` 后走 `[SLWindow openOrFocusBundleId:]` 开在另一半 ⇒ 凑齐两窗自动进入上下分屏（`[split] 分屏占位 ⇒ 第 2 个 App 已开，转入双窗上下分屏`）；取消（点面板外 / ✕ / 下滑 / ⚙︎）⇒ teardown 里调 `onCancel` ⇒ `+[SLWindow cancelSplitPendingAndCloseWindow]` 收回上半屏那扇窗（占位已结束时该调用直接返回，不会误关窗）。
  - **改法 ③（拖接缝到顶/底关窗）**：`sl_splitDragToY:` 先算 `raw` 比例，`raw ≤ 0.22` ⇒ 关闭意图=关上面那扇、`raw ≥ 0.78` ⇒ 关下面那扇（比例仍夹 0.30~0.70 做布局），进入/离开关闭区时白条变红/复原（`sSLSplitSeamBarHot`）并打 `[split] 接缝进入关闭区 ⇒ 松手…`；松手 `sl_splitDragEnded` 若有关闭意图 ⇒ 关掉 `_splitSlot` 对应的那扇（`[split] 接缝拖到顶/底 ⇒ 关闭该窗 槽=… 目标=…`），剩下的那扇按退出分屏还原原几何。
  - **开关文案**：设置 →「卡片手势」第 5 行标题 `双窗上下分屏` ⇒ **`上滑停顿分屏`**（键仍是 `splitLayout`，默认关）。
  - **验收**：① 设置里打开「上滑停顿分屏」；② 全屏 App 底部中段上滑并停住（不动 ~0.3s）⇒ 日志 `[window] 上滑停顿 悬停确认（分屏开关开）`；松手 ⇒ `[split] 上滑停顿触发分屏`、`[split] 分屏占位 上半屏=(…)`，该 App 缩到上半屏、下方弹出 App 选择面板（上半屏不被遮黑）；③ 面板里点一个 App ⇒ `[picker] 分屏占位 选中第 2 个 App`、`[split] 分屏占位 ⇒ 第 2 个 App 已开，转入双窗上下分屏`，两卡上下各半；④ 按住中间白条拖动 ⇒ 两卡跟手、**不卡顿**（日志不再刷 `分屏画布`/`分屏画布同步`），松手补一次 `[host] 分屏画布` + `[split] 分屏画布同步`；⑤ 把白条往上拖过顶（白条变红）松手 ⇒ `[split] 接缝拖到顶 ⇒ 关闭该窗`，上面那个 App 关掉；往下拖到底同理关下面那个；⑥ 面板里不选直接点面板外/✕/下滑 ⇒ `[split] 分屏占位 取消 ⇒ 收回上半屏窗口`；⑦ 手动开两扇悬挂窗**不再**自动分屏（日志无 `[split] 分屏布局`）。

- **v0.1.151**：**分屏宽自适应 + 分屏弹键盘修复**（v0.1.150 实测反馈：「55 比例也要适应宽度啊，然后弹键盘会有些问题」）
  - **问题 ①（不适应宽度）**：v0.1.150 槽位里卡片是按**整屏画布**（390×844）等比 fit 居中的，槽位越矮卡片越窄 —— 日志 `02:12:59.515 [split] 分屏布局 形态=1 比例=0.50 上卡=(106,53;178x386) 下卡=(106,449;178x385)`，两侧各空 106pt。根因：`SLCardView` 要求卡片 bounds 与画布同比例（`layoutCanvas` 非等比缩放画面 + `applyCardVisualFrame:` 等比缩卡片），画布恒 390×844 时卡片高度一到顶，宽度就只能跟着缩。
  - **改法 ①（场景 frame + 画布一起变「短屏」）**：新增 `SLSplitCanvasForSlot(slot, canonical)` = **宽恒为规范宽度 390，高 = round(390 × 槽高 / 槽宽)**（夹 200 ~ 843）；`SLSceneSession` 新增 `-setSplitCanvas:`（`_splitCanvasSize` 覆盖画布），用新拆出的 `SLUpdateSceneSettingsFramed(scene, fg, orient, frame)` 把**场景 frame 一起下发**成这个短屏尺寸，再 `relayoutHostStackForCanvas` 把宿主栈/画面/keyboard 栈全按新画布重摆；`slCanvasSize` / `slCanvasFrame` 取代原先 11+2 处写死的 `SLHostedCanvasFrame(...)`。卡片 bounds 直接等于画布（1:1、不拉伸），再等比缩到**铺满槽位宽度**（左 8 / 右 8）的槽位矩形，App 按短屏视口自己重排。拖动接缝时换画布节流到 **0.10s 且变化 ≥6pt** 才换（免得一次拖动压几十次重排），没换成的那些帧退回等比 fit 居中、绝不拉伸。
  - **问题 ②（弹键盘乱）**：分屏里弹键盘 —— 键盘是**画在 App 自己画布里的 keyboard layer**（`_UIKeyboardLayerHostView`），短画布下会被压进卡片里；而走 v0.1.150 的「全屏输入」又会被「退出分屏 ⇒ 还原几何」把另一窗打成右上挂靠卡，日志里 `键盘全屏中 忽略形态切换`、`交互盾按下 ⇒ 恢复浮卡` 反复刷。
  - **改法 ②（弹键盘 = 本窗退出分屏画布，走原来的全屏输入）**：`sl_animateKeyboardFullscreen:` 在 `expand && _splitActive` 时先 `_splitActive=NO / _splitSlot=-1 / _preSplitVisualValid=NO`、`sSLSplitApplied=NO`、`sSLSplitSuspended=YES`、藏接缝、`[_session setSplitCanvas:CGSizeZero]`（画布回 390×844）、`applyCardVisualFrame:[self floatFrame]`，打 `[split] 分屏中弹键盘 ⇒ 本窗退出分屏画布，改走全屏输入 槽=…`，然后照旧走铺满全屏弹簧；键盘收起后 0.35s 轮询自动回分屏。视频横屏接管同理先交还画布（`[split] 视频横屏接管 ⇒ 本窗退出分屏画布 槽=…`）。`sl_refreshSplitLayout:` 里「让位」单列 `suspended` 分支（只藏接缝、不还原几何、不换画布），还原循环加 `takeover` 跳过（键盘全屏/横屏宽条/横屏过渡的窗不还原），并把退出还原时的画布复位成规范整屏；分屏画布同步打印 `[split] 分屏画布同步 ⇒ 画布=…x… 卡=…x… 槽=…`、宿主侧打印 `[host] 分屏画布 390x844 ⇒ 390x…`。
  - **验收**：① 两窗开分屏（0.50 与 0.55 都试）⇒ 两张卡**左右铺满槽位宽度**（各留 8pt），画面不变形，App 内容按短屏重排；日志 `[split] 分屏画布同步 ⇒ 画布=390x…`、`[host] 分屏画布 390x844 ⇒ 390x…`、`[split] 分屏布局 形态=1 比例=0.55 上卡=(8,…;374x…)`；② 拖接缝 ⇒ 卡片跟着实时变高变矮、宽度仍铺满；松手后日志 `[split] 接缝松手 存盘 比例=…`；③ 分屏里点 App 输入框弹键盘 ⇒ 本窗**整屏铺开**（`[split] 分屏中弹键盘 ⇒ 本窗退出分屏画布，改走全屏输入`），键盘正常在屏幕底部，不再出现 `键盘全屏中 忽略形态切换` 乱跳；④ 键盘收起 ⇒ 自动回到分屏（比例不变）；⑤ 分屏里点视频全屏 ⇒ `[split] 视频横屏接管 ⇒ 本窗退出分屏画布`，退出全屏后回分屏。

- **v0.1.150**：**双窗上下分屏（V1）** —— 两扇窗开着时上下对半，中间一条可拖的接缝把手（比例 0.30~0.70，默认 0.50）
  - **来源**：上一轮从 FloatSplit 0.5.65 源码里挑出的 5 项、并按「4 个形态 + 1 个比例参数」融合成 V1/V2/V3 三期，这一版先落 V1（形态 1：对半上下 + 接缝把手拖比例 + 进出分屏还原几何 + 设置页开关）。
  - **几何求解**（`SLSplitSolveLayout`）：左右各留 8pt、顶部让开灵动岛/状态栏（竖屏取状态栏底 + 6pt，取不到兜底 54pt；逻辑横屏只留 8pt）、底留 10pt、两卡之间缝 10pt；`availH = 屏高 − 顶 − 底 − 10`，`上槽高 = round(availH × 比例)`、`下槽高 = availH − 上槽高`；每槽里按**整屏画布宽高比等比 fit 居中**（`SLSplitFitInSlot`）——**不改场景尺寸、不拉伸 App 画布**。
  - **接缝把手**：槽 0 窗根视图上一块透明命中层 + 中间 `44×5` 半透明白条（命中区比白条外扩 −24/−16pt，好按住）。拖动按「手指逻辑 y → 比例」的**绝对映射**（0.01 步进，夹 0.30~0.70），所以系统手势通道和本地 pan 各调一次也不会叠加位移；松手把比例存进设置（`splitRatio`）；**点按白条 ⇒ 比例回 0.50**。
  - **开关与进出**：设置 →「卡片手势」新增第 5 行**「双窗上下分屏」**（键 `splitLayout`，默认**关**，图标 `rectangle.split.1x2`）。开着开关且**正好两扇窗** ⇒ 下一次 0.35s 轮询（或开关拨动当场）进入分屏；关开关 / 只开一扇 / 关掉一扇 ⇒ **退出分屏并把两窗还原成进分屏前的形态与卡框**（浮卡回原矩形、挂靠回原角落、收纳回细条）。
  - **让位规则**：任一窗进「横屏宽条 / 键盘全屏 / 横竖过渡」⇒ 分屏**暂时让位**（只藏接缝把手、**不还原几何**，几何交给它们）；条件解除后下一轮自动重新落位。分屏期间卡外把手、两枚圆弧、细条、旋转按钮全部收起，卡片拖动/拉角手势禁用（`gestureRecognizer` 直接否掉），只有接缝把手能动；系统真横屏切方向时按新逻辑屏立刻重算。
  - 日志：`[split] 分屏布局 形态=1 比例=0.50 上卡=(…) 下卡=(…)`、`[split] 接缝开始拖动 于=(…)`、`[split] 接缝拖动 比例=0.42`、`[split] 接缝松手 存盘 比例=0.420`、`[split] 接缝点按 ⇒ 比例回 0.50`、`[split] 退出分屏 ⇒ 还原两窗原几何`。
  - **验收**：① 开两扇小窗 → 设置里打开「双窗上下分屏」⇒ 两卡**上下对半等高**（各留左右 8pt、底部 10pt），中间出现一条 `44×5` 白条，日志 `[split] 分屏布局 形态=1 比例=0.50`；② 按住白条上下拖 ⇒ 两卡实时一高一矮（`[split] 接缝拖动 比例=…`），松手 `[split] 接缝松手 存盘 比例=…`，再进出一次分屏比例还记得；③ 点一下白条 ⇒ `[split] 接缝点按 ⇒ 比例回 0.50`，两卡回等高；④ 关掉一扇窗 / 关掉设置开关 ⇒ `[split] 退出分屏 ⇒ 还原两窗原几何`，剩下那扇回到原来的位置和大小；⑤ 任一窗进横屏宽条或弹键盘 ⇒ 接缝消失、卡片交给横屏/键盘，退出后自动回分屏。

- **v0.1.149**：**撤掉「退出横屏」按钮**（连同它背后的竖屏契约强转 / HID 注入点击两条路）
  - **v0.1.148 日志实证（`23:29:30`~`23:30:22`，4 次全中）**：`HID 注入符号 finger=有 append=… setInt=…` 说明注入环境齐了，两下点击也都发出去了（`注入退出全屏点击 第1下 点=(29,354) 卡片=(12,337;367x170) App点=(40,40)` → 0.35s 后 `第2下`），**App 完全没反应**，每次都是 `1.0s 后 App 仍在全屏 ⇒ 兜底走强转竖屏`。⇒ 无论是写竖屏契约（v0.1.143~147）还是替用户注入点击（v0.1.148），Slip 都没法让抖音/哔哩哔哩干净退出全屏。用户决定：**这个按钮去掉**。
  - **改法（纯删）**：删掉浮窗的「退出横屏」按钮 —— `_exitLandscapeButton`（建/布局/显隐）、`exitLandscapeHitFrame`、`SLControlKindExitLandscape`（枚举 + 控制名 + 全局通道命中/点按分发）、`sl_exitVideoLandscapeTapped`、`inExit` 命中分支、0.30s 冷却字段（`_lastExitTapTime`/`_exitTapLogCount`）；同时清掉它带出来的死代码：v0.1.148 的 HID 注入（`SLSendHIDTouchAtPoint` / `SLAppExitFullscreenPoint` / `sl_injectAppExitFullscreenTaps` / `_exitInjectSeq`）与 v0.1.143~147 的强转竖屏入口 `sl_exitPortraitForced`。
  - 「画面转 90°」按钮保留，命中区改成自己占卡片右上（或底缝太窄时右下）外侧那块位置 —— 以前它贴在「退出横屏」左边，现在那个按钮没了。
  - SLSceneHost 里那套「手动退出 ⇒ 竖屏宽限期 / 竖屏锁定 / 单次竖屏契约 / 退出代次」机制**保留但已无入口**（只在 Slip 自己调 `requestHostedPortraitExit` / `noteManualPortraitChoice` 时才生效，现在没人调）；横屏宽条的退出全屏一律交给 App 自己的按钮。
  - **验收**：抖音 / 哔哩哔哩全屏 → 浮窗变横屏宽条，**横屏宽条只剩一个「画面转 90°」按钮**（卡片右上外侧），日志里不再出现 `手动退出横屏浮窗` / `注入退出全屏点击`；退出全屏用 App 自己的按钮，退出后浮窗正常回竖卡、视频不断。

- **v0.1.148**：按方案 A —— 退出横屏改成**用 HID 触摸注入替用户点 App 自己的「退出全屏」控件**（唯一被验证正常的路径）
  - **结论依据（v0.1.146 对照日志）**：Slip 的退出路径已和 App 自带退出在日志层面完全同构（竖屏契约只写一次、App 自报 `effective=1 mask=2`、单次画布切换），抖音**仍然黑屏**；哔哩哔哩全屏播放器**锁死横屏**（`mask` 恒 8，对 Slip 写的竖屏契约毫无反应，v0.1.146 的 1.6s 兜底只能回滚成横屏保持宽条）。⇒ 结论：**settings 强转这条路对这两个 App 都不成立**，只有「App 自己执行退出全屏」是正常的。所以按钮不再强转，而是替用户点 App 自己的那个退出全屏控件。
  - **改法 ①（注入）**：新增 HID 数字转换器注入 —— `SLSendHIDTouchAtPoint(CGPoint, BOOL down)`：`dlopen` IOKit 取 `IOHIDEventCreateDigitizerEvent` / `IOHIDEventCreateDigitizerFingerEvent`（优先 `…FingerEventWithQuality`）/ `IOHIDEventAppendEvent` / `IOHIDEventSetIntegerValue` / `IOHIDEventSystemClientCreate` / `IOHIDEventSystemClientDispatchEvent`，点坐标按 `nativeScale` 换算成像素；手掌（container）+ 手指（子事件）两层事件、`DigitizerIsDisplayIntegrated = 1`（15/13 参数按 `IOHIDEvent.h` 真实签名核对过），整段 `@try` 包裹、符号缺失只记日志并返回 NO。
  - **改法 ②（点在哪）**：`SLAppExitFullscreenPoint(bundleId)` 给「App 坐标（844×390 横屏画布）里的退出全屏控件点」，默认左上角 `(40, 40)`；`sl_injectAppExitFullscreenTaps` 用 `_card.frame` 宽 / 844 缩放换到屏幕点（`卡片=(x,y;宽x高)` 一起打进日志便于校正坐标）。
  - **改法 ③（点两下 + 兜底）**：第 1 下（down → 0.05s up）唤出各 App 会自动隐藏的全屏控制条；**0.35s** 后若浮窗还在横屏就补第 2 下（call `SLAppExitFullscreenPoint`，此时控制条已在）；**1.0s** 后浮窗仍是横屏 ⇒ 认定注入没退全屏，兜底走旧的强转竖屏 `sl_exitPortraitForced`（原 `sl_exitVideoLandscapeTapped` 的逻辑整体搬进来，日志 `兜底：强转竖屏`）。
  - 代次 `_exitInjectSeq`：新点击作废旧定时器（不会像 v0.1.146 那样旧回滚替新点击收尾）；注入发送失败（IOKit 符号缺失/异常）直接返回 NO，立即走兜底强转。
  - 日志：`[window] 手动退出横屏浮窗 槽=…（v0.1.148：改为替用户点 App 自己的退出全屏控件）`、`[window] 注入退出全屏点击 第1下 点=(x,y) 卡片=(…) App点=(…) 槽=…`、`[window] 注入退出全屏点击 第2下（唤出控件后再点一次） 点=… 槽=…`、`[window] 注入退出全屏点击 1.0s 后 App 仍在全屏 ⇒ 兜底走强转竖屏 槽=…`、`[window] HID 注入 dlopen IOKit 失败` / `HID 注入符号缺失 …`。
  - **验收**：抖音 / 哔哩哔哩横屏全屏 → 点 Slip「退出横屏」⇒ 日志 `注入退出全屏点击 第1下` →（0.35s）`第2下` → App 自己 `方向变化 ⇒ 1`（哔哩哔哩应有 `mask=2`，说明它自己退了全屏）→ 浮窗回竖卡且视频/进度条正常；若 1.0s 没退则出现 `1.0s 后 App 仍在全屏 ⇒ 兜底走强转竖屏`，此时把日志里 `卡片=(…) App点=(…)` 发我，我按真实控件坐标改 `SLAppExitFullscreenPoint`。

- **v0.1.147**：超时定时器没比代次（旧点击的回滚替新点击收尾）＋ 回滚后宽限期没撤（回声又把浮卡切成竖卡）
  - **v0.1.146 日志实证**：
    · 抖音 `21:47:55.821` 点退出 → `只手写竖屏契约`（**一次 settings**）→ `55.839 待确认（effective=3 mask=2 锁横=0）` → `55.845 方向变化 ⇒ 1` → `55.847 竖屏契约已写过 ⇒ 不再重复写第二次` → `55.848` 切画布。**整条路已经和 App 自带退出同构**（单次契约、App 自报 mask=2/effective=1），用户仍反馈视频黑 ⇒ 证明**不是宿主写契约的问题**，是抖音全屏播放器被「外部强制旋转」时自身丢失视频渲染面（它自己按退出=App 内部 dismiss 才正常）。
    · 哔哩哔哩 `21:50:05.310` 点退出 → `05.313 settings` → `05.323 待确认（effective=1 mask=8 锁横=1）` → **`05.343`（33ms 后）就打印「1.6s 超时：仍锁死横屏全屏」** —— 那是**上一次**点击（`50:03.720`）留下的定时器，只因 `_pendingPortraitExit` 又被新点击置成 YES 就替新请求跑了回滚。
    · 回滚写完 3 之后 `05.364` 又来了 `方向变化 ⇒ 1（effective=1 mask=8）`：那是我们 `05.313` 写的 1 被 App 回声成 effective=1，而 **12s 宽限期还在**（`SLNoteManualPortraitChoice` 设的）⇒ 又被判成「App 回竖屏」→ 浮卡切竖卡（用户看到的还是坏状态）。所以 v0.1.146 里 B 站其实仍被弄坏了。
  - **改法 ①**：`requestHostedPortraitExit` 每次点击 `_portraitExitSeq++`，超时块必须 `seq == _portraitExitSeq` 才执行（旧定时器作废）。
  - **改法 ②**：新增 `SLClearManualPortraitGrace()`，回滚横屏时把 12s 宽限期一并撤掉，回声 `effective=1` 不再能把浮卡切成竖卡。
  - **验收**：哔哩哔哩全屏 → 连点几次 Slip「退出横屏」⇒ 每次都是 1.6s 后 `仍锁死横屏全屏（mask=8）⇒ 不硬切竖卡，回滚横屏契约`，期间**没有** `托管画布切换 ⇒ 390x844`、浮窗始终横屏、App 按钮可点（退全屏用 App 自己的键）；抖音这条不变（仍会有视频黑 —— 见结论）。

- **v0.1.146**：对照日志出来了 —— Slip 退出比 App 自带退出**多写了一次 settings 契约**；App 锁死横屏时不再硬切竖卡
  - **对照日志（21:22~21:24，同一台机、同一个 App）**：
    · **抖音 App 自带退出**（正常）：`22:48.272 方向变化 ⇒ 1（effective=1 mask=2）` → `48.277 settings orientation=1`（**只写一次**）→ `48.279 画布 390x844`。
    · **抖音 Slip 退出**（黑屏）：`23:02.596 只手写竖屏契约` → `02.597 settings orientation=1` → `02.615 待确认（effective=3 mask=2）` → `02.620 方向变化 ⇒ 1（effective=1）` → **`02.623 又写一次 settings orientation=1`** → `02.625 画布 390x844`。⇒ 多出来的就是 `setHostedLandscape:` 里那句 `SLUpdateSceneSettings`（同一帧第二次 updateSettings）。
    · **哔哩哔哩 App 自带退出**（正常）：`23:55.399 方向变化 ⇒ 1（effective=3 preferred=0 mask=2）` —— **App 自己先把 mask 改成只竖屏**（退出全屏），Slip 才写契约（`55.403`）→ 画布切换。
    · **哔哩哔哩 Slip 退出**（全屏按钮点不动）：`24:01.873 只手写竖屏契约` → `01.884 方向变化 ⇒ 1（effective=1 preferred=0 mask=8）` —— **mask 还是 8（只支持横屏）**：它根本没退全屏，只是被 Slip 转成了竖的；v0.1.145 的「effective 竖屏」闸也被自己写的契约回声骗过（写 1 后 effective 立刻变 1），于是照旧切成竖卡 ⇒ 留下「横屏全屏被旋转成竖」的坏状态。
  - **改法 ①**：`requestHostedPortraitExit` 写契约时置 `_portraitContractWritten`；`setHostedLandscape:` 退出方向发现已写过就**不再写第二次**（日志 `竖屏契约已写过 ⇒ 不再重复写第二次（对齐 App 自带退出只收一次）`）——抖音那条路从此和 App 自带退出一样只收一次契约。
  - **改法 ②**：手动退出待确认期间，除了 `effective` 还是横屏，**mask 仍是「只支持横屏」（没有竖屏位）也算「App 没退全屏」**，不切画布（日志 `手动退出待确认 ⇒ App 还没退全屏（effective=… mask=… 锁横=1）`）。
  - **改法 ③**：1.6s 超时若 App 还是 `mask` 锁横屏 ⇒ **不硬切竖卡**，而是把契约回滚成横屏、浮窗保持横屏宽条（日志 `手动退出 1.6s 超时：App 仍锁死横屏全屏（mask=8）⇒ 不硬切竖卡，回滚横屏契约（请用 App 自带退出全屏）`），并且解除竖屏锁定。这样「锁死横屏」的 App 不会再被弄成半坏状态。
  - **验收**：抖音全屏 → 点 Slip「退出横屏」⇒ 日志 `只手写竖屏契约`（一次 settings）→ App `方向变化 ⇒ 1` → `竖屏契约已写过 ⇒ 不再重复写第二次` → 画布切换；视频应正常播放。哔哩哔哩全屏 → 点 Slip「退出横屏」⇒ 日志 `手动退出待确认 ⇒ App 还没退全屏（… 锁横=1）`，1.6s 后 `手动退出 1.6s 超时：App 仍锁死横屏全屏（mask=8）⇒ 不硬切竖卡`，浮窗保持横屏且 App 内按钮可点（用 App 自带退出键退全屏）。

- **v0.1.145**：退出横屏「画布抢在 App 前面切」（抖音视频黑 / B 站全屏按钮点不动）＋ 退出按钮双触发
  - **v0.1.144 日志实证**：
    · 抖音 `20:51:24.552` 点退出 → `24.555` 写竖屏契约 → **`24.567`（15ms 后）App 报 `effective=3 preferred=0 mask=2`** → 窗口立刻 `托管画布切换 ⇒ 390x844`（`24.572`）→ App 的全屏播放器在 15ms 内被硬塞进竖卡。`20:51:28.754` 同样（20ms）。`effective=3` 说明 App 自己**还没转**，只是「支持的 mask」先变成只竖屏。
    · 哔哩哔哩 `20:52:00.366` 点退出 → App 直到 `20:52:04.962` 才自己报 effective 竖屏；而 0.45s 兜底在 `20:52:04.197`（主线程卡了 3.8s，定时器迟到）先通知窗口切了画布（`04.201`）⇒ 画布又一次抢在 App 前面，之后它全屏按钮一直点不动。
    · 退出按钮和旋转按钮一样**一次点击来两条**（`20:51:06.561` / `06.565`、`20:52:00.365` / `00.368`），4ms 内给 App 写两次 settings。
  - **改法 ①**：`observeHostedOrientationForGeneration:` 在「手动退出待确认」（`_pendingPortraitExit`）期间，只要 App 自己报的 **effective 还是横屏**就不上报、不切画布（日志 `手动退出待确认 ⇒ App 自己还是横屏（effective=… mask=…）⇒ 先不切画布，等它自己转竖`）；「mask 只允许竖屏」不再当作「App 已退出全屏」。
  - **改法 ②**：`requestHostedPortraitExit` 超时 0.45s → **1.6s**（等 App 自己转竖；B 站是 0.76s 才转的）。
  - **改法 ③**：`sl_exitVideoLandscapeTapped` 加 **0.30s 冷却**（`_lastExitTapTime`，和旋转按钮同款），第二条直接丢弃（日志 `退出横屏按钮重复触发 丢弃（间隔 …ms < 300ms）`），不再连写两次契约。
  - **验收**：点 Slip「退出横屏」后日志应是 `只手写竖屏契约` → （可选 `手动退出待确认 ⇒ App 自己还是横屏`）→ App 自己 `方向变化 ⇒ 1`（effective=1）→ `托管画布切换 ⇒ 390x844`；且 `退出横屏按钮重复触发` 出现（说明冷却挡住了第二条），不再有同一毫秒两条 `手动退出横屏浮窗`。

- **v0.1.144**：v0.1.143「只写竖屏契约」被**定向校正扳回横屏** + 哔哩哔哩 1↔3 乒乓（浮窗两个状态来回抖 40 秒）
  - **v0.1.143 日志实证（决定性）**：`只手写竖屏契约` 之后 **4~7ms** 必跟一条 `[host] 定向校正 interface=1→3 device=1→3`（4 次全部命中：抖音 `20:15:09.420`、B 站 `20:15:55.883` / `20:16:10.683` / `20:16:38.589`）。
    根因：`reconcileHostedSettingsForScene:`（v0.1.117 横屏态 settings 定向校正）的守卫是 `!_hostedLandscape`，而「只写契约、还没切画布」的那几十毫秒里 `_hostedLandscape` 还是 **YES**、`_hostedOrientation` 还是 **3** ⇒ 我们刚写进去的 1 被它当「漂移」写回 3。
    · **抖音**：退出全屏本该只收到一个竖屏契约，实际收到了 `1` 然后 6ms 后 `3` —— App 的退出全屏转场被打断，视频黑/进度条停（「用 App 自带的退出全屏就没问题」正是因为它只发 1 不发 3）。
    · **哔哩哔哩**：App 的 `effective` 被这两次相反的写入推成**回声振荡** —— `方向三元组 变化时 effective=1 preferred=0 mask=8` ↔ `effective=3 preferred=0 mask=8`，每 ~0.25s 翻一次；窗口见一次翻转就切一次画布（`托管场景横竖切换 ⇒ 竖屏浮窗` ↔ `横屏浮窗`、`视频横屏 收起` ↔ `展开`），从 `20:15:55.891` 一直抖到 `20:16:36.339`（上百次）—— 用户看到的就是「浮窗两个状态重复转换」。
  - **改法 ①**：`reconcileHostedSettingsForScene:` 开头加 `if (_pendingPortraitExit) return;` —— 手动退出横屏、等 App 回竖屏的那 0.45s 里，定向校正一律不写，绝不把 3 扳回去。
  - **改法 ②**：`observeHostedOrientationForGeneration:` 里给「竖 → 横」加**复看确认** —— 从竖屏变成横屏时不当场切，先记 `_pendingLandscapeOrientation`，`0.17s` 后再调一次 observe，**仍是横屏**才真的通知窗口（日志 `竖→横 待确认 ⇒ 3` → `竖→横 确认 ⇒ 3`）；竖屏方向的变化（退出全屏）不受影响、立即生效。这样即使 App 再回一声横屏，也不会把浮窗推进乒乓。
  - **验收**：抖音全屏 → 点 Slip「退出横屏」⇒ 日志 `只手写竖屏契约` 之后**不再出现 `定向校正 interface=1→3`**，接着 `方向变化 ⇒ 1` + `托管 App 方向上报 横=否`，视频继续播、进度条在走；哔哩哔哩全屏 → 点「退出横屏」⇒ 浮窗**横→竖一次就停住**（不再每秒来回翻），日志里 `方向变化 ⇒ 1/3` 的来回切换消失，App 内全屏按钮恢复可点；之后在 App 里点全屏仍能正常横过来（多 0.17s 确认）。

- **v0.1.143**：手动「退出横屏」改成**只写竖屏契约、让 App 自己回竖屏**（和 App 自带退出全屏同一条路）
  - **用户实测关键线索**：「用 App 自带的（退出全屏）就没问题，确实是用你提供的退出全屏这按钮有问题」—— 说明不是 App 的退出全屏流程本身有毛病，而是 **Slip 按钮和它在「时序」上的差别**。
  - **v0.1.142 日志实证**：`19:54:50.731` 点 Slip「退出横屏」后，Slip 在**同一帧**里既写了 `orientation=1`（竖屏契约）又立刻把宿主视图改成 `390x844`（`sl_setVideoLandscape:NO` → `setHostedLandscape:NO`），随后 v0.1.142 还在 `0.50s / 1.10s` 踢了两次竖屏重排（`退出横屏 竖屏重排踢` 命中 4 次、`画布重排踢 … 横=0` 各 2 次）——但用户反馈**仍然黑屏/卡住**，代理到 App 侧就是：App 自己的退出全屏动画还没跑完，窗口已经按竖屏尺寸重排了两次，播放器的渲染面被反复拆建，抖音卡在转场中间态、B 站布局错位（全屏按钮点不动）。
  - **改法**：新增 `SLSceneSession -requestHostedPortraitExit` —— 手动退出横屏**第一步只做一件事**：`SLUpdateSceneSettings(_scene, YES, UIInterfaceOrientationPortrait)`（把竖屏契约写给 App），**不切画布、不踢重排**；等 App 自己回竖屏后由既有的 `observeHostedOrientationForGeneration:` 报 `方向变化 ⇒ 1` → 窗口 `sceneHost:didObserveHostedOrientation:` → `sl_setVideoLandscape:NO`，即 **App 自带退出全屏走的那条路**。0.45s 内 App 没自己回竖屏（哔哩哔哩停在全屏播放器里不退出）就超时兜底，直接通知窗口切竖屏（`_pendingPortraitExit`；`setHostedLandscape:`/`openBundleId:` 会清掉它）。
  - **同时删除 v0.1.142 的「竖屏重排踢」**（`kickHostedPortraitRelayoutForGeneration:` 及其 0.5s/1.1s 调度）—— 用户实测无效，正是它在退出时反复改宿主尺寸。
  - 日志 `[host] 只手写竖屏契约（不切画布）⇒ 等 App 自己回竖屏，最多等 0.45s gen=%lu`、`[host] 手动退出横屏 0.45s 超时（App 没自己回竖屏）⇒ 兜底通知窗口切竖屏 gen=%lu`。
  - **验收**：抖音全屏 → 点 Slip「退出横屏」⇒ 日志先 `只手写竖屏契约（不切画布）`，随后（App 自报）`方向变化 ⇒ 1` + `托管 App 方向上报 横=否`，竖卡里视频继续播、进度条在走（不再黑屏停住、不再出现 `画布重排踢`）；哔哩哔哩全屏 → 点「退出横屏」⇒ 若 0.45s 内它没自报竖屏则出现 `0.45s 超时 … 兜底通知窗口切竖屏`，之后 App 内全屏按钮应可点。

- **v0.1.142**：退出横屏后补一次「竖屏重排踢」（视频黑 / 进度条停 / B 站全屏按钮点不动 —— 缺一次真实尺寸重排）
  - **v0.1.141 日志实证（抖音）**：`19:28:51.527` 手动退出 → `51.530` 写 `orientation=1` → `51.540` 抖音就已经 `mask 只允许竖屏 ⇒ 1（mask=2）`，即 **App 10ms 内就回到了竖屏 feed**；但用户看到的是**视频黑、文字在、进度条停** —— 播放器卡在退出全屏转场中间态，缺一次真实尺寸变化让它重排/重挂视频层（和 v0.1.137 进横屏时「画面不转」是同一类问题，那次是靠「画布重排踢」解决的）。
  - **为什么 v0.1.140 把退出侧的踢删了现在又加回来**：v0.1.140 删它的理由是「把 App 又推回横屏」。v0.1.141 日志反证：不踢时抖音也会在退出后 2.1s / 9s 自己报 `preferred=3`（用户又点了全屏）；而且现在有**竖屏锁定**挡着，踢完就算 App 报 mask=8 也不会被判回横屏。
  - **改法**：`kickHostedPortraitRelayoutForGeneration:` —— 退出横屏后 `0.5s / 1.1s` 各踢一次，**只在「竖屏 + 竖屏锁定窗口内」踢**（`_hostedLandscape == NO && _manualPortraitSticky`），落到 `kickHostedCanvasLayoutForGeneration:landscape:NO`（宿主视图 390x844 ⇄ 844x390 一次真尺寸变化）。同时服务两个症状：抖音补布局让视频层重挂；哔哩哔哩补布局让它退出全屏后的界面重新排一次（全屏按钮回可点）。
  - 日志 `[host] 退出横屏 竖屏重排踢（先翻 844x390 再回 390x844，给 App 补一次真尺寸重排）gen=2`。
  - **验收**：抖音全屏 → 点 Slip「退出横屏」⇒ 竖卡里视频继续播、进度条在走（不再黑屏停住）；哔哩哔哩全屏 → 退出横屏 ⇒ App 内全屏按钮能点。

- **v0.1.141**：重开浮窗「一开就是横屏宽条」（哔哩哔哩还停在横屏全屏播放器里）
  - **v0.1.140 日志实证**：`19:16:31.852` 手动退出横屏后竖屏锁定生效（`mask` 一直 8、没再被弹回），但用户 `19:16:42.816` 上滑关窗、`19:16:47.401` 重新打开 ⇒ **新会话 `_manualPortraitSticky` 清零、mask 一上来就是 8** ⇒ `19:16:47.517`（presenter 就绪后 116ms）`唯一 mask 兜底 ⇒ 3` ⇒ 浮窗一开就是横屏宽条（`视频横屏 展开 ⇒ 367x170`）。同一天第一次开 B 站是 `mask=2` 起的，所以只有「App 还卡在全屏播放器里时重开」才中招。
  - **改法**：加「**竖屏基线**」`_sawPortraitMask` —— 本会话必须**出现过只竖屏 mask**，才认「唯一 mask」兜底判出的横屏（`SLHostedClientOrientationEx(scene, !_manualPortraitSticky && _sawPortraitMask)`）。开窗时 mask=8 一律先按竖屏起（日志 `开窗未见竖屏基线（mask=8）⇒ 不认「唯一 mask」兜底的横屏，先按竖屏起`），等 App 真的回到只竖屏界面（`竖屏基线建立（mask=2）`）之后，再出现 mask=8 才算用户点了全屏。抖音那条路走 `preferred=3`（`effective=3 preferred=3 mask=8`），不经兜底，不受影响。
  - **验收**：哔哩哔哩停在全屏播放器里时关掉浮窗再打开 ⇒ 浮窗是竖卡（不是一开就横条），日志先 `开窗未见竖屏基线`；在 B 站里点退出全屏（`竖屏基线建立`）后再点全屏 ⇒ 正常转横屏。

- **v0.1.140**：抖音「layer KVO 绕过 presenter 闸」（闸的漏网口）＋ 哔哩哔哩手动退出横屏后被弹回（竖屏锁定）
  - **① 抖音仍卡加载的真正原因（v0.1.139 日志实证）**：`18:46:07.750` 第二次开抖音，`07.755 presenter 未定 ⇒ 暂不发布`（闸生效），但 `07.839` 直接 `层签名变化 主=m|contextID:178962355` → `sceneStack 构造 main=1` → `07.844` 再一次 `main=2` + 两次 `已装入 sceneStack 主栈=重挂`。**v0.1.138 的闸只加在 `pollLayersForGeneration:` 里，而 `observeValueForKeyPath:`（layerManager.layers 的 KVO）是另一条直接调 `tryPublishFromLayersForGeneration:` 的路**，84ms 就把会话推成 `Live` ⇒ `acquirePresenterForGeneration` 永远放弃 presenter（0.10s 才起步）⇒ 退回拼层 + 重建重挂 ⇒ 卡加载。对照同一次开窗的另 4 次（18:45:02 / 18:46:18 / 18:47:47 / 18:48:01）都走到了 `presenter 宿主就绪 → 主=presenter`，全程只有 `主栈=复用`。**改法**：KVO 里补同一道闸（`!_presenterResolved && _presenterWaitPolls < 25` 就只记一条 `layer KVO 来早了` 直接 return，让 `pollLayers` 的 0.08s 重试链去发布）。
  - **② 哔哩哔哩「还是一样」（v0.1.139 日志实证）**：`12s` 宽限期不够 —— B 站点全屏后 `supportedInterfaceOrientations` 会**一直是 8（只支持横屏）**，直到用户真的退出它的全屏播放器；而 Slip 的「退出横屏」只把浮窗变回竖卡，App 还在全屏播放器里 ⇒ mask 还是 8。宽限期一过，`唯一 mask 兜底 ⇒ 3` 又把浮窗弹回横屏宽条：`18:46:50.226`、`18:46:55.112`、`18:47:18.728` 三次（其中 50.226 → 50.234 相隔 8ms 又弹回竖屏，观感是横条闪一下）。
  - **改法**：`SLHostedClientOrientation` 拆出 `Ex(scene, allowMaskFallback)`；会话加 **`_manualPortraitSticky` 竖屏锁定** —— 用户手动点「退出横屏」即锁定，锁定期间 `allowMaskFallback=NO`（不再认「唯一 mask」兜底，日志 `竖屏锁定 ⇒ 不信「唯一 mask」兜底 3`）；**只有当 App 真的回到「只允许竖屏」并稳定 1.5s** 才解除（`竖屏锁定解除 ⇒ App 已回只竖屏界面并稳定 1.5s`），此后 mask 再变 8 才是用户又点了全屏。新开窗/换 App 一律清零。12s 宽限期保留做双保险。
  - 日志 `[host] layer KVO 来早了 ⇒ 同样等 presenter（KVO 侧不发布）gen=2`、`[host] 手动退出横屏 ⇒ 竖屏锁定（不再信「唯一 mask」兜底的横屏；App 回只竖屏界面并稳定 1.5s 后解除）gen=2`、`[host] 竖屏锁定 ⇒ 不信「唯一 mask」兜底 3（effective=1 preferred=0 mask=8）`。
  - **③ 两个体感项的真正共因：退出横屏时的「画布重排踢」把 App 又推回横屏（v0.1.139 日志实证）**：
    v0.1.137 起 `setHostedLandscape:` 不分进出、横竖切换后 0.5s / 1.2s 各踢一次——把宿主视图 frame 先翻成**反方向**尺寸（退出横屏时就是 844x390）下一轮 runloop 再翻回。在 presenter 路径下这等于直接告诉远端 App「窗口又变横了」：
    · **抖音**：`18:45:18.247` 手动退出 → 踢在 `18.750` / `19.450` → `18:45:20.969` 抖音自己又 `托管 App 方向变化 ⇒ 3`（`mask=8 preferred=3`）→ 浮窗被弹回横屏。整段日志反复 8 轮（退出 → 2.7~10s 后自己又横），用户看到的就是「退出全屏卡着、又跳回全屏」；加上画面被来回翻尺寸，播放器重新起渲染面 = 那一圈「加载中」。
    · **哔哩哔哩**：`18:46:38.033` 手动退出 → 踢在 `38.539` / `39.237` → 之后 `mask` 一直停在 **8（只支持横屏）**（41 分钟里只有 `50.234` 一瞬变 2）→ App 一直以为自己还在横屏全屏播放器里，**全屏按钮点不动**（App 内部状态错乱）。
    · **改法**：`画布重排踢` **只在进横屏时做**，退出横屏一律不踢（退出本身就有 844x390→390x844 的真实尺寸变化，不需要再补），并打 `退出横屏 不踢画布重排（避免把 App 又推回横屏）`。
  - **验收**：抖音开窗 ⇒ 日志必有 `presenter 宿主就绪` + `主=presenter`、**没有** `sceneStack 构造`、`主栈=重挂` 只在首装出现一次；抖音退出全屏不再卡加载/不用滑一下。哔哩哔哩退出横屏后日志出现 `竖屏锁定` 与 `退出横屏 不踢画布重排`，之后不论过多久都不再出现 `唯一 mask 兜底 ⇒ 3` 把浮窗弹回横屏、App 内全屏按钮恢复可点，直到 App 自己回到竖屏界面（出现 `竖屏锁定解除`）后再点全屏才重新横。

- **v0.1.139**：旋转按钮一次跳两档（①）＋ 手动退出横屏后 App 还报「只能横屏」9 秒（④）
  - **① 双触发（v0.1.137 日志实证）**：`17:37:22.459` 一次按下 → `.470 顺时针 90°` → `.471 逆时针 90°`，写盘两次（`.471 记住画面旋转 ⇒ -1`）。根因：`sl_rotateCanvasTapped` 有**两条调用路** —— 全局控制通道（`globalControlEndedAtPoint:` 的 `kind == SLControlKindRotateCanvas` 分支）和 `_rotateCanvasButton` 的 `UIControlEventTouchUpInside` target-action 各调一次；「退出横屏」按钮同样是双路，但它 `if (!_videoLandscape) return;` 天然幂等，旋转没有这个保护。**改法**：在 `sl_rotateCanvasTapped` 里加 **0.30s 冷却**（`_lastRotateTapTime`），只认第一条，第二条记日志丢弃（两条路都保留，任一路失效仍可用）。
  - **④ 手动退出横屏后 App 仍报 mask=8（v0.1.138 日志实证）**：哔哩哔哩 `17:53:45.339 唯一 mask 兜底 ⇒ 3（effective=1 mask=8）` 进横屏，`17:53:47.758 手动退出横屏` 回竖屏后，App 的 `supportedInterfaceOrientations` 还是 8（只支持横屏）约 **9 秒**（`47.781~.899` 连续 5 次 `唯一 mask 兜底 ⇒ 3`，直到 `17:53:56.690` 才回到 `mask=2`）。期间 `effective` **早已是 1（竖屏）**，但 `allowed(effective)` 被陈旧 mask 判假 ⇒ 落到「唯一 mask」兜底又判出 3。这次没引起回摆只是巧合（`_lastClientOrientation` 已是 3，值相同不出变化事件），**任何一次方向重算都可能把浮卡弹回横屏宽条**。
  - **改法**：新增 `SLNoteManualPortraitChoice()`（`sl_exitVideoLandscapeTapped` 里先调），开 **12s 竖屏宽限期**；`SLHostedClientOrientation` 在宽限期内只要 `mask != 0` 且** App 自报的 `effective` 是竖屏**就直接按 `effective` 判 —— 只否掉「陈旧 mask 的横屏兜底」，App 真心想要横屏（`effective=3` 且 mask 放行）照旧立刻横，12s 后自动失效。
  - 日志 `[host] 手动退出横屏 ⇒ 开竖屏宽限期 12s（…）`、`[host] 方向判定走「手动退出宽限期」⇒ 1（effective=1 preferred=0 mask=8 剩余=11.9s）`、`[window] 旋转按钮重复触发 丢弃（间隔 1ms < 300ms） 槽=0`。
  - **验收**：横屏宽条上点一次 `画面转90°` ⇒ 只跳一档（标题变 `画面↻90°`，日志一条 `手动画面旋转按钮`，不再紧跟 `重复触发` 以外的第二条旋转）；哔哩哔哩点「退出横屏」后日志出现 `手动退出横屏 ⇒ 开竖屏宽限期 12s`，随后 9 秒内不再出现 `唯一 mask 兜底 ⇒ 3`、浮卡不被弹回横屏。

- **v0.1.138**：让抖音一定走 presenter 宿主（②）＋ 旋转着退出横屏不再卡 1.7s（③）
  - **② presenter 被 layer 路径抢跑（v0.1.137 日志实证）**：`17:36:10.791` 抖音开窗 72ms 就把 layer 报上来，`tryPublishFromLayersForGeneration` 抢先发布 ①→ `_state = Live` ⇒ `acquirePresenterForGeneration` 第一行 `if (_state == Live) return;` 永久放弃 presenter；而 B 站那次（layer 来得晚）才走到 `presenter 宿主就绪 → 主=presenter`。**拼层路径每次层集合变化都 `SLBuildSceneStack` 重建整栈 + 摘挂 + `内容淡入`**（`17:36:19.283 main=2 → 已装入 sceneStack 主栈=重挂`），v0.1.104/119 那套「原地改 frame 不重挂」只在 presenter 路径生效 ⇒ 抖音退出全屏「卡加载、要滑到下一个视频」。
  - **改法**：`pollLayersForGeneration:` 里加闸 —— `if (!_presenterResolved && _presenterWaitPolls < 25)` 就只每 0.08s 重排一次、**不发布**（`_presenterWaitPolls` 25 轮 = 2s 兜底，正常 presenter 最迟 1s 定型）。等 presenter 有结论（拿到 host ⇒ `_presenterResolved=YES`，或 10 轮失败 ⇒ `enableFallbackHosting` 也置 YES）再走 `tryPublishFromLayers`。日志 `[host] presenter 未定 ⇒ 暂不发布 layer 栈（避免抢跑成 Live 丢掉 presenter 通道）gen=2`。
  - **③ 旋转着切画布卡 1.76s**：`17:37:26.363` 退出横屏 → 下一条日志 `28.123`；本该 26.71 的 0.35s 收尾块拖到 28.139，两次重排踢挤在 28.187 同一毫秒；对照 `17:36:23.869` 那次旋转=0 的退出全程只 0.5s。原因：顶着 ±90° transform 的宿主视图被**同一帧里**既复位 transform 又改画布尺寸。改法：`setHostedLandscape:` 开头发现 `_canvasRotation != 0` 就先只把旋转拆掉（`_canvasRotation = 0` + `applyHostedCanvasRotation` 复位到**当前**画布），`dispatch_async` 下一轮 runloop 再递归调进来真正切画布。日志 `[host] 切换画布前先拆旋转 ⇒ 0（分两轮：先复位 transform，再改画布尺寸）gen=2`。
  - 本版**不动**旋转按钮 / 记住的旋转 / mask 判竖屏（v0.1.137 的行为保持），②③ 单独验。
  - **验收**：抖音开窗 ⇒ 日志出现 `presenter 宿主就绪` + `主=presenter`，**没有** `sceneStack 构造 main=N`（不再重建重挂）；抖音退出全屏不再卡加载；旋转着退出横屏不再卡顿（收尾块 0.35s 内到位）。

- **v0.1.137**：横屏三件事一起收尾 —— ①「不用每次手点」②退出全屏缩不回 ③QuickPanel 一键收浮窗
  - **真机日志结论**（v0.1.136 复测）：三个 App（抖音 / 哔哩哔哩 / 哔哩哔哩概念版）在横屏宽条上点旋转按钮，**点三下回到「原样」画面就正常了** —— 日志里三次点击分别是 `顺时针 90°` → `逆时针 90°` → `原样（App 自己转）`，最后落点就是默认态。也就是说**缺的不是旋转角度，而是给远端 scene 的一次真实尺寸变化**：`sub.frame = 同一尺寸` 在 UIKit 里是 no-op，不会触发远端重新布局；而点按钮会先把宿主视图摆成 390×844 再摆回 844×390，等于替 App 补了一次 layout pass。
  - **① 画布重排踢**（`kickHostedCanvasLayoutForGeneration:landscape:`）：横竖切换后 0.5s / 1.2s 各踢一次 —— 把宿主视图先翻成反方向画布尺寸、下一轮 runloop 再翻回目标尺寸，然后走 `applyHostedCanvasRotation` 落位。只动宿主视图 frame，**不重建/不重挂** presenter（v0.1.104 的抖音丢渲染面不复现）。日志 `[host] 画布重排踢 ⇒ 844x390（先翻 390x844 再翻回）横=1 旋转=0 gen=2`。
  - **② 记住每个 App 的手动旋转校准**：`com.yxh41.slip.canvasRotation`（纯文本，每行 `bundleID=值`，1=顺时针 -1=逆时针，0 就删行）。`cycleHostedCanvasRotation` 每次点击即写盘；下次该 App 自己进全屏，`setHostedLandscape:` 里直接套用（日志 `[host] 套用记住的画面旋转 tv.danmaku.bilianime ⇒ 1`、`[window] 套用记住的旋转 = 1 ⇒ 画面↻90°`），不用再手点。顺带修掉 v0.1.136 的**残留 transform**：切画布只清了 `_canvasRotation`、没清子视图 `transform`，手动转过之后退出横屏会把旋转留在宿主视图上。
  - **③ 退出全屏卡在横屏（哔哩哔哩「全屏按钮点不了，得先点退出横屏」）**：`SLHostedClientOrientation` 新增「**mask 只允许竖屏 ⇒ 直接判竖屏**」，并提到 effective 之前 —— App 退出全屏最常见就是 mask 回到只支持竖屏，而 `sb_effectiveInterfaceOrientation` 会留陈旧值（抖音 3 秒还是 3）；老代码在 mask 同时给 Portrait + PortraitUpsideDown（两位）时 `sole` 判定得 Unknown ⇒ 收不到方向变化 ⇒ 浮窗卡在横屏宽条缩不回去。另加诊断日志 `[host] 方向三元组 变化时 effective=… preferred=… mask=…`，下次能一眼看清 App 到底想竖还是想横。
  - **④ 快捷面板（QuickPanel）联动**：新增 Darwin 通知 `com.yxh41.slip.floatFrontmost`，Slip 在 `%ctor` 里 `notify_register_dispatch` 收下后取 `SLFrontmostAppBundleId()` 直接 `[SLWindow openOrFocusBundleId:]`；QuickPanel 0.1.66 加「Slip 浮窗」按钮（action=notify, value 就是该通知名）。日志 `[notify] floatFrontmost 前台=<bundleID>`。
  - **验收**：抖音/哔哩哔哩竖屏浮窗点全屏 ⇒ 不用手点旋转，画面自己就正了；手动转过一次的 App 下次进全屏自动按同一档；哔哩哔哩退出全屏 ⇒ 浮窗自己缩回竖屏浮卡、全屏按钮能点；快捷面板点「Slip 浮窗」⇒ 当前全屏 App 立刻变浮窗。

- **v0.1.136**：撤掉 v0.1.135 的「自动自转兜底」（它把**本来正常的哔哩哔哩也转坏了**），改成横屏宽条上的**手动「画面转 90°」按钮**
  - **真机日志结论**（v0.1.135 复测）：判定信号拿不到值 —— 日志里 `[host] 横屏自转校验 #0 layer=0x0 App已转=0 自转中=0` 对**所有** App（抖音、哔哩哔哩、bilibili 国际版）恒定成立，且没有一行 `主画面 layer 明细`。也就是说 `FBSceneLayerManager.layers` 里的 `[layer valueForKey:@"frame"]` 在 presenter 宿主这条路径上恒为 0×0，`ls.width > ls.height` 永远为假 ⇒ 判定必然误判成「App 没转」，一律强转 90°。原本自己会转横屏的哔哩哔哩于是被转了两次（App 转一次 + Slip 再叠 90°），看起来就「跟抖音一样了」。
  - **修复**：① **整块删掉** v0.1.135 的自动判定与自转（`_selfRotated`、`hostedMainLayerSize`、`applyHostedSelfRotation:`、`verifyHostedRotationForGeneration:depth:` 以及 `setHostedLandscape:` 里的 0.8s 调度），回到「App 自己转就正常、Slip 不插手」的 v0.1.134 行为 —— 哔哩哔哩立刻恢复正常；② 兜底改成**用户自己按**：横屏宽条上「退出横屏」左边新增 `画面转90°` 小按钮（`SLControlKindRotateCanvas = 6`，全局控制通道 `sl_controlWindowForPoint:kind:`、`hasSlipControlAtPoint:`、`hitTest` 的 `inRotate`、`syncChromeFrame` 全部接入），点一下 `cycleHostedCanvasRotation` 循环 **原样 ⇒ 顺时针 90° ⇒ 逆时针 90° ⇒ 原样**，按钮标题同步成 `画面↻90°` / `画面↺90°`；③ 旋转由 `applyHostedCanvasRotation` 完成（只动 `_currentSceneStack` 的子视图：bounds 摆成 390×844、center 对齐横屏画布中心、再叠 ±90° `transform`，**不动 stack 自身 bounds**，免得 `SLWindow` 以为画布又变回竖屏）；④ 每次 `publishStack:` 重发栈都会把子视图摆回整块画布，所以在 `publishStack:` 里对生效中的手动旋转**补回**一次；横竖切换（`setHostedLandscape:`）一律先把 `_canvasRotation` 归零并复位，按钮标题也一起复位。
  - 日志 `[host] 手动画面旋转 ⇒ %@ 画布=%.0fx%.0f 子视图=%lu gen=%lu`、`[window] 手动画面旋转按钮 ⇒ %@ 槽=%ld`。
  - **验收**：哔哩哔哩竖屏浮窗里点全屏 ⇒ 画面只转一次（不再出现「内容横了但歪 90°」）；抖音出现「浮窗横、内容竖」时点一下宽条上的 `画面转90°` ⇒ 画面 90° 转正，再点一下换另一向、第三下回原样；退出横屏回竖屏浮卡后状态归零。

- **v0.1.135**：横屏视频「浮窗横、内容竖」二改 —— 加 **App 是否真转了** 的判定 + **画布自转兜底**
  - **真机日志结论**（v0.1.134 复测）：Slip 侧全对 —— 方向上报 → 写 settings `orientation=3 device=3` → `定向检查 漂移=0` 全程稳、没被覆写；退出横屏也正常。**问题在 App 侧**：抖音的 `sb_effectiveInterfaceOrientation` 长期停在 3（连退出横屏后 3 秒还是 3，是陈旧值），我们真正用来判定的其实是被它 mask 变化带的；而且**没有任何证据说明抖音的界面真的旋转了** —— 之前所有日志都只是"我们把 settings 写成了横屏"，没验证过"App 的 layer 是否变成宽>高"。
  - **① 判定侧**：`hostedMainLayerSize` 读托管 App 主画面 layer 的 frame —— 横屏后 layer 宽 > 高才算 App 真的转了；这就是同类问题一直缺的那条证据（日志 `[host] 横屏自转校验 #N layer=WxH App已转=0/1 自转中=0/1`）。
  - **② 自转兜底**：横屏后 0.8s 起连查 4 轮（每 0.8s 一轮）；如果 App 还没转，就**把宿主画面视图按 390×844 摆好再整体旋转 90°**（`applyHostedSelfRotation:`，只动 `_currentSceneStack` 的子视图、不动 stack 自身 bounds，避免 `SLWindow` 以为画布又变回竖屏）；朝向按 `_hostedOrientation` 选（LandscapeLeft 顺时针 / LandscapeRight 逆时针）。之后 App 迟到自己转了就**自动撤销自转**（`App 已自己转横 ⇒ 撤销画布自转`）。切换横竖 / 换画布时先清 `transform` 再摆位。
  - **为什么敢自转**：抖音在浮窗里进的是「竖屏全屏」（画面 9:16 铺满），把它旋转 90° 正好是 16:9 的横屏全屏；而"App 自己转"的路径完全不受影响（转了就不兜底）。
  - 日志 `[host] 横屏自转校验 #%ld layer=%.0fx%.0f App已转=%d 自转中=%d`、`[host] App 没跟着转横 ⇒ 画布自转 90° 显示（Slip 自转兜底） layer=%.0fx%.0f`、`[host] App 已自己转横 ⇒ 撤销画布自转`。
  - **验收**：竖屏浮窗里抖音全屏播放 ⇒ 0.8s 内画面变横屏（不管是抖音自己转还是 Slip 自转）；转横后触摸/暂停按钮位置正确；退出横屏浮窗回竖屏浮卡；App 自己会转的场景（优酷/B站）不再出现双重旋转。

- **v0.1.134**：修「横屏视频：浮窗已经转横屏，App 内容还是竖着全屏」—— 不是没识别到，是「钉不住」
  - **现象**：竖屏浮窗里抖音点全屏播放 ⇒ Slip 卡片已经变成 844×390 宽条，里面的视频画面仍按竖屏布局（竖着全屏），偶发。
  - **先排除**：检测链是通的 —— 浮窗能转就说明 `sceneHost:didObserveHostedOrientation:` → `sl_setVideoLandscape:` 已经执行（clientSettings 钩子 + 0.25s 轮询双通道），不是「命令没被识别」。
  - **根因**：横屏时我们写的 `interfaceOrientation` 会被 SpringBoard 侧方向解析覆回竖屏（设备真实方向始终竖屏），靠 `%hook FBScene updateSettings` 触发的 `reconcileHostedSettingsForScene` 钉回去；但它的安全闸是**累计 24 次**（`_reconcileLogCount >= 24` 直接 return、只在 `openBundleId` 时清零）⇒ 抖音播放期间 `updateSettings` 很频繁，额度用光后任何一次覆写都没人拉回，`_videoLandscape` 仍停在 YES，就成了「浮窗横、内容竖」，而且不会再自愈。
  - **修复**：① 安全闸改成**连续**漂移计数 `_reconcileStreak`：这次检查没漂移就清零，连续漂移 60 次才停手（防打乒乓的本意保留，长视频不再耗尽额度）；② 0.25s 方向轮询里**主动**做横屏态校正（不再只等 updateSettings 钩子被动触发）；③ 加两条诊断日志：`[host] 横屏态自检 期望横=%ld 场景实报=%ld（App 内容可能仍竖屏）⇒ 重钉 settings` 与 `[host] 方向判定走「唯一 mask」兜底 ⇒ %ld（effective=%ld preferred=%ld mask=%lu）`——下次复现能一眼分清是「钉不住」还是「被 mask 兜底误判成横屏」。
  - 日志 `[host] 定向校正 连续漂移 达上限 ⇒ 停手（防打乒乓） gen=%lu`。
  - **验收**：竖屏浮窗里抖音全屏播放 ⇒ 卡片与视频画面同时变横；连续进出全屏 10 次以上都正常；横屏播放 2 分钟以上（期间切集/滑动）不再出现「浮窗横、视频竖」。

- **v0.1.133**：设置页 UI 整理 —— 全表加图标（SF Symbols 圆角方块 + 真实 App 图标），行高/字号统一
  - **动机**：设置主页 6 个分组、底角手势 8 项、再加 7 个子页全是「纯文字两行」——**一个图标都没有**，找项只能逐行读字；副标题是 11pt 小灰字、主标题又是系统默认 17pt，层级不清；行高 52/54/56/60/68/84 六种各不相同；收藏星号还是 `★/☆` 文本字符，跟 iOS 16 的符号体系不搭。
  - **① 图标合成（提到公共层）**：`SLConfig` 新增 `SLSettingsGlyph(symbol, tint)` —— **28×28 圆角方块**（`cornerRadius 8`、`tint` 16% 透明底）+ 居中 15pt Semibold SF Symbol（同色实心）；符号取不到（名字写错/系统版本低）自动回退成同色圆点，不会出现空白图标。`SLAppRowIcon(bundleId, fallback, tint)` 取 `SLAppIconForBundleId()` 的真 App 图标缩到 28×28，取不到同样回退符号方块。两者都不缓存：至多十几张 28pt 小图，换来深浅色切换后颜色立刻正确。
  - **② 设置主页**：行高 52→56；每行左侧一个图标 —— 默认目标（**真实 App 图标**，回退紫 `target`）、默认打开形态（蓝 `macwindow`）、卡片大小（橙 `arrow.up.left.and.arrow.down.right`）、卡片圆角（青 `app`）、角落拉伸手柄（绿 `square.dashed`）、浮窗阴影（靛 `rectangle.on.rectangle`）、底角手势（粉 `dot.radiowaves.left.and.right`）；卡片手势 4 个开关各配图标（蓝 `arrow.down.to.line` / 青 `arrow.up.arrow.down` / 绿 `hand.tap` / 橙 `play.rectangle`）；「恢复默认设置」保持红字居中、**不带图标**。统一字体：主标题 16pt、副标题 12pt；cell 复用前先清 `imageView.image`，避免「恢复默认设置」行残留上一行图标。
  - **③ 三个子页**：默认目标选择 / 添加收藏 / 收藏管理都换成左侧真实 App 图标；收藏星号由 `★/☆` 文本改成 SF Symbol `star.fill` / `star`（已收藏实心橙、未收藏空心蓝）；收藏管理页名字改用 `SLAppNameForBundleId` 兜底（原来 `names` 从没赋值，一律只显示 bundleID）。
  - **④ 底角手势页（`SLRadialSettings`）**：主页 8 行各配图标（绿 `power` 启用交互 / 青 `pause.circle` 保持挂起 / 蓝 `square.grid.2x2` 底角应用 / 灰 `ellipsis.circle` 隐藏更多 / 橙 `mappin.and.ellipse` 触发位置 / 紫 `scope` 识别范围 / 靛 `moon` 场景屏蔽 / 粉 `paintbrush` 外观细节）；`SLSliderRow` / `SLSwitchRow` 新增 `iconName` / `iconTint`，`SLSliderCell` 加 `glyphView`、有图标时文字与滑条整体右移 40pt（无图标维持原样）：识别范围（`scope` / `target`）、场景屏蔽（`arrow.left.and.right` / `gamecontroller` / `keyboard`）、外观细节（`app` / 缩放箭头 / `circle.lefthalf.filled` / `arrow.up.right.circle` / `arrow.down.left.circle`）、选中特效（8 条滑条 + 表头统一 `sparkles`）。底角应用页：分组图标、生效位置（`mappin.and.ellipse`）、添加应用（`plus.circle.fill`）、已固定项用真实 App 图标；添加应用页星号同样换 SF Symbol。两页行高 54→56。
  - 日志 `[settings] 设置页图标已启用 主表行高=%.0f`。
  - **验收**：设置页每一行左边都有彩色圆角图标方块（默认目标那一行是真实 App 图标），主副标题字号一致、行高统一；逐个进「默认目标 / 底角手势 / 底角应用 / 识别范围 / 场景屏蔽 / 外观细节 / 选中特效」⇒ 每行都有图标、文字不压图标、滑条不被挤掉；收藏与底角应用的星号是矢量星形而不是文字 ★；浅色与深色下图标底色和符号都清晰；真横屏（逻辑画布）下同样整齐。

- **v0.1.132**：修「刚打开弹窗分段在『全部』、内容却是收藏列表」
  - **根因**：`SLAppGridController` 里分段有两份状态——控件 `_segmented.selectedSegmentIndex = 2`，数据源 `self.segment` 是 ivar **默认 0（收藏）**；`viewDidLoad` 末尾的 `refreshLists` → `rebuildItems` 就按 0 建表，所以首帧显示收藏。手动切一次分段走 `segmentChanged` 才把 `self.segment` 写成控件值，因此「切一次再切回来就正常」。
  - **修复**：① `_segmented.selectedSegmentIndex = 2;` 后立刻 `self.segment = 2;` 对齐初值；② `reloadGrid` 开头以控件为**单一数据源**同步 `if (self.segmented) self.segment = self.segmented.selectedSegmentIndex;`，之后任何入口（开窗、搜索、长按收藏、切段）都不会再出现「显示某段、内容另一段」。
  - **验收**：底角手势打开「更多」弹窗 ⇒ 分段停在「全部」且首屏就是全部应用（不是只有收藏的几个）；点「收藏」「最近」再回「全部」内容正确；搜索「抖」命中后清空搜索仍在「全部」；真横屏一致。

- **v0.1.131**：弹窗收藏标记由「右上角 ★」改成「玻璃光环」
  - **动机**：v0.1.130 的 ★ 徽标是角标思维——无论换圆点/数字/星，都是压在图标的右上角、遮住图标本体；而且小尺寸徽标在毛玻璃面板上像一枚补丁。
  - **改法**：`SLAppGridCell` 删掉 `starButton` / `onStarTap` / `starTapped`，换成 `ringView`——图标外扩 2.5pt 的 **1.5pt 细描边**（`CGRectInset(iconFrame, -2.5, -2.5)`，圆角 = 图标圆角 + 2.5，`continuous` 曲率），只画边框、`userInteractionEnabled = NO`，不占图标本体也不吃点击。描边色每次布局取 `[UIColor labelColor]` ⇒ 浅色是深墨边、深色是亮白边，自动跟随系统外观。
  - **取消收藏**：统一走长按（`gridLongPress:` 0.35s 切换收藏 + `SLSlSelectionFeedback` 轻震），提示文案改「长按图标收藏，再长按取消」；点图标本体仍是打开，不会误触取消。
  - **验收**：弹窗里已收藏的 App 图标外有一圈细光环（不是角标、不遮图标），未收藏的没有任何标记；长按任意图标 ⇒ 光环出现/消失并有一次轻震；点图标仍直接打开、不触发收藏切换；浅色与深色下光环颜色都清晰；真横屏 7 列小图标下光环仍完整不裁切。

- **v0.1.130**：「更多」弹窗重做成启动台式图标网格（收藏 / 最近 / 全部 + 搜索）
  - **背景**：v0.1.125 的弹窗是系统 `UITableViewController`（导航栏 + 系统搜索 + 双行文字单元格），列表里**没有 App 图标**——只能靠读名字和 bundleID 找 App；顶部 88pt 被导航栏+搜索栏占掉，真横屏 310pt 高的面板正文只剩 4 行；收藏项还在「全部应用」里重复一遍。
  - **① 图标网格**：新 `SLAppGridController` + `SLAppGridCell`——4 列（真横屏按宽度自动 6~7 列）图标格：58pt 圆角 App 图标（`SLAppIconForBundleId`，与扇形菜单共用同一份缓存）+ 11pt 名称；取不到图标画「首字占位块」不画空白格。度量按可用宽度算 `itemW = floor((innerW - (cols - 1) * spacing) / cols)`、`iconSide = MIN(58, itemW - 8)`。
  - **② 分段（收藏 / 最近 / 全部）**：`UISegmentedControl` 三段，默认「全部」；新增最近打开列表（`com.yxh41.slip.recent`，`SLRememberRecentApp` 最多 8 条、最新在前，开窗时由 `SLWindow` 记一次）⇒ 弹窗第二段直接列出刚开过的 App。
  - **③ 收藏**：网格里已收藏的右上角挂 ★ 徽标（点它取消）；长按任意图标 0.35s 收藏/取消（`SLSlSelectionFeedback` 轻震）；收藏段空态给引导文案。
  - **④ 搜索**：胶囊输入框（`UITextField` + 放大镜图标）替代系统 `UISearchBar`；输入任意关键词时自动切到「全部」并扫全部应用（按名称或 bundleID 命中）；真横屏面板足够宽时搜索框与分段**并排一行**（`BOOL wide = (w > h * 1.35);`）省出一行给网格。
  - **⑤ 关窗与手感**：✕ 按钮 / 点遮罩 / **向下滑超过 64pt 或速度 >780**（列表滚到顶才接管，否则让给滚动）三种关闭；`hide` 补 0.16s 缩放 0.96 + 淡出再拆窗（原来 `hidden=YES` 硬切）；弹键盘时面板自动上移避让。
  - **⑥ 视觉**：遮罩改 `UIBlurEffectStyleSystemUltraThinMaterial` + 0.22 压暗（不再是 0.45 死黑）；面板改 `UIBlurEffectStyleSystemChromeMaterial` 毛玻璃 + 26pt 连续圆角 + 0.5pt 白描边，深浅色跟随系统；原导航栏换自绘标题行「打开到轻窗 + 设置 + ✕」。
  - **⑦ 开窗衔接**：选中图标时把**图标圆心 + 图标直径**传给 `setNextOpenOrigin:diameter:hasOrigin:` ⇒ 直接走 v0.1.128 的「① 图标弹出」分支，卡片从点中的那个图标里冒出。
  - 日志 `[picker] 网格 段=%ld 列=%ld 图标=%.0f 条目=%lu`、`[picker] 段切换 ⇒ %@ 条目=%lu`、`[picker] 搜索 “%@” 命中=%lu`、`[picker] 收藏切换 %@ ⇒ %@`、`[picker] 长按收藏 %@`、`[picker] 弹窗选中 %@ (%@) 图标=%.0f 圆心=(%.0f,%.0f)`、`[picker] 下滑关闭 位移=%.0f 速度=%.0f`。
  - **验收**：底角扇形滑到「更多」松手 ⇒ 出现毛玻璃圆角面板，第一屏是 4 列图标网格（每格有真实 App 图标与名称）；点图标 ⇒ 卡片从该图标位置弹出并打开该 App（真横屏贴左、不吸附）；点「收藏」只见星标过的 App（空态有引导），「最近」按打开顺序列出最近 8 个，切段有轻震；长按图标或点 ★ 能收藏/取消，星标即时出现/消失；搜索框输入「抖」自动切到全部并只留抖音；点遮罩 / ✕ / 向下拖面板都能关闭且有关闭动画；真横屏下面板 660×366、6~7 列网格、铺满屏宽且不越界。

- **v0.1.129**：图标交接动画（与浮窗从图标弹出配对）—— 压感回弹 + 留驻 + 光环破壳
  - 提交前 `SLFanMenu -captureSelectedIcon` 顺带记下选中图标圆心/直径并置 `_handoffArmed`；`retract` 时选中 App 进入交接层（`SLFanMenuView.handoffActive`），其余图标照常收回，选中图标改由 `drawIconHandoff` 单独绘制：
    - **压感回弹**：0~0.05s 缩到 0.90 → 0.05~0.13s 回弹到 1.08（ease-out）→ 0.13~0.24s 缩到 0.70 并淡出，留驻约 130ms 让用户看清「是这颗图标变成浮窗」。
    - **光环破壳**：0~0.30s 一圈白色描边从图标半径（直径/2）扩散到 2.4×图标直径，透明度 0.55→0、线宽 4.5→1.2，正好接住卡片起始高度=图标直径的第一帧。
    - 收回时长若短于 0.32s 会为交接动画兜底多留到播完；保持挂起后点选 App 也改走 `retract` 播交接（「更多」仍立即收起弹窗）。
  - 日志 `[radial] 图标交接动画 圆心=(%.0f,%.0f) 直径=%.0f 收回=%.0fms`。
  - **验收**：底角扇形滑到某 App 松手 ⇒ 该图标先轻压一下再弹起、停一瞬后缩隐，同时一圈光环从图标边缘扩散，浮窗从图标里弹开；其它入口（通知/默认目标/更多弹窗/全屏缩回）不受影响。
- **v0.1.128**：手势开窗从选中圆形图标里弹出 + 点按悬挂震动更轻柔和
  - **① 图标里弹出**：`SLFanMenu -captureSelectedIcon` 在提交前（系统通道松手 / 本地收尾 / 保持挂起点选）抓取选中格当前绘制几何（`poseForIndex:` 的圆心 + 图标直径）；`+setNextOpenOrigin:diameter:hasOrigin:` 把直径一并传给开窗流程。开窗时卡片起始高度 = 图标直径、圆角收成胶囊（宽度半圆）、居中在图标圆心并 0.12s 淡入，再以 0.42s spring（damping 0.74 / velocity 0.30）弹开成浮卡并收敛到设置圆角。日志 `选中图标几何 心=(x,y) 直径=D`、`开窗动画 ① 图标弹出 圆心=(x,y) 图标直径=D 起始=..% ⇒ 目标=…`；弹窗选中行无圆形图标仍走旧的 `开窗动画 ① 手势起点弹出`。
  - **② 点按悬挂震动柔化**：`SLSlDockTapFeedback` 由 Medium 改为 Light + `impactOccurredWithIntensity:0.55`（不支持时退回 `impactOccurred`），轻点即可悬挂但仍清晰可感；拖动/移动到边缘悬挂依旧不震。
  - **验收**：底角扇形滑到某个 App 松手 ⇒ 浮窗从该圆形图标里冒出并弹开成浮窗（不是从空白处缩出来）；点按把手悬挂 ⇒ 震动明显比上一版更轻更柔；弹窗「更多」选 App、通知/默认目标开窗、全屏缩回、内容淡入均保持原效果。
- **v0.1.127**：开窗入场动画四件套 —— ①手势起点弹出 / ②全屏缩回逆放大 / ③通用弹性入场 / ④内容淡入
  - **① 从手势起点弹出**：`SLFanMenu` 每次选中记录格心（`lastSlotCenter`，逻辑屏坐标）；`SLAppPicker` 弹窗选中记录所选行在逻辑画布上的中心；`+setNextOpenOrigin:hasOrigin:` 交给开窗流程（`openWithBundleId:` 消费到 `_openOrigin/_openHasOrigin`）。开窗时卡片从起点以 0.26 倍弹出、0.38s spring（damping 0.72 / velocity 0.35 带过冲）飞到浮卡落位。日志 `开窗动画 ① 手势起点弹出 起点=(x,y) ⇒ 目标=…`。
  - **② 全屏缩回浮窗（逆放大）**：目标 App 正全屏前台时走 `sl_waitFullscreenExitForBundleId:` 前先置 `_openFromFullscreen`；开窗时卡片从近似全屏尺寸（逻辑屏高 94%、圆角 14pt）0.40s spring 缩回浮窗并收敛到设置圆角，与关闭时的「下滑展开全屏」互为逆过程。日志 `开窗动画 ② 全屏缩回（逆放大） 起始=…% 目标=…`。
  - **③ 通用弹性入场**：其余入口（通知/设置默认目标/上滑停驻浮卡等无起点）改为从目标上方 14pt、0.82 倍 → 0.34s spring（damping 0.72 / velocity 0.30 过冲）落位。日志 `开窗动画 ③ 通用弹性入场 目标=…`。
  - **④ 内容首帧淡入**：`sceneHost:didPublishSceneStack:` 主画面栈装入时 `sceneContainer` 由 alpha 0 淡入 1（0.20s ease-out），消除「正在打开…空卡」直接蹦出内容的割裂。日志 `内容淡入 槽=%ld`。
  - 说明：上滑停驻的 0.42s dockMorph 与键盘放大逻辑未改动；窗口整体 alpha 0→1 与卡片缩放/位移同一 spring 完成。
  - **验收**：底角扇形选 App 打开 ⇒ 卡片从选中图标位置（弹窗更多则从选中行）弹到浮卡位置；App 全屏时触发打开 ⇒ 卡片从近乎满屏缩回浮卡；通知/设置默认目标打开 ⇒ 轻微上移弹入；内容出来时柔和淡入不突兀；真横屏、竖屏及双窗互不影响。

- **v0.1.126**：点按把手悬挂给震动反馈 + 记住上次悬挂位置（拖动到边缘悬挂不震）
  - **① 点按把手触发悬挂 ⇒ 震动反馈**：`SLConfig` 新增 `SLSlDockTapFeedback()`（常驻 `UIImpactFeedbackGenerator` Medium），只在 `performSingleTapToggle` 的「浮卡 → 悬挂」分支调用；拖动卡片到角落吸附、自动吸附、四向滑动悬挂都不调用 ⇒ 不震（扇形滑选 Light、上滑停驻 Medium 保持原样）。日志 `[dock] 点按悬挂震动`。
  - **② 记住上次悬挂位置**：新增偏好文件 `com.yxh41.slip.lastDock`（`SLRememberDockState` / `SLLastDockState`，存 `dockedRight/dockedLeft/dockedTopRight/dockedTopLeft`）。`animateCardToFrame:state:` 任一入口进入悬挂（拖动到边缘/角落吸附四角、点按把手、自动吸附、悬挂四向滑动）都记录该角；`performSingleTapToggle` 点按把手悬挂改为落到上次记录的角（无记录默认右下）。日志 `[window] 记住悬挂位置 ⇒ 右上挂靠`、`[window] 点按胶囊 浮卡 → 右上挂靠（上次悬挂位置） 槽=0`。
  - **③ 移动到边缘悬挂不震动**：`sl_handleGrabberPanPhase` 的角落吸附分支（`吸附 左上角/右上角/左下角/右下角`）与 `dockHintFrame` 拖入悬挂提示分支均不调用震动反馈。
  - **验收**：把浮卡拖到右上角松手吸附（无震动）→ 再拖回浮卡 → 点按把手 ⇒ 卡片直接悬挂到右上角并有一次明显震动；重启 SpringBoard/重新开窗后点按把手仍回到上次悬挂角；点按把手悬挂无重复震动、拖动吸附全程无震动；竖屏/真横屏一致。

- **v0.1.125**：点按把手悬挂 / 底角手势浮窗不自动吸附 / 扇形「更多」改弹窗选择
  - **① 点按把手横条（真横屏为侧边竖条）⇒ 悬挂**：`sl_handleGrabberPanPhase` 松手时新增短按判定——位移 < 12pt 且自起手 < 0.35s 的松手按点按处理（先把卡片归位到拖动起点再走 `sl_handleGrabberTapAtPoint:`：浮卡 ⇒ 右下挂靠/悬挂，连续两下仍按双击关闭）。真机点按手指常有 5~10pt 抖动，系统通道一过 5pt 就进拖动，松手只停原地、看着像点按没反应；现在抖动也能稳定触发悬挂。日志 `[window] 把手短按松手 ⇒ 按点按处理 位移=%.1f 时长=%.2fs 槽=%ld`。
  - **② 底角手势触发的浮窗不再自动吸附**：`sl_openWithBundleId:` 里 `_autoDockPending` 增加 `!_openFromGesture` 条件（真横屏贴左浮卡停在手势起点），`scheduleAutoDockIfPending` 也加手势守卫兜底；其它入口（普通/设置默认目标）的 0.45s 自动吸附不变。日志 `[window] 底角手势触发 ⇒ 不自动吸附（停留浮卡 贴左/居中） 槽=%ld`。
  - **③ 底角扇形「更多」由全屏应用选择器改成居中弹窗选择**：`SLAppPicker` 改为弹窗形态——根控制器 `SLAppPickerPopupController` 套逻辑画布（真横屏 844×390 自动旋转）、半透明遮罩 + 居中圆角卡片（竖屏 350×580、横屏 420×310 上限内自适应）内嵌导航控制器与应用列表（收藏/搜索/全部应用/设置入口不变）；点遮罩或取消关闭，选中 App 按手势触发打开（`openOrFocusBundleId:fromCornerGesture:YES` ⇒ 真横屏贴左、不自动吸附）。窗口层级仍为 StatusBar+2；`SLHomeDockOverlayWindowVisible` 兼容识别弹窗容器。日志 `[radial] 系统通道 松手 ⇒ 更多（弹窗选择）`、`[picker] 弹窗选择 显示 apps=… 收藏=… 逻辑屏=… 弹窗=…`、`[picker] 弹窗选中 …`、`[picker] 弹窗关闭`。
  - **验收**：真横屏点按卡片左/右侧边竖条把手（不用精确零位移）⇒ 卡片悬挂到右下角；再点悬挂卡回到挂靠前位置；底角扇形选择 App 打开 ⇒ 浮卡贴左停留、不再 0.45s 后跳到右下；扇形滑到「更多」松手 ⇒ 出现居中弹窗列表，可搜索/收藏/选择 App，点遮罩关闭，选中后打开浮窗（贴左、不自动吸附）；竖屏下点按把手切形态、自动吸附与扇形行为与 v0.1.124 一致。

- **v0.1.124**：真横屏四处修正 —— 底角浮卡避让灵动岛、悬挂点按回浮卡记原位置、弹键盘改浮窗整体放大、把手改左右侧边竖条
  - **① 底角手势浮卡贴左避开刘海/灵动岛（真横屏）**：`cornerGestureFloatFrame` 的 x 从固定 8 改为 `SLLandscapeLeftSafeInset() + 8`——真横屏下读 `UIWindowScene.statusBarManager.statusBarFrame` 的厚度（约 47~59pt，兜底 54）作为安全区宽度；安全区落在逻辑屏左侧（mode 3，画布 +90° 时逻辑左 = 物理顶部）时才避让，落在右侧（mode 4）左侧无需避让为 0；状态栏矩形若能映射成逻辑屏上的竖条则以其实际所在侧为准。日志 `[window] 真横屏 底角手势浮卡贴左(避开安全区 %.0f) 卡=…`。
  - **② 悬挂/挂靠点按回浮卡回到挂靠前原位置**：新增 `_preDockFloatFrame` / `_hasPreDockFloatFrame`——每次「浮卡 → 挂靠」（拖动吸附四角、点按切形态、自动吸附、收纳条前）记下当前浮卡可视矩形；`dockRestoreFloatFrame` 以该位置中心按当前缩放/逻辑屏夹回浮卡（没有记录如挂靠开局才退回默认浮卡）。交互盾按下/点按悬挂卡/把手点按/`performSingleTapToggle`/细条恢复/同目标再触发都改用它，不再一律回居中。日志 `交互盾按下 ⇒ 恢复浮卡（回挂靠前原位置） 卡=…`。
  - **③ 真横屏弹键盘改为「浮窗整体放大」（移除抽出键盘面板方案）**：删除 v0.1.123 的 `sl_keyboardLocalShow/Layout/Hide`、`_kbPanel/_kbNotifFrame/_kbLocalLandscape` 及 `hitTest:` 放行面板代码（该方案面板与浮卡重叠、键盘栈重建时丢键盘）。`sl_animateKeyboardFullscreen:` 在真横屏（`SLDisplayRotationMode() != 0 && !_videoLandscape`）分流到 `sl_animateKeyboardLandscapeZoom:`：只让卡片显示画布底部一块焦点区（`keyboardLandscapeFocusRect`：390×480 = 输入框 + 键盘），并把卡片放大到逻辑屏高（844×390 下约 307×378，内容放大约 1.78 倍）居中显示；`SLCardView` 新增 `focusRect` / `canvasSize`（`container.bounds = focusRect` 让子视图按画布坐标自动裁切，`layoutCanvas` 按焦点等比铺满），收起时缩回放大前原浮卡位置（`_kbPrevVisualFrame`）。中途再弹/收起用 seq 防串台；竖屏仍走原全屏输入路径。
  - **④ 真横屏把手改为卡片左右侧边竖条**：`handleHostFrameForCardFrame:` 在真横屏（非视频横屏）返回卡片左/右侧边的 24×76 容器（默认右侧，右侧贴边没空间才翻左侧，带滞回 `handleGoesLeftForCardFrame:`）；`SLGrabberView` 按容器高>宽自动画竖线 4.5×60、`playRevealFromSide:vertical:` 沿 x 探出、`setLifted:` 沿竖轴放大；命中区 `topHandleHitFrameForCardFrame:` 与拖动/点按/双击/快滑逻辑不变。日志 `把手位置 ⇒ 卡片右/左侧（真横屏竖条）`。竖屏仍为卡片上/下横条。
  - **验收**：真横屏底角扇形打开浮卡贴左但与灵动岛留出安全距离；把浮卡拖到任意位置吸附悬挂后点按恢复 ⇒ 回到吸附前那个位置（不再跳居中）；真横屏浮窗内弹键盘（如 QQ 输入框）⇒ 浮窗整体放大为竖长卡片，上半输入框、下半键盘都清楚可见、可直接打字，键盘不再消失或盖住浮卡；浮卡把手在卡片左/右侧边显示为竖条可拖可点；竖屏全部行为与 v0.1.123 一致。

- **v0.1.123**：真横屏三处细节 —— 悬挂更贴角、底角手势浮卡贴左、浮窗弹键盘只局部放大键盘
  - **① 悬挂窗更靠角落（真横屏）**：`SLWindow dockFrame:` / `dockedTapFrameForCardFrame:` / `SLTopRightHintFrameForBounds` 的贴边距改为按方向取值 `SLDockSideMargin/SLDockTopGap/SLDockBottomGap`——真横屏（mode 3/4）侧 6 / 顶 6 / 底 6（原 10 / 52 / 34，顶 52 是竖屏状态栏避让），竖屏保持原值不变。日志 `[window] 形态 右上/右下挂靠 可视=72x156` 位置随新边距贴到 (766,6) / (766,228) 一带。
  - **② 底角手势打开浮卡贴左（真横屏）**：新增 `+openOrFocusBundleId:fromCornerGesture:`，底角扇形提交（系统通道 `SLSlArcFinish`、`commitBundleId:`、每扇 commitHandler）统一传 `YES`；真横屏下初始/恢复浮卡改用 `cornerGestureFloatFrame`（x=8 贴左、垂直居中，仍按 cardScale/避让缩放），不再居中。其它入口（上滑停驻/选择器/设置页默认目标/普通打开）仍居中。日志 `[window] 真横屏 底角手势浮卡贴左 卡=…`。
  - **③ 浮窗弹键盘只局部放大键盘（真横屏）**：不改卡片大小、不再铺满全屏。新增真横屏键盘局部放大流程：`sl_keyboardLocalShow/Layout/Hide`——键盘层（`_mountedKeyboardStack`）从卡片内容区抽出，挂到根逻辑画布上的裁剪面板 `_kbPanel`，按系统键盘帧（`UIKeyboardWillChangeFrame` 记录到 `_kbNotifFrame`，兜底画布底部 40%）等比放大：目标逻辑屏宽 58%、高度 ≤ 屏高-10（844×390 下约 1.1~1.25 倍，面板落在右下角，卡片保持左侧不动）；键盘层重建/发布时自动重新归位，收起（scene 发布键盘=无，或 WillHide 0.35s 兜底）后放回卡片。`hitTest:` 放行 `_kbPanel` 区域触摸；`sl_keyboardEndFrameVisible:` 改用竖屏尺寸判断（真横屏下通知帧仍是 390×844 坐标）。日志 `[window] 键盘真横屏 弹出/局部放大/局部放大结束`。
  - **顺带修 bug（v0.1.122 日志发现）**：第二次进入真横屏时若窗口是在竖屏时创建且当时没有打开窗，`sl_startDisplayOrientationWatch` 只重排打开中的窗，导致新开窗时 `slScreenSize` 还是竖屏 390×844、浮卡按 316×684 超大开局（日志 `浮卡=316x684`）；现在 `sl_openWithBundleId:` 开头先 `sl_applyDisplayOrientation`，轮询方向变化时对未打开窗口也同步逻辑画布。
  - **验收**：真横屏下悬挂卡四个角更贴角；底角扇形选择 App 打开的浮卡出现在左侧不居中；浮窗内弹键盘时卡片保持原样、键盘在右下角放大且可正常打字/候选/收起；竖屏下三处行为与 v0.1.122 完全一致。

- **v0.1.122**：真屏幕横屏（系统显示方向 3/4）适配 + 去掉底角手势达标触发震动
  - **背景**：iPhone 桌面 SpringBoard 场景恒竖屏，真机竖握转横握时 Slip 窗口仍是 390×844 竖屏画布，浮窗/挂靠/细条/底角都停在「竖屏位置」，与用户横握时的实际屏幕对不上；参考 FloatSplit `DisplayRotationMode` / `LogicalScreenSize` 方案。
  - **逻辑画布**：`SLConfig` 新增 `SLDisplayRotationMode`（`FBInterfaceOrientationService.sharedInstance.interfaceOrientation` 30ms 缓存，兜底前景 scene `interfaceOrientation`）、`SLDisplayPortraitSize`、`SLDisplayLogicalSize`（真横屏转置为 844×390）、`SLDisplayLogicalPointFromWindowPoint`（竖屏窗口坐标 → 逻辑屏坐标，对齐 FloatSplit `PortraitPointToLogical`）、`SLApplyDisplayLogicalOrientation`（**幂等**：bounds=逻辑尺寸、center=窗口中心、transform=±90°；已正确就直接返回）。真横屏时把窗口根视图整体旋转成逻辑画布，Slip 所有几何（`_card`/挂靠四角/收纳细条/把手/底角命中/动画）自动落在逻辑屏坐标系；竖屏 mode=0 时 transform=Identity、bounds 不变，行为与之前完全一致。
  - **自动校正**：新增 `SLCreateStageViewController` / `SLCreateStageNavigationController`（`viewDidLayoutSubviews` 里复查并重套逻辑画布），用于主窗、右上停驻提示窗、应用选择器、设置页、真实角落范围叠加层——UIKit 每次按竖屏窗口尺寸重排根视图后都能自动纠正，不会出现「第一帧转了、上屏又被摆正」。
  - **窗口内几何**：`SLWindow` 内 48 处 `self.bounds` 改为 `[self slScreenSize]` / `[self slScreenBounds]`（返回逻辑屏尺寸，兜底 `SLDisplayLogicalSize()`）；`scaledFloatSize` 增加逻辑屏夹取（横屏宽度上限收到 92% 同源思路）；`hasRadialCornerAtPoint:` 用 `SLDisplayLogicalSize()`；`+sl_startDisplayOrientationWatch` 每 0.30s 轮询方向，变化时记日志并重排各打开窗口（挂靠 → 按新逻辑屏 `dockFrame:` 落位；浮卡 → 夹回逻辑屏内重新适配缩放；其它 → `syncChromeFrame`）。
  - **系统通道坐标**：`Tweak.xm` 的 `SLDockSystemGestureDelegate` 三处回调、`UIApplication -sendEvent:` 悬挂卡判定、底角判定统一改用 `SLDisplayLogicalPointFromWindowPoint` / `SLDisplayLogicalSize()`；全局控制通道 `SLWindow +sl_controlWindowForPoint:` / `hasSlipControlAtPoint:` / began/moved/ended 改为直接接收逻辑屏坐标（视图手势仍由 UIKit 自动转到已旋转的根视图）。真横屏下 `SLHomeDockEligible()` 直接返回 NO（系统上滑停驻的手势方向/坐标契约不同，先停用，竖屏不变）。
  - **去掉一处震动**：删除 `SLWindow handleArcGesture:` 与 `Tweak.xm handleDockGesture:` 里的 `SLSlCornerFeedback()` 调用（底角手势达标接管不再震）；`[arc] 滑选震动`（扇形滑选 App/更多 Light impact）保留不动。
  - **验收**：竖握（真竖屏）一切与 v0.1.121 相同；横握（系统真横屏）时浮窗、四角挂靠、收纳细条、把手拖动、底角扇形菜单起始位置都正确跟随物理屏幕、旋转角度正确、不崩溃；滑选 App/更多仍有轻震，底角达标触发已无震动。抖音 B/C 仍暂停排查，本版不动场景托管/横竖视频切换代码。

- **v0.1.121**：修复「滑选 App / 更多仍无震动」——根因是推送漏文件，不是 API 问题
  - **实证**：v0.1.120 日志里 `[radial] 滑选` 出现 40+ 次，但 `[arc] 滑选震动` / `[arc] 滑选震动异常` 均 0 次。解包 deb 的 `Slip.dylib` 解析 Mach-O 符号与 BL 指令：`_SLSlSelectionFeedback` 存在但 **没有任何 BL 指向它**；对比 GitHub main 与本地 HEAD 的 28 个源文件哈希，**只有 `SLFanMenu.m` 不一致**——v0.1.118 的推送脚本 `FILES` 列表漏了 `SLFanMenu.m`，`updateWithPoint:` 里的 `SLSlSelectionFeedback()` 调用从未上过远端（本地 commit 有，但 CI 构建用的是远端 tree）。
  - **修复**：本次推送包含 `SLFanMenu.m`（与本地一致，差异就是那一行调用），其余沿用 v0.1.120 的 `UIImpactFeedbackGenerator(Light)` 实现；推送前逐文件哈希核对远端 main 与本地 HEAD 全部一致。
  - **验收**：扇形滑选 App / 更多时 Light 轻震；滑出扇区不震、松手打开不震。
  - 教训：推送脚本 `FILES` 必须与本地 `git diff` 对齐，推完做远端-本地全文件哈希比对。

- **v0.1.120**：修复「扇形滑选 App / 更多没震动」
  - **根因（v0.1.119 日志直接证实）**：`[radial] 滑选` 打了 80 次，说明 `SLFanMenu updateWithPoint:` 里确实调了 `SLSlSelectionFeedback()`；但 `[arc] 滑选震动` **0 次**——日志写在调用之后，说明 `UISelectionFeedbackGenerator` 的 `selectionChanged`/`prepare` 在 SpringBoard 进程内抛了 NSException 被 `@catch` 静默吞掉（底角触发用的 `UIImpactFeedbackGenerator` Medium 正常出日志并可用）。
  - **修复**：滑选震动改用与底角触发同源、真机已验证可用的 **`UIImpactFeedbackGenerator`（Light 风格）** 常驻实例，`impactOccurred` + `prepare`；catch 分支补 `[arc] 滑选震动异常: %@`（限 3 次）便于验证。底角达标触发（Medium）不变，松手打开不震不变。
  - **验收**：扇形菜单手指滑选到某个 App / 更多时有轻震，滑出扇区取消高亮不震，松手打开不震。
  - 抖音 B/C 暂停排查（用户指定先放着），本版不动场景托管相关代码。

- **v0.1.119**：恢复 v0.1.103/104 的连续几何弹簧动画与宿主视图原地复用，修正震动时机
  - **v0.1.118 复盘**：0.35s easeInEaseOut + bounds 插值不是用户要的动画；用户指定「用之前某一版做过的那种转换动画」⇒ 找回 **v0.1.103~105「连续几何弹簧（刚度200 阻尼26）」**（切画布前抓旧视觉中心/尺寸，换算新 bounds 下的非等比起始 scale，CASpringAnimation 同步驱动 position/transform/圆角/阴影/裁切圆角，过渡期 `_videoChromeHidden` 让操作件全部让位给宿主视频，弹簧收尾后恢复；不含 v0.1.103 的 `CATransition`，v0.1.105 已证实其会引发崩溃）。
  - **抖音 B/C 真正根因（v0.1.104 注释已写明）**：横竖切换每次 new 一份 `stack` 容器并把 `_UIScenePresentationView` / `_UIContextLayerHostView` 从旧父视图摘下重挂（`主栈=重挂`），**抖音把视频画面挂在独立 context，宿主视图重建会丢掉渲染面**：横屏时 App 自己重建播放视图看似正常，退出全屏回竖屏后却一直「加载中」，必须下滑到下一个视频重建播放器才恢复（也解释偶发「浮窗转横屏但视频没跟着转」）；B 站单 context 能容忍重挂所以正常。本版恢复 v0.1.104 **原地复用**：只改 `_currentSceneStack` 与其子视图（及键盘栈）的 frame/bounds 再 `publishStack:live`，不摘下重挂；日志 `[host] 横竖切换 复用宿主视图（不重挂） 画布=… 主视图=… gen=…`。不带回 v0.1.106 resolver / 收尾校正强制 settings / 方向契约守卫。
  - **震动修正**：移除 `SLSlConfirmFeedback()` 及两处松手提交调用；只在「底角手势达标接管」（Medium impact）与「扇形滑选到 App」（`UISelectionFeedbackGenerator selectionChanged`）震动，选中后打开小窗不震。
  - **验收**：抖音横屏视频每次都跟着转、退出全屏直接续播不需滑下一条；转场动画与 v0.1.103~105 一致；底角触发与滑选震动、松手打开不震；不崩溃、横屏宽条拖动正常。

- **v0.1.118**：按参考项目重写震动 + 竖屏浮窗⇄横屏宽条丝滑转场 + 抖音诊断
  - **v0.1.117 真机日志结论**：抖音仍有 B/C、B 站正常；`[host] 定向校正` 触发 **0 次**，说明托管 settings 并未漂移，v0.1.117 的持续权威不是抖音残留的根因；`[arc] 触发震动` 打了 8 次但真机无感——查参考项目确认 FloatSplit/flyme/GraceSplit/PullOver-X **一律用 `UIImpactFeedbackGenerator` / `UISelectionFeedbackGenerator`**，没有任何一家用 `AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)`，v0.1.117 选错了 API。
  - **① 震动按参考实现重做**：移除 AudioToolbox；`SLConfig.m` 常驻三个 generator（Medium impact / Heavy impact / `UISelectionFeedbackGenerator`），每次 `impactOccurred` / `selectionChanged` 后调 `prepare`（GraceSplit `gsHaptic` 与 PullOver-X `POQuickSwitchSelectionFeedback` 同款）。三处触发：底角手势达标接管（桌面 `SLWindow handleArcGesture:` Began + 全屏 App `Tweak.xm handleDockGesture:` 认领）→ Medium；扇形菜单滑选到某个 App/更多（`SLFanMenu updateWithPoint:` 选中变化）→ selection；松手确认提交（`finishArcGesture:` 与 `SLSlArcFinish`）→ Heavy。日志 `[arc] 触发震动（底角手势接管）` / `[arc] 滑选震动` / `[arc] 确认震动`。
  - **② 丝滑转场**：定位 `sl_setVideoLandscape:` 先同步改 `_card.bounds`（390×844→844×390）再启动弹簧，导致旧 transform 配新 bounds 先瞬放大再弹回。改为切换前从 `presentationLayer` 抓取 `center/bounds/transform/圆角` 起始态，随后用 **0.35s `kCAMediaTimingFunctionEaseInEaseOut`** 同步插值 position / bounds / transform / 圆角 / 阴影 / 裁切圆角（对齐 FloatSplit `AnimateLayerLayoutChange`），并对内容层加 0.20s 0.70→1.0 淡入掩盖瞬时方向翻转；日志 `[window] 视频横屏 …（0.35s 缓动 连续几何）`。
  - **③ 抖音诊断**：`updateSettings` 钩子进入前 8 次记 `[host] updateSettings 钩子进入 iface=…`，定向检查前 12 次记 `[host] 定向检查 … 漂移=…`，`SLBuildSceneStack` 记前 12 条 `[host] 主画面 layer 明细 #… cls=… frame=…`（抖音 main=2、B 站 main=1）。
  - **验收**：底角斜向拉出、滑选 app、松手打开各震一下且不误震；横竖切换无尺寸跳变；回传抖音新日志定位 B/C 残留。

- **v0.1.117**：补齐参考项目真正起作用的「settings 持续权威」+ 底角手势触发震动
  - **v0.1.116 真机日志结论**：24 次横竖切换、24 次收尾重发、`orientation=3 device=3` 与 FloatSplit 完全一致、零异常/零崩溃，拖动正常，但 B/C 只「好一些」。对照 FloatSplit / PullOver-X / GraceSplit 后发现决定性差异：三者都在 `FBScene updateSettings`（两入口）里持续把托管 `interfaceOrientation` / `foreground` 钉回去（FloatSplit `ForceHostedSettings`、PullOver-X `reconcileHostedInterfaceOrientationInSettings`、GraceSplit `gsSceneInterceptUpdate`），而 Slip 只在切换那一帧推一次 settings，后续被系统/抖音的 settings 更新覆盖 ⇒ App 侧旋转状态机看到不一致契约（B 歪 90°/半黑、C 退出全屏卡 00:00）。Flyme 只 hook `UIApplicationSceneDeactivationManager`（Slip 已有），且不做浮窗内全屏横屏视频。
  - **窄范围定向校正**（不照抄 v0.1.113 的广义强制/resolver，避开 Aweme NSException→abort）：`%hook FBScene` 的 `updateSettings:withTransitionContext:` 与 `...completion:` 两个入口**原样 `%orig` 后**经 `SLHostedSceneSettingsDidUpdate` 异步回主队列；仅对当前 Live 托管 scene 且 `_hostedLandscape==YES` 生效；只在 `settings` 的 `interfaceOrientation` / `deviceOrientation` / `foreground` / `backgrounded` / `deactivationReasons` 漂移时定向写回这五项。**不改 frame、不碰 `BSCanonicalOrientationMapResolver`、不重建宿主栈、不内联改 FBS settings**；全程 `@try/@catch` 隔离、`sSLReconcileBypass` 防自激、0.20s 节流、单 gen 最多 24 次安全闸。日志 `[host] 定向校正 interface=…→… device=…→… fg=… reasons=… gen=…`。
  - **底角手势触发震动**：新增 `SLSlCornerFeedback()`（AudioToolbox `kSystemSoundID_Vibrate`，异常退回 `UIImpactFeedbackGenerator`），在桌面本地 `SLRadialGestureRecognizer` 达标（`SLWindow handleArcGesture:` Began）与全屏 App 前台系统手势通道达标（`Tweak.xm handleDockGesture:` 认领）两条链路各接一次，日志 `[arc] 触发震动（底角手势达标）` 限前 8 次。Makefile 补 `AudioToolbox` framework。
  - **验收**：抖音全屏宽条转正/铺满、退出全屏续播不黑屏；不崩溃；底角斜向拉出扇形菜单时震动；未达标松手/桌面普通点击不震动。

- **v0.1.116**：按 FloatSplit 0.4.98 补齐「即时检测 + 0.35s 收尾 + 宿主视图标志」，回退 v0.1.115 的 device 误改
  - **v0.1.115 复盘**：iOS 枚举交叉编号（`UIInterfaceOrientationLandscapeRight=3`、`UIDeviceOrientationLandscapeLeft=3`），v0.1.102/114 的反向映射在横屏写出的 device 数值本来就是 3，与 FloatSplit 的 `setDeviceOrientation: orientation` 完全一致；v0.1.115 改成「同枚举名」反而写出 `device=4`（真机日志已证实），偏离参考实现，故回退。
  - **对照 FloatSplit 0.4.98 后确认三项真正差异**（settings 三元组已一致，不再是数值问题）：
    1. **即时检测**：FloatSplit `hook FBScene client:didUpdateClientSettings:` 在抖音 `supportedInterfaceOrientations` 变纯横屏那一帧立刻触发，Slip 靠 0.25s 轮询慢半拍。本版新增 `%hook FBScene client:didUpdateClientSettings:withDiff:transitionContext:` → `SLHostedSceneClientSettingsDidUpdate`（异步回主队列，纯读 `clientSettings`、绝不改 scene settings），与轮询共用 `observeHostedOrientationForGeneration:`。
    2. **切换收尾**：FloatSplit 切换后 0.35s 再 Rebuild/Layout 一次。本版在 `setHostedLandscape:` 后 0.35s 重发现有 sceneStack 并把栈与子视图 frame 对齐到稳定画布，再 `publishStack:` 一次；**不重建宿主视图、不写 settings**（避开 v0.1.104 重挂与 v0.1.108 强制改写的风险）。
    3. **宿主视图标志**：对齐 FloatSplit `_UIContextLayerHostView` 的 `setStopsSecureSuperlayersValidation:YES` 与 `setStopsHitTestTransformAccumulation:YES`（fallback 与 presenter 通道都设）。
  - **明确不包含**：`FBScene updateSettings:` 强制钩子 / orientation map resolver / scene 重试接管 / Live 上膛，保持 v0.1.114 不崩基线；若 B/C 仍在，下一步才单独验证「仅 Live 横屏态的窄范围 `updateSettings` 校正」。
  - **验收**：日志 `[host] settings foreground=1 frame={{0,0},{390,844}} orientation=3 device=3`；切换后约 0.35s 出现 `[host] 横竖切换收尾重发栈 画布=844x390 横=1 gen=…`；抖音点全屏宽条画面方向/铺满与退出全屏续播；不崩溃、横条拖动正常。

- **v0.1.115**：单变量验证 B/C —— `deviceOrientation` 对齐 FloatSplit（同值，不再横屏反向）
  - **v0.1.114 真机日志结论**：横屏宽条拖动已完全修好（`系统手势接管浮卡控制 类型=1` + `横屏宽条拖动松手 停在=(…)`，桌面与全屏 App 前台一致）；B（宽条画面歪 90°/半边黑）与 C（退出全屏黑屏卡加载/00:00）每次切换都对应同一条契约：`[host] settings foreground=1 frame={{0,0},{390,844}} orientation=3` ⇒ `sceneStack 构造` + `主栈=重挂`，presenter / fallback 两条宿主通道表现一致。
  - **单变量差异**：与参考实现 FloatSplit 0.4.98 对比，`frame`（390×844 竖屏规范）、`interfaceOrientation`（3）、宿主画布（844×390）全部相同；唯一差异是 Slip 沿用 PullOver-X 的横屏**反向** deviceOrientation（`interface=3 → device=4`），而 FloatSplit 写**同值**（`device=3`）。系统恒竖屏时，反向映射让抖音全屏播放器在竖屏物理缓冲里把横屏 UI 转 90°（B），退出全屏旋转状态机回不来（C）。
  - **改动**：仅 `SLSceneHost.m` 的 `SLDeviceOrientationForInterfaceOrientation` 改为同值映射（横屏 Left→Left / Right→Right），并在 `[host] settings …` 日志补 `device=%ld`；**不新增任何 hook、不写 orientation map resolver、不增加 settings 写入次数、不改宿主栈**，保持 v0.1.114 不崩基线。
  - **验收**：抖音点全屏 → 宽条内画面方向正确、铺满横条；退出全屏回竖卡直接续播不黑屏/不卡 00:00；日志 `[host] settings foreground=1 frame={{0,0},{390,844}} orientation=3 device=3`；横屏宽条拖动与打开浮窗不崩溃保持正常。

- **v0.1.114**：回到 **v0.1.102 稳定基线**，只保留「横屏宽条可拖动」与双窗口保护修复
  - **背景**：v0.1.113 把 v0.1.103~106 的方向契约 / orientation map resolver / 收尾校正 + 新增的方向契约守卫带回来后真机再次秒崩溃；为确保稳定，本版把全部 9 个文件恢复为 v0.1.102 原样（不动任何 `FBScene` settings / 方向契约写入路径），仅叠加两处纯本地改动。
  - **① 横屏宽条拖动（`SLWindow.m`）**：v0.1.102 横屏态的 `sl_controlWindowForPoint:kind:` 与 `hasSlipControlAtPoint:` 只认右上「退出横屏」按钮 ⇒ 桌面靠本地 `_topPan` 能拖，全屏 App 前台走 `_UISystemGestureManager` 全局通道却拖不动。现在横屏宽条在全局通道也认领 `topHandleHitFrameForCardFrame:`（108×56）为 `SLControlKindGrabber`，与竖屏浮卡共用 `sl_handleGrabberPanPhase:`；松手停在当前中心（不吸附/不切形态/不快滑变形），点按把手不触发切形态或关闭，退出横屏按钮不变。
  - **② 双窗口保护清理（`SLSceneHost.m`）**：`closeSessionBackgroundingApplication:` 在本会话 `_scene=nil` 时旧代码调 `SLClearProtectedScene(nil)` 会清掉**所有**窗口的保护；改为只在 `scene != nil` 时清理本条，避免开第二个窗口时把第一个窗口的 scene 保护清掉。
  - **明确不包含**：v0.1.103~111 的全部改动（自动画中画抑制、连续几何弹簧、宿主视图原地复用、撤 CATransition、跨方向 orientation map、收尾校正、方向契约守卫、scene 重试接管、`FBScene` 强制钩子、Live 上膛）。
  - **验收**：打开浮窗不再秒崩溃/秒消散；横屏宽条在桌面与全屏 App 前台都能按住顶部中间把手区拖动、松手停住；双窗口互不清除保护；退出横屏按钮正常。

- **v0.1.102**：竖屏下浮窗看视频，App 内点全屏播放 ⇒ **浮窗自己变横屏宽条**（系统仍竖屏）
  - **参考来源**：PullOver-X 的「托管场景方向契约 + 窗口级旋转」机制（`POSetInterfaceOrientationOnSettings` / `POSetDeviceOrientationOnSettings`、`handleHostedClientSettingsUpdateForScene:`、`hostedCanvasSizeForOrientation:`、`POOrientationTransform`）。Free 只有横屏小窗位置/缩放策略，flyme 是浮窗→系统整屏 handoff，都不是本需求。
  - **触发检测**：`SLSceneSession` 以 0.25s 轻量轮询托管 `FBScene.clientSettings`，按 `sb_effectiveInterfaceOrientation → preferredInterfaceOrientation → 唯一 supported mask` 读取托管 App 自己上报的方向（优酷点全屏播放时 App 报横屏，系统仍竖屏），变化经新增 delegate `didObserveHostedOrientation:bundleId:generation:` 上报 `SLWindow`。
  - **只改托管场景，不动系统**：`SLUpdateSceneSettings` 按 PullOver-X 规则给托管 `FBScene` settings 写 `setInterfaceOrientation:` 与反向映射的 `setDeviceOrientation:`，iPhone 上 server `frame` 始终维持竖屏规范尺寸（390×844），避免重建整屏画布；`SLPrivate.h` 补齐对应私有声明。
  - **浮窗横屏几何**：卡片逻辑画布在 390×844 ⇄ 844×390 之间互换，`SLWindow` 发布栈时同步 `_card.bounds` 与 `_card.sceneContainer.bounds`，`SLCardView.layoutCanvas` 保持等比缩放不拉伸视频。横屏目标为「宽屏横条居中」：宽 = 屏宽×0.94（390 屏 ⇒ 366pt），高按 844:390 真实横屏画布比例推导（≈169pt），复用 v0.1.101 的 CASpringAnimation（刚度 200 / 阻尼 26）同步驱动位置/缩放/圆角/阴影路径/裁切圆角。
  - **交互**：横屏期间收起横条把手、角落圆弧、悬挂盾与收纳条，放开托管视频交互；右上外侧加「退出横屏」小按钮作为手动兜底（`SLControlKindExitLandscape`，全局控制通道与本地 hitTest 均已接入）。App 退出全屏播放（clientSettings 回竖屏）自动缩回原竖屏浮窗。
  - **设置**：设置 → 卡片手势 →「全屏视频自动横屏浮窗」开关（键 `videoLandscape`，默认开）；显示日志增加 `videoLandscape=%d`。
  - 日志：`[host] 托管 App 方向变化 ⇒ …（系统不变）`、`[host] 托管场景横竖切换 ⇒ …（仅托管 scene，系统仍竖屏）`、`[window] 托管 App 方向上报 横=… ⇒ 浮窗转横屏/浮窗回竖屏`、`[window] 托管画布切换 ⇒ …`、`[window] 视频横屏 展开/收起 ⇒ …（弹簧过渡 刚度200 阻尼26）`、`[window] 手动退出横屏浮窗`。
- **v0.1.91**：底角手势「贴最角落就能拉出来 + App 界面里也能拉出来」
  - **最角落拉不出来（要离角落一点距离）**：`SLRadialHitCorner` 原来在 `fromBottom < 0`（起手点 y 略超屏底）或 `x < 0`（略超出屏左）时直接拒绝——真机贴最角落按下时坐标常常正好压线/溢出 1pt，于是必须离角落一点才落进触发圆。现在先把点钳到屏幕矩形内（`x∈[0,W]`、`y∈[0,H]`）再算 `fromBottom / fromRight` 与到直角距离，**最贴边的起手也算命中**。与 `hasRadialCornerAtPoint:` 共用同一函数，系统手势认领与本地识别器判定一致。
  - **App 界面里拉不出来**：`SLRadialGestureRecognizer` 挂在 `SBHomeScreenViewController.view.window` 上，只收得到主屏窗口的触摸——SpringBoard 在前台 App 时触摸直接进了 App 的远程 scene，根本不到这个 window。现在把角手势的**识别状态机搬进全局通道**：`_UISystemGestureManager` 上的 `SLDockSystemGestureRecognizer`（`shouldReceiveTouch` / `shouldBegin` 早已认领底角）在 `handleDockGesture:` 里跑一套与 `SLRadialGestureRecognizer` 完全一致的判定（按下记录 `down/left` → Changed 算 `inward/upward` → 反向超 24pt 放弃 → `SLRadialPullSatisfied` 达标才 claim → `[[SLFanMenu shared] showLeftCorner:atPoint:]` / `updateWithPoint:` → Ended/Cancelled 走与 `SLTriggerView finishArcGesture:` 相同的收尾：保持挂起 / 未选中 / 选中提交），校验阈值/原因文本拆成导出函数 `SLRadialPullSatisfied` / `SLRadialPullBlockReasonText` 两边共用，不会各写一份跑偏。
  - **接管时机**：判定期间 `cancelsTouchesInView` 保持 NO（不挡 App 正常点按/滚动），斜向拉出达标那一刻才置 YES 取消送往 App 的整串触摸；松手/放弃时恢复 NO。
  - **避免桌面双触发**：系统通道注册成功（`SLRadialSetSystemChannelActive(YES)`）后，主屏 window 上的本地 `SLRadialGestureRecognizer` 在 `gestureRecognizerShouldBegin:` 直接让位；注册失败仍自动回落到本地识别器。
  - **附件**：`SLFanMenu commitHandler` 在系统手势注册时兜底赋值（即使 `SLTriggerView` 尚未创建也能提交选中项）。
  - 日志新增：`[arc] 系统通道角区按下 于=(…) 角=… 触发范围=…pt`、`[arc] 系统通道 明显示意但未达标 inward=… upward=… ⇒ <原因>`、`[radial] 系统通道 角手势开始 角=… 起点=(…) inward=… upward=…`、`[arc] 系统通道 未达标就松手 …`、`[radial] 系统通道 松手 ⇒ 打开小窗 …`。
- **v0.1.101**：键盘过渡更快一点；收键盘与缩回浮窗同时开始
  - **速度**：弹簧参数由 刚度150/阻尼22 调为 刚度200/阻尼26（同组参数继续同步驱动位置/缩放/圆角/阴影路径/裁切圆角），整体约快 15%，仍然无回弹顺滑收尾。
  - **收键盘同步收缩**：v0.1.100 要等 `keyboardStack` 撤除才开始缩回，而系统通常在键盘收起动画结束后才撤 layer ⇒ 视觉上「键盘先落完、卡片后缩」。现在在 `SLWindow` 初始化时监听 SpringBoard 进程内的 `UIKeyboardWillChangeFrameNotification` / `UIKeyboardWillHideNotification`：
    - `WillChangeFrame` 的结束帧不可见（屏外/高度 0）或 `WillHide` ⇒ 只要本窗正处于键盘全屏，立刻调用 `sl_animateKeyboardFullscreen:NO`，让卡片收缩与系统键盘下落同时开始，键盘画面随卡片一起缩小落回浮窗；之后键盘层真正撤除时不会重复触发。
    - 收起动画途中键盘快速再次出现（结束帧重新可见且本窗键盘层仍在）⇒ 立即从当前呈现值反转向全屏，不丢状态。
  - 日志：`[window] 键盘开始收起（WillHide）⇒ 与键盘同时缩回浮窗`、`[window] 键盘开始收起（WillChangeFrame 不可见）⇒ 与键盘同时缩回浮窗`、`[window] 键盘重新出现 ⇒ 提前铺满全屏`。
- **v0.1.100**：悬挂态不参与键盘全屏；浮窗 ↔ 全屏键盘过渡更顺滑
  - **悬挂窗不参与**：键盘层出现时只有居中浮卡态才铺满全屏；挂靠/收纳态保持原样（悬挂仍是点一下回居中浮卡），不再被键盘动画强行转成浮卡或铺满全屏。日志 `[window] 键盘弹出 当前=DockedRight ⇒ 不进入键盘全屏（悬挂点一下回浮卡即可）`。
  - **过渡动画重做**：从 `UIView animateWithDuration:usingSpringWithDamping:` 改为显式 `CASpringAnimation`（刚度 150 / 阻尼 22 / 质量 1），用**同一组弹簧参数**同步驱动 `position`、`transform`、卡片圆角、`shadowPath`、内容画布裁切圆角，四条动画完全同相、无圆角/阴影跳变；中途键盘反复收放会从当前呈现层（presentationLayer）的视觉位置无缝续接，不跳回起点。
  - **圆角/阴影可插值**：`SLCardLayer` 的 `shadowPath` 改为固定「4 直线 + 4 三次曲线」结构（半径 0 也走同样段数），圆角 0 ↔ 24 之间路径元素数一致，Core Animation 可平滑插值；画布裁切圆角同样做弹簧动画，内容不会出现直角闪边。
  - **操作件时机修正**：展开时立刻隐藏把手/圆弧/收纳条/交互盾；收起动画期间保持隐藏，等卡片完全回到浮卡位再恢复同步，避免把手、圆弧在半路或旧位置提前弹出；收起到位后才恢复宿主交互。
  - **状态机**：新增 `_keyboardSeen`（只在键盘层有/无变化时处理一次）与 `_keyboardDesired`（过渡目标），开窗/关窗/快速切换时正确复位并清掉卡片与画布上的过渡动画。
  - **根因排查（为何悬挂态偶发被拉成全屏）**：v0.1.99 在 `sceneHost:` 收到键盘层时只看 `_keyboardFullscreen`，不看当前 `_state`，且 `sl_animateKeyboardFullscreen:YES` 内有 `if (expand && _state != Float) _state = Float`——只要悬挂期间场景重新发布了键盘层（App 场景自带键盘层 / 恢复输入焦点 / 首次发布时键盘层已存在），就会把悬挂窗强行改成浮卡并铺满全屏。另外 v0.1.99 的 `animateCardToFrame:` 在键盘全屏期间只改 `_state` 不改几何，也会造成状态与位置错位。v0.1.100 已在 `sceneHost:` 按 `_state == Float && !_dockRestoreBlocking` 过滤、`sl_animateKeyboardFullscreen:` 入口拒绝非浮卡展开、`animateCardToFrame:` 全屏期间不再改 `_state`、本地把手手势在全屏输入期间让位。
  - 日志：`[window] 键盘 弹出/收起 ⇒ …（弹簧过渡 刚度150 阻尼22）`、`[window] 键盘过渡完成 ⇒ …`、`[window] 键盘 忽略全屏（当前=…）`。
- **v0.1.99**：浮窗弹键盘顺滑铺满全屏输入、收起键盘缩回居中浮窗
  - **参考项目核对**：flyme / gracesplit / pulloverx 都没有「弹键盘自动全屏 → 收键盘缩回浮窗」。flyme 只做键盘转发窗 + 避让与触摸保护，卡片尺寸不变；gracesplit 做键盘角部与布局适配；pulloverx 无专门键盘处理。
  - **实现**：直接复用 `SLWindow sceneHost:didPublishSceneStack:keyboardStack:` 的键盘层发布/撤除信号（无需系统键盘通知），新增 `_keyboardFullscreen` / `_keyboardSeq`：键盘层出现时以 0.32s 弹簧动画把卡片铺满 `self.bounds`、圆角收敛到 0（由 `SLCardLayer` 同步 `shadowPath` 与内容裁切），取消自动吸附；键盘层撤除时同样 0.32s 缩回居中浮卡并恢复圆角。期间 `syncChromeFrame` 隐藏把手/圆弧/收纳条/交互盾并放开宿主与键盘层触摸；`sl_controlWindowForPoint:` / `cornerGripsVisible` / `animateCardToFrame:` 均让位，避免输入时误触系统底边手势或形态打架。
  - 日志：`[window] 键盘 弹出 ⇒ 铺满全屏（顺滑过渡 0.32s）`、`[window] 键盘 收起 ⇒ 缩回浮窗（顺滑过渡 0.32s）`、`[window] 键盘过渡完成 ⇒ …`。
- **v0.1.98**：按参考项目 `gracesplit` 的真实 iOS 16 Home 入口收敛
  - **参考项目对照**：`gracesplit` 的 `gsSimulateHomePress()`（解码后的 selector）直接用 `[UIApplication sharedApplication] _simulateHomeButtonPressWithCompletion:^{}`，并由 `gsScheduleHomePress()` 先切全局队列再回主线程触发，避开当前手势/转场事务重入；此前 v0.1.97 只试了旧版 `_simulateHomeButtonPress`（无 completion block），iOS 16 上不存在，所以落到无效的 `launchApplicationWithIdentifier:com.apple.springboard`。
  - **另一路参考**：`flyme` 的「当前前台 App 直接收成浮窗」（`activateDockedFrontmostApplication`）不调退桌面 API，而是把浮窗窗口抬到 `UIWindowLevelAlert+92`(2092) 并用全屏 `floatingDimView` 盖住全屏宿主；Slip 因要避让控制中心(1080)而留在 1001，因此仍需先让系统 App 真退桌面，不能只靠遮罩。
  - **修复**：`SLDismissFullscreenForSmallWindow` 首选 `_simulateHomeButtonPressWithCompletion:`（异步 hop + 空 completion，回调打 `[window] 模拟 Home 回调完成`），其余 v0.1.97 入口保留为降级；`SLProbeHomeSelectorsOnce` 仍兜底打印真机方法名。
- **v0.1.97**：修「自动退桌面入口全部失效，必须手动上滑回桌面才成浮窗」
  - **真机日志根因**：v0.1.96 两次尝试的都是 `launchApplicationWithIdentifier:com.apple.springboard`，该入口在本机 iOS 16 roothide 上**完全不触发回桌面**；`SBMainWorkspace.deactivateApplication:` / `handleGotoHomeScreenShortcut:`、`SpringBoard.handleGotoHomeScreenShortcut:`、`_simulateHomeButtonPress` 也都不存在。于是 6.0s 超时放弃开窗，用户手动上滑回桌面（日志 `上滑停驻 观察结束` 后 `全屏退场完成` 2.7~4.5s）才出现浮窗。
  - **修复**：`SLDismissFullscreenForSmallWindow` 换成真实可触发 Home 的降级链：① `SBUIController.handleHomeButtonSinglePressUp` / `clickedMenuButton`；② **物理 Home 键 HID 事件** `IOHIDEventCreateKeyboardEvent(0x0C, 0x40)` + `SpringBoard._menuButtonDown:` / `_menuButtonUp:`（Face ID 机型同样消费）；③ `SBMainWorkspace.transitionRequestForActivationReturnToHome` + `executeTransitionRequest:`；其余旧入口兜底。全部 `respondsToSelector` + `@try`。
  - **诊断兜底**：若 6.0s 仍超时或所有入口均不可用，`SLProbeHomeSelectorsOnce` 一次性打印真机 `SpringBoard` / `SBMainWorkspace` / `SBUIController` / `SBSceneManagerCoordinator` 中含 home/menu/deactivate/ReturnToHome/transitionRequest 的真实方法名，按实测 selector 精确接入。
  - 保留 v0.1.96 的「布局真正离开目标 App 后才开窗」与去重二次确认。
- **v0.1.96**：修「v0.1.95 退桌面未真正生效 ⇒ 3.5~4.5s 内仍是全屏+浮窗双份」
  - **真机日志根因**：`入口=launchApplicationWithIdentifier:com.apple.springboard`（前三级私有入口均不可用），该入口异步生效；0.30s 后开窗时显示布局仍是 `coord:com.tencent.mqq-default / 前台=com.tencent.mqq`，`去重 tick 命中布局=1 armed=0` 持续约 3.5~4.5s，期间全屏 App 与小窗同时显示。此后布局才切到主屏（`前台=<nil>`），用户再点图标打开该 App 时 v0.1.70 去重又立刻关掉小窗。
  - **修复**：① `SLDismissFullscreenForSmallWindow` 补 `SBMainWorkspace.handleGotoHomeScreenShortcut:`（iOS 16 上挂在 workspace 而非 UIApplication）；② `openWithBundleId:` 不再盲等 0.30s，改 `sl_waitFullscreenExitForBundleId:retryCount:elapsed:seq:` 以 0.05s 定频轮询 `SLTargetIsFullscreenForeground`，**确认系统显示布局与前台都离开目标 App 后才调 `sl_openWithBundleId:`**；3.0s 未退场再发一次退场请求，6.0s 超时放弃开窗以免双份，新触发序列 `sSLOpenWaitSeq` 废掉旧的等待链，`_dockHintWanted` 时立即让位给系统上滑停驻；③ 去重监控加连续 2 次命中确认且开局 1.5s 宽限，避免刚退桌面后 scene 激活瞬态抖动把小窗误关。
  - 日志：`[window] 全屏前台同名 App ⇒ 请求退回桌面，等布局离开后再开浮窗 目标=… 入口=…`、`[window] 全屏退场完成 ⇒ 开浮窗 目标=… 等待=…s`、`[window] 全屏退场重试 …`、`[window] 全屏退场超时 ⇒ 放弃开窗避免双份 …`。
- **v0.1.95**：修「App 全屏时触发同 App 浮窗 ⇒ 全屏与浮窗两个都在」
  - **此前只处理了反向**：v0.1.70 的去重监控只在「小窗已开 + 从别处全屏重开同名 App」时关小窗；反过来「当前 App 正全屏 + 通过底角扇形/应用选择器/默认目标唤起同 App 浮窗」时，只 `launchApplicationWithIdentifier:suspended:YES` 唤醒同一个 scene，SpringBoard 的全屏宿主画面没退场，于是全屏和浮窗同时显示同一 App。
  - **修复**：`SLWindow openWithBundleId:` 在真正开窗前新增全屏前台判据 `SLTargetIsFullscreenForeground`（系统显示布局 `SLFrontLayoutHasBundleId` + 前台轮询双判据；排除 SpringBoard 自己）；命中则先调 `SLDismissFullscreenForSmallWindow` 让当前全屏 App 退回桌面（依次尝试 `SBMainWorkspace.deactivateApplication:` → `SpringBoard.handleGotoHomeScreenShortcut:` → `UIApplication._simulateHomeButtonPress` → `launchApplicationWithIdentifier:com.apple.springboard suspended:NO`，全部 `respondsToSelector` + `@try`），0.30s 后再把原路径交给 `sl_openWithBundleId:` 打开浮窗；场景保护钩子与前台看门狗仍保证小窗 scene 保持前台，不被退回桌面带成黑卡。
  - **不误伤**：系统「上滑停驻收成小窗」路径（`_dockHintWanted=YES`）由系统自己收起全屏，跳过本退场逻辑；从桌面或别的 App 打开浮窗时判据不成立，行为不变。
  - 日志：`[window] 全屏前台同名 App ⇒ 先退回桌面 0.30s 后开浮窗 目标=… 入口=…`。
- **v0.1.94**：修「开了阴影看不到变化」——阴影与圆角裁切拆层 + 显式 `shadowPath`
  - **根因**：`SLCardView` 设了 `clipsToBounds = YES`（即 `layer.masksToBounds = YES`），同一层的外阴影会被自身裁掉，因此无论设置里把 `cardShadow` 调到多少，视觉上都没有任何变化。
  - **修复**：卡片层改用 `SLCardLayer`，`clipsToBounds = NO`，只负责圆角背景/描边/外阴影，并在 `cornerRadius`/`bounds` 变化时同步显式 `shadowPath`（圆角矩形路径）；圆角内容裁切下放给内部画布层 `_sceneContainer`（按其缩放比例反算逻辑圆角）；开/关动画的快照卡片同样改为「外层阴影不裁切 + 内层裁切圆角」。
  - **默认观感微调**：映射改为 `opacity = 0.70 × k`、`radius = 10 + 24 × k`、`offset = (0, 2 × k)`，30% 默认 ⇒ `0.21 / 17.2pt / 0.6`，一圈柔和可辨但不抢眼。
- **v0.1.93**：浮窗外围一圈柔和阴影（可在设置里调节）
  - **默认观感**：卡片四周一圈很淡的黑色柔光阴影（强度默认 **30%** ⇒ `opacity 0.21 / radius 17.2pt / offset (0, 0.6)`），比原先固定 `0.35 / 18 / 6` 的下沉硬阴影更轻、更均匀，不抢 App 内容。
  - **可调强度**：`SLConfig` 新增 `SLCardShadowLevel()` / `SLSetCardShadowLevel()`，存 `com.yxh41.slip.settings` 键 `cardShadow`（0~100，默认 30；0 = 关闭）。映射：`opacity = 0.70 × k`、`radius = 10 + 24 × k`、`offset = (0, 2 × k)`，`k = level/100`。
  - **设置入口**：设置 →「窗口大小」→「浮窗阴影」，提供 关闭 / 15%（极淡）/ 30%（默认·柔和）/ 50%（适中）/ 75%（较明显）/ 100%（最明显）六档；改动即调 `[SLWindow refreshCardShadow]` 作用到所有已打开的小窗，关窗/展开动画的快照卡片也用同一阴影，恢复默认设置会同步刷新。
  - 日志：`[settings] 浮窗阴影 ⇒ %.0f%%`、`[window] 浮窗阴影 刷新 ⇒ %.0f%%`。
- **v0.1.92**：浮窗「横条把手 / 圆弧」在 App 界面里也能操作（全局控制通道）
  - **根因**：浮窗的把手/圆弧交互（`_topPan`、`_topTap`、`_cornerPan`）挂在 `SLWindow.rootViewController.view` 上，靠窗口命中把触摸送进本窗的手势识别器；App 全屏时 SpringBoard 的 `_UISystemGestureManager` 系统手势层只把「认领过」的触摸放行，而 `SLDockSystemGestureDelegate` 对浮卡控制区（`hasSlipControlAtPoint:`）只在 `handleDockGesture:` 里打了一条 `系统手势保护浮卡控制区` 日志，**没有驱动任何状态机**——于是纯桌面时好使，切到 App 后把手只能偶尔蹭到、圆弧完全拉不动（v0.1.64 只保证了「认领不吞」，没保证「认领后有人接」）。
  - **修复（全局控制状态机）**：把把手拖动、把手单击（切形态 / 双击关闭 / 悬挂回浮卡 / 收纳恢复）、圆弧拉伸三套**已有处理体**从识别器回调里抽成共用方法（`sl_handleGrabberPanPhase:translation:velocity:location:`、`sl_handleGrabberTapAtPoint:`、`sl_handleCornerPanPhase:translation:location:`），本地 `UIPan/UIPan/Tap` 只做一层包装；系统手势通道在 `handleDockGesture:` 里用 `[SLWindow controlKindAtPoint:]` 认出按下点属于「横条把手 / 左下圆弧 / 右下圆弧 / 收纳细条」后：
    - `Began`：`[SLWindow globalControlBeganAtPoint:]` 记录窗口/类型/起点，`activateWindowSlot`，圆弧则 `sl_revealGripsAtPoint:` 立刻亮出手柄（App 内收不到 `sendEvent:` 也能显形），同时暂停本窗本地 pan/tap；
    - `Changed`：`[SLWindow globalControlMovedToPoint:]` 按起手位移转发 `Changed`（圆弧 <3pt、把手 <5pt 不起手；起手阈值过了才补发一次 `Began`，完全复刻 UIPan 手感），速度用 35/65 平滑；
    - `Ended/Cancelled`：`[SLWindow globalControlEndedAtPoint:cancelled:]` 转发结束（含快滑关闭/全屏、吸附判定、拉伸存 `SLSetCardScaleForSlot` 并回弹）；没越过阈值且位移 <12pt、时长 <0.60s 的把手/细条按「点按」交给 `sl_handleGrabberTapAtPoint:`（仍走 0.30s 单击延迟切形态、双击关闭）。
  - **取消送 App 的触摸**：系统通道接管浮卡控制区时 `cancelsTouchesInView = YES`，松手恢复 NO（之前控制区恒 NO，触摸会漏进前台 App 造成误触/滚动）。
  - **避免双驱动**：全局会话期间对本窗 `sl_suspendLocalControls` 暂停 `_topPan/_topTap/_cornerPan`，会话结束 `sl_resumeLocalControls` 恢复；本地包装器也加了 `SLGlobalControlOwnsWindow` 闸门。桌面若系统识别器未触发则自动回落到本地识别器，两条路都能用。
  - **顺手修**：`hasSlipControlAtPoint:` 先判收纳细条再判 `cornerGripsVisible`（收纳态 `cornerGripsVisible=NO`，旧写法把细条分支变成死代码，App 内细条也收不到系统通道保护）。
  - 日志新增：`[window] 系统手势接管浮卡控制 于=(…) 类型=<1把手/2右下弧/3左下弧/4细条>`、`[window] 全局控制按下 <类型> 于=(…) 槽=…`，随后应与本地完全相同的 `[window] 把手拖动开始 …` / `[window] 拉伸开始 …角 缩放=…` / `[window] 拉伸结束 …` / `[window] 把手单击 …`。
- **v0.1.90**：范围要「真的画在屏幕角落」+ 圆弧「碰到才显示、拖把手时不显示」
  - **范围画在真实屏幕角落（不再只是设置页里的缩略图）**：进 设置 → 底角手势 → 识别范围 页时，自动在**真实屏幕的两个底角**上叠一层 1:1 范围（`SLRadialCornerOverlay`，独立 `UIWindow`，层级 `StatusBar + 5` 盖在设置窗口 `StatusBar + 2` 之上）：
    - 蓝色四分之一圆 = 触发范围（直角就贴屏幕左下/右下角，半径 = 设置值，真机实测的识别区就是它）；
    - 橙色环带 = 命中范围（半径 ± 命中范围），灰点 = 菜单终态图标落位；
    - 每个生效角落带一行小字 `触发 xx · 命中 xx · 半径 xx`；
    - 「触发位置」开了哪侧就画哪侧（左右都开 ⇒ 两角都画）；
    - 叠加窗口 `userInteractionEnabled = NO`，**完全不挡**设置页滑条/返回；滑条一动就 `refresh` 重画（表头缩略图 + 真实角落两层同步）。
    - 离开该页自动撤掉。日志：`[radial] 真实角落范围叠加层 显示 触发=… 命中=… 左=… 右=…` / `… 隐藏`。
    - 表头缩略示意图与「点表头弹整屏 1:1 预览」照旧保留（`SLRadialRangePreviewView` 新增 `dimBackdrop` / `drawEnabledSides` 两个开关，一套绘制三处复用）；打开整屏预览时先把真实角落叠加层收起，关掉再放回。
  - **浮窗两枚圆弧（corner grip）改成「碰到才显示」**：原来浮卡一出现就常显、任意触摸唤醒、静置 3s 自动隐藏（v0.1.70）。现在：开窗/恢复/从细条回来/静置时**都不显示**（`_gripsIdleHidden` 默认 YES）；只有手指**按下且落点就在圆弧命中框里**（`sl_revealGripsAtPoint:`）才亮出来，手指按住期间一直显示，松手后 0.6s（`SLCornerGripIdleHide` 3.0→0.6）淡出收回；**用横条把手拖动/移动卡片时立即收起**（`handleGrabberPan:` Began 里 `sl_hideGripsForMove`），拖完也不会自己冒出来。圆弧拉伸缩放（`cornerPan`）照旧可用——判定只看命中框，不看是否已显示。日志：`[window] 角落手柄 碰到圆弧 ⇒ 显示（侧=…）` / `[window] 角落手柄 把手移动中 ⇒ 收起不显示` / `[window] 角落手柄 松手 %.1fs 后淡出隐藏（碰圆弧再出现）`。
- **v0.1.89**：识别范围「看得见」+ 悬挂改成「真的贴到两边屏幕边缘」
  - **识别范围可视化（设置 → 底角手势 → 识别范围）**：页面顶部挂一张实时示意图（`SLRadialRangePreviewView`），与真机同一套几何（`SLRadialPreviewGeometry` 复用 `SLRadialMakeLayout` / `SLRadialCellCenter`）：
    - **蓝色四分之一圆** = 触发范围（圆心在屏幕直角、半径 = 「触发范围」）；
    - **橙色环带** = 命中范围（以菜单原点为圆心、半径 ± 「命中范围」，内外沿虚线）；
    - **灰色圆点** = 菜单终态图标落位（直径 = 真实图标直径），最后一格画三点＝「更多」；
    - 右侧文字实时显示 `触发范围 / 命中范围 / 菜单半径 · 图标` 与当前缩放百分比。
    两个滑条一动（`SLSliderListController.onChange`）就 `refresh` 重绘，数值永远同步。
  - **全屏 1:1 实际尺寸预览**：点一下表头 ⇒ 弹 `SLRadialFullPreviewController`（`UIModalPresentationOverFullScreen` + 交叉淡入），整屏按 **1:1（scale = 1）** 画同一套范围（屏幕真实尺寸、真实像素半径），暗底压住桌面，顶部标题「实际范围预览（1:1）· 左下角 · 点任意处关闭」+ 汇总数值 + 两条图例，点任意处关闭。日志：`[settings] 打开识别范围全屏预览 触发=… 命中=…`、`[settings] 识别范围页 表头示意图已挂载（点表头弹全屏 1:1 预览）`。
  - 新增文件 `SLRadialPreview.h/.m`（`SLRadialRangePreviewView`，表头与全屏两用，`fullScreen` 一个开关），已加进 `Makefile` 的 `Slip_FILES`。
  - **悬挂触发条件（改）**：从「缝隙阈值（侧缝 ≤42pt 且 顶/底缝 ≤88pt）」改成「**卡片有两边贴到屏幕边缘**」。四个角各对应两条边：右下 = 贴右 + 贴底；左下 = 贴左 + 贴底；右上 = 贴右 + 贴顶；左上 = 贴左 + 贴顶（`SLCornerDockTouchSlop = 1.0` 吃掉缩放/浮点误差；拖动时卡片中心被夹在屏内，缝隙能到 0）。**只贴一边不再悬挂**（例如只靠左边缘停在屏幕中段）⇒ 照旧自由停留，并打一条 `[window] 只贴一边不悬挂 贴=(左… 右… 顶… 底…) 需两边同时贴边 槽=…`。`autoDock` 总开关语义不变。
- **v0.1.88**：底角手势「更好拉 + 手感对齐 Free」（v0.1.87 真机日志暴露的两个问题）
  - **好拉①：抢流**。真机日志里 `[arc] 角区按下` 频繁出现但常常没能接管——起手落点全在系统主屏上滑手势的地盘里，系统先一步吃掉这根手指。现在把底角触发区也纳入 `SLWindow hasSlipControlAtPoint:`：`_UISystemGestureManager` 上的 `SLDockSystemGestureRecognizer` 在底角按下时就**认领**这根手指（`cancelsTouchesInView` 在控制区恒为 NO，不吞自己的识别器），压住系统主屏手势，`SLRadialGestureRecognizer` 照常收完整 Moved/Ended。等价 Free 的 `CornerInputPilferMonitor` 抢流。日志：`[arc] 系统手势保护底角 于=(x,y)（压住主屏上滑，交给角手势）`。
  - **好拉②：阈值下调**。日志里接管时 `inward` 只有 14~16pt（正卡在 14 阈值上），`upward/inward` 到 2.6 都快被「纯垂直上滑」判据拒掉。`inward 14→10`、`upward 4→3`、`upward ≤ inward×3 → ×5`、`upward ≥ inward×0.25 → ×0.18`；`reverseTolerance×3 = 24pt` 反向余量不变。
  - **好拉③：诊断**。新增三条日志，下一版据此继续调：`[arc] 明显示意但未达标 inward=… upward=… ⇒ <原因>（阈值 …）`（位移 >24pt 仍卡住，同一手势只打一条）、`[arc] 未达标就松手 …`、`[arc] 触摸被系统取消（未接管/已接管）…`。
  - **手感①：手指拉伸 + Dock 隆起**（`RadialItemPlacement.deform/place` 逐条移植）。`proximity = clamp(1 − |dist/半径 − 1| / 0.75)`；整圈外扩 `1 + 0.04×proximity`，正对手指那一格再 `×(1 + 0.06×cos²Δθ×proximity)`，单格外扩硬上限 `6dp`；Dock 隆起 `8dp × 贴近度² × 闸门`，影响半径 `2.2 × 图标直径`，闸门 = `clamp((径向进度 − 0.85) / 0.15)`（展开到 85% 之后靠近才抬）。
  - **手感②：手指弹簧**。隆起圆心不再直接用手指坐标，而是 `spring(dampingRatio 0.55, stiffness 520)` 追手指（阻尼比 <1 ⇒ 扫过时图标先过冲再回落），`tick` 里按 ≤1/240s 子步长半隐式积分。
  - **手感③：入场拆分**。`_linear` 线性推进（Free 的 380ms 线性 tween）→ 绘制时采样：半径 `expandEase(linear)`（`0.30/0.05/0.62/1.40`，末段越过 1 再落回）、图标 `iconScale = 0.9 + 0.1×springEase(linear)`（`0.25/1.32/0.5/1` 带回弹）、内容 **恒不透明**（原 v0.1.87 的 `alpha = min(1, grow×1.6)` 撤掉：半透明叠高速位移会出残影）。背景遮罩改用线性进度（`smoothStep` 在 `RadialBackdropCurve` 内部做）。入场放行（`entrySettled`）改按 **线性** 进度 ≥0.6。
  - **手感④：收回不再先停顿**。起点跳到 `RETRACT_START_PROGRESS = 0.88`（入场曲线末段平尾），再按「收回时长」**线性**退回 0（原 `(0.40,0,1,1)` 曲线撤掉），配合入场曲线 = 沿各自轨迹缩回底角。
  - **手感⑤：逐格选中环**。每格一个 0..1 进度（`applySelectionRingsToIndex:`），目标改变时各自按选中曲线 `0.32/0/0.22/1` 走 200ms——切格时旧格的光圈/外顶是**缩回去**而不是瞬间消失；视图与控制器共用同一份可变数组，不再逐帧拷贝。
  - **手感⑥：命中滞回**。`keepRadius` 由 0 改为 `命中范围 × 0.5`（`keepsPrevious` 在环带判定之前）：真机日志里 `滑选 ⇄ 滑出扇区` 每 120~150ms 抖一次，是手指停在环带边缘被反复切开；现在仍按住的那一格附近不换不丢。
- **v0.1.87**：底角手势整套照抄 Hoerire/Free（含「底角手势」下全部设置项）
  - **识别**：删除 v0.1.83~0.1.86 的弧带几何（`SLPointInTriggerArc` / `arcRadius` / `arcWidth` / `arcLength` 全撤）；改用 Free 的 `CornerTriggerRegion`：圆心取**屏幕直角**、半径 = 设置「触发范围」（默认 84pt，24~160）、左右侧各受「触发位置」约束；判定在自写识别器 `SLRadialGestureRecognizer` 里完成（`Gesture.kt` 的 `CornerGestureEngine` 逐条移植）。
  - **状态机**：`Idle → Armed`（按下落在角区四分之一圆内，只记起点/角侧，**不接管输入**）→ `Revealing`（斜向拉出达标：inward ≥ `max(touchSlop×1.75, 14dp)`、upward ≥ `max(touchSlop×0.5, 4dp)`、且 `0.25 ≤ upward/inward ≤ 3`；判定期间反向余量 `reverseTolerance×3 = 24pt`）→ `Selecting → Committing/Cancelling`。纯垂直上滑（回桌面）与几乎水平的内向拖动（进度条/横滑列表）都不接管；多指时只跟随第一根手指，其余手指事件忽略且**绝不取消**主手势。
  - **几何**（`RadialGeometry` + `RadialIconGeometry`）：每 base-dp = 短边/400；图标基准 44dp、`crowdedRadius = (图标+5)/(2·sin(步进角/2))` 反推最小半径、`grownRadius = 242+(图标-44)/2`、再按「菜单大小」百分比缩放（70~140%）；外缘 `半径 + 图标×1.05/2 + 3.25 + 6` 超过屏幕时整体等比缩小；跨度 84°、安全角 3°、`slot = count-1-index`（**0 号槽贴底边固定留给「更多」**，应用由外向内排）。
  - **命中**（`RadialGeometry.selection`）：`|dist(原点) − 半径×progress| ≤ 命中范围×progress` 的环带内即命中，再取最近的格子（`keepRadius = 0`，不做迟滞）；命中与绘制共用同一条展开进度曲线，收起途中不再命中。
  - **动画**（`RadialEntryMotion`）：展开 `cubic-bezier(0.30,0.05,0.62,1.40)`（末段越过 1 再回落，带 6dp 横向回弹）、收回 `(0.40,0,1,1)`、选中 `0.32/0/0.22/1`（200ms）；时长取设置「展开时长」380ms /「收回时长」500ms（100~1000）。
  - **保持挂起**（`RadialKeepOpen` + `RadialHitRules`）：松手没选中 ⇒ 菜单留在屏幕上（`keepOpen`）等待点选，点图标提交、点空白关闭；呼出后 180ms 静默窗口内的点击一律忽略；入场未放行（progress < 0.6）时松手只保留菜单不提交。菜单窗口在保持挂起期间才变成可交互，拖动阶段仍穿透。
  - **外观**：图标大小 32~56（默认 44）、菜单大小 70~140%（100）、背景遮罩 −100~100（负=压暗、正=系统模糊、0=不处理，随展开进度 smoothstep 渐变）、隐藏更多（圆盘里不再显示「更多」，只留 7 个应用格）、选中外顶 5%、选中放大 0%。
  - **选中特效**（`RadialShimmer`）：默认关；开启后选中项外沿画常亮光圈（呼吸 0.78~1）+ 220° 流星尾迹（20 段，宽度/亮度按尾迹二次衰减）+ 五角星头（含外晕）+ 径向渐变外发光；参数：扫掠速度 210°/s（0~600）、弧亮度 55%、弧宽 90%、弧间隙 55%、外发光强度 18%、外发光半径 85%、选中放大 0~40%、选中外顶 0~40%。
  - **底角应用**（`KEY_PINNED_TARGETS`）：最多固定 **7** 项（+ 常驻「更多」= 最多 8 格）；默认组沿用旧收藏文件，**第二组**单独一份（`favorites2`），「生效位置」可选禁用/左侧/右侧——选中后该侧角落改用第二组；列表支持「编辑」拖动排序与左滑删除。
  - **场景屏蔽**：横屏模式（默认屏蔽）/ 游戏模式（默认屏蔽，iOS 无系统游戏模式，保留开关）/ 拉起键盘（默认不屏蔽，SpringBoard 键盘通知喂进来）命中时本次不接管手势。
  - **设置页**：主页新增「底角手势」入口（原「手势」区收缩为「卡片手势」3 项：自动吸附 / 把手上·下滑快滑 / 点按把手切形态；原「收藏」区被「底角应用」取代）。二级页与 Free 的 `RadialSettingsScreen` 一致 8 项：启用交互 / 保持挂起 / 底角应用 / 隐藏更多 / 触发位置（左右下角·仅左下角·仅右下角）/ 识别范围（触发范围·命中范围）/ 场景屏蔽（3 项）/ 外观细节（5 条滑条 + 选中特效入口）；「选中特效」页 = 启用特效开关 + 8 条参数滑条。
  - 新增文件：`SLRadial.h/.m`（全部设置项与取值/默认值）、`SLRadialGesture.h/.m`（识别器）、`SLRadialSettings.h/.m`（设置页）；`SLFanMenu.h/.m` 整体重写；`SLWindow.m` 的 `SLTriggerView` 改用新识别器；`Tweak.xm` 挂键盘通知。
- **v0.1.86**：修角落扇形「难划出来 / 划出来也选不中」+ 去掉亮弧提示
  - **起手区改整块**（`SLPointInTriggerArc`）：旧几何是「距圆角圆心 R-W..R 的细环」（R=56、W=44 ⇒ 12~56pt 的窄环），**物理角落本身距圆心 79pt，正好落在环外**，屏幕最底边也在环外 ⇒ 从最角落起手十次九失手。改为**角落整块方区**（边长 `arcRadius`，默认 56pt，含物理角落与圆角内侧），`arcLength` > 90° 时再沿底边/侧边各延伸一条 `arcWidth` 厚的带。
  - **展开时机挪到 Began**（`SLTriggerView`）：旧代码在 `gestureRecognizerShouldBegin:` 里就 `showLeftCorner:`，一旦 pan 因「只是点了一下 / 没到位移阈值」而 Failed，就再没有任何回调收尾，扇形只能挂着等 6s 看门狗（真机 5 次起手有 3 次日志是 `[fan] 超时自动收起（未收到手势结束）`）。现在 shouldBegin 只判定并记下 `_pendingLeft/_pendingCenter`，真正 `Began` 才展开并立刻按当前手指位置滑选 ⇒ 展开必然配对一次 `Ended/Cancelled/Failed`，`Failed` 也纳入收尾分支。
  - **滑选改扇区角度命中**（`SLFanMenu updateWithPoint:`）：旧判定要求手指进到图标中心 44×0.95=41.8pt 内（保持 1.30×），真机上手指拖到扇面中部往往够不到那颗小圆，日志里完全没有 `[fan] 滑选`。新增 `spanOffsetForPoint:` 把手指换算成扇区内角度偏移，按「最近格中心 ±0.65 格」命中（已选中时 ±0.80 格滞回），半径只做死区（离开角落 0.30×扇形半径才选、已选 0.20× 保持）；只有一格时容差放宽到整片扇面，随便怎么划都选中。
  - **去掉亮弧提示**：按用户要求移除扇形上的同心亮弧绘制与设置页「弧手势亮弧提示」开关（手势区 5 行 → 4 行），起手日志同步去掉 `提示=` 字段。
- **v0.1.85**：扇形改真实图标 + 默认只出「更多」三点圆盘（对齐 Hoerire/Free）
  - **图标**：App 图标改用 `[UIImage _applicationIconImageForBundleIdentifier:format:scale:]` 取真实图标并按圆形裁切（44pt，对齐 Free），只有选中项显示名称；取不到图标时回退首字方块。
  - **默认三点**：扇形 = 收藏应用（最多 5 个）+ 最后一格固定「更多」；不再自动用系统 App 兜底。没有任何收藏时菜单只有「更多」一格，画成渐变圆盘 + 横排三点（点径 = 0.04375×直径、间距 = 0.178×直径，取自 Free 的 40dp 圆盘/24dp 图标比例）。
  - **更多入口**：滑选「更多」松手 ⇒ `[trigger] 扇形松手 ⇒ 更多（应用选择器）` 打开应用选择器（列表可搜索，点 ☆ 收藏即固定进扇形；选应用直接开小窗）。
  - 设置页收藏区补页脚说明「前 5 个收藏进入扇形菜单，第 6 格固定为「更多」」。
- **v0.1.84**：修扇形菜单「只展开收不回」+ 扇形项只剩 1 项 + 扇形几何对齐 Flyna 参考实现
  - **真机日志（v0.1.83）**：`[trigger] 弧带起手 …` → `[fan] 展开 … 项=1` 之后**再无** `[fan] 滑选` / `[trigger] 扇形松手`，菜单停在屏幕上收不回。
  - **根因 1（收不回）**：`handleTriggerPan:` 收到 `Began` 时把 `_fanActive = NO`，而扇形是在 `gestureRecognizerShouldBegin:` 里展开的 ⇒ 后续 `Changed`/`Ended` 全被 `if (!_fanActive) return;` 挡掉，既不能滑选也不能收起。修复：`Began` 不再清 `_fanActive`。
  - **根因 2（项=1）**：`fanItems` 用 `SLInstalledApps()`（只含 User App、且全表扫描 386 项阻塞主线程 ~0.3s），系统 App（Safari/设置/相机…）全被过滤，收藏为 0 时只剩默认目标 1 项。修复：新增 `SLAppNameForBundleId()` 按 bundleID 单点查 LSApplicationProxy（含系统 App、不扫全表）；默认兜底列表补到 16 个常用系统 App；收藏管理「+」添加页改用 `SLAllApps()`（含系统 App）。
  - **扇形几何对齐 Flyna**：半径按屏幕短边缩放 `242 × 短边/400`（390pt 屏 ≈ 236pt）、跨度 84°、安全角 3°；选中改为「最近图标中心 + 进入半径 0.95×图标直径 / 保持半径 1.30×图标直径」滞回，滑出扇区即取消高亮；图标 46pt。
  - **防残留兜底**：6s 看门狗（手势串异常丢失 Ended 时自动收起）+ 切后台/失活通知自动收起。
- **v0.1.83**：角落手势改为 Flyme 式 arc 扇形菜单（取代长按选择器）
  - 触发几何：`SLPointInTriggerArc` 以左右下角屏幕物理圆角圆心为顶点，默认半径 56pt、带宽 44pt、弧长 90°（设置 `arcRadius`/`arcWidth`/`arcLength` 可调，弧长超 90° 沿底边与侧边等量延伸）；起手落在弧带内立即接管该次触摸（`cancelsTouchesInView=YES`），不再等位移阈值。
  - 扇形菜单（`SLFanMenu.m`）：独立透明窗 `StatusBar+3`、不占 keyWindow、不吃触摸；扇形按 96° 均分最多 6 项，来源为**收藏 → 默认目标 → 最近目标 → 常用 App 兜底**；起手即展开，手指滑选高亮，松手打开选中项并记住为最近目标，未选中/取消则直接收起。
  - 亮弧提示：`arcHint` 默认开，沿圆角同心画白色亮弧；可在设置页关掉。
  - 替代长按：移除 `UILongPressGestureRecognizer` 与 `cornerLongPress` 键；设置页手势区改为「角落弧手势扇形菜单」(`arcGesture`) 与「弧手势亮弧提示」(`arcHint`)；「收藏管理」新增右上角 `+` 添加收藏（扇形应用来源），设置入口由 QuickPanel「Slip 设置」按钮承担。
  - 日志：`[trigger] 弧带起手 …` / `[fan] 展开 …` / `[fan] 滑选 …` / `[trigger] 扇形松手 ⇒ 打开小窗 <bundle>`。
- **v0.1.82**：修下拉全屏「视觉已全屏后又播一次全屏动画」+ 新增「角落长按打开设置」开关
  - **日志根因（v0.1.81，708 行）**：10:52:00.770（close 后 0.332s）才交还全屏，`sl_waitFullscreenHandoffBundle` 首次轮询 `frontOk` 即为真 ⇒ 立刻 `finish` 撤掉尚未展开完的快照，0.066s 后系统 `launchApplicationWithIdentifier` 才真正激活全屏并播第二次全屏动画。
  - **修复**：交还提前到 0.04s（系统激活动画藏在展开快照下面）；快照至少保留到 0.48s 且真实全屏已接管才撤；0.90s 兜底 finish 不变。
  - **设置入口解耦**：设置页手势区新增「角落长按打开设置」开关（键 `cornerLongPress`，默认开）；关闭后 `SLTriggerView` 的长按识别直接不开始，不再误唤应用选择器/设置。配合快捷面板 v0.1.65 新增的「Slip 设置」按钮（`notify` → `com.yxh41.slip.settings`）使用。
- **v0.1.81**：修下滑全屏「触发了也没全屏」真正根因 + 粒子细腻度重做（羽状软点云絮）
  - **真机日志（v0.1.80，466 行）**：10:32:56.712、10:33:19.527 两次 `把手跟手下滑 ⇒ 松手展开全屏` 且 `close … 动画=展开全屏`，但仍无 `展开铺满 ⇒ 交还全屏` / `[host] 交还全屏`。
  - **根因**：`sl_swipeMorphFinish` 与兜底快滑两处把 `keepApplicationForeground` 传成 `YES`，`closeHandingBack` 因此走进 `if (keep)`（原「去重全屏重开：真实全屏已在前台」分支），0.34s 放大淡出后直接 finish ⇒ 0.32s 交还定时器到点时 `_closing` 已为 NO，被守卫跳过，真实全屏从未激活。
  - **修复**：两处下滑调用改 `keepApplicationForeground:NO`（`handBack=YES` 仍令 `keepApp=YES` 不把场景设回后台，同时正常进入 `!keep` 的展开 + 定时器交还路径）；去重全屏重开保持 `keep=YES` 不变。
  - **粒子细腻度**：`SLDustField` 改用预渲染 12×12 径向羽化软点纹理（4 档内容色采样银白/青灰），2800 枚细粒按 6 团羽状簇分布（72% 云絮 + 28% 均匀铺底），双频湍流慢速上浮 + 轻微重力 + 错峰淡出，1.3~3.5pt 羽化点实芯约 0.5~1.5pt，总时长 2.30s；快照 0.20s 淡出；日志 `粒子消散 粒子=2800`。
- **v0.1.80**：下滑全屏放宽门槛 + 交还全屏脱钩动画 completion（修「触发了也没全屏」）+ 上滑关闭/悬挂窗关闭统一细沙尘粒子消散
  - **用户反馈（v0.1.79 真机日志 1291 行 + 参考视频）**：① 下滑全屏难触发，触发了也没全屏；② 上滑关闭粒子效果改成参考视频的细沙尘飘散（黑背景仅为看清粒子，不用管）；③ 悬挂窗关闭也用同样的粒子效果。
  - **日志根因**：① 下滑入口 `0.22s / 56~140pt / >=1000pt/s`、完成 `p>=55%` 过于苛刻，多次 `弹回浮卡 未达快滑阈值`；② 09:19:30 / 09:19:42 两次 `松手展开全屏` 后日志里始终没有 `展开铺满 ⇒ 交还全屏` / `[host] 交还全屏`，说明 `SLBringBundleToForeground` 挂在 0.38s UIView 动画 completion 上，真机 completion 未回调 ⇒ 真实全屏从未被激活；③ 旧粒子 180 枚 2.4~5.2pt 发光大圆点，与视频「数千细粒沙尘」质感不符。
  - **修复（SLWindow.m）**：
    - 下滑全屏独立参数：入口 `0.60s / 32~260pt / >=360pt/s 或 >=64pt`，完成「累计下拖 >=96pt / `p>=22%` 且向下速度 / `p>=55%`」，兜底快滑 `t.y>48 && (v.y>360 || t.y>96)`；上滑关闭仍保留利落快滑门槛。
    - 交还全屏脱钩：0.32s 独立定时器必发一次 `SLBringBundleToForeground`（`_expandHandoffSent` 守卫不重复），0.90s 兜底 `finish`；未激活时轮询重试 2 次；动画 completion 仅作补位，不再决定交还成败。
    - 细沙尘粒子场 `SLDustField`：`CADisplayLink` 单视图绘制 1400 枚 0.7~2.2pt 细粒，48×96 位图采样卡片内容色并提亮为银白/青灰，带初速抛散 + 湍流 + 轻微重力 + 逐粒错峰淡出，1.28s 清场；`SLCloseStyleDissolve` 用于上滑关闭与所有普通/悬挂窗关闭；日志 `上滑关闭 粒子消散 粒子=1400` / `悬挂窗关闭 粒子消散 粒子=1400`。
- **v0.1.79**：圆弧改短弧（90°→60°）+ 上滑关闭/下滑全屏只认快速甩出 + 下滑全屏单次动画无二次激活 + 上滑关闭改粒子消散
  - **用户反馈（v0.1.78 真机日志 261 行，06:22~06:23）**：① 圆弧长度太长；② 上滑关闭/下滑全屏应是按住横条快速滑动放手才触发，现在速度不快也触发；③ 下滑全屏已经全屏好了还来下次动画；④ 上滑关闭动画改成最近流行的粒子消失。
  - **日志根因**：
    - 慢速触发：入口 `MinTranslation=38 / MinVelocity=380 / EntryWindow=0.32s`，完成 `p>=0.42 || (p>=0.25 && v>=700)`；06:22:39.032 进入下滑变形、0.10s 后 p=51% 即展开全屏，06:23:14.881 仅 0.23s / p=34% 也展开全屏，慢拖窗口极易误触。
    - 全屏后二次动画：`closeSession` 在关窗时 `SLUpdateSceneSettings(scene,NO)` 把场景设回后台，0.38s 后 `SLBringBundleToForeground` 又重新激活 ⇒ 系统二次激活动画；随后 `sl_waitFullscreenHandoffBundle` 还有 0.10s 快照淡出；轮询期间还可能重复调用 `SLBringBundleToForeground`。
  - **修复（SLWindow.m）**：
    - 圆弧：跨度 90°→60°（右下 15°~75°、左下 105°~165°，以 45° 对角线为中心，弧长缩 1/3）；容器包围盒、命中区、线宽/同心圆心同步按 `lo=cos75° / hi=cos15°` 重算，仍与卡片圆角同心同曲率、0°~60° 圆角与缩放全适配；开窗日志打印 `弧长=60°`。
    - 快滑门槛：入口 `MinTranslation 38→56 / MaxEntry 170→140 / MinVelocity 380→1000 / MinRatio 1.7→2.2 / EntryWindow 0.32→0.22s / MaxDuration 0.85→0.55s / UpDistance 110→130`；完成要求松手同向 `v>=1000pt/s` 且 `p>=55%`（或 `p>=35% && v>=1400`）；慢速拖动一律 `弹回浮卡 未达快滑阈值`。
    - 下滑全屏单次动画：交还全屏路径 `keepApplicationForeground:YES` ⇒ 关会话不把场景设回后台（只释放 presenter/解除保护），`SLBringBundleToForeground` 只在 attempt 0 发一次；真实全屏已接管即直接撤快照，不再有 0.10s 二次淡出。
    - 上滑关闭粒子消散：`sl_particleDissolveTarget:frame:finish:` 用 `UIGraphicsImageRenderer` 采样卡片内容 10×18 格颜色，生成 180 枚 2.4~5.2pt 圆角发光粒子，从下往上逐行解体、上飘 + 横向散开、缩小淡出，快照 0.16s 同步淡出，0.52s 后清场；日志 `上滑关闭 粒子消散 粒子=180 色彩采样=…`。
- **v0.1.78**：圆弧命中区按弧半径动态扩张，真正覆盖整条 90° 同心圆弧（0°~60° 圆角全档位可抓）
  - **v0.1.77 命中区复核（几何推算）**：v0.1.77 把命中区改为以卡片外角为起点、向内 12pt×缩放、向外 33pt×缩放；但弧圆心在 `(maxX-R, maxY-R)`、弧半径 `r=R+5×缩放`。以真机日志 `圆角=40° 比例=81% ⇒ 视觉圆角 R=32.5 弧半径 r=34.5` 为例：命中框仅覆盖弧线中点 θ≈41°~49° 约 **4.5pt 弧长**（两端点全在框外），手指按在弧线上仍几乎必然拉不动。
  - **修复（SLWindow.m `cornerHitFrameForCardFrame:`）**：命中区回到以**圆弧圆心（=卡片圆角圆心）**为起点，边长 `r + 12×缩放 + 28×缩放`（右下 `cx-inD, cy-inD`；左下 `cx-r-outD, cy-inD`），整条 90° 圆弧连两端点及外侧 28pt 容差全部覆盖；圆角 0° 时 `r=7`、命中约 39×39，圆角 40°/81% 时 `r=34.5`、命中约 67×67，圆角 60°/100% 时 `r=65`、命中约 105×105；圆弧仍与卡片圆角同心同曲率，外偏移 5pt。
  - **日志诊断同步**：`角落手柄 随卡片圆角+缩放 … 命中=…` 改为直接输出实际命中框尺寸，便于确认任意圆角/缩放下命中框 ≥ 弧半径+容差。
- **v0.1.77**：修复同心圆弧命中区偏移拉不动 + 去重全屏重开无黑垫闪一下 + 消除下滑全屏「弹回再展开」二次动画
  - **用户反馈（v0.1.76 真机日志 635 行，01:26~01:28）**：① 圆弧太贴浮窗，怎么拉动不了；② 悬挂时从桌面点 App 图标打开全屏，转换后有轻微闪一下；③ 浮窗下滑全屏好像会两次。
  - **日志根因**：
    - 圆弧：`角落手柄 随卡片圆角+缩放 圆角=40° 比例=81% ⇒ 视觉圆角=32.5 同心圆弧 r=34.5 命中=32x32`；v0.1.76 把命中区中心从卡片外角改到圆角圆心后，右下命中区止于 `maxY-9.8`，而弧线最外点在 `maxY+4`，按在弧线上完全落在命中区外 ⇒ `_cornerPan` 从未触发。
    - 全屏闪一下：去重 tick 命中 `去重 同名 App 全屏重开 ⇒ 展开动画交还全屏` 共 3 次，`close … 动画=展开全屏` 仍创建纯黑垫并铺满全屏盖住真实全屏，再 0.10s 淡出快照+黑垫 ⇒ 黑闪。
    - 下滑两次：`把手跟手下滑展开` → `弹回浮卡 方向反转` → 同一 pan Ended 又走兜底快滑 `把手快速下滑 ⇒ 展开全屏动画` → `close … 动画=展开全屏`，先弹回再展开，像播了两次。
  - **修复（SLWindow.m）**：
    - 命中区改回以卡片外角为基准（向内 12pt、向外 28pt + 圆弧外偏移），完整覆盖同心圆弧；外偏移 2.5→5.0pt 稍离开卡片边缘更好抓，圆弧仍与卡片圆角同心同曲率。
    - 去重全屏重开（`style=Expand && keep=YES`）不创建黑垫，单次 0.34s spring 把快照放大铺满的同时淡出，露出已就绪的真实全屏，无二次淡出/黑闪；把手下滑（keep=NO）保留黑垫与 0.38s spring。
    - 新增 `_swipeMorphUsedInPan`：pan Began 清零，进入变形并弹回/完成时置 YES，兜底快滑分支要求 `!_swipeMorphUsedInPan`，杜绝同一 pan 弹回后再触发快滑。
- **v0.1.76**：圆弧与卡片圆角同心同曲率 + 悬挂态放行系统手势仲裁彻底阻断内部点击 + 下滑全屏单次 spring 连贯展开
  - **用户反馈（v0.1.75 真机日志 972 行，00:12~00:16）**：① 两边圆弧角度仍跟设置的圆角对不上；② 悬挂状态点击/滑动仍会触发内部 App；③ 下滑全屏动画希望更顺畅。
  - **日志根因**：
    - 圆弧：`圆角=40° 卡片宽=202 比例=72%` ⇒ 卡片视觉圆角 28.8pt，而圆弧 r=23.0（`10 + 40*0.55` 再乘 0.72），且圆心按 `0.7071r + gap` 定位，与卡片圆角圆心 `(maxX-R, maxY-R)` 不重合，曲率与位置双重错位。
    - 悬挂穿透：`系统手势吞悬挂卡` 0 次，而 `全局触摸拦截 悬挂卡` 27 次、`全局吞悬挂点击 Began` 8 次 —— `UIApplication sendEvent:` 抢先 `swallow=YES; return;` 截断了 UIKit 事件分发，挂在 `_UISystemGestureManager` 上的识别器从未收到 Began，`cancelsTouchesInView=YES` 从未生效，远程 scene 并行收到 IOHID 点击。
    - 下滑展开：松手进度仅 30%~48% 即 `close` 会话，`交还全屏（展开动画前置）` 0.08s 后发出，真实全屏在快照尚未铺满时提前顶上来；0.32s ease-out + 轮询 + 0.12s 淡出分三段、圆角用独立 CA 动画导致顿挫。
  - **修复（SLWindow.m 圆弧几何）**：圆心直接对齐卡片圆角圆心（右下 `maxX-R, maxY-R` / 左下 `minX+R, maxY-R`，`R = cornerRadius × 缩放比`），圆弧半径 `r = R + 2.5 × 缩放比`（恒定外偏移，最小 7pt），`SLCornerGripView.layoutSubviews` 从容器 frame 反推 r 保证同心；命中区同步以该圆心为中心；日志 `角落手柄 随卡片圆角+缩放 … 视觉圆角=… 同心圆弧 r=…`。
  - **修复（Tweak.xm / SLWindow.m 悬挂输入）**：`UIApplication sendEvent:` 与 `SLWindow sendEvent:` 不再 swallow 悬挂卡触摸，只锁宿主输入并放行事件到 `_UISystemGestureManager`；`SLDockSystemGestureRecognizer` 在 `shouldReceiveTouch:` / `gestureRecognizerShouldBegin:` / Began 三处确保 `cancelsTouchesInView=YES`，在 IOHID 分发给远程 scene 前取消整串触摸；点按/四向滑动由 `handleDockGesture:` 与 `_dockShield` 驱动，日志 `放行系统手势仲裁 悬挂卡` → `系统手势吞悬挂卡`。
  - **修复（SLWindow.m 展开动画）**：移除前置交还全屏，改为 0.38s spring（damping 0.88 / velocity 0.22）单次连续把快照从当前跟手进度放大到整屏，frame/圆角/黑垫同一曲线；铺满后才 `SLBringBundleToForeground` 并 0.10s 淡出快照，日志 `展开铺满 ⇒ 交还全屏 …`。
- **v0.1.75**：平衡把手快滑 + 圆弧弧度随卡片圆角 + 悬挂卡点按彻底吞串与四向滑动切角 + 顶部中间不误吸角 + 全屏重开展开动画
  - **用户反馈（v0.1.74 真机日志 509 行，22:46~22:52）**：
    ① 上滑关闭 / 下滑全屏又比较难触发；② 圆弧的弧度要根据浮窗的圆角来变化；
    ③ 悬挂窗点击主体还是触发到里面的内容；④ 浮窗中间移到顶部也会触发悬挂，要偏向四边角落到一定距离才触发；
    ⑤ 浮窗或悬挂时从桌面/其他地方打开该 App 全屏，要有好看的转换动画；
    ⑥ 悬挂窗增加手势：主体上下左右滑时按方向滑到对应方向悬挂（如右上角向左滑 ⇒ 左上角）。
  - **日志根因**：
    - 快滑：16 起 `把手跟手… ⇒ 弹回浮卡 未达快滑阈值 进度=17%~69%`，v0.1.74 入口 `|v.y|≥850` / 0.22s / 60~140pt 与完成 `p≥0.70 && |v.y|≥850` 过严，下滑从未成功。
    - 悬挂点击：日志只有 `全局触摸拦截 悬挂卡` / `全局吞悬挂点击 Began` / `交互盾按下`，**没有** `系统手势吞悬挂卡` —— v0.1.74 新注册的第二枚 `SLDockInputSystemGestureRecognizer` 从未 Began；只有第一枚 `SLDockSystemGestureRecognizer`（`cancelsTouchesInView=NO`）实际触发（`系统手势保护浮卡控制区` 8 次），因此远程 scene 仍能收到 IOHID 点击。
    - 吸附：`吸附 右上角 缝=(左80 右65 顶32 底282)` / `(左53 右76 顶11 底268)` —— 旧门槛侧缝 ≤80、顶缝 ≤80，顶部中间偏一点就吸右上角。
    - 圆弧：`角落手柄 随卡片缩放 … 圆弧 r=24.0`，虽然用户已设 `卡片圆角 40°`，弧半径仍固定 24 基准，只随缩放变。
  - **修复（Tweak.xm）**：合并第二枚识别器到已验证能 Began 的 `SLDockSystemGestureRecognizer`，delegate 在 `shouldReceiveTouch:` / `gestureRecognizerShouldBegin:` 按命中区动态 `cancelsTouchesInView = dock && !ctrl`（悬挂卡 YES 取消整串 IOHID，浮卡控制区 NO 保留自己的 pan）；`handleDockGesture:` 统一驱动悬挂卡 Began/Moved/Ended 状态机；`UIApplication sendEvent:` 在接管期间只吞串不重复触发。
  - **修复（SLWindow.m）**：
    - 悬挂卡状态机 `handleGlobalDockedTouchBeganAtPoint/MovedToPoint/EndedAtPoint:cancelled:` + `_dockSlidePan` 兜底：按下只锁宿主输入、不立刻回浮卡；抬手未滑（<36pt）⇒ `交互盾按下 ⇒ 恢复居中浮卡`，滑 ≥36pt 且主轴明确 ⇒ `悬挂手势 向左/右/上/下滑 ⇒ …` 按方向切到对应角落（右上向左 ⇒ 左上，右下向上 ⇒ 右上，已在目标侧则轻弹反馈）；整串期间宿主禁用、远程 scene 收不到点击。
    - 快滑平衡：入口 0.32s 内、38≤|t.y|≤170、|v.y|≥380、竖直占比 >1.7、横向速度 ≤0.60|v.y|、同向；有符号进度（上滑 110pt），横向 >110pt / 反转 <-36pt / 超时 0.85s 弹回；完成同向速度 ≥380 且 p≥0.42（或 p≥0.25 且速度 ≥700，超时 p≥0.70）；兜底分支同步。
    - 圆弧：`SLCornerGripRadiusForCardRadius(cardRadius) = 10 + cardRadius*0.55`（0°=10、24°=23.2、40°=32、60°=43），`SLCornerGripView.cardCornerRadius` 与 `syncChromeFrame` 同步，改圆角立即 `[w syncChromeFrame]`；日志 `角落手柄 随卡片圆角+缩放 圆角=…° … 圆弧 r=…`。
    - 吸附：`SLCornerDockSideGap=42` / `SLCornerDockVertGap=88`，必须明显偏向四边角才悬挂，顶部中间/中部贴边改为自由停留。
    - 全屏重开：去重 tick 命中改 `closeHandingBack:NO keepApplicationForeground:YES style:SLCloseStyleExpand`，从当前小窗快照 0.32s 放大到整屏 + 圆角归零 + 黑垫，等真实全屏接管后淡出，日志 `去重 同名 App 全屏重开 ⇒ 展开动画交还全屏`。
- **v0.1.74**：修把手移动窗口误触关闭/全屏 + 把手更贴底才翻上 + 悬挂卡点按不再触发卡内点击
  - **用户反馈（v0.1.73 真机日志 3994 行，22:17~22:24，目标 `com.apple.Preferences` / `com.tencent.mqq` / `com.tulip.bold`）**：
    ① 上滑关闭 / 下滑全屏太灵敏，想移动窗口都会触发；② 把手距离底部再近一些再翻到上面，现在还能操作就跑上面了；③ 悬挂态点击卡片主体除了恢复浮窗，仍会触发里面的点击。
  - **误触根因（日志）**：`把手拖动开始 22:17:15.952` 后仅 0.05s 即 `把手跟手上滑缩小（松手关闭）`，随后 6.6s 拖动累积 `进度=100%` 松手关闭；另有多起 0.03~0.10s 内进入变形、0.05~0.75s 后 `松手展开全屏 进度=41%/57%/62%`。
    旧 `sl_swipeMorphBeginIfNeeded:` 只要 `|t.y|≥30 && |v.y|≥260` 就锁存变形，`sl_swipeMorphUpdate:` 用 `fabs(t.y - _swipeTriggerY)` 累计进度（反向也不回退），松手 `p≥0.30 || |v.y|≥300` 即完成 —— 移动窗口起手的一点竖向速度就会被锁存并积累到完成。
  - **快滑门槛重构（SLWindow.m）**：新增常量 `SLSwipeMorphMinTranslation=60` / `MaxEntryTranslation=140` / `MinVelocity=850` / `MinRatio=2.5` / `UpDistance=140` / `EntryWindow=0.22s` / `MaxDuration=0.65s`，新 ivar `_grabPanBeganAt`/`_swipeMorphBeganAt`/`_swipeMorphTriggerX`/`_swipeMorphDir`：
    - 仅在起手 0.22s 内、竖移 60~140pt、竖直占比 >2.5、|v.y|≥850、速度与位移同向、横向速度 ≤0.45|v.y| 才进入跟手变形；
    - `sl_swipeMorphUpdate:` 改为有符号进度 `(t.y - _swipeTriggerY) * _swipeMorphDir`，横向漂移 >70pt / 反向 >24pt / 超时 0.65s 未达 75% 立即弹回；日志 `把手跟手上滑/下滑 ⇒ 弹回浮卡 <原因> 进度=…%`；
    - `sl_swipeMorphFinish:` 要求同向 |v.y|≥850 且 p≥70%（超时则 p≥92%）才完成；未进入变形的兜底快速分支同步收紧为 `|t.y|>70 && |v.y|≥850 && 竖直为主`。
  - **把手翻面更贴底（SLWindow.m）**：`SLHandleFlipBottomMargin` 96→**36pt**，并加 16pt 滞回（`_handleAtBottom` 为 YES 时底缝 <36 才翻上，为 NO 时底缝 ≥52 才回下方），解决日志里 94~100pt 临界处来回翻面的抖动；开窗日志同步改 `默认在卡片下方（仅贴底不好操作时翻到上方）`。
  - **悬挂卡点按泄漏根因与修复（Tweak.xm）**：v0.1.54 的 `SLDockSystemGestureRecognizer` 挂在 `_UISystemGestureManager` 上但 `cancelsTouchesInView=NO`（为保住浮卡把手/圆弧 pan），因此只在下游 `UIApplication sendEvent:` / host view 吞触摸，IOHID 触摸仍可先一步转发进远程 scene ⇒ 卡内点击照常触发。
    对齐 flyme `floatingDockInputGesture`：**新增第二枚系统手势识别器 `SLDockInputSystemGestureRecognizer`**（`cancelsTouchesInView=YES`、`minimumPressDuration=0`、`canPreventGestureRecognizer` 恒 YES，原控制区识别器让它优先）；只认悬挂卡 `hasDockedTapAtPoint:`（不认浮卡控制区），Began 即 `setDockedTapHostTouchBlocked:YES` + `handleGlobalDockedTouchAtPoint:` 回浮卡并取消整串触摸，日志 `[window] 系统手势吞悬挂卡 于=(…)`；
    同时 `sendEvent:` 中悬挂卡命中优先于下角触发区（底部悬挂卡下半截也在触发区内，旧逻辑会放行）、吞串尾窗 1.00→1.50s、他指 Began 不再提前清掉屏蔽位。
  - 判据升至 v0.1.74（新增第 29 项）。
- **v0.1.73**：把手上滑关闭/下滑全屏改 OPPO 小窗式跟手变形 + 把手加长默认在卡片下方 + 卡片圆角 0°~60° 可调 + 上滑悬挂过渡动画 + 修 v0.1.72 真机日志暴露的问题
  - **用户反馈（v0.1.72 真机日志）**：① 再看看还有什么问题；② 上滑关闭跟下滑全屏改成跟 OPPO 小窗一样的动画；③ 把手横条再长一点、默认在浮窗下面，只有比较靠下不好操作的时候才在上面；④ 浮窗加可调圆角，最大 60°；⑤ 全屏 App 上滑触发悬挂时，悬挂过程加个动画。
  - **日志分析（v0.1.72 真机日志 1690 行）与修复**：
    - **去重日志脏 summary**：`去重 tick … 布局=coord: 0x…; elements: 0> {` 换行紧跟 `interfaceOrient 前台=<nil>` —— 布局元素 `description` 多行 ivar dump 被硬截 48 字带换行进日志；`SLConfig.m` 新增 `SLDisplayLayoutShortText()`（截首个换行、合并空白、去 `<类名: 地址; …>` 与 `{…}` 噪声再截 48 字），`SLFrontLayoutSummary()` 对 description 形态（含换行 / 以 `<` 开头 / 长度 >80）走它，`SLDisplayLayoutElementIdentifiers()` 兼收有 `allObjects` 的非 NSArray 集合。去重本身已生效（`布局=coord:com.apple.Preferences-default … 命中布局=1 armed=1` ⇒ `去重 同名 App 全屏重开 ⇒ 关闭小窗（保留全屏）`）。
    - **悬挂门槛过松**：悬停确认时卡片 `{{49,33},{339,734}}`（宽 87% 整屏）/`{{55,55},{305,660}}`（78%）就 `接触=是` ⇒ 占位框在右上角、近整屏卡片天然相交，没拖到右上角也能松手悬挂（真松手悬挂时卡片宽 0.35~0.44 屏）。`SLWindow +cardRectTouchesTopRightDockHint:` 加门槛：卡片宽 > 整屏 60% 直接不判接触。
    - **拖到右上角读不到卡片（高亮闪烁）**：`卡片未识别（读不到跟手卡片矩形 ⇒ 不判就绪）` 23 次、`占位框恢复普通提示` 14 次 —— `SLSlHomeSwipeCardView` 缓存校验要求手指在卡片 40pt 内（拖到右上角时手指在卡片下方）⇒ 缓存失效重扫；且 `SLSlCardRectOnScreen` 要求交集 ≥35% 整屏、卡片缩到 0.35~0.37 擦边。改：缓存校验只留 `SLSlCardRectOnScreen`（去掉手指 40pt 条件）、`SLSlCardRectOnScreen` 交集门槛 35%→28%、`SLSlCardShrunk` 收缩比 `SLHomeSwipeCardShrinkRatio` 0.96→0.92；高亮时读不到卡片改 0.30s 防抖（`sSlHomeSwipeHotLostAt`），超时才 `卡片持续未识别 ⇒ 占位框恢复普通提示（不高亮）`，读回即清零；`SLSlHomeSwipeCardDiagCount` 3→1。
    - **关窗后把手脏日志**：`close … 动画=淡出` 后 0.25s 出现 `把手位置 ⇒ 卡片底部（贴顶/偏上自动翻转） 槽=0 上=-174 下=410` —— close `finish` 复位 `_card.transform` 后 center 仍在右上角，`syncChromeFrame` 当成一次翻面打印/播动画；改为只在窗口开着且未关闭、未隐藏时才打日志与播探出动画。
  - **把手（SLWindow.m）**：`SLHandleLineWidth` 44→**60pt**；删 `SLHandleFlipMinY` / `SLHandleSideBias`，改 `SLHandleFlipBottomMargin = 96pt`：`handleGoesBelowForCardFrame:` 默认 `YES`（卡片下方），只有卡片底边距屏底 <96pt 且上方放得下才翻到卡片上方；日志 `把手位置 ⇒ 卡片下方（默认）` / `卡片上方（靠底自动翻转）`，开窗日志 `卡外把手 60x4.5 距卡片=-4pt 无胶囊底 默认在卡片下方（仅靠底不好操作时翻到上方）`。
  - **卡片圆角 0°~60°（SLConfig.h / SLConfig.m / SLWindow.m / SLAppSettings.m）**：新增 `SLCardCornerRadius()` / `SLSetCardCornerRadius()`（设置键 `cornerRadius`，默认 24°，`SLCardCornerRadiusMin=0` / `SLCardCornerRadiusMax=60`，`"0"` 合法）；`SLCardView` 建卡与关窗复位都用它；`+[SLWindow refreshCardCornerRadius]` 改设置后立即刷新已开窗口；设置页「窗口大小」区新增第 2 行「卡片圆角」（ActionSheet：0°/8°/16°/24°（默认）/32°/40°/50°/60°（最大）），角落拉伸手柄开关移到第 3 行；开窗日志 `卡片圆角 24°（设置 cornerRadius，0~60 最大 60） 槽=…`，设置日志 `[settings] 卡片圆角 ⇒ 24°`。
  - **OPPO 小窗式动画（SLWindow.m，参考 flyme `updateFloatingFullscreenSnapshotForProgress:` / `transitionFloatingWindowToFullscreen` / `closeFloatingWindowKeepingApplication:`）**：
    - 新增私有辅助 `-sl_makeCardGhostAtFrame:cornerRadius:`（`sceneContainer` 快照包进可调圆角 wrapper、黑底裁切）、`-sl_swipeMorphBeginIfNeeded:velocity:` / `-sl_swipeMorphUpdate:` / `-sl_swipeMorphApplyProgress:` / `-sl_swipeMorphFinish:velocity:cancelled:`、`-sl_waitFullscreenHandoffBundle:ghost:finish:attempts:`；`SLCloseStyle` 语义更新（`FlyUp` = 上滑收拢、`Expand` = 展开全屏）。
    - 跟手变形：抓把手竖滑（|t.y|≥30、以竖直为主、|v.y|≥260）进入 morph：上滑 = 卡片跟手上移 58pt·p + 缩到 1-0.18p + 淡出 88%，把手/圆弧同步隐去；下滑 = 卡片四边线性插值到整屏、圆角 `base×(1-p)` 归零、黑垫（`_morphBackdrop`）同步淡入；日志 `把手跟手上滑缩小（松手关闭） 起始卡片=…` / `把手跟手下滑展开（松手全屏） 起始卡片=…`。
    - 松手判定（`p≥30%` 或同向 |v.y|≥300）：上滑 ⇒ `把手跟手上滑 ⇒ 松手关闭小窗 …` + `SLCloseStyleFlyUp`（ghost 0.26s ease-out 上移 46pt、缩 0.84、淡出，不交还全屏）；下滑 ⇒ `把手跟手下滑 ⇒ 松手展开全屏 …` + `SLCloseStyleExpand`（先交还全屏 `交还全屏 …（展开动画前置）`，ghost 0.32s ease-out 展开到整屏 + `cornerRadius` CA 动画归零 + 黑垫到 1，完成后 `sl_waitFullscreenHandoffBundle:` 轮询真实全屏 App 接管（最多 10×0.03s），接管后 0.12s 淡出 ghost/黑垫再清窗）；未达阈值/取消 ⇒ 0.30s spring 弹回起始 frame/圆角/alpha（日志 `把手跟手未达阈值 ⇒ 弹回浮卡 …`）；未触发 morph 时仍走原快速阈值分支兜底（`把手快速上滑 ⇒ 收拢淡出关闭小窗 …（卡片上移缩小+淡出 0.26s）` / `把手快速下滑 ⇒ 展开全屏动画 …（卡片等比放大至全屏+圆角归零 0.32s）`）。
    - `close` 日志 `动画=%@`：`上滑收拢` / `展开全屏` / `淡出`。
  - **悬挂过渡动画（SLWindow / Tweak.xm）**：新增 `+openFullscreenAppAsSmallWindow:dockedTopRight:fromCardRect:`（原两参重载转调 `CGRectZero`）；Tweak 松手时把当前系统卡片矩形 `endCard` 传入；`openWithBundleId:` 在该矩形（≥60×60）起手摆卡（同尺寸 + 圆角近似），0.42s spring（damping 0.82 / velocity 0.15）缩到右上角悬挂位，日志 `悬挂过渡动画 起始卡片(…) ⇒ 右上角(…) 弹簧缩小 0.42s 槽=…` / `悬挂过渡动画 完成 …`；`收成小窗` 日志改 `… ⇒ 直接右上挂靠（带悬挂过渡动画）`；其它开窗路径保留原 0.88→1.0 入场。
  - 判据升至 v0.1.73（新增第 28 项）。
- **v0.1.72**：上滑停驻改「系统卡片出现才出占位框、卡片触及才高亮」+ 去重改 SBSceneManagerCoordinator 布局判据 + 圆弧随浮窗缩放 + 把手再贴近 + 把手快滑上飞/展开动画
  - **用户反馈（v0.1.71 真机日志 17:50~17:51，目标 `com.tulip.bold`）**：① 上滑悬挂还是太容易触发——要系统真把当前 App 缩成卡片并停留才出占位框，卡片触及占位框才提示「松手悬挂」；② 浮窗跟全屏同名 App 仍并存（日志 `去重 tick … 布局=<nil> 前台=com.tulip.bold 命中布局=0 armed=0`，布局取不到一直没 arm）；③ 圆弧在缩小浮窗时要相应变小；④ 把手横条再近一些；⑤ 把手上滑关闭 / 下滑全屏加流行过渡动画。
  - **上滑停驻改卡片判据（Tweak.xm）**：v0.1.71「停稳 0.26s 即出占位框并直接高亮、松手即悬挂」撤销，恢复 v0.1.68 卡片识别（`SLSlNameContainsAny` / `SLSlLayerPointToRoot` / `SLSlPresentationRectInWindow` / `SLSlCardRectOnScreen` / `SLSlCardScore` / `SLSlScanForSwipeCard` / `SLSlHomeSwipeCardView` / `SLSlHomeSwipeCardRect` / `SLSlHomeSwipeHotAtPoint` 及缓存变量），并收紧：
    - 新增 `SLSlCardShrunk`（`SLHomeSwipeCardShrinkRatio=0.96`）：卡片宽或高至少一维 ≤ 整屏 96% 才算「真的成卡片了」；采样器确认条件 = 上滑 ≥80pt + 0.26s 窗口漂移 ≤10pt/上移 ≤6pt + **已成卡片**；停稳但未成卡片只打一次 `停稳但尚未成卡片 … ⇒ 暂不显示占位框` 并继续等待；
    - 确认悬停时只显示普通占位框（`showTopRightDockHint:YES hot:NO`，不高亮「松手悬挂」），并 `activateLock` 锁定触摸流；采样器不停止，暂停期间每 0.05s 轮询（`SLSlHomeSwipeRefreshHot`，Moved 也立即刷新）：卡片矩形与占位框相交才 `showTopRightDockHint:YES hot:YES`（`卡片接触右上角占位框 … ⇒ 高亮提示「松手悬挂」`），离开即恢复普通占位（`卡片离开右上角占位框 … ⇒ 恢复普通占位`）；
    - `SLSlHomeSwipeHotAtPoint` 不再退化为「手指在占位框内」：读不到卡片一律不就绪（限频日志 `卡片未识别 … ⇒ 不判就绪`）；
    - 松手：仅当 `paused && Ended && 卡片正接触占位框` 才 `上滑停驻 松手（卡片正接触右上角占位框 …）⇒ 直接悬挂右上角`；否则 `松手时卡片未接触占位框（未到达右上角/已移开）⇒ 交还系统（正常回主屏）`；手指回落 <40pt 隐藏占位框并重置采样窗口。
  - **同 App 去重根因与修复（SLConfig.m）**：真机 `布局=<nil>` ⇒ `[SBMainWorkspace currentLayoutState]` 与 `[SBSceneManager mainDisplaySceneManager]` 都不是正确入口；对照 gracesplit `gsSceneManager()` 解码结果，正确入口是 **`[SBSceneManagerCoordinator mainDisplaySceneManager] currentLayoutState`**。`SLDisplayLayoutState()` 改为 `SBSceneManagerCoordinator` 优先，`SBSceneManager`、`SBMainWorkspace` 依次兜底，记录来源 `sSLDisplayLayoutSource`；`elements` 加 KVC 兜底、元素缺 `uniqueIdentifier` 时退回 `description`；`SLFrontLayoutSummary()` 输出带来源前缀 `coord:` / `sm:` / `ws:`（如 `coord:com.tulip.bold-default`），配合既有 armed 逻辑（目标不在全屏布局 ⇒ arm；再次出现在布局且开窗 >1s ⇒ `closeKeepingApplicationForeground` 只释放宿主保留全屏）。
  - **圆弧随浮窗缩放（SLWindow.m）**：新增 `-cornerGripScaleForCardFrame:`（当前可视卡片宽 / 卡片逻辑基准宽，夹 0.55~1.15）；`SLCornerGripView` 新增 `gripScale` 属性，`layoutSubviews` 按比例重算半径 `r=24×sc`、线粗 `max(2.6, 5×sc)`、`pad` 与阴影；`cornerGripFrameForCardFrame:right:` 的 r/线粗/pad/gap 与 `cornerHitFrameForCardFrame:right:` 的命中区（0.70~1.20 倍）同步缩放；`syncChromeFrame` 先设 `gripScale` 再给 frame，并在比例变化 ≥4% 时打日志 `角落手柄 随卡片缩放 卡片宽=… 比例=…% ⇒ 圆弧 r=… 线粗=… 命中=…`。
  - **把手再贴近（SLWindow.m）**：`SLHandleGap` 2→**-4pt**（白线视觉距卡片约 6pt，几乎贴在卡片边缘；容器/白线尺寸与命中外扩不变）。
  - **把手快滑动画（SLWindow.m）**：新增 `SLCloseStyle`（`Fade` / `FlyUp` / `Expand`）与 `closeHandingBack:keepApplicationForeground:style:`；关窗前先 `snapshotViewAfterScreenUpdates:NO` 拍卡片快照 `ghost` 接管退场（会话关闭后真实卡片内容随时被摘掉，快照保证画面）：
    - 把手上滑关闭（`t.y<-40 && v.y<-300`）⇒ `SLCloseStyleFlyUp`：0.32s 缓入，ghost 上移到屏顶上方 + 缩到 0.68 + 旋转 -0.10 + 淡出，日志 `把手快速上滑 ⇒ 上飞动画关闭小窗 …` + `close … 动画=上飞`；
    - 把手下滑全屏（`t.y>40 && v.y>300`）⇒ `SLCloseStyleExpand`：先 `SLBringBundleToForeground` 交还全屏（日志 `交还全屏 …（展开动画前置）`），同时 0.34s 弹簧把 ghost 从卡片 frame 展开到整屏并淡出（`close … 动画=展开全屏`）；
    - 普通关闭（双击/通知/去重等）仍 `SLCloseStyleFade` 原 0.22s 缩小淡出；快照失败时退回直接动画真实卡片。
  - 判据升至 v0.1.72。
- **v0.1.71**：恢复上滑悬停悬挂（收紧确认）+ 圆弧再贴紧 / 淡出过渡 + 把手下拉长贴近 + 快滑语义 + 同 App 去重改系统布局判据
  - **用户反馈（v0.1.70 真机日志 16:40~16:43）**：① 圆弧可以再近一些；② 停 3 秒消失加过渡动画；③ 横条把手靠近一些、长一些；④ 横条把手增加「快速上滑离手关闭、快速下滑离手全屏」；⑤ 当前全屏 App 上滑右上角悬挂怎么没了；⑥ 浮窗跟全屏是同一个 App 怎么还在（日志里只有 `去重 监控停止`，从未出现 `去重 同名 App 全屏重开`）。
  - **恢复上滑悬停（Tweak.xm）**：按 v0.1.69（commit `2727457`）取回整段 `SLHomeSwipeSystemGestureRecognizer` / 采样器 / `SLHomeDock*` 守门 / 右上角占位框与 `%ctor` 注册；针对「底部中段起手太容易触发」收紧：`SLHomeSwipeHoldUp` 60→**80pt**、`SLHomeSwipeStillSamples` 3→**13**（0.26s 停稳窗口、漂移 ≤10pt、窗口内上移 ≤6pt），普通快速上滑回主屏照常不触发；v0.1.70 的安全模式修复（降级钩子只补 settings、不同步关窗）保持不变。
  - **圆弧（SLWindow.m）**：`SLCornerGripGap` 1→**-4pt**（圆弧中心线贴住卡片圆角外缘，视觉缝约 2pt）；新增 `-sl_fadeOutGrips`：静置 3s 时 0.28s 淡出 + 缩到 0.72 后再 `hidden`，完成回调若已被触摸唤醒则不隐藏；`sl_noteGripsActivity` 唤醒时复位 alpha/transform 并重播 `popScale`；`syncChromeFrame` 在 `gripsBase && _gripsIdleHidden` 分支不抢动画、不强行清零 frame。
  - **横条把手（SLWindow.m）**：`SLHandleLineWidth` 32→**44pt**、`SLHandleGap` 6→**2pt**、`SLHandleWidth` 64→**76pt**（命中 108×56），日志 `卡外把手 44x4 距卡片=2pt`；`handleGrabberPan:` 结束分支改为：快速上滑（`t.y<-40 && v.y<-300`，竖直为主）⇒ `[self close]` 纯关闭小窗；快速下滑（`t.y>40 && v.y>300`）⇒ `[self closeHandingBack:YES]` 交还该 App 全屏；原「下扫收纳细条 / 上滑收起交还全屏」语义被这两条取代（`SLSettingBool(@"stowSwipe")` 开关现控制「把手上/下滑快滑」，设置页标题同步为「把手上/下滑快滑」）。
  - **同 App 去重（SLConfig.m / SLWindow.m）**：日志无 `去重 …` 的根因是旧版看 `frontmostApplication`：小窗由我们的 presenter 叠在 SpringBoard 之上、不改系统显示布局，但 `launchApplicationWithIdentifier:` 之后「前台 App」就已经是目标 App ⇒ `_dedupeArmed` 永远不成立。改为主判据 = 系统显示布局是否包含该 App 的全屏元素（`SBMainWorkspace.currentLayoutState` / 兜底 `SBSceneManager.mainDisplaySceneManager.currentLayoutState` 的 `elements[].uniqueIdentifier`，参考 gracesplit）：目标不在布局中 ⇒ `armed=YES`；布局出现目标元素且已 arm（开窗 >1s）⇒ `[w closeKeepingApplicationForeground]`（只释放宿主、不把全屏 App 改后台）；取不到布局状态时退回旧 `SLFrontmostAppBundleId()` 轮询。新增诊断日志（前 16 次）：`去重 tick 槽=… 目标=… 布局=… 前台=… 命中布局=… armed=…` 与 `去重 已就绪（目标当前不在系统全屏前台） 槽=… 目标=… 依据=…`。
  - 判据升至 v0.1.71。
- **v0.1.70**：修 SpringBoard 安全模式（对照参考实现重构去重）+ 彻底移除底部中段上滑停驻 + 圆弧手柄收口
  - **用户反馈**：v0.1.69 容易导致 SpringBoard 进安全模式，让先看参考项目怎么做的；底部中段起手太容易触发（用户拍板：**彻底关掉该触发**）；两枚圆弧再贴近浮窗一些、静置 3 秒隐藏直到有触摸再出来；靠边隐藏阈值再收紧。
  - **参考实现对照**：
    - flyme `SceneLifecycle.xm`：`UIApplicationSceneDeactivationManager -_setDeactivationReasons:onScene:withSettings:reason:` 里**只 `FLMPatchSceneSettings(settings)` + `%orig(0, scene, settings, reason)`**，绝不关窗/改 scene；受保护 scene 销毁通知也是 `dispatch_async(main)` 再 post；
    - flyme `Tweak.xm` 同 App 去重：`beginLockMonitoring` 起 0.35s `NSTimer` 轮询 `FLMFrontmostApplicationIdentifier()`（`SBMainWorkspace.frontmostApplication` 优先，兜底 `_accessibilityFrontMostApplication`）——先观察到前台不是目标 App（`floatingExternalActivationArmed=YES`），之后目标 App 再次成为前台 ⇒ `closeFloatingWindowKeepingApplication:NO`，注释明确「Release only our presenter; backgrounding here would black out the fullscreen app」；
    - gracesplit `gsForegroundAppChanged` 同样 `dispatch_async(dispatch_get_main_queue(), …)` 后再处理前台切换，不在系统回调里同步做重活。
  - **根因**：v0.1.69 在 `_setDeactivationReasons:` 受保护分支里收到 `reasons==0` 就同步 `[w close]` ⇒ `SLSceneHost closeSession:` ⇒ `SLUpdateSceneSettings(scene, NO)`（`setForeground:NO / setBackgrounded:YES` + `updateSettings:`）⇒ **在降级管理器回调里重入 scene 更新**，且关窗带 UIKit 动画/视图操作；非主线程或重入都会让 SpringBoard 崩进安全模式。叠加 v0.1.69 把阈值降到 60pt/0.06s，正常上滑回主屏也频繁误入悬挂流程。
  - **实现**：
    - 删除 `SLWindow +closeWindowHostingScene:` / `SLSceneSession -hostsScene:` 与降级钩子里的去重分支；钩子恢复为只 `SLPatchProtectedSceneSettings(settings)` + `%orig(0, scene, settings, reason)`；
    - `SLConfig` 新增 `SLFrontmostAppBundleId()`（与 flyme 同路：`SBMainWorkspace.frontmostApplication` 优先，兜底 `_accessibilityFrontMostApplication`）；
    - `SLWindow` 新增 0.35s 主线程 `NSTimer` 去重监控：`+startDedupeMonitorIfNeeded` / `+dedupeMonitorTick:`，`openWithBundleId:` 启动、无打开窗口时自动停；每窗 `_dedupeArmed`（先看到前台 ≠ 目标才 arm；开窗 1s 内与未 arm 不触发），命中日志 `去重 同名 App 全屏重开 ⇒ 关闭小窗（保留全屏） 槽=… 目标=… 前台=…`；
    - `SLSceneSession` 新增 `-closeKeepingApplication`、`SLSceneHost` 新增 `-closeSessionKeepingApplication:`、`SLWindow` 新增 `-closeKeepingApplicationForeground`：只解除保护 + `invalidatePresenter` + 禁用 hosting，**跳过** `SLUpdateSceneSettings(scene, NO)`，不交还全屏、也不把已全屏的 App 改回后台；
    - `Tweak.xm` 整体删除底部中段上滑停驻（v0.1.60~v0.1.69 的 `SLHomeSwipeSystemGestureRecognizer`、采样器、`SLHomeDock*` 守门与占位框调用及其在 `%ctor` 的注册，约 -420 行）；当前小窗入口只剩左下/右下角上滑、下角长按选择器、外部通知；
    - 圆弧手柄：`SLCornerGripGap` 3→**1pt**；`SLCornerGripEdgeDist` 44→**20pt**（左右近边只显对侧弧、底缝 ≤20pt 两弧全隐）；新增 `SLCornerGripIdleHide=3s` 静置自动隐藏——`_gripsIdleHidden` + 时间戳延迟检查（`sl_noteGripsActivity` / `sl_armGripsIdleTimer` / `sl_gripsIdleTick`，拖动/拉伸中不隐藏），`SLWindow -sendEvent:` 收到任意触摸（卡片/把手/圆弧/托管内容）即唤醒两弧并重新计时；日志 `角落手柄 触摸唤醒（重新显示）` / `角落手柄 静置 3s 自动隐藏（触摸浮卡再出现）`。
  - 判据升至 v0.1.70。
- **v0.1.69**：上滑悬停「松手即悬挂」不再依赖卡片接触 + 同 App 只保留一个实例
  - **用户需求**：①「指示条上一点的位置上滑都能触发，连当前 app 上滑成卡片都不用」；②「悬挂的 app 跟全屏 app 是同一个的时候，存在一个就好 —— 比如 qq 悬挂了，还能从图标打开全屏 qq，悬挂的还在」。
  - **真机（v0.1.68，562 行，全为 `com.apple.Preferences`）**：14 次悬停确认、8 次收成小窗；大量 `卡片 已识别 … 矩形={{0,0},{390,844}}`（整屏视图、并未缩卡）也被判 `接触=是` 直接触发 —— 卡片矩形判定既不可靠也无必要；另见底部起手 `hitTest 入口 于=外 raw=(196,831)`。
  - **实现 A（取消卡片依赖）**：
    - `SLHomeSwipeHoldUp` 90→60pt（「指示条上方一点」上滑停住即达阈值）；
    - 采样器确认悬停即设 `sSlHomeSwipeHot = YES` 并 `showTopRightDockHint:YES hot:YES`（占位框直接高亮「松手悬挂」），日志 `悬停确认 上滑=…pt 前台=… 漂移=…pt 上移=…pt ⇒ 右上角占位框高亮「松手悬挂」（无需卡片收缩）`；
    - 删除 v0.1.67 引入的 switcher 卡片读取整段（`SLSlNameContainsAny` / `SLSlLayerPointToRoot` / `SLSlPresentationRectInWindow` / `SLSlCardRectOnScreen` / `SLSlCardScore` / `SLSlScanForSwipeCard` / `SLSlHomeSwipeCardView` / `SLSlHomeSwipeCardRect` / `SLSlHomeSwipeHotAtPoint` 及对应静态缓存）；Moved 不再读卡片、不再因「移开取消」解除就绪；
    - 松手 `松手（已就绪，无需卡片接触）⇒ 直接悬挂右上角 前台=…`；保留底部中段起手、`SLHomeDockEligible()` 守门、手指回落 <40pt 取消（`手指回落取消悬停`）、未就绪松手交还系统（`松手时未就绪（系统取消或已回落）⇒ 交还系统（正常回主屏）`）。
  - **实现 B（同 App 去重）**：
    - `SLSceneSession` 新增 `-hostsScene:`（`_scene == scene` 或 identifier 相等），`SLWindow` 新增 `+closeWindowHostingScene:`（遍历 2 槽，命中且开窗 ≥2.5s 才 `[w close]`，不交还全屏）；
    - `%hook UIApplicationSceneDeactivationManager` 受保护分支：`reasons == 0 && [SLWindow closeWindowHostingScene:scene]` ⇒ 判定同名 App 被全屏重新激活，关闭托管该 scene 的小窗；宽限期内只留痕（`去重 忽略宽限期（开窗 %.2fs） 槽=… 目标=…`）；真关闭日志 `去重 前台重建同名 App ⇒ 关闭小窗 槽=… 目标=…（受保护 scene 收到零降级）`。
  - **待真机确认**：去重信号是「受保护 scene 收到 reasons==0」；真机历史日志显示开窗后 +0.04s/+0.7s/+1.9s 都出现过系统过场的零降级调用，故设 2.5s 宽限期；若宽限期后仍偶发传 0 会误关，看 `去重 …` 日志即可定位。
  - 判据升至 v0.1.69。
- **v0.1.68**：修 v0.1.67「跟手卡片识别到屏外相邻页 / 旧缓存，悬挂几乎不触发」
  - **真机（v0.1.67，4054 行）**：`com.tencent.mqq` 末尾连续 13 次上滑停驻全部 `松手时卡片未接触占位框`，全日志 309 次 `悬停确认` 仅 22 次 `收成小窗`。
    占位框恒为 `(302,46;84x168)`，但 `卡片 已识别` 大量报 `{{-414,0},{390,844}}`（55 次）、`-1656`（34 次）、`-828`（24 次）、`-1242`（13 次），
    以及连续 7 次不变的 `{{-168.85,143.25},{169.47,366.75}}` —— 全是 switcher 左右相邻页或仅露边的旧缓存视图，与占位框永不相交。
  - **根因**：① `Tweak.xm` `SLSlHomeSwipeCardView` 只要缓存视图 `window` 非空就永不重扫，而 `SBAppSwitcherPageView` 被系统复用挪到相邻页；
    ② 候选按「面积最大」选，跟手缩小的当前卡片（约 249×539）面积小于相邻整屏页（390×844），必然选错。
  - **实现**：
    - 新增 `SLSlCardRectOnScreen`（与屏幕交集宽/高均 ≥ 35% 屏宽/高，排除屏外相邻页）与 `SLSlCardScore`（手指在卡内 ±30pt 加权 2×屏面积，再按屏内交集面积与离手指距离排序）；
    - `SLSlHomeSwipeCardView(CGPoint finger)` 每次按「仍与屏幕大面积相交且包含手指（±40pt）」校验缓存，失效立即重扫（0.02s 防抖），不再盲信旧视图指针；
    - `卡片 已识别` 改为限频留痕（接触态变化或每 0.25s，上限 12 次/起手），追加 `于=(…) 接触=是/否`；`松手时卡片未接触占位框` 追加卡片矩形与手指落点。
  - 判据升至 v0.1.68。
- **v0.1.67**：上滑停驻最终触发改为「系统 App 卡片接触右上角占位框，松手才悬挂」
  - **用户决定**：与其去和全景/分屏插件（PanoramicView）的手势抢归属，不如改掉最终触发方式——上滑后的
    系统 App 卡片「接触到右上角悬挂占位卡」即算就绪，**松手才触发悬挂**；中途不想悬挂，不松手把卡片移开即可。
    占位框出现时机保持 v0.1.65/v0.1.66 不变（上滑 ≥90pt 且停住约 0.06s 才出）。
  - **实现**：
    - `SLWindow` 新增 `+topRightDockHintFrameInScreen` 与 `+cardRectTouchesTopRightDockHint:`（卡片矩形与占位框相交，外扩 8pt 容差）；
    - `Tweak.xm` 新增系统 App 卡片矩形读取：遍历 SpringBoard 各窗口子树，按类名挑 `SBFluidSwitcherItemContainer` /
      `*AppSwitcherPageView` / `*SwitcherPageView` / `*SwitcherSceneLiveContentOverlay` 中面积最大的视图，
      用 `presentationLayer` 的 transform/position/anchorPoint 逐层把 bounds 四角映射到屏幕坐标（动画中的真实帧）；
      缓存视图指针，失效才重扫；停在卡片上连续上报。读不到卡片时退化为旧的手指进入占位框判定，并打一次
      `未见卡片候选 … 大视图类名=…` 诊断便于校准类名；
    - 就绪判定 `SLSlHomeSwipeHotAtPoint:` 用于 Moved 与 Ended：`卡片接触右上角占位框 卡片=… 于=… ⇒ 松手即悬挂/移开取消`，
      松手时 `松手（卡片接触右上角占位框 卡片=…）⇒ 直接悬挂右上角 前台=…`；移开后松手为
      `松手时卡片未接触占位框（已移开）⇒ 交还系统（正常回主屏）`。
  - 判据升至 v0.1.67。
- **v0.1.66**：上滑停驻改由 `_UISystemGestureManager` 仲裁层接管（跨 App 稳定）
  - **真机（v0.1.65）**：按 App 统计——`TestFlight` 3/3 确认、`duti` 2/4 确认，`weather` / `Preferences` /
    `MobileSMS` / `mihome` / `vvebo` 全部 0 确认；但 **5 次确认的 Moved 事件数全部 ≥16（16/24/113/135/205），
    未确认全部 ≤14（1~14）**，与 App 无关。瓶颈是系统手势网关提前取消触摸（23 次 `被系统取消` 峰值多 <80pt），
    纯 `sendEvent:` 观察路线拿不到后续轨迹，不是灵敏度问题。
  - **实现**：`Tweak.xm` 撤掉 `sendEvent:` 里的 `SLSlObserveHomeSwipe(event)`，改为
    `SLHomeSwipeSystemGestureRecognizer` 注册到 `_UISystemGestureManager`（identity=Main）统一驱动
    `SLSlObserveHomeSwipeTouches(touches)`：
    - `shouldReceiveTouch:` 只在底部中段 + `SLHomeDockEligible()` 通过时接这根手指，已跟踪则持续接收；
    - `canBePreventedByGestureRecognizer=NO` ⇒ 系统主屏手势无法 fail 掉观察流；
    - `canPreventGestureRecognizer` 返回 `_locked`，平时 NO（快速上滑回主屏完全不受影响），
      采样器确认停住时由 `activateLock` 进入 Began 并压住系统主屏手势、锁定后续 Moved/Ended；
    - `cancelsTouchesInView=NO`，不吞前台 App 触摸；结束/取消时识别器归位。
  - 判据升至 v0.1.66。
- **v0.1.65**：停驻确认放宽到 0.06s + 速度门限
  - **真机（v0.1.64）**：圆弧/黑卡问题均已修好（`系统手势保护浮卡控制区` → `拉伸开始 右下角` → `拉伸结束`；
    `LIVE` → `内容缩放` → `已装入 sceneStack`；`com.apple.mobilecal` 完整悬挂成功），重复起手也被正确合并。
    剩余失败分两类：① `峰值 7~71pt 被系统取消`（快速上滑回主屏，正常）；② `达阈值 118~159pt` 后 19~97ms 就松手，
    没停够 0.10s 采样窗口（5 次）。用户选择「放宽到 0.06s + 速度门限」。
  - **修复**：`Tweak.xm` 采样周期 0.05→**0.02s**、3 样本窗口 0.10→**0.06s**、漂移 14→**10pt**，
    新增 `SLHomeSwipeStillUpDelta = 6.0`（窗口内最老样本与最新样本的 y 差 ≤6pt 才算停住），
    确认日志追加 `上移=…pt`；`达阈值` 日志打印新门限。
  - 判据升至 v0.1.65。
- **v0.1.64**：修前台 App 下角落圆弧无反应——纳入 `_UISystemGestureManager` 控制区仲裁
  - **用户确认**：「打开其他 app 的时候，点击悬挂恢复成浮窗后，圆弧操作不了，没反应，把手就还能移动跟点击，
    不过也没在桌面的时候好操作。我上滑回到桌面，圆弧就能正常操作了」。
  - **根因**：浮卡底部圆弧落在前台系统主屏手势的仲裁范围，系统手势先认领并取消了我们 `_cornerPan` 的触摸串
    （桌面时主屏手势不生效，所以圆弧正常；把手远离底部所以勉强能用）。
  - **修复**：`SLWindow` 新增 `+hasSlipControlAtPoint:`（浮卡把手 / 可见角落圆弧 / 细条命中区）；
    `Tweak.xm` 的 `SLDockSystemGestureDelegate` 同时认领悬挂卡与浮卡控制区，在系统手势层压住主屏手势；
    `handleDockGesture:` 对浮卡控制区只记 `系统手势保护浮卡控制区 于=(…)` 不吞触摸、不改形态；
    保护识别器 `cancelsTouchesInView` YES→NO（悬挂点按的吞串仍由 `sendEvent:` 负责），避免连带掐死自己的 pan。
  - 判据升至 v0.1.64。
- **v0.1.63**：合并双事件流的上滑轨迹 + 把手命中/拖动诊断
  - **真机（v0.1.62）**：黑卡已修好（`[window] 内容缩放` + `已装入 sceneStack` 紧跟 `[host] LIVE`，首次上滑悬挂成功并直接右上挂靠）；
    但 15:35:32/38/41、15:36:39 多次出现 **3ms 内同坐标重复 `观察起手`**，且这些起手既无 `达阈值` 也无 `观察结束`。
  - **根因**：SpringBoard 进程里系统手势网关与主窗各发一份 `UITouch` 对象；v0.1.62 的存活检查在收到第二份 Began 时
    重置并绑到可能不再上报 Moved 的那根触摸，导致轨迹丢失。
  - **修复**：`Tweak.xm` 新增 `SLSlHomeSwipeTouchMatches`（按当前位置 ≤60pt 认同一根手指），重复 Began（距起点 ≤30pt）只记一条
    `忽略重复起手 …（双事件流合并）` 不重置；Moved/Ended 跟随当次有上报的触摸对象，合并两个事件流的轨迹。
    `SLWindow.m` 把手命中容差 `SLHandleHitPad` 12→16pt（命中区 96×56）、入口/顶部日志上限放宽，新增 `把手单击` / `把手拖动开始` 诊断。
  - 判据升至 v0.1.63。
- **v0.1.62**：修热启动挂靠黑卡「正在打开…」+ 补全上滑停驻观察诊断
  - **真机（v0.1.61）**：首次上滑停驻完整链路一次成功（`达阈值 104pt` → `悬停确认 272pt 漂移=8.3pt` →
    `手指进入右上角占位框` → `松手于右上角占位框 ⇒ 直接悬挂右上角` → `开局形态 右上挂靠`），
    但卡片一直黑屏显示「正在打开…」；之后 `com.apple.weather` 两次 `观察起手` 均无 `达阈值`。
  - **黑卡根因**：日志 `[host] LIVE gen=2` 出现在 `[window] open bundle=…` **之前**——目标 App 已在后台运行、
    scene 与 layer 已就绪，`[session openBundleId:]` 在 `openSessionForBundleId:` 返回前**同步**触发了
    `sceneHost:didPublishSceneStack:`；此时 `SLWindow._session` 尚未赋值，旧守门 `host != _session` 直接 return，
    于是 `[_card setLoading:NO]` 与 `[window] 已装入 sceneStack` 永不执行，且 sceneStack 签名已缓存不会再发布。
  - **修复**：`SLWindow.m` 新增 `slAcceptSession:bundleId:`，`_session` 为空且 bundleId 匹配时认领该会话，
    两个 delegate 回调统一走它；`Tweak.xm` 增加追踪触摸存活检查（防止 `__unsafe_unretained` 悬垂指针挡住后续起手）
    与 `首个明显上滑` / `观察结束 峰值=… 末次=… 事件=… 前台=… 相位=…` 诊断日志。
  - 判据升至 v0.1.62。
- **v0.1.61**：修 v0.1.60「只成功触发到一次」——停驻判定改 0.05s 定频采样 + 0.10s 窗口漂移 ≤14pt
  - **真机（v0.1.60）**：10 次 `观察起手`（`com.apple.Preferences` / `com.tulip.bold` / `com.tencent.workbuddy.app`），
    仅 14:52:39 一次成功（`悬停确认 上滑=564pt` → `手指进入右上角占位框 于=(300,235)` →
    `松手于右上角占位框 ⇒ 直接悬挂右上角` → `开局形态 右上挂靠`）。
  - **根因**：v0.1.60 每次 `UITouchPhaseMoved` 都 `++sSlHomeSwipeHoldSeq` 重排 `dispatch_after(0.10s)`，
    手指停住时系统仍持续上报微抖 Moved ⇒ 计时器被无限重置，永远等不到 0.10s 静默；
    且定时器回调里再次调用 `SLHomeDockEligible()`，系统原生悬停转场后 `frontmostApplication` 可能已变 nil。
  - **修复**：`Tweak.xm` 起手即开 0.05s 固定周期 `dispatch_source` 采样器，维护最近 3 个触摸点（跨 0.10s）；
    上滑 ≥90pt 且 3 样本相对最新点最大漂移 ≤14pt、无已有小窗、未锁屏 ⇒ 确认悬停并显示右上角占位框。
    Moved 只更新 `sSlHomeSwipeLast` / 峰值 / 高亮，不碰计时器；确认时用起手缓存的 `sSlHomeSwipeFront`，不再重查前台。
    新增 `达阈值` 与 `未确认悬停 峰值=… 末次=… 前台=… 相位=…` 诊断日志，便于下次定位未触发原因。
  - 判据升至 v0.1.61。
- **v0.1.60**：改用系统原生上滑悬停 ⇒ 右上角占位框 ⇒ 移入松手直接悬挂右上角
  - **用户拍板**：不要自定义手势窗/长按确认/两步拖动，要「直接沿用系统原本的上滑，滑到一定距离不放手，
    右上角出现占位提示框，继续往那个框靠近放手就悬挂在右上角」。
  - **真机（v0.1.59）**：`level=2090.0`，但所有 `hitTest 拒 … 前台=<none> 遮挡=1` —— `SLHomeDockOverlayWindowVisible()`
    全量扫描 1002~2090 系统窗口把正常场景一律拒掉。
  - **实现**：`Tweak.xm` 撤掉 `SLHomeDockWindow` / `SLHomeDockGestureRecognizer` / `SLHomeDockController` /
    `SLSlSetupHomeDock`，改为在 `%hook UIApplication -sendEvent:` 里**只观察不吞事件**（`SLSlObserveHomeSwipe`）：
    起手在底部中段(30%~70%、底 100pt)且守门通过时缓存当前前台 bundleID；上滑 ≥90pt 后 0.10s 内位移 ≤8pt
    ⇒ 判「悬停」，显示右上角占位框；继续移入占位框（外扩 24pt）⇒ 高亮「松手悬挂」；松手调
    `[SLWindow openFullscreenAppAsSmallWindow:front dockedTopRight:YES]` 直接右上挂靠；未悬停/未在框内松手/回落
    ⇒ 完全不干预，系统回主屏照常。`SLHomeDockOverlayWindowVisible()` 收窄为只认我们自己的选择器/设置页窗口。
  - `SLWindow.m/.h`：新增 `SLDockHintWindow`（`UIWindowLevelAlert+91`，`hitTest` 恒 nil 全穿透）与
    `+showTopRightDockHint:hot:` / `+pointInTopRightDockHint:`、`+openFullscreenAppAsSmallWindow:dockedTopRight:`
    （直接以 `SLWindowStateDockedTopRight` 开局，不常驻浮卡提示）。
  - 判据升至 v0.1.60。
- **v0.1.59**：修「只在桌面有效果」——手势窗抬到 `UIWindowLevelAlert+90`(2090) + 撤掉桌面误判兜底
  - **真机（v0.1.58）**：`0.06s` 确认后成功触发 7 次（长按确认 → 上滑≥40pt → 收成小窗 → 右上角提示 → 拖入悬挂右上角），
    但每次 `open bundle=… 前key=SBHomeScreenWindow`，全在**桌面**触发；全屏 App 里根本没有 `hitTest`/`触摸 Began`。
    两个根因：① `StatusBar+1.5`(1001.5) 高于 `SBHomeScreenWindow`、低于全屏 App 宿主窗口，所以只在桌面收得到触摸；
    ② v0.1.57 加的「FBSceneManager 活跃场景」兜底把桌面上最近打开的 App（`com.apple.Preferences`）误判为前台 App。
  - **修复**：`Tweak.xm` 手势窗 `windowLevel` 改 `UIWindowLevelAlert + 90.0`(2090，与 flyme 参考一致)；
    新增 `SLHomeDockOverlayWindowVisible()` 在守门里排除可见的 1002~2090 业务窗（选择器/设置页 1002、控制中心 1080）；
    删掉 `SLHomeDockActiveSceneBundleId()`，前台只认 `SBMainWorkspace.frontmostApplication` 与
    `_accessibilityFrontMostApplication`（桌面返回 nil / `com.apple.springboard` ⇒ 正确拒绝）；hitTest 拒日志加 `遮挡=%d`。
  - 判据升至 v0.1.59。
- **v0.1.58**：上滑停驻抢在系统主屏手势之前确认（0.15s → 0.06s）+ 取消原因留痕
  - **真机（v0.1.57）**：`上滑停驻窗口 就绪 level=1001.5 bounds=390x844 区=底100pt …（静止按压0.15s + 上滑40pt）`；
    `前台=<none>` 已消失（PassbookUIService / com.tencent.mqq 均正确识别）；但两次 `hitTest 命中` + `触摸 Began`
    之后**既没有 `长按确认` 也没有 `0.15s 内移动 ≥26pt ⇒ 让给系统主屏手势`** ⇒ 说明 0.15s 确认窗口内触摸已被
    系统主屏手势取消或抬手，我们的识别器还没进入 Began 就输了仲裁。
  - **修复**：`Tweak.xm` `pressDuration` 0.15→**0.06s**（60ms 内位移 <26pt 即进 Began，用 `canPreventGestureRecognizer=YES`
    压住系统主屏手势；快速回主屏的上滑在 60ms 内位移远超 26pt 仍自行失败让给系统）；新增 `确认前松手 位移=…pt`、
    `触摸被取消（系统手势接管）…位移=…pt`、`按压确认未成立 token=… state=…` 诊断日志（各前 10 次）。
  - 判据升至 v0.1.58。
- **v0.1.57**：上滑停驻「老是没触发到」按真机日志修（判定区/参数/前台兜底）
  - **真机（v0.1.56，`_logs/hold_20261227.txt` 1138 行）**：成功触发 1 次（03:16:05 facebook.hatch → 浮卡 + 右上角提示）；
    失败分三类：① `hitTest 拒 … 前台=<none>`（`SBMainWorkspace.frontmostApplication` 与 `_accessibilityFrontMostApplication`
    在主屏/切 App 阶段返回 nil 或只在主屏）；② `0.25s 内移动 ≥8pt ⇒ 让给系统主屏手势`（起手 0.08~0.14s 内就带 8~24pt 位移，
    8pt 容差几乎必失败）；③ `长按确认` 后没滑够 40pt 或无下文（日志看不到卡在哪一步）。
  - **修复**：`Tweak.xm`：判定区 `SLHomeDockZoneHeight` 56→**100pt**（与 flyme 一致，起手略高也算）；识别器
    `pressDuration` 0.25→**0.15s**、`movementTolerance` 8→**26pt**（容住手指起手抖动/起步停顿，快滑仍 >170pt/s 自行失败让给系统）；
    前台 App 取值新增 `SLHomeDockActiveSceneBundleId()` 兜底（`FBSceneManager enumerateScenesWithBlock:` 取 active 且非
    SpringBoard 的 App 场景，从 `sceneID:<bundle>-…` 解析 bundleID）；`touchesEnded:` 在已确认但未达阈值时打
    `上滑停驻 按压确认后松手 上滑=…pt（需 40pt）`；让系统日志改动态参数 `%.2fs 内移动 ≥%.0fpt`。
    `SLWindow.m`：修 `悬挂提示 已消费` 日志 `%s` 乱码（改 `%@`）。
  - 判据升至 v0.1.57。
- **v0.1.56**：修「上滑停驻没效果」——手势窗层级/创建时机/诊断
  - **真机（v0.1.55）**：无任何效果。对照 flyme：其手势窗用 `UIWindowLevelAlert + 90`；我们给 `StatusBar + 0.5`（1000.5），低于全屏 App 宿主窗口（Slip 卡片要到 1001~1001.2 才压得住），hitTest 根本落不到手势窗；且 `%ctor` 里建窗时 `UIWindowScene`/`coordinateSpace.bounds` 可能还是 0。
  - **修复**：`Tweak.xm` 手势窗层级改 `UIWindowLevelStatusBar + 1.5`（1001.5，高于 App 宿主与 Slip 卡片窗、低于选择器/设置页 1002 与控制中心 1080）；`SLSlSetupHomeDock` 校验 scene bounds（无效则 0.3s 重试）且建窗后 `SLSlLayoutHomeDockWindow` 持续校正 frame 与中段条；新增 `%hook SpringBoard -applicationDidFinishLaunching:` 后 0.8s 重新建窗（对齐 flyme）；预热 `hasOpenWindow`；hitTest 拒/命中、触摸 Began、0.25s 内移动 ≥8pt 让给系统 均加前 12 次诊断日志。
  - 判据升至 v0.1.56。
- **v0.1.55**：全屏 App 底部中段「停驻上滑」收成 Slip 小窗 + 右上角悬挂提示（对齐 flyme `homeDockGesture` / OPPO 小窗）
  - **需求**：用户发 OPPO 小窗录屏——全屏 App 上滑到一定高度后，右侧出现悬挂提示，把卡片拖到右上角松手即悬挂在右上角（关闭 0.45s 自动吸附）。
  - **参考**：`_ref/flyme-multitasking-ios__Tweak.xm` 的 `homeDockWindow`/`FLMDockGestureRecognizer`（`:814`：`pressDuration=0.25`、`movementTolerance=8`、
    `swipeThreshold=40`，静止按压确认才进入 Began，靠 UIKit 手势闸门 `canPreventGestureRecognizer=YES` 压住系统主屏上滑手势；
    快速上滑 0.25s 内位移 ≥8pt 识别器自行失败，让给系统回主屏）+ `activateDockedFrontmostApplication`（`:2816`）。
  - **实现**：`Tweak.xm` 新增 `SLHomeDockWindow`（`UIWindowLevelStatusBar+0.5` 透明窗，`hitTest:` 只在「无打开的 Slip 窗 + 未锁屏 + 前台非 SpringBoard」
    且落点位于底部中段 56pt 条内才接管，其余全穿透）/ `SLHomeDockGestureRecognizer` / `SLHomeDockController` / `SLSlSetupHomeDock`（`%ctor` 异步建窗并在首个
    `UIWindowScene` 就绪后挂到可交互条上）；触发调 `[SLWindow openFullscreenAppAsSmallWindow:前台 bundleId]`。
  - **UI**：`SLWindow.m` 新增 `SLDockHintView`（右上角半透明圆角块 + 图标 +「拖至此处小窗」，位置与右上角挂靠位重合）；上滑停驻进入的窗口强制居中浮卡、
    关闭 0.45s 自动吸附、浮卡态常驻提示；拖动进入提示投放区（外扩 24pt）提示高亮「松手悬挂」，松手落在投放区（手指或卡片中心）⇒ 吸附右上角；
    挂靠落地/收纳/关窗自动隐藏并清标记。
  - 判据升至 v0.1.55。
- **v0.1.54**：接入 `_UISystemGestureManager` 系统手势仲裁层（真正掐断发往前台 App 的触摸）
  - **真机（v0.1.53）**：`[host] presenter 宿主就绪 host=_UIScenePresentationView manager=UIScenePresentationManager presenter=_UIScenePresenter`
    已生效，卡内点按仍全部命中全局拦截 + 整卡盾 + host 禁交互，抖音仍识别单击 ⇒ 宿主视图类型不是根因。
  - **定位**：flyme `registerGlobalCornerGesture`（`:2373`）把 `floatingDockInputGesture`（`FLMCornerGestureRecognizer`，
    `minimumPressDuration=0`、`cancelsTouchesInView=YES`、`canPreventGestureRecognizer=YES`）注册到
    `_UISystemGestureManager sharedInstance` 的 `addGestureRecognizer:toDisplayWithIdentity:`
    —— 这是 SpringBoard 把 IOHID 触摸分发给前台 scene 之前的仲裁层；v0.1.48~53 全在其下游，故全部无效。
  - **修复**：`Tweak.xm` 新增 `SLDockSystemGestureRecognizer`（`canBePreventedByGestureRecognizer=NO`、
    `canPreventGestureRecognizer=YES`）与 `SLDockSystemGestureDelegate`，在 `%ctor` 异步注册到
    `_UISystemGestureManager`；`shouldReceiveTouch:`/`shouldBegin:` 只认 `[SLWindow hasDockedTapAtPoint:]`
    命中悬挂卡的手指，进入 Began 即 `handleGlobalDockedTouchAtPoint:` 回浮卡、按住 host 交互并让
    `sendEvent:` 1.00s 时间窗兜底吞后续事件；注册失败时打印 `[window] 系统手势管理器不可用` 并退回原路径。
  - 判据升至 v0.1.54。
- **v0.1.53**：宿主视图换成 flyme 同款系统 presenter 通道（根治远程触摸绕开 UIKit 屏蔽）
  - **真机（v0.1.52）**：卡内点按全部命中全局拦截 + 整卡盾 + host 视图本体 `userInteractionEnabled=NO`，抖音仍识别单击 ⇒
    确认触摸不经 SpringBoard UIKit 视图树。对照参考：flyme 全文件仅 2 个 `%hook`、不 hook `sendEvent:`，
    关键是 `hostViewForSceneHandle`（`:6730`）走 `[scene uiPresentationManager] → createPresenterWithIdentifier: → activate → presentationView`，
    再直接对该 `presentationView` 设 `userInteractionEnabled = NO`；我们则是手拼 `_UIContextLayerHostView initWithSceneLayer:`。
  - **修复**：`SLSceneHost.m` 新增 `SLAcquirePresenterHost`/`SLInvalidatePresenter` 与 `SLSceneSession` 的
    `acquirePresenterForGeneration:`（settings 提交后 0.10s settle、最多重试 10 轮 1.0s）、`invalidatePresenter`、
    `enableFallbackHosting`；presenter 宿主视图固定 390×844 画布、`userInteractionEnabled=NO` 起，主栈签名固定 `"presenter"` 不随 layer 重建，
    键盘层仍走 `SLBuildKeyboardStack`；关窗/重开/scene 销毁时 `deactivate`+`invalidate` 并移除视图；
    仅 presenter 1s 不可用时退回原 `FBSceneHostManager` 宿主，保住冷启动。
  - 判据升至 v0.1.53。
- **v0.1.52**：对齐 flyme 恢复居中期间的输入屏蔽，彻底解掉抖音暂停/播放
  - **真机（v0.1.51）**：全局吞 Began + 按住容器交互到抬手仍未解掉抖音暂停/播放。回看参考实现
    `doimty/flyme-multitasking-ios`：`transitionFloatingWindowToCentered` 在动画开始前调
    `setFloatingApplicationInputBlocked:YES`，把 `floatingHostView.userInteractionEnabled = NO` 并重新打开
    盖住整张卡的 `floatingDockInteractionShield`，**直到 0.42s 动画 completion** 才 `configureFloatingInteractionForDockedState` 解除；
    且 `userInteractionEnabled=NO` 是直接设在 `FBSceneHostManager` 返回的 host view 本身，不是只设外层容器。
  - **修复**：`SLWindow` 新增 `_dockRestoreBlocking`，`handleDockShieldTouchDown`/`handleDockShieldTap:` 置位并在
    `animateCardToFrame:` completion 复位；`syncChromeFrame` 中 `hostTouchAllowed` 同时受其约束，并把
    `_mountedSceneStack`/`_mountedKeyboardStack` 的直接子视图（`_UIContextLayerHostView` 本体）也设
    `userInteractionEnabled = hostTouchAllowed`；`_dockShield` 在恢复动画期盖住整张卡片，`closeHandingBack:` 复位。
  - 判据升至 v0.1.52。
- **v0.1.51**：按住托管 scene 交互直到手指抬起，彻底解掉抖音暂停/播放
  - **真机（v0.1.50）**：`(347,723)`/`(342,723)` 卡内点按已打 `全局吞悬挂点击 Began`，仍触发抖音暂停/播放——根因是
    `handleDockShieldTouchDown` 同步把 `_state` 切回 Float 并 `syncChromeFrame`，**在手指没抬时就重新打开了托管 scene 交互**；
    且 0.30s 时间窗短于恢复动画 0.30s + 抬手耗时，`moved >= 15pt` 抖动也会放行整串。
  - **修复**：`SLWindow` 新增 `+setDockedTapHostTouchBlocked:` 与 `sSlDockedTapHostTouchBlocked`，`syncChromeFrame` 的
    `hostTouchAllowed` 同时受其约束；`Tweak.xm` 在 Began 命中前先按住屏蔽位、命中悬挂卡则一直保持到抬手（或 1.00s 兜底超时），
    非触发区起手的整串触摸（Began/Moved/Ended）无条件吞，不再因位移 ≥15pt 放行；下角触发区起手仍保留位移 <15pt 才吞。
  - 判据升至 v0.1.51。
- **v0.1.50**：连 Began 一起吞，彻底阻断抖音暂停/播放等误触
  - **真机（v0.1.49）**：悬挂卡内点按仍全部成功恢复浮窗（`(345,732)`/`(351,729)`/`(351,725)`/`(350,710)` 均 `卡内=是`），
    但抖音仍会暂停/播放——根因是 v0.1.49 只吞 Moved/Ended，**Began 仍照常 `%orig` 透传**，远程 scene 视图（`_UIContextLayerHostView`）
    收到 touchesBegan 后即可判定为点击并触发播放状态切换；且远程触摸转发不保证 `UITouch` 指针跨事件一致。
  - **修复**：命中悬挂卡时**连 Began 一并吞掉**（`swallow = YES` 且 `return` 不调 `%orig`），托管 App 完全收不到这根手指的任何触摸；
    同一串后续 Moved/Ended 用「`sSlDockClaimedTouch` 指针 OR `sSlDockTailUntil` 0.30s 时间窗（不含新 Began）」双重兜底吞掉；
    明显位移 ≥15pt（下角上滑/拖动）或落点在下角触发区（`SLTriggerZoneWidth/Height`）则整串放行，保住触发手势链。
    新日志 `[window] 全局吞悬挂点击 Began 于=(…) 槽=悬挂`（前 8 次）。
  - 判据升至 v0.1.50。
- **v0.1.49**：点击悬挂卡不再误触托管 App（抖音暂停等）
  - **真机（v0.1.48）**：卡内点按已全部成功恢复浮窗（`(340,721)`/`(350,751)`/`(357,723)`/`(354,134)`/`(351,732)` 等均 `卡内=是`），
    但 v0.1.48 全局拦截**不吞事件**，Began/Moved/Ended 照常 `%orig` 透传给托管 App，抖音把这次点击识别为 tap ⇒ 视频暂停。
  - **修复**：`Tweak.xm` 的 `%hook UIApplication - (void)sendEvent:` 记录被悬挂卡认领的手指 `__unsafe_unretained UITouch *sSlDockClaimedTouch` 与起点 `sSlDockClaimedStart`：
    Began 照常 `%orig`（让 SpringBoard 手势链正常起手）；后续同一手指的 Moved/Ended 若**位移 <15pt** 则直接 `return` 吞掉，
    托管 App 的 tap 识别器收不到 `touchesEnded` ⇒ 不会触发暂停/误点；**位移 ≥15pt**（下角上滑、拖动）立即清标记并放行，手势链不受影响。
  - 悬挂态 `hitTest:`/`sendEvent:` 也保留 `_dockSwallowTouch` 整串吞掉作为窗口层兜底。
  - 判据升至 v0.1.49。
- **v0.1.48**：修复「点卡片本体没反应」——根因是卡内触摸根本没进 Slip 窗口
  - **真机日志（v0.1.47，14:00 那段）**：唯一一次成功恢复的落点 `(354,644)` 打的是 `卡内=否 容差内=是`；
    此前所有「点卡片本体」的尝试**连一条 `悬挂窗口事件` 或 `hitTest 入口` 都没有**——说明卡内触摸被卡片里的 `_UIContextLayerHostView` 远程视图 / 更高层窗口直接拿走，
    从没走到 `SLWindow` 的 `hitTest:` / `sendEvent:`，因此 v0.1.45~47 在窗口内部做的一切都够不着卡内。
  - **修复两处**：
    1. `Tweak.xm` 新增 `%hook UIApplication - (void)sendEvent:`：在 SpringBoard 事件总入口、任何窗口 hitTest 之前，
       遍历 `UITouchPhaseBegan`，取 `[t locationInView:nil]` 调 `[SLWindow handleGlobalDockedTouchAtPoint:]`；
       落在任一悬挂窗的 `dockedTapFrameForCardFrame:`（卡片本体 + 12pt 容差）内就**立即回浮卡**；不吞事件（避免破坏下角上滑等 SpringBoard 手势链）。
       新日志 `[window] 全局触摸拦截 悬挂卡 于=(…) 卡=(…;…x…) 卡内=是/否 槽=…`（前 8 次，ivar `_dockGlobalLogCount` 开窗清零）。
    2. `syncChromeFrame` 悬挂态禁用托管 scene 栈交互（`_card.sceneContainer`/`_mountedSceneStack`/`_mountedKeyboardStack` 的 `userInteractionEnabled=NO`），
       对齐 flyme 挂靠态 `floatingHostView.userInteractionEnabled=NO`，从源头减少远程视图抢触摸；回到浮卡恢复 YES。
  - 判据升至 v0.1.48。
- **v0.1.47**：悬挂态点按下沉到窗口事件入口（`sendEvent:`），彻底不依赖 hitTest / 手势 / 层级
  - **真机日志（v0.1.46，13:34 那段）**：5 次恢复全部来自**卡片本体之外的落点**——`(350,647)` 卡顶 654 上方 7pt、`(345,652)` 4pt、`(300,718)` 卡左 308 外 8pt、`(344,645)` 9pt，
    全部命中 `悬挂点按容差命中` → `悬挂拦截 ⇒ 交交互盾` → `交互盾按下 ⇒ 恢复居中浮卡`；
    另一次 `(350,644)` 差 10.4pt 落 `于=外` 直接没响应；**卡片本体内的落点一次都没有**（无 `交互盾按下` 日志），
    说明用户点卡时指尖落点总在卡缘外 2~10pt（卡片只有 72×156，指尖一压就出界），而命中与否全靠 10pt 容差边界，所以时灵时不灵。
  - **修复**：`SLWindow` 重写 `- (void)sendEvent:(UIEvent *)event`：事件类型 Touches、悬挂态、`UITouchPhaseBegan` 时，
    取 `[t locationInView:rootViewController.view]` 与 `visualCardFrame` / `dockedTapFrameForCardFrame:` 比对，
    **容差内按下即 `-handleDockShieldTouchDown`（回浮卡）并 `return` 吞掉本次按下**，同时记 `_dockSwallowTouch`（`__unsafe_unretained`）
    把这一串 Moved/Ended/Cancelled 一并吞掉直到抬手，不派发给 App/子视图；容差外照旧 `[super sendEvent:]` 穿透。
  - `SLDockedTapPad` 10.0 → **12.0pt**（容差边界留 2pt 余量，10.4pt 那种擦边也能中）；视觉卡片仍 72×156。
  - 诊断：每次悬挂态按下打 `[window] 悬挂窗口事件 于=(%.0f,%.0f) 卡=(%.0f,%.0f;%.0fx%.0f) 卡内=%@ 容差内=%@ 槽=%ld`（前 10 次，`_dockEventLogCount` 开窗清零），
    一眼看清是「卡内=是」还是「卡内=否 容差内=是」。
  - 判据升至 v0.1.47。
- **v0.1.46**：悬挂态点按改由交互盾自己接 touch-down（按下即回浮卡，不再依赖点按识别器/层级/superHit）
  - **真机日志（v0.1.45，13:21 那段）**：三次点按全落在卡片边缘外 2~5pt（`(346,652)` 卡顶 654、`(351,650)`、`(349,213)` 顶角卡底 208），
    通过 10pt 容差命中并成功回浮卡（`点按悬挂卡片 ⇒ 恢复居中浮卡` + `形态 居中浮卡`）；
    但用户直接点**卡片本体**时仍无任何日志——说明卡内触摸的 `superHit` 不是交互盾（被子树里的命中视图拿走），
    `hitTest:` 的 `return superHit ?: rootViewController.view` 把触摸送给了它，盾上的点按识别器根本没参与。
  - **修复**：交互盾改为 `SLDockShieldView`（`UIView` 子类）自己接管触摸——重写 `-touchesBegan:withEvent:`（按下即回调）、
    `touchesMoved/Ended/Cancelled` 全吞（悬挂态拖动不动、不进 App）；`init` 里给盾挂 `onTouchDown` block（弱引用窗口，避免循环引用）。
  - `hitTest:` 悬挂分支改为**无条件** `return _dockShield;`（先兜底把盾 `hidden=NO/userInteractionEnabled=YES`、frame 为空则现算 `dockedTapFrameForCardFrame:`），
    不再返回 superHit，从根上排除「卡片子树抢走触摸」；命中时打 `[window] 悬挂拦截 ⇒ 交交互盾 superHit=… 于=(…) 槽=…`（前 6 次，ivar `_dockHitLogCount` 开窗清零）。
  - 新 `-handleDockShieldTouchDown`：按下即 `animateCardToFrame:[self floatFrame] state:Float`，日志 `[window] 交互盾按下 ⇒ 恢复居中浮卡 槽=…`；
    原 `-handleDockShieldTap:` 保留作兜底（松开时若还没回浮卡才触发，日志仍为 `点按悬挂卡片 ⇒ 恢复居中浮卡 槽=…`）。
  - 判据升至 v0.1.46。
- **v0.1.45**：悬挂态改「透明交互盾 + 盾上原生点按」（对齐参考项目做法）
  - **参考做法**：`flyme-multitasking-ios` 在挂靠态用 `floatingDockInteractionShield`（`userInteractionEnabled=YES`、盖在卡片上）
    并把 `floatingDockTap` 直接挂在盾视图上，挂靠态禁用 App host 手势，窗口 `hitTest:` 卡片外返回 nil；
    `PullOver-X` 的 `POXWindow hitTest:` 走控制器交互视图、卡片外同样穿透。
  - **实现**：新增 `_dockShield`（透明 UIView，加在 vc.view 最上层）与 `_dockTap`（`UITapGestureRecognizer` 直接挂在 `_dockShield` 上）；
    `syncChromeFrame` 悬挂态把盾 frame 设为 `dockedTapFrameForCardFrame:`（卡片 + 10pt 容差）、`hidden=NO/userInteractionEnabled=YES` 并置顶，
    其余形态隐藏/禁用；`hitTest:` 悬挂态返回 `superHit ?: rootViewController.view`（命中盾即 UIKit 原生分发）；
    根视图的 `_topTap`/`_topPan` 在悬挂态 `shouldReceiveTouch:`/`shouldBegin:` 统一 `return NO`，完全交给盾；
    `handleDockShieldTap:` 立即 `animateCardToFrame:[self floatFrame] state:Float` 并打 `点按悬挂卡片 ⇒ 恢复居中浮卡`；
    关窗 `closeHandingBack:` 立刻撤盾。
  - 判据升至 v0.1.45。
- **v0.1.44**：悬挂点按恢复 10pt 手指容差（截图实测点按落在卡顶上方 9~10pt）
  - **实拍核对**：服务端截图 1170×2532（3× 390×844）里悬挂卡灰度区域实测 `x 924~1137px / y 1966~2429px` ⇒ pt `(308,655)-(379,810)`，与模型 `card=(308,654;72x156)` 一致，渲染无偏移。
  - **落点**：日志点按 `(351,645)` 换成截图像素 `(1053,1935)`，在卡顶上方 9~10pt 空白处；v0.1.43 严格只认卡身所以落空。
  - **修复**：`SLDockedTapPad 10.0` + `-dockedTapFrameForCardFrame:`（卡身四周外扩 10pt，底边封在 `屏高-34` 不压 Home 条）；
    `hitTest:` 容差区并入 `inCard` 并打日志 `[window] 悬挂点按容差命中 p=(…) 卡=(…) 容差=10pt 槽=…`（前 8 次），
    `sl_pointInTopHandle:` / `shouldReceiveTouch:` / `shouldGestureBegin:` 悬挂态用容差框。卡外更远（如卡顶上方 12pt 以上、屏幕中间）仍穿透不响应。
  - 判据升至 v0.1.44。
- **v0.1.43**：悬挂态点按只认卡片本体（撤掉卡外 20pt 命中区）
  - 用户要求：能点悬挂卡片本身恢复浮卡，不要点悬挂卡外也恢复。
  - 撤销 v0.1.41/42 的外扩：删除 `SLDockedTapPad`、`-dockedTapFrameForCardFrame:`、`_dockNearLogCount` 与
    `悬挂点按近区命中` 日志；`hitTest:` 的 `inCard` 恢复为 `hitInCard || geomInCard`（悬挂态只有落在 72×156 可视矩形内的触摸才认领并返回 rootViewController.view，
    卡外触摸照旧穿透）；`sl_pointInTopHandle:`、`shouldReceiveTouch:`、`gestureRecognizerShouldBegin:` 悬挂态判定改回
    `CGRectContainsPoint([self visualCardFrame], …)`。
  - 未变：悬挂态仍无把手、不操作 App、不能拖动；点卡片本体仍立即回居中浮卡（日志 `点按悬挂卡片 ⇒ 恢复居中浮卡 槽=…`），四角一致。
  - 判据升至 v0.1.43。
- **v0.1.42**：顶角悬挂点按区补底边外扩（右上挂靠时点卡底边缘下方 1pt 落空）
  - **真机日志**：`形态 右上挂靠 可视=72x156`（卡 `(308,52;72×156)`）后两次点按 `raw=(349,209)`、`(345,209)` 全落
    `hitTest 入口 于=外`（y=209 正好在卡底 208 下方 1pt），而 `p=(352,40)`（卡顶上方 12pt，属于顶边外扩）命中并回浮卡——
    看起来像"只有点卡顶上方才有用"，实际是底边漏扩。
  - **修复**：`-dockedTapFrameForCardFrame:` 改为四周外扩：`padTop = card.y - 20`，`bottom = MIN(card.bottom + 20, MAX(card.bottom, 屏高-34))`；
    底角悬挂时卡底=屏高-34 ⇒ 底边不外溢（不压 Home 指示条与右下角触发区），顶角悬挂时卡底=208 ⇒ 底边外扩到 228。
  - 视觉卡片、挂靠尺寸、动画、日志格式均不变；点卡内任意位置、卡四边外 20pt 内都回居中浮卡。
  - 判据升至 v0.1.42。
- **v0.1.41**：悬挂卡点按更宽容（72×156 手感太难点中 ⇒ 命中区外侧容差 20pt）
  - **问题**：真机日志里点悬挂卡未触发回浮卡，`hitTest 入口` 记录到点按落在卡片外（如 `raw=(364,639)` 距 72×156 卡顶仅 15pt），
    说明小卡片点击太苛刻；点按没有进 `handleGrabberTap:`。
  - **命中区外扩**：新增 `SLDockedTapPad = 20.0` 与 `-dockedTapFrameForCardFrame:`（仅在卡片原有可视矩形基础上向上/左/右各外扩 20pt，
    底边不外扩以避让 Home 指示条与右侧下角触发区）；`hitTest:`、`sl_pointInTopHandle:`、`shouldReceiveTouch:`、`shouldBegin:` 
    对悬挂态的认领/点按判断全部改用该外扩框；视觉卡片仍是 **72×156**，挂靠尺寸/圆角/内容比例都不变。
  - **诊断**：`hitTest:` 点按落在外扩区但不在卡片本体时打日志
    `[window] 悬挂点按近区命中 p=(…) 卡=(…) 外扩=20pt 槽=…`（每次开窗最多 8 条），用来确认"差一点没点中"的情况已被认领。
  - 判据升至 v0.1.41。
- **v0.1.40**：悬挂更小（72×156）+ 悬挂态不显示把手、点卡片回浮卡 + 单侧圆弧动画
  - **悬挂尺寸再缩小**：新增 `SLDockedScale=0.46`（`dockFrame:` / `visualSizeForCardScale:state:` 挂靠分支），
    挂靠四角恒为 **72×156**（156×0.46，高按 390:844），仍不影响浮卡 cardScale。
  - **悬挂态只当缩略图**：
    - `syncChromeFrame` 挂靠态隐藏把手（`_chrome.frame=CGRectZero; _chrome.hidden=YES`），把手只在浮卡态出现；
    - `hitTest:` 挂靠态整卡返回 `rootViewController.view`（触摸不再交给 App，只看看不操作），`inTop` 挂靠态不认把手上方区；
    - `sl_pointInTopHandle:` 挂靠态返回整张卡片可视矩形；`shouldReceiveTouch:` / `shouldBegin:` 挂靠态只允许 `_topTap`、禁用 `_topPan`；
    - `handleGrabberTap:` 挂靠态立即（无 0.30s 延迟、不走双击）`animateCardToFrame:[self floatFrame] state:Float` 回居中浮卡，
      日志 `[window] 点按悬挂卡片 ⇒ 恢复居中浮卡 槽=…`。
  - **圆弧单侧动画**：`SLCornerGripView` 加 `_pressed` 状态，`setPressed:` 同状态直接忽略（`resetAnimation` 清回 NO）；
    `handleCornerPan:` 松手只对正在拖的那一侧 `setPressed:NO`（`_resizeRightCorner ? _cornerGripR : _cornerGripL`）；
    `closeHandingBack:` 开头改 `resetAnimation`（不再两枚一起播回弹）+ `[_chrome setLifted:NO]`。
  - 判据升至 v0.1.40。
- **v0.1.39**：四角悬挂（新增右上/左上挂靠）+ 贴底隐藏两枚圆弧
  - **顶部左右也能悬挂**：`SLWindowState` 新增 `SLWindowStateDockedTopRight / DockedTopLeft`（`SLWindowStateIsDocked` 四角统一判定、
    `SLWindowStateIsTopDocked` 顶部判定）；`dockFrame:` 支持四角：左右 x 用 `margin=10`，底角 y=`屏高-34-卡高`，
    顶角 y=`SLDockTopInset=52`（状态栏/刘海下方）；顶部同侧双窗避让改为槽 1 往下方叠（底部挂靠仍往上方叠）。
  - 拖动松手吸附新增顶部两角：`gapTop <= 80 && gapLeft/gapRight <= 80` ⇒ 吸附 `左上角 / 右上角`（日志
    `[window] 吸附 右上角 缝=(左… 右… 顶… 底…) 槽=…`）；底部两角逻辑不变。
  - 设置页「默认打开形态」新增 `右上挂靠 / 左上挂靠`（`openMode=dockedTopRight / dockedTopLeft`），开窗直接落对应顶角。
  - 挂靠相关判断（挂靠态尺寸、挂靠最小尺寸日志、收纳恢复、拉伸上限、键盘弹出切浮卡等）全部改走 `SLWindowStateIsDocked`。
  - **贴底隐藏圆弧**：新增 `nearBottomScreenEdgeForCardFrame:`（底缝 ≤ `SLCornerGripEdgeDist=44`）⇒ 浮卡贴近底部时
    两枚圆弧都不显示，日志 `[window] 角落手柄 侧显隐 右=隐 左=隐（近底边缘 ⇒ 两弧都不显） 槽=…`；贴左/贴右逻辑保留。
  - 判据升至 v0.1.39。
- **v0.1.38**：挂靠固定最小尺寸 + 圆弧更粗更圆 + 贴边只显一侧圆弧
  - **挂靠固定最小尺寸**：`dockFrame:` / `visualSizeForCardScale:state:` 的挂靠尺寸改为恒取 `SLCardScaleMin`（60%）：
    `94×203`（156×0.6，高按 390:844 画布比例），不再乘 `effectiveCardScale`——挂靠（悬挂在角落）时卡片恒定最小尺寸，
    不受浮卡缩放/设置档位影响；落位日志 `[window] 挂靠固定最小尺寸 94x203 槽=…（cardScale 不影响挂靠）`。
  - **圆弧更粗更圆润**：`SLCornerGripRadius 20→24`、`SLCornerGripThick 3.5→5.0`（圆头线帽不变），角柄更大更饱满。
  - **贴边只显一侧圆弧**：新增 `SLCornerGripEdgeDist=44`，浮卡自由移动时：
    近左边缘（`minX <= 44`）只显示**右侧**圆弧；近右边缘（`屏幕宽 - maxX <= 44`）只显示**左侧**圆弧；
    两侧都留白 ⇒ 两枚都显示；卡片宽到两边都贴 ⇒ 两枚都显示（至少留一个能拉）。
    隐藏那一侧的命中框/手势过滤（`hitTest:`、`shouldReceiveTouch:`、`shouldBegin:`、`handleCornerPan` 起手判定）同步屏蔽；
    单侧显隐切换时补一次弹入动画并打日志 `[window] 角落手柄 侧显隐 右=显/隐 左=显/隐（近左边缘 ⇒ 只显右弧/…）槽=…`。
  - 判据升至 v0.1.38。
- **v0.1.37**：把手加粗加长 + 智能选侧 + 动效增强（角柄更明显）
  - 把手：白线 `22×3 → 32×4.5`、容器 `56×20 → 64×24`、命中外扩 `10 → 12`（88×48，抓取更稳）。
  - 智能选侧：`handleGoesBelowForCardFrame:` 不再只看 `minY <= 60`，改为按卡片在屏幕里的上下可用空间决定：
    卡片顶 ≤60pt 或上方放不下 ⇒ 卡片底部；卡片贴底或下方放不下 ⇒ 卡片顶部；两侧都放得下 ⇒ 放到空间更大的一侧
    （朝屏幕中心；`SLHandleSideBias=24` 偏置，浮卡居中时对称不抖，默认顶部）。翻面日志带 `上=… 下=…`。
  - 把手动画：`SLGrabberView -playRevealFromSide:`（开窗/从细条恢复/翻面时从卡片边缘探出：位移 + 压扁回弹 + 淡入）、
    `-setLifted:`（拖动抓住把手时放大 1.14×1.30 且投影加深，松手弹簧回弹）。
  - 角落圆弧动画更明显：`popScale` 改为 0.30→1.36→0.90→1.10→1.0（0.64s）+ 弧线 `strokeEnd` 0.05→1 画出 +
    `transform.rotation.z` 甩出（左右镜像 ±0.55）+ 淡入；`setPressed:YES` 鼓起 1.16→**1.30** 且 `shadowOpacity 0.38→0.58 / shadowRadius 1.8→4.5`，
    松手 1.30→1.0 过冲回弹；`resetAnimation` 同步清理新增 key。
  - 判据升至 v0.1.37。
- **v0.1.36**：P0 九条（双窗口硬伤统一修）
  - **P0-1 两窗不重叠 / 挂靠避让**：槽 1 浮卡开局与回浮卡位置相对槽 0 右下错开 `SLDualSpawnOffsetX=38 / SLDualSpawnOffsetY=52`（夹回屏内）；
    两窗挂同一侧时槽 0 永远贴底、槽 1 叠到它上方一个卡高 + 8pt（`dockFrame:` 判 `peerOccupyingDockState:`）；
    新增 `+relayoutDockedWindows`（幂等，动画 completion 里再调一次），任一窗挂靠/关闭后另一窗自动回位；
    收纳条槽 1 下移 `SLStowBarSlotOffset=120pt`（96 高 + 命中外扩 12 互不重叠）。
  - **P0-3 活跃窗置顶**：新增静态 `sSLActiveSlot` 与 `+refreshWindowLevels`——活跃槽 `StatusBar+1.2`、非活跃 `StatusBar+1.0`，
    均在控制中心（1080）之下；`hitTest:` 认领本窗（卡片/把手/角落/细条）后 `dispatch_async` 调 `-activateWindowSlot`
    切活跃 + 抬层级（不在事件派发中直接改 windowLevel）；关窗时活跃槽让给仍开着的另一窗或清空。
  - **P0-4 下角上滑触发语义**：新增 `+triggerOpenWithBundleId:`——0 窗开新窗、1 窗目标命中则聚焦/恢复否则开第二窗、
    2 窗目标命中聚焦、未命中**只聚焦当前活跃（否则最近）窗口，不再踢窗**；`+openOrFocusBundleId:` 保留给选择器/通知（仍会踢最早）。
  - **P0-5 卡片大小按窗独立**：`SLConfig` 新增 `SLCardScaleForSlot(slot)` / `SLSetCardScaleForSlot(slot, scale)`（存 `cardScale0/cardScale1`，
    0 = 跟随默认档位）；`effectiveCardScale` 顺序改为 `_scalePreview` > 本窗槽位比例 > 默认档位 `SLCardScale()`；
    角落拉伸改存本窗；设置页改档位会清两窗独立比例统一跟随。
  - **P0-7 关窗链与瞬态清理**：`closeHandingBack:` 开头立刻复位 `_resizeActive / _scalePreview / 两枚手柄按压态`；
    completion 只给「仍可见且不在关闭中」的前 key 窗恢复 key（跳过正在关的 Slip 窗）；重置 `_gripsShown` + 手柄动画；
    被踢位/关闭后由 `+relayoutDockedWindows` 解除另一窗的避让偏移。
  - **P0-8 多场景保护槽位**：`SL_MAX_PROTECTED=4` 满槽时挤出最老场景并打日志 `[keeper] 保护槽位已满（上限 4）⇒ 挤出最老场景 …`。
  - **P0-9 日志补齐槽位**：`hitTest 入口 / 形态 / 收纳 / 从细条恢复 / 拉伸开始·结束 / 双击胶囊 / 点按胶囊 / 上滑收起 / 吸附 /
    松手自由停留 / 键盘弹出 / 内容缩放 / 已装入 sceneStack / 托管失败 / 把手位置 / 角落手柄 显隐 / 同目标再触发 / open`
    等全部带 `槽=%ld`；新增 `多窗口 活跃切换`、`多窗口 触发聚焦 / 双窗已满 ⇒ 聚焦最近窗口 / 触发 开新目标`、`多窗口 挂靠避让` 日志。
  - 判据升至 v0.1.36。
- **v0.1.35**：D4 双窗口（多会话 + generation 隔离）
  - `SLSceneHost` 拆成「管理器 + `SLSceneSession` 会话」：原来单例里的 scene / layerManager / KVO / 主画面栈 / 键盘栈 /
    generation / 10s 超时 / LIVE 看门狗 / 前台保活 全部搬到会话实例里；管理器 `openSessionForBundleId:delegate:` /
    `closeSession:` 维护会话表，同 bundleId 旧会话先静默关掉；`protectedSceneDidDie` 逐会话调
    `handleProtectedSceneDidDie`（`isSceneAlive` 判 `FBScene isValid` 认领失效的那条），另一窗口不受影响。
  - 场景保护升级为多槽位：`SLConfig.m` 由单 scene 全局变量改为 `sSLProtectedScenes` 等 4 条槽位表（最多 4 条），
    `SLProtectScene` / `SLClearProtectedScene(obj)` / `SLIsProtectedScene` 都按槽位匹配（指针 / handle / identifier 三级）；
    关窗只解除自己那条 scene。Tweak 销毁钩子改传 `scene ?: self`。
  - 托管集合：`SLSetHostedBundleId/SLHostedBundleId` → `SLHostedAddBundleId/SLHostedRemoveBundleId/SLIsHostedBundleId`，
    闸门对集合里任意前台 App 放行。
  - `SLWindow` 多实例：`+windowForSlot:` 懒建 2 个槽（`SLMaxWindows = 2`），槽 0 仍是 `+shared`；
    新增 `+openOrFocusBundleId:`（聚焦已有 → 空闲槽 → 踢最早窗口）与 `+closeAllWindows`；每窗持有 `_session`，
    会话回调用 `host == _session` 校验归属；窗口层级 `StatusBar + 1.0 + 0.1*slot`。
  - 入口全部改走 `+openOrFocusBundleId:`：下角上滑触发、应用选择器选中、`com.yxh41.slip.open` 通知；close 通知走 `+closeAllWindows`。
  - 判据升至 v0.1.35。
- **v0.1.34**：圆弧手柄更粗更 Q + 挂靠态隐藏
  - 常量：`SLCornerGripRadius` 18→**20**、`SLCornerGripThick` 2.5→**3.5**（线更饱满圆润），白线 alpha 0.88→0.96、投影 0.32→0.38。
  - 挂靠/收纳态不显示弧线：新增 `cornerGripsVisible`（只有浮卡态返回 YES），`syncChromeFrame` 统一管理两枚手柄的 frame 与 hidden
    （挂靠、收纳、关闭全部隐藏；回到浮卡重新出现），`hitTest:` 与 `_cornerPan` 的 delegate 同步改成只在浮卡态认角落命中框。
  - Q 弹反馈（全用 presentation 动画，不动 model transform，避免影响 frame 布局）：
    `popScale` 出现时 0.55→1.16→0.95→1.0 弹簧；按住拖动 `setPressed:YES` 鼓起 1.16 并保持，松手/取消 `setPressed:NO` 带过冲回弹到 1.0；
    隐藏时 `resetAnimation` 清掉残留动画。
  - 日志：`[window] 角落拉伸手柄 …（仅浮卡显示，挂靠/收纳隐藏…）`、`[window] 角落手柄 显示（浮卡）`、`[window] 角落手柄 隐藏（右下挂靠/左下挂靠/收纳细条）`。
  - 判据升至 v0.1.34。
- **v0.1.33**：角落拉伸手柄改为**卡片外侧**＋左右两个底角＋圆弧造型
  - `SLCornerGripView` 重写：不再用两根圆角短棒拼 L 折线，改 `CAShapeLayer` 画 **90° 圆弧**（`SLCornerGripRadius=18pt`、
    线粗 `2.5pt`、圆头线帽、淡投影）；`leftCorner` 区分左下（90°→180°）/ 右下（0°→90°）两种弧向。
  - 手柄移到**卡片外侧**：弧线整体贴在卡片角外，最贴近处距卡片角 `SLCornerGripGap=3pt`，不再压在卡片内容上。
  - 左、右下角**各一枚**（`_cornerGripR` / `_cornerGripL`，容器随 `syncChromeFrame` 同步，收纳/关窗一起隐藏）。
  - `hitTest:` 与 `_cornerPan` 的 delegate 都改认左右两个角落命中框（`cornerHitFrameForCardFrame:right:`，
    卡片角向内 12pt + 向外 28pt ⇒ 40×40）；拖动按抓的是哪个角决定锚点与方向：
    右下角往右下拖放大（锚左上）、左下角往左下拖放大（锚右上），预览时同样夹回屏内。
  - 日志：`[window] 角落拉伸手柄 左右下角各一 卡外圆弧 r=18 线粗2.5 间隙3 命中40x40…`、
    `[window] 拉伸开始 右下角/左下角 缩放=…%`。
  - 判据升至 v0.1.33。
- **v0.1.32**：D3 改版——双指捏合改为**卡片右下角拉伸手柄** + 把手贴顶翻转阈值 30→60pt
  - 去掉 `UIPinchGestureRecognizer` 与 `pinchScale` 开关；新增 `SLCornerGripView`（右下角 L 形圆角白线，30×30 容器、内缩 6pt）。
  - `SLWindow` 新增 `_cornerPan`（挂 `rootViewController.view`，`hitTest:` 与 delegate 都只认右下角命中框 58×58，
    收纳/关窗或设置 `cornerResize` 关闭时不响应）；拖动以**左上角为锚点**沿对角线投影等比缩放，
    实时预览并把卡片夹回屏内，松手 `SLSetCardScale` 保存后浮卡保持位置、挂靠回角落；取消恢复原比例。
  - 设置页「窗口大小」开关改为「角落拉伸手柄」（`cornerResize`，默认开）；卡片大小档位保留。
  - 把手自动翻转阈值 `SLHandleFlipMinY` 30→**60pt**（卡片顶到刘海/状态栏附近就翻到卡片下方），
    底部翻转后若卡片过大顶出屏幕则把把手夹回屏内，保证始终可抓。
  - 日志：`[window] 拉伸开始 缩放=…%`、`[window] 拉伸结束 缩放=…%`、`[window] 角落拉伸手柄 30x30 L形白线 命中58x58…`。
  - 判据升至 v0.1.32。
- **v0.1.31**：D3 自由缩放（双指捏合 + 设置页档位，60%~135%）
  - 新增 `SLCardScale()` / `SLSetCardScale()`（`com.yxh41.slip.settings` 的 `cardScale`，范围 `SLCardScaleMin=0.60` ~ `SLCardScaleMax=1.35`，非法值回退 1.0）。
  - `SLWindow`：`floatFrame` / `floatFrameAtCenter:` / `dockFrame:` 都乘当前比例（`effectiveCardScale`：捏合预览优先，否则读设置）；
    卡片逻辑 bounds 与 `SLSceneCanvasSize()` 画布模型不变，仍只改等比 transform，整屏内容继续完整缩放。
  - 双指捏合（`UIPinchGestureRecognizer`，挂 `rootViewController.view`，只认卡片可视矩形内起手，收纳态/关闭不响应）；
    捏合中实时预览（保持中心、夹回屏内），松手 `SLSetCardScale` 保存并重新落位（浮卡保持中心、挂靠回角落）；
    与托管 App 内滚动/缩放手势允许同时识别；屏宽上限 `屏宽-8` 折算成比例上限。
  - 设置页新增「窗口大小」分区：卡片大小（紧凑 75% / 标准 100% / 大 115% / 特大 130%）、「双指捏合缩放」开关（`pinchScale`，默认开）。
  - 日志：`[window] 捏合开始 缩放=…%`、`[window] 捏合结束 缩放=…%`、`[window] 卡片缩放 …%（设置 cardScale）`、`[settings] 卡片大小 ⇒ …%`。
  - 判据升至 v0.1.31。
- **v0.1.30**：D2 设置页（默认目标 / 默认形态 / 手势开关 / 收藏管理）
  - 新增 `SLAppSettings.h/.m`，独立窗口（`UIWindowLevelStatusBar + 2`，与选择器同层级、低于控制中心）。
    入口：应用选择器右上角「设置」，或外部通知 `com.yxh41.slip.settings`。
  - 设置项存 `com.yxh41.slip.settings`（纯文本 `key=value`，位于 `/var/jb/var/mobile/Library/Preferences`）：
    - **默认目标**：从已安装用户 App 列表选择，写 `com.yxh41.slip.target` 并同步 `last`（下角上滑立即生效）；
    - **默认打开形态**：居中浮卡 / 右下挂靠 / 左下挂靠；挂靠开局直接落位，不再走 0.45s 自动吸附；
    - **自动吸附**（`autoDock`，默认开）：关后开窗停留浮卡、拖动松手靠角也不吸附，自由停留；
    - **把手上/下滑快滑**（`stowSwipe`，默认开）：关后把手上滑不再关闭小窗、下滑不再交还全屏（仅拖动卡片）；
    - **点按把手切形态**（`tapToggle`，默认开）：关后单击只记时间、不切形态（双击关闭、拖动、上滑收起不受影响）；
    - **收藏管理**：查看/逐个取消收藏；
    - **恢复默认设置**：确认后删除设置文件（收藏与目标保留）。
  - 设置页改动即时生效（`SLWindow` 每次开窗/手势判定时读取）；日志前缀 `[settings]`、`[config] 设置 …`。
  - 判据升至 v0.1.30。
- **v0.1.29**：去掉胶囊底只留白线把手 + 卡片贴顶时把手自动翻到底部
  - 把手去掉毛玻璃底、描边、胶囊圆角与柔影，只留 22×3pt 圆角白线（极淡投影保可见性）；容器仍 56×20、命中区 76×40。
  - 卡片贴顶（`visualCardFrame.minY <= 30pt`）时，把手自动翻到卡片下方 6pt；命中区随把手位置自动切换。
  - 收纳条（D1）材质保持不变；手势与关闭方式不变。
  - 判据升至 v0.1.29。
- **v0.1.28**：胶囊小巧精致 + D1 收纳条
  - 胶囊视觉：82×28 → **56×20**、距顶 6pt、白线 30×4 → **22×3**；柔影减弱（0.22/6/0,1）、
    暗调底色 22%、高光 12%，抽成通用 `SLGlassBarView` 供胶囊与收纳条共用；无 × 按钮。
  - 手感不缩水：命中容差 6pt → **10pt**（76×40，与旧版 72×28+6pt 相当）。
  - **D1 收纳条**：新增 `SLWindowStateStowed` 与右侧贴边细条 8×96（毛玻璃 + 2×28 白线）。
    胶囊**快速下扫**（`t.y>110 && v.y>420 && |tx|<|ty|*0.9`）⇒ 收纳到细条、保留托管会话与原形态；
    **点按细条** ⇒ 恢复收纳前形态；**细条上滑** ⇒ 交还全屏并关闭；下角上滑再次触发同目标 ⇒ 从细条恢复。
    收纳态 `hitTest` 只认细条，卡片区完全穿透到桌面。
  - 判据升至 v0.1.28。
- **v0.1.27**：胶囊把手质感打磨
  - 尺寸 72×28 → **82×28**（贴卡片上方 8pt 不变），比例更舒展、白线两侧留白更协调；命中区同步 6pt 容差。
  - 质感：外层柔影（黑 0.30 / 模糊 10 / 偏移 0,3，不裁切）+ 0.5pt 亮描边；内层 `UIBlurEffectStyleSystemUltraThinMaterialDark`
    毛玻璃 + 30% 暗调底色 + 顶部 16%→0 细高光渐变；拉条 24×4 → **30×4** 圆角白线（白 0.90）。
  - 无 × 按钮、手势与关闭方式完全不变：单击延迟 0.30s 切形态、双击胶囊纯关闭、上滑收起交还全屏。
  - 判据升至 v0.1.27。
- **v0.1.26**：层级降到快捷面板之下 + 修双击关闭 + 回归卡外悬浮胶囊
  - 层级：`UIWindowLevelAlert + 1000`(3000) 高于控制中心 `SBControlCenterWindow=1080` ⇒ 降为
    `UIWindowLevelStatusBar + 1`(1001)（选择器窗口 `StatusBar + 2`），快捷面板不再被挡。
  - 双击关闭失效根因：单击立刻切形态 → 卡片动画移位 → 第二下落不到把手。改为单击延迟 0.30s 执行
    （`_singleTapSeq` 序号防串），双击时取消待执行单击并关闭；pan 仍零延迟。
  - 把手：用户反馈卡片顶部内嵌把手不如胶囊时期好用（与 App 内容抢触摸、挂靠态偏窄）⇒
    恢复**卡外悬浮胶囊**（固定 72×28、贴卡片上方 8pt、半透明深色 + 24×4 白线、无 ×），
    不随卡片缩放，浮卡/挂靠一样好抓；`hitTest:` 认领 胶囊 ∪ 卡片，手势仍挂 `rootViewController.view`。
  - 关闭方式不变：双击胶囊 = 纯关闭；胶囊上滑 = 收起交还全屏；外部通知 `com.yxh41.slip.close`。
  - 判据升至 v0.1.26。
- **v0.1.25**：修 v0.1.24「长按触发主屏图标抖动」与「挂靠态拉条偏下」
  - 长按抖动：`_cornerLongPress` 长按 0.45s 与主屏图标长按（~0.5s）经 `shouldRecognizeSimultaneously`
    同时识别，导致选择器弹出同时 Dock 图标进编辑模式抖动。改为 **0.28s** 抢先识别、
    对 `_cornerLongPress` 的 `shouldRecognizeSimultaneously` 返回 **NO**、
    `cancelsTouchesInView = YES` 取消该次触摸后续传递（上滑 `_pan` 的同时识别保持不变）。
  - 拉条偏下：32×4pt 白线原在 56pt 顶部操作区正中（距卡片顶 26pt），改为距卡片顶 **10pt** 靠上摆放；
    可操作区仍 56pt + 6pt 容差。
  - 关闭方式不变：**双击顶部拉条区 = 纯关闭**；顶部拉条区上滑 = 收起交还全屏；外部通知 `com.yxh41.slip.close`。
  - 判据升至 v0.1.25。
- **v0.1.24**：C 批——应用选择器 + 收藏 + 记住上次目标（手感优化暂停，最终版统一打磨）
  - 入口：**左右下角长按 0.28s**（`SLTriggerView` 的 `UILongPressGestureRecognizer`，与下角上滑并存，
    不上滑即弹选择器）；选完自动关闭并打开目标小窗。
  - 数据源：`LSApplicationWorkspace.allApplications` 只取 `applicationType == User` 的用户 App，
    按 `localizedName` 排序；支持搜索应用名 / Bundle ID。
  - 收藏：列表每行右侧 `☆/★` 切换，持久化到 `com.yxh41.slip.favorites`（每行一个 bundleID），
    选择器顶部独立「收藏」分区。
  - 记住上次目标：每次 `openWithBundleId:` 写 `com.yxh41.slip.last`；`SLTargetBundleId()` 读取顺序
    `last` → 手动 `target` → Safari。保留外部通知 `com.yxh41.slip.open/close`。
  - 新增 `SLAppPicker.h/.m` 并加入 `Makefile`；选择器窗口 `UIWindowLevelAlert + 1001`（高于小窗）。
  - 判据升至 v0.1.24。
- **v0.1.23**：修 v0.1.22「手感一般」——放宽吸附、松手不弹回、恢复 pan 优先
  - 日志证据：`Slip-Diagnostic(9).log` v0.1.22 手势已全通（`hitTest 入口 于=顶部`、`raw==p`、
    拖动/点按/吸附/上滑收起交还全屏都生效），但高频 `松手未靠角 ⇒ 回浮卡`：
    10:51:42 右缝 74（阈值 48）弹回、10:52:35/39 贴右但底缝 236/132（阈值 70）弹回、
    10:52:40 右缝 49 仅差 1pt 弹回；10:51:43~54 连续 `点按顶部区` 误切形态。
  - 吸附缝阈值放宽到 **左右 ≤80pt 且底 ≤100pt**（居中浮卡底缝 118 不会误吸）；
    非靠角松手改为 `floatFrameAtCenter:` **以当前中心保持浮卡尺寸自由停留**，不再弹回屏幕正中
    （日志 `[window] 松手自由停留 缝=(…)`）。
  - 恢复 `[_topTap requireGestureRecognizerToFail:_topPan]`：pan 仍零延迟，但轻抖拖动不再误判成点按切形态；
    双击时间戳自判窗口 0.32s → 0.40s，不引入独立双击识别器。
  - 判据升至 v0.1.23。
- **v0.1.22**：修 v0.1.21「挂靠小卡难拖、居中大卡要按住停一会才响应」
  - 根因：`_topTap` 同时 `requireGestureRecognizerToFail:_topPan` 与 `_topDoubleTap`，
    独立双击识别器要等 ~0.3s 超时才 fail，拖住 pan 与单击；挂靠态顶部区仅 44pt 且无边缘容差，
    手指稍偏即落入卡片主体。
  - 删除 `_topDoubleTap` 与全部 `requireGestureRecognizerToFail` 链；单击/双击在 `handleGrabberTap:`
    中用时间戳自判（0.32s 内两次=双击关闭），pan/tap 均设 `delaysTouchesBegan = NO`，拖动/单击零等待。
  - 顶部可操作区统一 56~60pt（浮卡/挂靠均 56pt，比例 72/844），并加 `topHandleHitFrameForCardFrame:`
    四周 6pt 容差；`hitTest:` 与 delegate 共用该矩形。拉条视觉仍是 32×4pt 白线、无 × 按钮。
  - 判据升至 v0.1.22。
- **v0.1.21**：恢复极简可见拉条 + 双击关闭（修 v0.1.16~20「小窗可见但摸不动、关不掉」）
  - 真机反馈：`Slip-Diagnostic(8).log` 与用户确认——右下角小卡确实正常显示，再次下角上滑能居中，
    卡片内容也能滑动（触摸已进入卡片主体）；但拖动不了、关不了，只能强制重启。
  - 根因：v0.1.16 起撤掉全部可见控件后，顶部操作区只剩 30~40pt 全透明区域，用户无从得知把手位置，
    手指全落在卡片主体区被交给 App ⇒ 并非窗口收不到触摸或层级不够，前几版修错了方向。
  - 卡片顶部恢复**一条 32×4pt 白色半透明细拉条**（`SLGrabberView` 纯视觉、`userInteractionEnabled=NO`，
    无背景/渐变/×），可操作区扩大到 44~56pt（浮卡 46pt、挂靠 44pt，按 64/844 比例夹取）。
  - 关闭不靠 × 按钮：**双击顶部拉条区 = 纯关闭**；上滑 = 收起交还全屏；点按 = 切 浮卡↔挂靠；拖动 = 移动/吸附。
    手势仍在 `rootViewController.view`，由 delegate 按顶部区坐标过滤；保留 v0.1.19/20 的 `makeKeyAndVisible` 与层级修复。
  - 判据升至 v0.1.21。
- **v0.1.20**：修 v0.1.19「右下角小卡可见但摸不动、触摸落点全在卡片外」
  - 日志证据：`Slip-Diagnostic(8).log` `level=2092 前key=SBHomeScreenWindow`，6 次 `hitTest 入口 于=外`
    坐标 `(184,832)/(190,834)/(347,418)/(276,248)/(160,830)/(193,832)` 全在 `card=(224,472;156x338)` 之外；
    用户确认小窗确实在右下角正常显示 ⇒ 卡片区触摸未进入本窗口的 `hitTest`。
  - `windowLevel` 提到 `UIWindowLevelAlert + 1000.0`（3001，压过场景宿主与其它插件窗口；卡片外仍 `hitTest` 恒 nil 穿透）。
  - `hitTest:` 改为先取 `[super hitTest:]` 的真实命中并用 `_card.frame`（含 transform 的权威矩形）兜底，
    不再先用手工 `visualCardFrame` 挡掉触摸；顶部区仍返回 `rootViewController.view`。
    入口日志扩为 `raw=(…)`、`p=(…)`、`card=(…)`、`hit=<真实命中视图类名>`，上限 20 次/开窗。
  - 继续无 × 按钮、纯手势零控件；判据升至 v0.1.20。
- **v0.1.19**：修 v0.1.18「窗口收到触摸但落点全判在卡片外」
  - 日志证据：`Slip-Diagnostic(7).log` 出现 4 次 `[window] hitTest 入口 于=外 state=0/1`，无一次 `于=卡片/顶部`，
    说明 `hitTest` 被调用但卡片区触摸被上层窗口接走（旧 `windowLevel = UIWindowLevelAlert + 1 = 2001`，
    且从未 `makeKeyAndVisible`）。
  - 对齐 `flyme-multitasking-ios`：`windowLevel` 提到 `UIWindowLevelAlert + 92.0`（2092，高于场景宿主窗口），
    开窗时保存 `_previousKeyWindow` 并 `[self makeKeyAndVisible]`，关窗后 `[_previousKeyWindow makeKeyWindow]` 恢复；
    `hitTest 入口` 日志补全 `p=(…)` 与 `card=(…)` / `root=(…)` 并把上限提到 12 次/开窗。
  - 继续无 × 按钮、纯手势零控件；判据升至 v0.1.19。
- **v0.1.18**：修 v0.1.16/17「移动等手势全部失灵」——手势承载从透明空视图移到 root view
  - 日志证据：`Slip-Diagnostic(6).log` 中 v0.1.15（03:55~03:57）有大量 `触摸认领 于=卡片`、吸附、上滑收起；
    v0.1.16（09:06/09:17 ctor）与 v0.1.17（09:23/09:25 ctor）开窗/LIVE/自动吸附都正常，
    但 4 个进程里 `hitTest:` 的两条认领日志一次都没出现，说明透明空白 `SLGrabberView` 不是可靠命中/手势承载面。
  - 删除 `SLGrabberView` 与 `_grabberHost` 及其全部 frame 同步；pan/tap 直接挂在
    `rootViewController.view`（响应链必经视图），`SLWindow` 实现 `UIGestureRecognizerDelegate`，
    在 `gestureRecognizer:shouldReceiveTouch:` 与 `gestureRecognizerShouldBegin:` 里用
    `handleHostFrameForCardFrame:` 按坐标过滤，仅顶部 56pt + 6pt 容差可见细拉条 接住，卡片主体仍归托管 App。
  - `hitTest:` 顶部区直接返回 `rootViewController.view`；新增限频入口日志
    `[window] hitTest 入口 于=顶部/卡片/外 state=…`，并在每次 `open` 重置诊断计数，
    便于下一轮直接判断「窗口有没有收到触摸」。
  - 继续无 × 按钮、纯手势零控件；判据升至 v0.1.18。
- **v0.1.17**：按用户选择「不要 × 按钮」→ 纯手势零控件，并修复 v0.1.16 顶部区失灵
  - 删除 `SLGrabberView` 的 `closeButton` / `setCloseVisible:` / `handleGrabberLongPress:` / `hideCloseButton` 与长按识别器
    （长按与 pan/tap 在同一透明空白视图上抢识别，是 v0.1.16「移动不了 + 长按无 ×」的高概率根因）。
  - `SLWindow.hitTest:` 顶部操作区内**直接返回 `_grabberHost`**（不再依赖 `[super hitTest:]` 遍历透明空白视图），
    并给 `SLGrabberView` 加显式 `pointInside:`；顶部区高度 24~34pt → 30~40pt（挂靠态由 24 提到 30，更好按）。
  - 手势回到 v0.1.15 已真机验证的 pan + tap 组合：顶部拖动=移动/吸附、点按=切 浮卡↔挂靠、上滑=收起交还全屏；
    关闭不再有 × 按钮（另可用外部通知 `com.yxh41.slip.close`）。日志新增 `[window] 顶部区触摸 hit=操作区`，
    点按日志改为 `[window] 点按顶部区 …`。
  - 判据升至 v0.1.17。
- **v0.1.16**：卡片表面零常驻控件（用户反馈 v0.1.15 一体条在浅色页面上显出一条「灰层」、× 圆钮不和谐）
  - 撤掉渐变底 `CAGradientLayer` 与中间拉条，顶部只留**不可见**操作区（高度仍按画布状态栏 47/844 夹 24~34pt）：
    拖动=移卡、点按=切 浮卡↔挂靠、上滑=收起交还全屏（手势与日志不变）。
  - × 圆钮改为**平时隐藏**（`alpha 0 / hidden`），长按顶部 0.35s 才显形（白 × 深色 55% 圆钮，直径 22~30pt），
    3s 自动隐去；点 × 仍为纯关闭。新增日志 `[window] 长按顶部 ⇒ 显形关闭钮`。
    短按不延迟：`tap` 以 `requireGestureRecognizerToFail:longPress` 挂接（松手早于 0.35s 时 longPress 立刻失败）。
  - 判据升至 v0.1.16。
- **v0.1.15**：卡外悬浮胶囊 → 卡片顶部一体条（用户反馈「顶部胶囊跟关闭按钮换种更整体美观的形式」）
  - 去掉悬空在卡片上方 8pt 的 92x44 host + 88x30 药丸胶囊，改为贴在卡片**顶内侧**的一体条：
    整宽 × 高度 `round(卡片高 × 47/844)` 夹在 24~34pt（浮卡 34pt、挂靠 24pt），顶部两角圆角与卡片一致，
    背景改为自上而下黑 0.60→0 的 CAGradientLayer 渐变（像卡片自己的标题/把手区），中间 4pt 白拉条、
    右侧淡 × 圆钮（直径 = 条高-8，最小 18pt）。手势不变：整条可拖动卡片、点按切 浮卡↔挂靠、上滑收起交还全屏、× 关闭。
  - 认领区随之只剩卡片可视矩形（去掉 `visualCapsuleFrame` 第二次判定）；`handleHostFrameForCardFrame:` 改为返回卡片顶内侧条。
  - 判据升至 v0.1.15。
- **v0.1.14**：A 触摸与关闭 + B 键盘与视口一批
  - A1 触摸认领收口：`hitTest:` 只在 `_open && !_closing && !hidden` 时认领；认领区 = 卡片可视矩形 ∪ 胶囊实际矩形
    （88x30，去掉旧版 host 92x44 顶部 14pt 透明死区吞点击），关闭动画期间一律穿透；前 2 次认领打
    `[window] 触摸认领 于=卡片/胶囊`（证明卡片内触摸没漏给背后 App）。
  - A2 上滑收起交还全屏：胶囊上滑收起不再只是隐藏窗口，关窗完成后调 `SLBringBundleToForeground(bundle)`
    （`launchApplicationWithIdentifier:suspended:NO`，退回 `LSApplicationWorkspace`），把 App 交还全屏；
    日志 `[window] 上滑收起 ⇒ 交还全屏 <bundle>`、`[window] 交还全屏 <bundle>`、`[host] 交还全屏 <bundle> ⇒ 已发出/无可用入口`。
    点胶囊 `×` 仍是纯关闭（不交还）。
  - B1 键盘弹出自动切浮卡：挂靠态键盘层出现时（`keyboardStack != nil && 形态 != 浮卡`）自动切居中浮卡并取消待执行的自动吸附，
    日志 `[window] 键盘弹出 ⇒ 挂靠切浮卡`。
  - 判据升至 v0.1.14。
- **v0.1.13**：放宽「短距中速」上滑触发（v0.1.12 日志 `11:07:23.657 未达阈值 state=4 translation=(-17, -30) v=(-156, -248)`）。
  - 根因：这次手指抬得早，`t.y=-30` 够不着 `-48`（第二条），速度 `v.y=-248` 够不着 `-450`（`fastFlick`），
    两条都不中 ⇒ 被拒；紧接着 11:07:26 那次是「几乎没位移」（连 Pan 回调都没起），31.0 那次才命中。
  - 新增 `shortPush = t.y < -26 && v.y < -180 && |tx| < |ty|*1.8` 并入 `upEnough`，与 `fastFlick` 同形只放宽度量；
    原 `fastFlick` / `t.y<-48 && v.y<-120` / `t.y<-72` 三条保留。
  - 判据升至 v0.1.13。
- **v0.1.12**：修「浮卡拖到角落松不了手（回弹居中）」（v0.1.11 日志 19 次浮卡拖动全 `松手未靠角 ⇒ 回浮卡`、`吸附` 0 次，挂靠只能点胶囊）。
  - 根因：v0.1.11 把吸附下边界提到 `y > sh*0.70`（844 屏 = 590.8pt），而浮卡可视高 608pt，
    拖拽夹取后中心最高只到 `844-304 = 540pt`（屏高 64%）⇒ 浮卡永远够不到吸附线，
    `nearRight/nearLeft` 恒假；同时 x 线 62%/38% 要浮卡拖到离边 ≤7.7pt 才满足，几乎不可达。
  - 吸附判定改用「卡片可视矩形到屏幕边的缝」：底缝 `sh - maxY <= 70` 且 左/右缝 `<= 48`
    即吸附对应角；浮卡居中时左右缝各 54.5pt 不误吸，挂靠态上拖约 36pt 即脱角。
  - 两条落手日志追加 `缝=(左… 右… 底…)` 供下一轮核对落点。
  - 判据升至 v0.1.12。
- **v0.1.11**：修「挂靠后拖不出来」（v0.1.10 日志 `10:41:58~10:42:05` 连续 6 次 `吸附 左下角`、
  `10:42:21/24` `松手未靠角 ⇒ 回浮卡` 后又被吸回）。
  - 根因：吸附判定要求落点中心 `y > sh*0.55`，而挂靠卡中心约在 76% 高度 ⇒ 从挂靠态要上拖 170pt
    才脱角，稍一松手就被吸回。
  - 吸附下边界收紧为 `y > sh*0.70`（左右仍为 `x < 38%` / `x > 62%`），从挂靠态上拖约 65pt 即可脱角回浮卡。
  - 判据升至 v0.1.11。
- **v0.1.10**：触发上滑放宽快速轻扫（v0.1.7 日志 `10:11:43 未达阈值 … translation=(-24, -36) v=(-519, -736)`）。
  - 新增 `fastFlick = t.y < -28 && v.y < -450 && |tx| < |ty|*1.8`，高速度小位移向上轻扫也能唤出；
    原 `t.y<-48 && v.y<-120` 与 `t.y<-72` 两条判定保留；其余触发/手势未动。
  - 判据升至 v0.1.10。
- **v0.1.9**：修 v0.1.8 键盘切换仍判成主栈变化（真机 v0.1.8 日志）。
  - 现象：`10:22:04~32` 每次键盘弹出/收起仍 `sceneStack 构造 main=2 keyboard=1/0` +
    `已装入 … 主栈=重挂`，从未出现 `键盘栈重建`。
  - 根因：v0.1.8 的主画面签名用 `FBSceneLayer` **对象指针**，但 `layerManager.layers`
    返回的包装对象跨回调不保证同一指针（每次键盘 KVO 主层对象地址也变）⇒ 主签名每次都变。
  - 修复：新增 `SLLayerStableToken()`，优先用层对象稳定字段 `contextID` / `layerID` /
    `sceneLayerID` / `layerIdentifier` / `level`（按选择器返回编码安全取值）做身份，
    都取不到才退回对象指针；主/键盘签名改用它。新增 `[host] 层签名变化 主=… 键=…`
    诊断日志（每次签名变化一条），可直接确认键盘切换时主签名是否保持。
  - 判据升至 v0.1.9。
- **v0.1.8**：键盘弹出/收起不再整套重建主画面（真机 v0.1.7 日志）。
  - v0.1.7 真机日志确认切 App 保护生效：`10:11:52 [keeper] 拦截降级 reasons=32 ⇒ 0` 后画面
    保持 `main=2`、未掉层未黑卡。同时键盘弹出/收起 4 次（`10:12:04~11`）每次都把整个
    `sceneStack` 删掉重挂（`main=2 keyboard=1/0` 全量重建），会闪一下、打断触摸状态。
  - `SLSceneHost`：layer 签名拆成主画面 `_lastMainSignature` 与键盘 `_lastKeyboardSignature`
    两个；主画面层变化才重建主栈（`SLBuildSceneStack`），只有键盘层变化时复用
    `_currentSceneStack`，仅用 `SLBuildKeyboardStack` 重建/移除键盘层
    （日志 `[host] 键盘栈重建 keyboard=N（主画面复用）`）。
  - `SLWindow`：记录 `_mountedSceneStack/_mountedKeyboardStack`；收到同一个主栈指针时
    不摘主画面，只替换键盘层；`已装入 sceneStack` 日志追加 `主栈=复用/重挂 键盘=有/无`。
  - 判据升至 v0.1.8。
- **v0.1.7**：补 v0.1.6 场景保护的两个盲点（真机 v0.1.6 日志）。
  - 日志里 `[keeper] 保护 … handle=无`：iOS 16 的 FBScene 没有 `sceneHandle/handle` 选择器，
    之前 `SLIsProtectedScene` 只按「scene/handle 指针相等」匹配；而
    `SBDeviceApplicationSceneHandle -_didDestroyScene:` 在部分路径传的是 handle，
    会漏判销毁 ⇒ 留下僵死保护，可能影响下一次启动。
    改为 `SLIsProtectedScene` 额外把 handle 用 `sceneIfExists`/`scene` 解析回场景再比，
    并用记录的场景 `identifier` 字符串做兜底；销毁钩子命中后直接 `SLClearProtectedScene(nil)`。
    `SLProtectScene` 重复保护同一场景时保留已有 handle。
  - 降级钩子新增诊断：`[keeper] 降级钩子进入 scene=… 受保护=… reasons=…`（前 2 次，任意场景）
    与 `[keeper] 命中受保护 reasons=0 ⇒ 0`（受保护场景被调到但原因本来就是 0 时也记），
    用来确认切 App 时钩子确实被调用、受保护场景确实命中。
  - 判据升至 v0.1.7。
- **v0.1.6**：修「打开其他 App 后小窗变黑」（v0.1.5 真机日志：20:04:37 `main=1`→`main=0`，
  Safari 场景被 SpringBoard 降级回收 layer，宿主视图失去背面渲染成黑卡）。
  - `SLConfig` 新增场景保护：`SLProtectScene/SLClearProtectedScene/SLIsProtectedScene/
    SLPatchProtectedSceneSettings`（按 FBScene 对象及可选 handle 匹配，互斥保护）。
  - `Tweak.xm` 借鉴 flyme `SceneLifecycle`：钩 `UIApplicationSceneDeactivationManager`
    的 `_setDeactivationReasons:onScene:withSettings:reason:` 与 `amendSceneSettings:forScene:`，
    受保护场景强制 `deactivationReasons=0 / foreground=YES / backgrounded=NO`；
    钩 `SBDeviceApplicationSceneHandle -_didDestroyScene:` 兜底清理保护并通知 Slip fail-close。
  - `SLSceneHost`：`activateScene` 先 `SLProtectScene` 再 `SLUpdateSceneSettings`（settings 同时写
    deactivationReasons=0）；`close` 先解除保护再置背景（允许正常退后台）；
    LIVE 后 1s 周期 `checkForegroundForGeneration:` 看门狗，发现 `isForeground=NO` 立即重新置前
    （日志 `前台失守 ⇒ 重新置前`）；新增 `protectedSceneDidDie`。
  - 诊断日志：`[keeper] 保护 scene=… handle=…`、`[keeper] 拦截降级 reasons=… ⇒ 0`（前 3 次）、
    `[keeper] 解除保护 scene=…`、`[keeper] 受保护 scene 被销毁`、`[host] 受保护 scene 被销毁`、
    `[host] 前台失守 ⇒ 重新置前`。
  - 判据升至 v0.1.6（版本/control、keeper/看门狗日志与源码针、README）。
- **v0.1.5**：修「layer 变化整套重建 + 冷启动黑卡先吸角」（v0.1.4 真机日志）。
  - 现象：首次冷启动 `命中 scene` 后 0.24s 内连续 12 条 `sceneStack 构造 main=0`；`LIVE`
    后每次 layer 变化（`main=1`→`main=2`）又整体 `removeFromSuperview` 重建宿主视图 6 次；
    且 `open` 后 0.45s 就自动吸附右下角，内容 4.7s 才到 ⇒ 用户对着右下角黑卡等了几秒。
  - `SLSceneHost`：新增 `layerSignatureForScene:` + `tryPublishFromLayersForGeneration:`，
    用「层数 + 每层地址/是否键盘/externalSceneID 长度」签名去重：同一组 layer（含空 layers）
    只构造一次；KVO 与 poll 共用同一条路径，只有 layer 组真的变了才重建并重新发布。
    去掉不再需要的 `SLSceneHasRenderableLayers`。
  - `SLWindow`：`open` 不再起算自动吸附；改为首个内容帧 `didPublishSceneStack` 调
    `scheduleAutoDockIfPending`（0.45s 后吸附右下角，记 `自动吸附 右下角`）；用户在此之前
    点按/拖动胶囊会取消自动吸附。
  - `SLCardView` 增加加载态：转圈 +「正在打开…」，`open` 显示、首帧内容装入即隐藏。
  - 日志新增：`[window] 形态 <居中浮卡/右下挂靠/左下挂靠> 可视=… 内容比例=…`（每次形态切换完成）、
    `[window] 自动吸附 右下角（内容就绪 0.45s）`、`[window] 松手未靠角 ⇒ 回浮卡`。
  - 判据升至 v0.1.5（版本/control、新日志串、签名去重/加载态/延迟自动吸附源码针、旧函数与旧注释已撤）。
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
- **v0.1.4**：修「小窗内容不按小窗来、不好操作」（v0.1.3 真机反馈）。
  - 根因一（内容不随小窗）：`SLWindow` 把 `sceneStack` 直接 `stack.frame = container.bounds`
    （卡片 156×338）并把宿主视图压进卡片，但 App 场景仍是 390×844 整屏逻辑 ⇒ 画面按整屏尺寸
    错位/被裁，看起来「内容不按小窗」；点按坐标同样对不上，操作发飘。
    改为卡片内保留整屏逻辑画布 `sceneContainer.bounds = 390×844`，由 `SLCardView` 对画布做
    等比 transform（浮卡约 0.72、挂靠 0.40），整屏内容完整缩放铺满卡片，触摸经 UIKit 变换自动映射。
  - 根因二（卡片比例）：旧卡片硬按 9:16，场景是 390:844，比例不一致必然裁切/留黑边。
    浮卡与挂靠卡片改为与画布同比例（挂靠 156×338），内容零裁切零黑边。
  - 根因三（不好操作）：旧 44pt grabber 盖在卡片顶部 44pt，缩放后相当于盖住 App 顶部
    一百多逻辑点（Safari 地址栏点不到）；关闭只能靠上滑识别。
    改为卡片**上方**悬浮操作胶囊（88×30，host 92×44，8pt 间隙，不遮内容）：左拖动条、
    右 `×` 关闭按钮；点胶囊切 浮卡 ↔ 右下挂靠；拖到左下/右下吸附、上滑收起保留。
  - 卡片进出场/挂靠切换改为对 `center + transform` 做弹簧动画，操作胶囊同步跟随动画。
  - 诊断新增：`[window] 内容缩放 画布=390x844 → 卡片=… 比例=…`、`[window] 点按胶囊 …`、
    `[window] 点关闭按钮`。
  - 判据升至 v0.1.4（内容缩放日志/关闭按钮/拖拽胶囊/画布同比例/旧 9:16 计算已撤/旧 grabber 已撤）。
- **v0.1.3**：修冷启动空窗（v0.1.2 日志：首次打开 4s 一直 `sceneStack 构造 main=0`、没到 `LIVE`，
  用户拖了下卡片就关了；二次打开 0.5s 即 `LIVE`）。
  旧 `activateScene` 在无 layer 时每 0.25s 重入，每次都 `updateSettings:foreground` +
  `enableHosting` + 重装 KVO，4s 刷 13 轮，日志噪声大且可能跟 App 提交首批 layer 打架。
  改为 settings / hosting / KVO 每轮会话只做一次；等 layer 时只读 `layerManager.layers`
  退避轮询（0.15s 起、0.6s 封顶，仅在首轮打一条 `等 KVO/退避重试`），KVO 去掉 Prior 只处理变更后通知，
  且等 layer 期间（Activating）也能由 KVO 直接推成 LIVE。

## 真机验证清单

1. 安装 deb 后 respring，看诊断日志出现 `Slip 0.1.40 ctor`、`[trigger] 已挂到 SBHomeScreenView`。
2. 主屏右下角上滑，日志应依次出现 `下角触摸落脚` → `下角上滑命中` →
   `open` → `launchApplicationWithIdentifier` → `命中 scene` → `[keeper] 保护 scene=…` →
   `settings foreground=1` →（冷启动 App 首批 layer 未到时会有一条 `暂无可渲染 layer，等 KVO/退避重试`，
   卡片居中显示转圈 +「正在打开…」）→ `sceneStack 构造 main=N`（同一组 layer 只应出现一次）→
   `LIVE` → `内容缩放 画布=390x844 → 卡片=… 比例=…` → `已装入 sceneStack` →
   `形态 居中浮卡` → 0.45s 后 `自动吸附 右下角` → `形态 右下挂靠 可视=156x338 内容比例=0.400`。
   - 连上滑没任何新日志：触摸没进识别器（看是否锁屏/前台非主屏，或其它窗口覆盖）。
   - 有 `落脚` 无 `命中`：看是 `闸门阻塞` 还是 `未达阈值`（后者带 translation/velocity）。
   - 冷启动首次打开 Safari 可能要等几秒才有 layer，期间是转圈加载卡，别急着关。
3. 观察卡片里是否是**整屏 Safari 缩小后的完整画面**（顶部地址栏、底部工具栏都在卡片内，
   不裁切不黑边），在卡片里点地址栏/按钮/滚动是否与所见对得上。
   挂靠态点进输入框弹键盘：应先出现 `键盘弹出 ⇒ 挂靠切浮卡` + `形态 居中浮卡`（B1），再走下面的键盘层重建日志。
   点卡片里地址栏弹键盘 / 收起键盘时：日志应只有 `[host] 层签名变化 主=… 键=…`（主部分应保持不变）、
   `[host] 键盘栈重建 keyboard=N（主画面复用）` 与
   `[window] 已装入 sceneStack … 主栈=复用 键盘=有/无`，不应再出现 `sceneStack 构造` 或 `主栈=重挂`；
   主画面不闪、卡片内滚动位置不重置。
4. **触摸诊断与收起（v0.1.14/18）**：每次开窗后前 4 次窗口触摸应出现
   `[window] hitTest 入口 于=顶部/卡片/外 state=…`，卡片内点按有 `触摸认领 于=卡片`，
   点卡片顶部 56pt + 6pt 容差可见细拉条 有 `顶部区触摸 hit=操作区`；卡片表面仅一条 32×4pt 白色细拉条、无 × 按钮。
   顶部上滑收起应出现 `上滑收起 ⇒ 交还全屏 com.apple.mobilesafari` →
   `交还全屏 com.apple.mobilesafari` → `[host] 交还全屏 … ⇒ 已发出`，随后 Safari 以全屏打开。
   若 `hitTest 入口` 都不出现，说明窗口压根没拿到触摸（不是手势问题），把日志发来。
5. 卡片顶部 56pt + 6pt 容差可见细拉条 不可见操作区：点一下切 浮卡 ↔ 右下挂靠（`点按顶部区 …`）；
   按住拖动卡片，松手靠近左下/右下吸附（`吸附 左下角/右下角 缝=(左… 右… 底…)`）、
   其他位置自由停留（`松手自由停留 缝=(…)`）；浮卡和挂靠态都应能拖到角落吸附，
   挂靠态上拖约 36pt 即可脱角；每次切换完成会看到 `形态 … 可视=… 内容比例=…`。
6. **切 App 保持画面**：卡片开着时，从主屏打开另一个 App（例如设置）。日志应出现
   `[keeper] 拦截降级 reasons=… ⇒ 0`（或 `命中受保护 reasons=0 ⇒ 0`）；小窗应继续显示 Safari
   实时画面而不是黑卡；若出现 `[host] 前台失守 ⇒ 重新置前` 说明看门狗兜底生效。
   若切 App 时连 `[keeper] 降级钩子进入` 都没有，说明 SpringBoard 没走这个降级管理器钩子，
   需要换保护路径（把日志发来）。
   关闭小窗后日志应有 `[keeper] 解除保护 scene=…` + `settings foreground=0`，原 App 正常退后台。
   若看到 `受保护 scene 被销毁`，卡片会 fail-close（不保留黑卡），把日志发来。
7. 挂靠态（窗口未关）在左下角再上滑：应出现 `同目标再触发 ⇒ 浮卡居中`。
8. 若日志停在 `暂无可渲染 layer` 或 `10s 内未拿到可用 FBScene`，说明 iOS 16.5 下该托管路径不通，
   先停，不堆功能掩盖。
9. **设置页（v0.1.30 D2）**：下角长按开选择器 → 右上角「设置」，日志应出现 `[picker] 设置入口` →
   `[settings] 显示 目标=… openMode=…`；改开关应有 `[config] 设置 autoDock=0` 之类与 `[settings] … ⇒ 开/关`。
   - 改默认目标后，下角上滑应直接打开该 App，日志 `[config] 默认目标 ⇒ <bid>`。
   - 默认形态选右下/左下挂靠后开窗：`[window] 开局形态 右下挂靠（设置 openMode=dockedRight）`，不再出现 `自动吸附 右下角`。
   - 关自动吸附后开浮卡：`[window] 自动吸附已关 ⇒ 停留浮卡`，拖动松手靠角也只出现 `[window] 松手自由停留`。
   - 关点按切形态后单击把手：`[window] 点按切形态已关 ⇒ 忽略`；双击仍关闭。
   - 也可用 `notifyutil -p com.yxh41.slip.settings` 直接进设置页。
10. **自由缩放（v0.1.34 D3）**：卡片**外侧左右下角**应各看到一枚粗圆弧手柄（贴在卡片外、不压内容），
    浮卡出现时两枚弧线带一点弹入、按住拖动时鼓起、松手回弹；**挂靠右下/左下与收纳细条时应完全看不到弧线**，
    日志对应 `[window] 角落手柄 显示（浮卡）` / `[window] 角落手柄 隐藏（右下挂靠）`；
    拖右下角或左下角都应看到 `[window] 拉伸开始 右下角/左下角 缩放=…%` →
    `[config] 设置 cardScale=…` → `[window] 拉伸结束 缩放=…%`；右下角以左上角为锚点、左下角以右上角为锚点等比缩放，
    内容完整且预览时不出屏；松手后挂靠态回到角落、浮卡保持位置。设置页「窗口大小」改档位应看到
    `[settings] 卡片大小 ⇒ 115%`，下次开窗日志 `[window] 卡片缩放 115%（设置 cardScale）`；
    关闭「角落拉伸手柄」后拖两个角都无反应。
    把卡片拖到屏幕顶部靠近刘海处，日志应出现 `[window] 把手位置 ⇒ 卡片底部（贴顶自动翻转）`。
11. **双窗口（v0.1.35 D4）**：先开 App A（`槽=0`），再从下角长按选择器选 App B ⇒ 日志
    `[window] 多窗口 打开 槽=1 目标=<B>`、`[host] 多会话 新会话 <B> 会话数=2`、`[keeper] 保护 scene=… 槽=2/4`，
    两块小窗应同时显示各自画面且互不串台；再次上滑触发已开的目标 ⇒ `[window] 多窗口 聚焦已有窗口 槽=…` 并恢复该窗口；
    两窗都开着再选 App C ⇒ `[window] 多窗口 双窗口已满 ⇒ 关闭最早窗口 槽=… 腾位开 <C>`；
    关掉其中一个不应影响另一个（`[keeper] 解除保护 …（剩 1）`）；`notifyutil -p com.yxh41.slip.close` 关全部。
12. **P0 九条（v0.1.36）**：
    - 开 App A（`槽=0`）再开 App B（`槽=1`）：两张浮卡不应完全叠死（B 相对居中向右下偏 38×52）；把两窗都拖到右下挂靠 ⇒
      日志 `[window] 多窗口 挂靠避让 槽=1 ⇒ 挪到 (…,…)`，A 贴底、B 在 A 正上方一个卡高 + 8pt；关掉 B ⇒ A 回到底部（避让解除）。
    - 点 A 卡片 ⇒ `[window] 多窗口 活跃切换 槽=0`，A 压在 B 上；再点 B ⇒ `槽=1` 反过来（层级 1001.2 vs 1001.0，低于控制中心）。
    - 两窗都开着（A、B），下角上滑目标为 C（未开）⇒ 应出现 `[window] 多窗口 触发 双窗已满 ⇒ 聚焦最近窗口 槽=…`，**两窗都还在**（不踢窗）；
      上滑目标为已开的 A ⇒ `[window] 多窗口 触发聚焦 槽=0 目标=<A>` 并恢复该窗口；只开 1 窗时上滑未开目标 ⇒ `触发 开新目标 …（已开=1）` 开第二窗。
    - 分别拉 A / B 的角落手柄缩放 ⇒ 各存各的 `cardScale0 / cardScale1`（日志 `拉伸结束 … 槽=…`、`open … 卡片缩放 …%（设置 cardScale 槽=…）`），
      互不影响；随后在设置页改「窗口大小」档位 ⇒ 两窗都跟随新档位。
    - 收纳态：A 收进右侧细条，B 再收纳 ⇒ 两条细条上下错开（槽 1 下移 120pt）不重叠。
    - 关窗 / 被踢位：`[window] close 槽=…` 后另一窗仍在且层级回到活跃/非活跃正确档；再次开窗不会残留上一次的拉伸/按压态。
    - 最多 4 条 scene 保护：连开超过 4 个目标（后续会被踢位）若出现 `[keeper] 保护槽位已满（上限 4）⇒ 挤出最老场景 …` 属正常兜底。
13. **把手与角柄（v0.1.37）**：卡片上方应看到一根更粗更长的白线把手（32×4.5，命中 88×48）。
    - 把浮卡往上拖到屏幕上半部：越过中线后把手自动翻到卡片**底部**（日志 `[window] 把手位置 ⇒ 卡片底部（贴顶/偏上自动翻转） 槽=… 上=… 下=…`），
      翻面时能看到白线从卡片边缘探出；拖回屏幕中部/下方 ⇒ 回到卡片顶部（`把手位置 ⇒ 卡片上方`）。挂靠右下/左下时把手始终在卡片顶部。
    - 按住把手拖动时白线会放大提亮，松手弹回；开窗 / 从细条恢复时把手也会探出一次。
    - 浮卡两枚角落圆弧出现时明显更 Q：从很小弹到 1.36 再回落、弧线一笔画出来并带甩尾旋转；
      按住圆弧拖动时鼓起更大（1.30）且投影变深，松手弹性回弹。
14. **挂靠最小尺寸 / 圆弧贴边单侧（v0.1.38）**：
    - 点按把手切右下挂靠（或自动吸附）：卡片应明显变小并固定在 **72×156**（约浮卡 1/4 宽；v0.1.40 起，v0.1.38/39 时为 94×203），
      日志出现 `[window] 形态 右下挂靠 可视=72x156 内容比例=0.185 槽=…` + `[window] 挂靠固定最小尺寸 72x156 槽=…（cardScale 不影响挂靠）`；
      在设置页把「窗口大小」改到特大 130% 或拉伸浮卡到 135%，再挂靠仍是 72×156；切回浮卡才恢复该档位尺寸。
    - 浮卡两枚圆弧明显更粗更圆（r24 / 粗 5pt）。
    - 浮卡拖到贴近**左边缘**（minX≤44）：左侧圆弧消失、只留右侧圆弧（日志 `[window] 角落手柄 侧显隐 右=显 左=隐（近左边缘 ⇒ 只显右弧） 槽=…`），
      此时点左角无响应、右角仍可拉伸；拖回中间 ⇒ 两枚都回来（`右=显 左=显（两侧留白 ⇒ 两弧都显）`）；
      贴右边缘（屏宽-maxX≤44）反之，只留左弧。
15. **四角悬挂 + 贴底隐藏圆弧（v0.1.39）**：
    - 把浮卡拖到屏幕**顶部左侧**松手（上缝≤80 且左缝≤80）⇒ 日志 `[window] 吸附 左上角 缝=(左… 右… 顶… 底…) 槽=…`、
      `[window] 形态 左上挂靠 可视=72x156 内容比例=0.185 槽=…` + `[window] 挂靠固定最小尺寸 72x156 …`，卡片停在左上角（状态栏下方 52pt）；
      拖到**顶部右侧**同理 `吸附 右上角` / `右上挂靠`。顶部挂靠时把手应在卡片**下方**（卡片顶 52 ≤ 60 触发翻转）。
    - 设置页「默认打开形态」可选 右上挂靠 / 左上挂靠，开窗直接落顶角（日志 `[window] 开局形态 右上挂靠（设置 openMode=dockedTopRight）`）。
    - 两窗都挂右上（或左上）⇒ 槽 1 叠在槽 0 **下方**一个卡高 + 8pt（`[window] 多窗口 挂靠避让 槽=1 ⇒ 挪到 (…,…)`），关一窗另一窗回位。
    - 浮卡往下拖到底部附近（底缝 ≤44）⇒ 两枚圆弧都消失，日志 `[window] 角落手柄 侧显隐 右=隐 左=隐（近底边缘 ⇒ 两弧都不显） 槽=…`；
      拖回中间 ⇒ 两弧回来（`右=显 左=显（两侧留白 ⇒ 两弧都显）`）。

16. **悬挂只当缩略图（v0.1.40）**：
    - 拖到任一角松手 / 点按切右下挂靠 / 设置默认右上挂靠：卡片应为更小的 **72×156**（日志 `形态 右下挂靠 可视=72x156 …`、
      `挂靠固定最小尺寸 72x156 槽=…`），且**看不到把手**、卡片上没有圆弧手柄。
    - 轻点悬挂卡片任意位置：立即（不等 0.30s）回到居中浮卡，日志 `[window] 点按悬挂卡片 ⇒ 恢复居中浮卡 槽=…`，
      点卡片期间不会点进 App（剪裁画面只是缩略图，不响应 App 内按钮/滚动）；在悬挂卡片上拖动不应移动卡片。
    - 浮卡拉右下角圆弧：拖动中只有右下那枚鼓起/投影加深；松手只有右下那枚回弹，左侧圆弧不应跟着弹一下（拉左下同理）；回到浮卡两枚刚出现时都弹入属正常。

17. **悬挂态点按 = `_UISystemGestureManager` 系统手势仲裁 + 系统 presenter 宿主 + 恢复动画全程屏蔽，不误触 App（卡身 + 12pt 手指容差）（v0.1.54）**：
    - 悬挂卡仍为 **72×156** 且不显示把手；点卡片内任意位置（按下即生效，不用等抬手）：立即回居中浮卡，
      日志先出 `[window] 悬挂窗口事件 于=(…) 卡内=是 容差内=是 槽=…`，再 `交互盾按下 ⇒ 恢复居中浮卡 槽=…`，随后 `形态 居中浮卡 …`
      （按压被 `sendEvent:` 整串吞掉，不会再出现 `hitTest 入口`/`悬挂拦截`）。
    - 轻点卡片边缘外侧 10pt 内（例如卡顶 654 时点 `(351,645)`，差 9pt）：同样命中（命中的是悬挂态透明交互盾 `_dockShield`，其上的 `UITapGestureRecognizer` 原生触发），
      随后出现 `点按悬挂卡片 ⇒ 恢复居中浮卡`；`hitTest 入口` 显示 `hit=UIView`（盾）/`于=卡片`。
    - 点在容差外（如卡顶上方 12pt 以上 `(352,40)`、屏幕中间 `(170,367)`）：`hitTest 入口 … 于=外`，不返回浮卡、不认领触摸。
    - 悬挂态拖动不动（盾上的 tap 不认拖动，根视图 `_topPan` 也 `return NO`）；点卡片内不会触发 App 内按钮；四角（右下/左下/右上/左上）行为一致。

18. **全屏 App 底部中段停驻上滑 ⇒ 收成小窗 + 右上角悬挂提示（v0.1.55）**：
    - 先全屏打开任意 App（Slip 无窗口），在屏幕底部中段（宽 30%~70%、屏底 56pt 内）**按住不动约 0.25s**，再向上滑 ≥ 40pt：
      日志 `[window] 上滑停驻窗口 就绪 level=1000.5 …` → `[window] 上滑停驻 长按确认 前台=…` →
      `[window] 上滑停驻 上滑≥40pt ⇒ 收成 Slip 小窗 + 右上角悬挂提示 前台=…` → `[window] 上滑停驻 收成小窗 槽=0 目标=…` →
      `[window] 开局形态 居中浮卡（设置 openMode=… → 上滑停驻强制浮卡+右上角悬挂提示）`；卡片停在屏幕中间不自动吸右下角，
      右上角出现灰色圆角提示块「拖至此处小窗」（`[window] 右上角悬挂提示 显示 区=(…) 拖入松手即挂右上角 槽=0`）。
    - 拖卡片进入右上角提示块：`[window] 悬挂提示 进入投放区 ⇒ 高亮（松手挂右上角） 槽=0`（提示改「松手悬挂」并放大），
      松手 `[window] 拖入悬挂提示 ⇒ 悬挂右上角 槽=0` + `形态 右上挂靠 可视=72x156 …`，提示消失（`右上角悬挂提示 隐藏（右上挂靠）`）。
    - 普通快速上滑（0.25s 内位移 ≥8pt）仍正常回主屏；已开着 Slip 小窗时底部中段不拦截；锁屏态不触发。

26. **v0.1.87 逐项验收（照抄 Free 底角手势）**：
    - 在左下/右下**直角**处按下再**斜向**往内上划（约 15°~70°）：日志 `[arc] 角区按下 …（未接管，等斜向拉出）` → `[arc] 斜向拉出达标 inward=… upward=… ⇒ 接管` → `[radial] 角手势开始 …` → `[radial] 展开 角=左下 半径=… 项=… 位置=0/844 目标=100% 时长=380ms`。
    - 纯垂直上滑（回主屏）与几乎水平的内向拖动（进度条）**不再接管**：日志停在 `[arc] 角区按下`（不出现 `斜向拉出达标`），系统手势照常。
    - 手指在扇面内划 ⇒ `[radial] 滑选 <名称> (<bundle>) 槽=n`；退出 ⇒ `[radial] 滑出扇区 ⇒ 取消高亮`；松手 ⇒ `[radial] 松手 ⇒ 打开小窗 <bundle>` / `⇒ 更多（应用选择器）` / `⇒ 收起`。
    - 设置页 → 底角手势：8 项与 Free 一致；「触发位置」切仅左/仅右后另一侧角落不再起手；「识别范围」两条滑条调触发/命中范围立即生效；「外观细节」调图标大小/菜单大小/背景遮罩（负压暗、正模糊）/展开·收回时长立即生效；「隐藏更多」后菜单只剩应用格；「保持挂起」后松手菜单留在屏幕上，点图标即打开、点空白收起（`[radial] 保持挂起：…` / `[radial] 点空白 ⇒ 关闭`）。
    - 「选中特效」打开后选中项外沿出现旋转光圈+星头+尾迹；「底角应用」可加 7 项、拖动排序、左滑删除；切到「第二组」再加应用并把「生效位置」选为左侧 ⇒ 左下角出第二组、右下角仍出默认组。
    - 「场景屏蔽」：横屏时日志 `… 横屏 …` 不再起手；拉起键盘时（设置项开启）同样 `[arc] 场景屏蔽命中`。
26b. **v0.1.88 逐项验收（好拉 + 手感）**：
    - 底角按下时日志应先出 `[arc] 系统手势保护底角 于=(…)（压住主屏上滑，交给角手势）`，紧跟 `[arc] 角区按下 (…) 角=左下 触发范围=…pt（未接管，等斜向拉出）`；此时**不应**被系统上滑抢走（不出现「上滑停驻 / 回主屏」）。
    - 斜向拉出更轻：`inward` 到 10pt 左右就应出现 `[arc] 斜向拉出达标 inward=… upward=… ⇒ 接管`（v0.1.87 要 14~16pt）。若仍没拉出来，看 `[arc] 明显示意但未达标 … ⇒ <原因>` / `[arc] 未达标就松手 …` / `[arc] 触摸被系统取消（未接管）…` 三条诊断日志。
    - 手感：拉出过程中扇形**整体随手指轻轻外扩**，正对手指那一格的图标被再顶出一点；手指扫过弧线附近时邻近图标**抬一下再回落**（Dock 隆起，8dp 上限）；展开最后一段图标从 0.9 倍**回弹**到 1 倍（`expandEase` 末段越过 1）。
    - 收回：松手后图标**立刻**开始缩回底角（不再停顿一两百毫秒），全程不透明，沿原轨迹缩回角落。
    - 滑选：切到另一格时旧格的选中光圈/外顶**缩回去**（200ms），不是瞬切；手指停在环带边缘不再出现 `滑选 ⇄ 滑出扇区` 的高频抖动（保持圈 = 命中范围 ×0.5）。
26c. **v0.1.89 逐项验收（范围可视化 + 两边贴边才悬挂）**：
    - 设置 → 底角手势 → 识别范围：页顶出现示意图（蓝色四分之一圆＝触发范围、橙色环带＝命中范围、灰色圆点＝图标落位，最后一格三点＝更多），右侧有四行数值与 `缩放 xx%`；日志 `[settings] 识别范围页 表头示意图已挂载（点表头弹全屏 1:1 预览）`。
    - 拖「触发范围」滑条：蓝弧**跟着涨缩**；拖「命中范围」滑条：橙带**跟着变宽/变窄**（右侧数字同步）。两条都实时变化、无需退出页面。
    - 点一下示意图 ⇒ 整屏 1:1 预览：蓝弧/橙带与实际手势区尺寸一致（左下角以屏幕左下直角为圆心），暗底 + 顶部文案「实际范围预览（1:1）· 左下角 · 点任意处关闭」；日志 `[settings] 打开识别范围全屏预览 触发=… 命中=…`；点任意处关闭。
    - 悬挂新条件：把浮卡拖到**左上角**，必须**同时贴到左边缘和顶部边缘**（卡片左侧/top 与屏幕边齐平）松手才 `[window] 吸附 左上角 缝=(左0 右… 顶0 底…)`；只贴左边缘但停在屏幕中段松手 ⇒ `[window] 松手自由停留 缝=(左0 右… 底…)` + `[window] 只贴一边不悬挂 贴=(左1 右0 顶0 底0) 需两边同时贴边`。
    - 右下 / 左下 / 右上 同理：各自必须贴到对应的两条边（右下=右+底、左下=左+底、右上=右+顶）。松开前把卡片往角上顶到底（中心被夹住）就能稳定触发。
26e. **v0.1.91 逐项验收（最角落可拉 + App 界面可拉）**：
    - **贴死最角落**：在左下角/右下角的屏幕直角顶点上按下（手指几乎贴着屏幕边/圆角），斜向往内上划 ⇒ 日志应出 `[arc] 系统通道角区按下 于=(…) 角=左下/右下`，稍动即 `[radial] 系统通道 角手势开始 角=… 起点=(…)`，扇形菜单展开；不再需要先离开角落几毫米。
    - **App 界面里也能拉**：打开任意全屏 App（如设置/抖音/浏览器），从底角斜向拉出 ⇒ 同样出现 `[arc] 系统通道角区按下` → `[radial] 系统通道 角手势开始`，菜单在 App 上方展开；滑选松手 ⇒ `[radial] 系统通道 松手 ⇒ 打开小窗 <bundle>` / `⇒ 更多`，小窗打开。纯垂直上滑（回主屏）与几乎水平内拉不接管，App 照常滚动/点按。
    - **桌面不双触发**：回主屏从底角拉出，只应有一条 `[radial] 系统通道 角手势开始`（本地 `[arc] 斜向拉出达标` 不应同时出现）。
    - **优先级不变**：悬挂卡上按下仍是 `[window] 系统手势吞悬挂卡`（不进角手势）；浮卡控制区仍是 `[window] 系统手势保护浮卡控制区`。
    - 若拉不出来，看三条诊断日志：`[arc] 系统通道 明显示意但未达标 … ⇒ <内拉不足/上拉不足/太陡/太平>`、`[arc] 系统通道 反向位移超余量 … ⇒ 交还系统`、`[arc] 系统通道 未达标就松手 …`。
26d. **v0.1.90 逐项验收（真实角落范围 + 圆弧碰到才显示）**：
    - 进 设置 → 底角手势 → 识别范围：**屏幕最底下的左右角上**直接出现蓝色四分之一圆（半径 = 触发范围值，直角贴屏幕角）＋橙色环带＋灰点图标落位＋角上一行 `触发 xx · 命中 xx · 半径 xx`；日志 `[radial] 真实角落范围叠加层 显示 触发=… 命中=… 左=1 右=1`。
    - 拖「触发范围」滑条 ⇒ 屏幕角落那圈蓝弧实时涨缩（表头缩略图同时变）；拖「命中范围」⇒ 橙带实时变宽/变窄；滑条与返回键照常能点（叠加层不吃触摸）。
    - 返回上一页 ⇒ 叠加层消失，日志 `[radial] 真实角落范围叠加层 隐藏`。
    - 「触发位置」选仅左/仅右 ⇒ 叠加层只画那一个角。
    - 浮卡出现时**看不到**两枚圆弧（不常显）；手指按到卡片左下/右下角的圆弧位置（约 40×40 命中框内）⇒ 圆弧亮出，日志 `[window] 角落手柄 碰到圆弧 ⇒ 显示（侧=左/右）`；按住不放一直显示；松手约 0.6s 后淡出（`[window] 角落手柄 松手 0.6s 后淡出隐藏（碰圆弧再出现）`）。
    - 按住圆弧拖动 ⇒ 照旧拉伸改变卡片大小；松手后 0.6s 圆弧淡出。
    - 抓横条把手拖动卡片 ⇒ 圆弧**不出现**（若正好在显示会立刻收起，日志 `[window] 角落手柄 把手移动中 ⇒ 收起不显示`）；松手停住后圆弧也不自动冒出来。
26p. **v0.1.102 逐项验收（竖屏浮窗 → 视频全屏自动横屏浮窗）**：
    - 系统保持竖屏（状态栏/桌面方向不变），用浮窗打开优酷等视频 App，在浮窗内点击视频的「全屏播放」⇒ 日志先出现 `[host] 托管 App 方向变化 ⇒ …（系统不变）`、`[window] 托管 App 方向上报 横=是 … ⇒ 浮窗转横屏`，随后 `[host] 托管场景横竖切换 ⇒ 横屏浮窗 orientation=…（仅托管 scene，系统仍竖屏）`、`[window] 托管画布切换 ⇒ 844x390 …`、`[window] 视频横屏 展开 ⇒ 366x169 …`。
    - 浮窗变为居中横屏宽条（宽约屏宽 94%、高约 169pt），视频画面**横屏铺满该宽条、方向与比例正确、不拉伸、不倒置**；横屏期间看不到横条把手与两枚角落圆弧，卡片内视频进度条/按钮可正常点按。
    - 点优酷的「退出全屏」或返回竖屏播放 ⇒ clientSettings 回竖屏，日志 `[window] 托管 App 方向上报 横=否 … ⇒ 浮窗回竖屏`、`[window] 视频横屏 收起 ⇒ …`，浮窗弹簧缩回原居中浮卡，把手恢复。
    - 手动兜底：点横屏宽条右上外侧「退出横屏」⇒ `[window] 手动退出横屏浮窗`，浮窗缩回竖屏浮卡（此时视频仍由 App 自己控制）。
    - 设置 → 卡片手势 →「全屏视频自动横屏浮窗」关掉 ⇒ 再点全屏播放不会触发横屏；开回来恢复。
    - 悬挂/收纳/键盘全屏态下不触发横屏；关窗后重开不残留横屏画布或「退出横屏」按钮。
26o. **v0.1.101 逐项验收（更快 + 收键盘同时缩回浮窗）**：
    - 浮卡点输入框弹键盘 ⇒ 铺满全屏比 v0.1.100 略快一点、仍然顺滑；收键盘 ⇒ 键盘开始下落的同时卡片就开始缩回浮窗（不再等键盘完全消失后才缩），键盘随卡片一起缩小收回。
    - 日志应先出现 `[window] 键盘开始收起（WillHide）⇒ 与键盘同时缩回浮窗` 或 `[window] 键盘开始收起（WillChangeFrame 不可见）⇒ 与键盘同时缩回浮窗`，紧接着 `[window] 键盘 收起 ⇒ 缩回浮窗（弹簧过渡 刚度200 阻尼26）`、`[window] 键盘过渡完成 ⇒ 居中浮卡`；键盘层撤除后不应再重复出现一次「键盘 收起」。
    - 收起动画进行到一半又立刻点输入框弹键盘 ⇒ 卡片从当前位置顺滑回全屏（`[window] 键盘重新出现 ⇒ 提前铺满全屏`），不跳回起点、不停在半路。
    - 悬挂态弹键盘仍不铺全屏、不转浮卡；点一下悬挂卡回浮卡行为不变。
26n. **v0.1.100 逐项验收（悬挂不参与 + 键盘过渡更顺滑）**：
    - 浮卡态（居中浮卡）点输入框弹键盘 ⇒ 卡片平滑放大铺满全屏、圆角平滑归零（无圆角/阴影跳变、无直角闪边），把手/圆弧/交互盾立刻隐去；收键盘 ⇒ 平滑缩回居中浮卡，圆角恢复，卡片落定后把手才回到浮卡位置出现，不提前在旧位置弹出。
    - 键盘弹出/收起动画中途快速再弹一次或收一次 ⇒ 卡片从当前位置顺滑转向，不闪回起点、不卡在中间；日志应成对出现 `[window] 键盘 弹出 ⇒ 铺满全屏（弹簧过渡 刚度150 阻尼22）` / `收起 ⇒ 缩回浮窗（弹簧过渡 刚度150 阻尼22）` 与 `键盘过渡完成 ⇒ …`。
    - 悬挂（右下/左下/右上/左上挂靠）态下即使键盘出现也不铺全屏、不转浮卡，保持挂靠；日志 `[window] 键盘弹出 当前=Docked… ⇒ 不进入键盘全屏（悬挂点一下回浮卡即可）`；点一下悬挂卡仍照旧回居中浮卡。
    - 全屏输入期间拖顶部/点顶部/四向滑悬挂区不应移动卡片或改形态，若被其它路径触发会打印 `[window] 键盘全屏中 忽略形态切换 ⇒ …`。
    - 收纳成右侧细条时键盘出现同样不铺全屏；关窗/重新开窗后无全屏残留、圆角与把手正常。
    - 全屏输入期间上滑底边仍是系统 Home 手势，不会误抓 Slip 把手；App 内点击/输入正常。
26m. **v0.1.99 逐项验收（弹键盘先全屏、收键盘缩回浮窗）**：
    - 浮窗（浮卡或挂靠态）里点输入框弹键盘 ⇒ 卡片以 0.32s 顺滑放大铺满整屏、圆角归零，无把手/圆弧/悬挂提示遮挡，键盘与 App 输入正常。
    - 收起键盘 ⇒ 同样 0.32s 顺平滑回居中浮卡、圆角恢复，不会立刻自动吸附回角落（避免来回跳）。
    - 键盘弹出期间上滑底边仍是系统 Home 手势，不会误抓 Slip 把手；关窗/重新开窗后状态复位，不留全屏残留。
26l. **v0.1.98 逐项验收（按 gracesplit 真实 Home 入口自动转浮窗）**：
    - 全屏打开任意 App（如 QQ）→ 右下角扇形滑选该 App ⇒ `入口=SpringBoard._simulateHomeButtonPressWithCompletion:`，随后 `[window] 模拟 Home 回调完成` → `[window] 全屏退场完成 ⇒ 开浮窗 等待=…s`，无需手动上滑，也不出现全屏+浮窗双份。
    - 桌面/别的 App 触发浮窗、系统「上滑停驻」、v0.1.70 全屏重开去重均保持原行为。
26k. **v0.1.97 逐项验收（无需手动上滑，自动退桌面后成浮窗）**：
    - 全屏打开 QQ → 右下角扇形滑选 QQ ⇒ 应自动退回桌面并立刻出现浮窗，无需再手动上滑；日志 `入口=` 应为 `SBUIController.handleHomeButtonSinglePressUp` 或 `SpringBoard._menuButtonDown:/_menuButtonUp:(HID)` 或 `SBMainWorkspace.transitionRequestForActivationReturnToHome` 之一，随后 `[window] 全屏退场完成 ⇒ 开浮窗 等待=…s`。
    - 全程无「全屏 + 浮窗」双份；开机后第一次若出现 `[window] 退桌面探针 ...`，把这几行发我即可按真机真实 selector 精确收敛。
    - 系统「上滑停驻」与从桌面/别的 App 开浮窗仍走原路径，不触发退桌面。
26j. **v0.1.96 逐项验收（全屏退场完成后才开小窗，全程不双份）**：
    - 全屏打开 App（如 QQ）→ 右下角扇形滑选 QQ 开小窗 ⇒ 依次出现 `[window] 全屏前台同名 App ⇒ 请求退回桌面，等布局离开后再开浮窗`、`[window] 全屏退场完成 ⇒ 开浮窗 目标=… 等待=…s`，**之后**才出现 `[window] 多窗口 打开` / `[host] 启动目标`；退场完成前不应出现 `[window] open bundle=…`。
    - 全屏画面退到桌面、只剩一张浮窗，不出现「全屏 + 浮窗」同时可见的过渡期；若出现 `[window] 全屏退场超时 ⇒ 放弃开窗避免双份`，说明本机退桌面入口失效，把该行 `入口=` 日志发我继续调整。
    - 小窗打开后 `去重 tick` 应为 `命中布局=0 armed=1`（或短暂 `armed=0` 后就绪）；从图标全屏重开同 App 仍需连续 2 次命中才 `[window] 去重 同名 App 全屏重开 ⇒ 展开动画交还全屏`。
    - 系统「上滑停驻收成小窗」路径不出现退场/等待日志；桌面或别的 App 触发浮窗行为不变。
26i. **v0.1.95 逐项验收（全屏 App 直接转同 App 浮窗，不双份）**：
    - 打开任意全屏 App（如设置 / 抖音 / 浏览器），用底角扇形菜单、应用选择器或默认目标触发**同一个 App** 的小窗 ⇒ 日志 `[window] 全屏前台同名 App ⇒ 先退回桌面 0.30s 后开浮窗 目标=<bundle> 入口=…`，随后全屏画面退到桌面，**屏幕上只剩这一张浮窗**（小窗内容正常不黑卡）。
    - 在全屏 App A 里触发**另一个 App B** 的小窗 ⇒ 不应出现本退场日志，A 仍留在后台/全屏收起行为不变，B 的浮窗正常打开。
    - 在桌面或已有浮窗状态下再触发同目标 ⇒ 只走原来的聚焦/恢复路径，不额外退回桌面。
    - 从系统全屏上滑停驻收成小窗 ⇒ 不出现本退场日志，仍由系统原生动画收起。
    - 小窗开着时再从图标全屏打开同 App ⇒ 原有 v0.1.70 去重仍生效（`[window] 去重 同名 App 全屏重开`），小窗交还全屏。
26h. **v0.1.94 逐项验收（阴影真的可见且可调）**：
    - 默认 30%：浮窗四周应能看到一圈柔和黑影（与卡片圆角一致，四边均匀、没有方形硬角）；此前「完全看不到阴影」的问题消失。
    - 设置 → 窗口大小 →「浮窗阴影」：从 30% 切 `关闭` ⇒ 阴影彻底消失；切 `15%` / `50%` / `100%` ⇒ 阴影按档位明显变淡/变浓，无需重开小窗。
    - 卡片圆角（0°~60°）改变时阴影路径随之同步变圆/变直；拉伸缩放、拖动、开/关动画过程中阴影跟着卡片走，不出现直角方框或内容溢出圆角。
26g. **v0.1.93 逐项验收（浮窗柔和阴影可调）**：
    - 打开小窗后默认能看到卡片外围一圈很淡的柔和阴影（不突兀、四边均匀、不压住卡片内容）；日志 `[settings] 显示 … shadow=30%`。
    - 设置 → 窗口大小 →「浮窗阴影」显示 `30%（默认·柔和）`；选 `关闭` ⇒ 已开小窗阴影立刻消失（日志 `[settings] 浮窗阴影 ⇒ 0%`、`[window] 浮窗阴影 刷新 ⇒ 0%`）；选 `15%` / `50%` / `100%` ⇒ 阴影随之渐淡/渐浓，无需重开小窗；再次进入设置页能看到勾选 `✓`。
    - 上滑关闭 / 下滑全屏的过渡快照带同样强度的阴影，不会突然闪掉或变重；「恢复默认设置」后阴影回到 30% 且已开小窗立刻刷新。
26f. **v0.1.92 逐项验收（App 界面内可操作把手与圆弧）**：
    - 打开任意全屏 App，让浮窗悬在屏幕中间：
      - **圆弧拉伸**：手指按在卡片左下/右下角圆弧处（圆弧原本是隐藏的，按下即亮出）⇒ 日志 `[window] 系统手势接管浮卡控制 于=(…) 类型=2/3` → `[window] 全局控制按下 右下圆弧/左下圆弧 于=(…)` → `[window] 角落手柄 碰到圆弧 ⇒ 显示（侧=…）` → 一动就 `[window] 拉伸开始 右下角/左下角 缩放=…%`，手指斜向外/内拖动卡片随手变大变小；松手 `[window] 拉伸结束 缩放=…% 槽=…`，圆弧 0.6s 后淡出。App 本身不应跟着滚动/点击。
      - **把手拖动**：按住横条把手拖动 ⇒ `系统手势接管浮卡控制 … 类型=1` → `全局控制按下 横条把手` → 一动 `[window] 把手拖动开始 于=(…)`，卡片跟手移动；松手落点照旧吸附/自由停留；拖动时圆弧保持收起。
      - **点按/双击/快滑**：轻点把手 ⇒ `[window] 把手单击 于=(…)` 后 0.30s 切形态（浮卡 ⇄ 右下挂靠）；双击 ⇒ `[window] 双击胶囊 ⇒ 关闭`；把手上快滑 ⇒ 与桌面一致的粒子关闭 / 下滑全屏（`[window] 跟随快滑 …` / `拉伸/变形` 日志）；收纳态点细条 ⇒ 恢复浮卡。
      - **App 不误触**：拖动把手/拉伸圆弧的全程，App 内容不滚动、不点进列表；松手后 App 恢复正常操作。
      - **桌面不双触发**：回主屏重复上述操作，每个动作只出现**一次** `把手拖动开始` / `拉伸开始`（不应同时出现本地与全局两套日志，也不应出现位移翻倍）。
    - 若 App 内按住圆弧没反应，按顺序对照日志：无 `系统手势接管浮卡控制` ⇒ 系统识别器没认领该点（看 `hasSlipControlAtPoint` 命中框）；有 `全局控制按下` 但无 `拉伸开始` ⇒ 手指位移未过 3pt 阈值；有 `拉伸开始` 无 `拉伸结束` ⇒ 系统手势被取消（抓 `[window] 全局控制按下` 前后 20 行完整日志）。
27. **v0.1.86 逐项验收**：
    - 从最左下/右下**角落本身**起手往内上斜划 ⇒ 手一动就 `[trigger] 弧带起手 …` + `[trigger] 扇形手势开始` + `[fan] 展开 …`；只在角落点一下不拖 ⇒ 只有 `弧带起手`，**不再展开、也不再有 6s 残留**。
    - 划出来后手指往扇形方向推 ⇒ 很快出现 `[fan] 滑选 更多 (更多) 槽=0`（未收藏时只有一格，整片扇面都算命中）或 `[fan] 滑选 <App> (<bundle>) 槽=n`；松手 ⇒ `[trigger] 扇形松手 ⇒ 更多（应用选择器）` / `⇒ 打开小窗 <bundle>`。
    - 手指退回角落死区或滑到扇面之外 ⇒ `[fan] 滑出扇区 ⇒ 取消高亮`，松手 ⇒ `⇒ 取消`。
    - 扇形上**不再有白色亮弧**，设置页手势区只剩 4 行（自动吸附 / 把手上·下滑快滑 / 点按把手切形态 / 角落弧手势扇形菜单）。
28. **v0.1.85 逐项验收**：
    - 未收藏任何 App 时角落起手 ⇒ `[fan] 展开 … 项=1`，画面上只有一格「更多」：渐变圆盘内横排三个白点；松手 ⇒ `[trigger] 扇形松手 ⇒ 更多（应用选择器）` 打开应用选择器。
    - 应用选择器里点 ☆ 收藏 2 个 App ⇒ 再起手 `项=3`：前两格为真实圆形 App 图标，最后一格仍是三点圆盘；滑选 App 松手 ⇒ `[trigger] 扇形松手 ⇒ 打开小窗 <bundle>`，滑选到某格时图标放大并显示蓝色选中环与名称。
    - 收藏第 6 个起不进入扇形（上限 5 + 更多）。
29. **v0.1.84 逐项验收**：
    - 角落起手 ⇒ `[trigger] 弧带起手` + `[fan] 展开 … 项=6 半径≈236pt`，扇形立即出现且**松手必定收起**（`[trigger] 扇形松手 ⇒ 打开小窗 <bundle>` 或 `⇒ 取消`）；
    - 滑动经过图标 ⇒ `[fan] 滑选 <名称> (<bundle>)`，滑出图标群 ⇒ `[fan] 滑出扇区 ⇒ 取消高亮`；
    - 若异常未收到松手 ⇒ 6s 后 `[fan] 超时自动收起`；切后台/锁屏 ⇒ `[fan] 系统状态变化 ⇒ 自动收起`；
    - 收藏管理 `+` 里能看到系统 App（设置/相机/Safari 等）并加入收藏，收藏项排在扇形最前。
30. **v0.1.83 逐项验收**：
    - 左右下角沿屏幕圆角起手 ⇒ `[trigger] 弧带起手 …` + `[fan] 展开 角=左下/右下 …`，扇形菜单立即出现（亮弧提示默认开）；
    - 手指滑向某应用 ⇒ `[fan] 滑选 <名称> (<bundle>) 扇区=…` 该项高亮放大；松手 ⇒ `[trigger] 扇形松手 ⇒ 打开小窗 <bundle>`，小窗展开；
    - 未滑到应用直接松手 ⇒ `[trigger] 扇形松手 ⇒ 取消`，不打开任何窗口，主屏图标点击不受影响；
    - 设置页关掉「弧手势亮弧提示」⇒ 只留扇形底板与图标，不画同心亮弧；关掉「角落弧手势扇形菜单」⇒ 弧带完全不接管；
    - 收藏管理点 `+` 添加收藏后，前 6 个收藏进入下一次扇形菜单；设置入口用快捷面板「Slip 设置」按钮。
31. **v0.1.82 逐项验收**：
    - **下滑全屏单次动画**： 在 close 后约 0.04s 出现，快照连续展开到 0.48s 后撤掉，真实全屏已在下面激活完成，不再二次播放系统全屏动画。
    - **设置入口**：快捷面板「Slip 设置」按钮 ⇒ ；在 Slip 设置页关掉「角落长按打开设置」后，角落长按日志不再出现 。
32. **v0.1.81 逐项验收**：
    - **下滑全屏真全屏**：把手下滑松手 ⇒ `把手跟手下滑 ⇒ 松手展开全屏` + `close … 动画=展开全屏` + `展开铺满 ⇒ 交还全屏 <bundle>` + `[host] 交还全屏 <bundle> ⇒ 已发出`，真实 App 全屏接管。
    - **细腻羽状沙尘**：上滑关闭 / 悬挂窗关闭 ⇒ `粒子消散 粒子=2800`，整卡化为 6 团云絮状羽化细沙慢速上浮湍流飘散，约 2.30s 收尾。
33. **v0.1.80 逐项验收**：
    - **下滑全屏易触发且真全屏**：抓把手明显下拖 ≥32pt 即 `把手跟手下滑展开（松手全屏）`，松手累计下拖 ≥96pt 或带向下速度 ⇒ `把手跟手下滑 ⇒ 松手展开全屏` + `close … 动画=展开全屏` + `展开铺满 ⇒ 交还全屏 <bundle>` + `[host] 交还全屏 <bundle> ⇒ 已发出`，真实 App 全屏接管；慢速横移窗口不误触。
    - **上滑关闭 / 悬挂窗关闭细沙尘**：把手上滑关闭 ⇒ `上滑关闭 粒子消散 粒子=1400 色彩采样=已采样`；双击/通知/悬挂窗关闭 ⇒ `悬挂窗关闭 粒子消散 粒子=1400 色彩采样=已采样`；整卡化为 0.7~2.2pt 银白/青灰细沙向外上抛散、湍流飘散并渐隐，约 1.28s 收尾。
34. **v0.1.79 逐项验收**：
    - **短弧**：开窗日志 `角落拉伸手柄 … 弧长=60° …`，左右下角圆弧明显比上一版短（约原长 2/3），仍与卡片圆角同心同曲率；按短弧任意位置拖动仍可 `拉伸开始` / `拉伸结束 缩放=…%`。
    - **只认快速甩出**：按住横条慢速上下移动窗口 ⇒ 只有 `把手拖动开始` / `松手自由停留` / `吸附 …`，或 `弹回浮卡 未达快滑阈值`；起手 0.22s 内明显快速上甩放手 ⇒ `把手跟手上滑 ⇒ 松手关闭小窗` + `close … 动画=上滑收拢`；快速下甩放手 ⇒ `把手跟手下滑 ⇒ 松手展开全屏` + `close … 动画=展开全屏`。
    - **下滑全屏单次**：交还全屏后不再出现第二段系统激活动画或快照二次淡出；日志 `展开铺满 ⇒ 交还全屏` 每次下滑只出现 1 次。
    - **上滑粒子消散**：快速上滑关闭 ⇒ `上滑关闭 粒子消散 粒子=180 色彩采样=已采样` + `close … 动画=上滑收拢`，窗口化成带内容色的发光粒子向上飘散消失，不再整卡上飞缩小。
33. **v0.1.78 逐项验收**：
    - **圆弧任意档位都能抓**：设置圆角 0°/24°/40°/60°、浮窗缩放 60%~135%，手指按在角落圆弧任意位置（含两端与中段）拖动 ⇒ 出现 `拉伸开始` / `拉伸结束 缩放=…%`，窗口等比缩放；日志 `角落手柄 随卡片圆角+缩放 … 视觉圆角=R 同心圆弧 r=… 命中=…` 中命中边长明显大于 `r`（约 `r + 40×缩放`），不再出现「按着弧线拉不动」。
    - **不误吞卡片内容**：命中区只覆盖卡片圆角圆心向外一圈（约卡片圆角半径 + 12pt），卡片中部内容点按/滑动照常交给 App。
32. **v0.1.77 逐项验收**：
    - **圆弧可拉伸**：设置圆角 0°/24°/40°/60°，手指按在角落同心圆弧上拖动 ⇒ 出现 `拉伸开始` / `拉伸结束 缩放=…%`，窗口等比缩放；圆弧与卡片圆角仍同心同曲率，外偏移 5pt 不再过贴。
    - **悬挂打开全屏无闪**：悬挂态从桌面点同名 App 图标 ⇒ `去重 同名 App 全屏重开 ⇒ 展开动画交还全屏` + `close … 动画=展开全屏`，小窗快照 0.34s 放大同时淡出，无黑垫铺屏、无二次淡出闪一下。
    - **下滑全屏单次**：抓把手下滑松手只出现一次 `close … 动画=展开全屏`（`把手跟手下滑 ⇒ 松手展开全屏` 或兜底快滑二选一），不再出现「弹回浮卡」紧跟「快速下滑展开」的两次动画。
31. **v0.1.76 逐项验收**：
    - **圆弧与圆角对齐**：设置页选 0°/24°/40°/60° 后，角落圆弧与卡片圆角同心、曲率完全一致（40° 且缩放 72% 时 `视觉圆角=28.8 同心圆弧 r=31.4`），圆弧紧贴卡片圆角外缘且随卡片缩放同步变化。
    - **悬挂不触发内部点击**：悬挂态点按设置页开关/播放器 ⇒ 日志 `放行系统手势仲裁 悬挂卡 于=(…)` → `系统手势吞悬挂卡 于=(…)` → `交互盾按下 ⇒ 恢复居中浮卡`（或 `悬挂手势 向…滑`），卡内控件完全不响应；四向滑动仍正常切角。
    - **下滑全屏顺畅**：抓把手下滑松手 ⇒ 快照单次 0.38s spring 从跟手位置连续放大铺满全屏、圆角同步归零，铺满后才 `展开铺满 ⇒ 交还全屏 <bundle>`，随后 0.10s 淡出，无提前盖屏/闪断/停顿。
30. **v0.1.75 逐项验收**：
    - **快滑平衡点**：抓把手明显快滑（38pt 起、速度够快）向上 ⇒ `把手跟手上滑 ⇒ 松手关闭小窗` + `close … 动画=上滑收拢`；向下 ⇒ `把手跟手下滑 ⇒ 松手展开全屏` + `动画=展开全屏`；慢速移动窗口仍不误触（弹回原因 `横向移动` / `方向反转` / `非快滑超时` / `未达快滑阈值`）。
    - **圆弧弧度随圆角**：设置页「卡片圆角」选 0°/24°/40°/60°，已开浮窗把手圆弧同步变大/变小；日志 `角落手柄 随卡片圆角+缩放 圆角=40° … 圆弧 r=32.0`（0° 最小、60° 最大），同时仍随浮窗缩放等比变化。
    - **悬挂卡点按不触内部**：悬挂态点按主体 ⇒ 日志出现 `系统手势吞悬挂卡 于=(…)` + `全局触摸拦截 悬挂卡 …` / `交互盾按下 ⇒ 恢复居中浮卡`，卡内按钮/开关/播放器均不响应。
    - **悬挂卡四向滑动**：右上悬挂向左滑 ⇒ `悬挂手势 向左滑 ⇒ 右上挂靠 → 左上挂靠`；左上向下 ⇒ `左下挂靠`；右下向上 ⇒ `右上挂靠`；左下向右 ⇒ `右下挂靠`；轻点（<36pt）仍恢复居中浮卡。
    - **角落吸附门槛**：顶部中间拖动松手（左右缝均 >42pt）⇒ `松手自由停留` 或 `… 自由停留`，不再 `吸附 右上角`；只有明显贴到左右边（侧缝 ≤42pt）且靠近顶/底（≤88pt）才悬挂。
    - **全屏重开转换动画**：浮窗或悬挂态从桌面点图标打开同名 App 全屏 ⇒ `去重 同名 App 全屏重开 ⇒ 展开动画交还全屏` + `close … 动画=展开全屏`，小窗快照放大铺满全屏、圆角归零后平滑交还真实全屏 App，无黑屏/闪断。
29. **v0.1.74 逐项验收**：
    - **移动窗口不再误触**：抓把手正常拖动/小幅上下调整位置松手 ⇒ 日志只有 `把手拖动开始` / `松手自由停留` / `吸附 …`（不出现 `把手跟手上滑缩小（松手关闭）` 或 `把手跟手下滑展开（松手全屏）`），窗口按拖动位置停留/吸附；若出现弹回日志会带原因 `横向移动` / `方向反转` / `非快滑超时` / `未达快滑阈值`。
    - **快滑仍可用**：起手 0.22s 内明显向上快甩（>=60pt 且速度够快）⇒ `把手跟手上滑 ⇒ 松手关闭小窗 …` + `close … 动画=上滑收拢`；明显向下快甩 ⇒ `把手跟手下滑 ⇒ 松手展开全屏 …` + `动画=展开全屏`；慢速拖到底/顶不会触发。
    - **把手更贴底才翻上**：开窗与常规浮卡拖动均为 `把手位置 ⇒ 卡片下方（默认）`；只有卡片底边距屏底 <36pt 才 `把手位置 ⇒ 卡片上方（靠底自动翻转）`，回到 ≥52pt 才翻回下方（不再在 94~100pt 临界反复翻面）。
    - **悬挂卡点按不误触内部**：悬挂态点按卡片主体（尤其设置页开关、播放器暂停处）⇒ 只出现 `系统手势吞悬挂卡 于=(…)` / `全局触摸拦截 悬挂卡 …` + `交互盾按下 ⇒ 恢复居中浮卡`，卡内控件不响应、不切换开关、不暂停/播放；底部两角悬挂卡下半截同样生效。
28. **v0.1.73 逐项验收**：
    - **日志干净**：`去重 tick 槽=… 目标=… 布局=… 前台=…` 整条为单行，`布局=coord:com.apple.…-default`（不再出现 `elements: 0> {` 这种多行 ivar dump 换行）。
    - **悬挂门槛**：全屏 App 上滑悬停但卡片还很大（宽 > 整屏 60%）时，即便悬停确认也不会 `接触=是`；要等卡片缩到 60% 以内并拖到右上角占位框才 `接触=是` + `高亮提示「松手悬挂」`；拖到右上角全程不再反复 `卡片未识别 … ⇒ 不判就绪` / 占位框高亮闪烁；松手 ⇒ `上滑停驻 收成小窗 …（松手于右上角占位框 ⇒ 直接右上挂靠（带悬挂过渡动画））`。
    - **悬挂过渡动画**：上滑停驻松手悬挂 ⇒ 日志 `[window] 悬挂过渡动画 起始卡片(…) ⇒ 右上角(…) 弹簧缩小 0.42s 槽=…` → `[window] 悬挂过渡动画 完成 卡片(…) ⇒ 右上角(…) 槽=…`，肉眼可见小窗从系统卡片矩形弹簧缩到右上角悬挂位（不再直接 0.88 缩放出现）。
    - **把手**：开窗日志 `卡外把手 60x4.5 距卡片=-4pt 无胶囊底 默认在卡片下方（仅靠底不好操作时翻到上方）`；浮卡居中/偏上 ⇒ `把手位置 ⇒ 卡片下方（默认）`，白线明显更长；把卡片拖到屏幕最底部（底缝 <96pt）⇒ `把手位置 ⇒ 卡片上方（靠底自动翻转）`；关窗后不再出现紧跟 `close … 动画=淡出` 的 `把手位置 ⇒ …` 脏日志。
    - **卡片圆角**：设置页「窗口大小」区出现「卡片圆角」（显示 `24°（0°~60°，最大 60°）`），点开选 0° / 8° / 16° / 24°（默认）/ 32° / 40° / 50° / 60°（最大）⇒ 日志 `[settings] 卡片圆角 ⇒ 24°`，已开的浮窗/挂靠窗圆角立即变化（无需重开）；重开小窗日志 `卡片圆角 24°（设置 cornerRadius，0~60 最大 60） 槽=…`；选 0° 为直角、60° 最圆。
    - **OPPO 小窗式上滑关闭**：抓把手向上快拖 ⇒ 卡片跟手上移缩小淡出（日志 `把手跟手上滑缩小（松手关闭） 起始卡片=…`），松手达阈值（≥30% 或 |v.y|≥300）⇒ `把手跟手上滑 ⇒ 松手关闭小窗 <bundle> 进度=…%` + `close 槽=… 动画=上滑收拢`，卡片向上收拢淡出关闭、不交还全屏；拖到一半松手/反向 ⇒ `把手跟手未达阈值 ⇒ 弹回浮卡 …`，卡片弹簧回原位。
    - **OPPO 小窗式下滑全屏**：抓把手向下快拖 ⇒ 卡片四边跟手放大到整屏、圆角同步归零、黑底淡入（日志 `把手跟手下滑展开（松手全屏） 起始卡片=…`），松手达阈值 ⇒ `把手跟手下滑 ⇒ 松手展开全屏 <bundle> 进度=…%` + `交还全屏 <bundle>（展开动画前置）` + `close 槽=… 动画=展开全屏`，快照铺满全屏后平滑交还真实全屏 App（不再有黑闪/露桌面）；双击/通知/去重关窗仍 `动画=淡出`。
    - **把手快滑兜底**：极快一甩（未进跟手 morph）仍命中 `把手快速上滑 ⇒ 收拢淡出关闭小窗 …（卡片上移缩小+淡出 0.26s）` / `把手快速下滑 ⇒ 展开全屏动画 …（卡片等比放大至全屏+圆角归零 0.32s）`。
27. **v0.1.72 逐项验收**：
    - **上滑停驻改卡片判据**：全屏普通 App 底部中段（30%~70%、底 100pt）起手，系统原生上滑 ≥80pt 并停住；
      日志应先出现 `上滑停驻 达阈值`；若只停稳但还没缩成卡片 ⇒ `停稳但尚未成卡片（卡片=…/未识别）⇒ 暂不显示占位框`，此时**不出现**占位框；
      等系统真把 App 缩成卡片并停稳 ⇒ `上滑停驻 悬停确认 已成卡片且停稳 … ⇒ 显示右上角占位框` + `右上角占位框 显示`（此时文案为普通提示，不高亮「松手悬挂」）；
      继续上滑让卡片进入右上角占位框 ⇒ `上滑停驻 卡片 已识别 类=… 矩形=… 接触=是` + `上滑停驻 卡片接触右上角占位框 … ⇒ 高亮提示「松手悬挂」`，占位框此时才高亮「松手悬挂」；
      此刻松手 ⇒ `上滑停驻 松手（卡片正接触右上角占位框 …）⇒ 直接悬挂右上角` + `收成小窗 槽=0 目标=…` + `形态 右上挂靠`；
      若卡片未到/移开 ⇒ `卡片离开右上角占位框 … ⇒ 恢复普通占位`，松手 ⇒ `上滑停驻 松手时卡片未接触占位框（未到达右上角/已移开）⇒ 交还系统（正常回主屏）`，小窗不弹；普通快速上滑回主屏（未停稳）全程不弹占位框；手指回落 <40pt ⇒ `手指回落取消悬停 … ⇒ 隐藏占位框`。
    - **同 App 去重**：小窗开着时日志 `去重 tick 槽=… 目标=<A> 布局=coord:… 前台=… 命中布局=… armed=…`，`布局=` 应以 `coord:` 开头并显示布局元素（不再恒为 `<nil>`）；小窗打开后目标不在全屏布局 ⇒ `去重 已就绪（目标当前不在系统全屏前台） … 依据=系统显示布局`；回桌面后从图标/多任务全屏打开同名 App A ⇒ `去重 同名 App 全屏重开 ⇒ 关闭小窗（保留全屏） … 布局=coord:<A…>` + `[host] 多会话 关闭会话（保留 App 前台）` + `[window] close …`，小窗消失、全屏 A 正常显示；不同名 App 全屏打开不触发。
    - **圆弧随浮窗缩放**：开窗日志 `角落拉伸手柄 … 圆弧随浮窗缩放变小`；默认 100% 档位日志 `角落手柄 随卡片缩放 卡片宽=… 比例=100% ⇒ 圆弧 r=24.0 线粗=5.0 命中=40x40`；
      拖圆弧缩小浮窗到 60% ⇒ 日志 `比例=60% ⇒ 圆弧 r=14.4 线粗=3.0 命中=28x28`（实际 `r=24×0.55~1.15`、`线粗=max(2.6,5×sc)`、命中 0.70~1.20 倍，两枚圆弧肉眼明显跟着变小、仍好抓）；拉大到 130% ⇒ 圆弧同步变大。
    - **把手再贴近**：开窗日志 `卡外把手 44x4 距卡片=-4pt …`，白线几乎贴着卡片边缘（视觉距约 6pt）；拖动/双击语义不变。
    - **把手快滑动画**：抓把手快速上滑松手 ⇒ `把手快速上滑 ⇒ 上飞动画关闭小窗 …（卡片上飞+缩小+淡出 0.32s）` + `close … 动画=上飞`，卡片向上飞出缩小淡出、不交还全屏；
      抓把手快速下滑松手 ⇒ `把手快速下滑 ⇒ 展开全屏动画 …（卡片放大铺满全屏+淡入系统全屏 0.34s）` + `交还全屏 …（展开动画前置）` + `close … 动画=展开全屏`，卡片放大铺满屏幕并过渡到该 App 全屏；普通关闭（双击等）仍是 `动画=淡出`。
    - 若 `去重 tick` 仍显示 `布局=<nil>` / `布局=?` / `布局=coord:<空>`：把 `Slip-Diagnostic.log` 末尾发我（按实际输出再调布局解析）。
26. **v0.1.71 逐项验收**：
    - **圆弧再贴近**：开窗日志 `角落拉伸手柄 … r=24 线粗5.0 间隙-4 …`；两枚圆弧贴着卡片底角圆角外缘（视觉缝约 2pt）。
    - **静置淡出**：浮卡静置 3s ⇒ 日志 `角落手柄 静置 3s 自动淡出隐藏（触摸浮卡再出现）`，两弧先 0.28s 淡出+缩小再消失（不再瞬间消失）；淡出途中或隐藏后触摸浮卡/把手/圆弧 ⇒ `角落手柄 触摸唤醒（重新显示）`，两弧带弹入重新出现并重新计时。
    - **横条把手**：日志 `卡外把手 44x4 距卡片=2pt …`，白线更长（44×4.5）、离卡片 2pt；命中区 108×56（容器 76×24 外扩 16pt）。
    - **把手上滑关闭**：抓住把手快速上滑松手（`t.y<-40 && v.y<-300`）⇒ 日志 `把手快速上滑 ⇒ 关闭小窗 <bundle> 槽=…` + `[window] close 槽=…`，小窗关闭且**不**交还全屏（日志无 `交还全屏 <bundle>`）；
    - **把手下滑全屏**：抓住把手快速下滑松手（`t.y>40 && v.y>300`）⇒ 日志 `把手快速下滑 ⇒ 全屏 <bundle> 槽=…` + `[window] 交还全屏 <bundle>` + `[host] 交还全屏 <bundle> ⇒ 已发出`，该 App 全屏打开；
    - 慢速拖动把手仍只是移动卡片（不到速度阈值不触发快滑）；设置页「把手上/下滑快滑」关闭后两种快滑都不触发。
    - **恢复上滑悬停**：全屏普通 App 底部中段（30%~70%、底 100pt）起手，系统原生上滑 ≥80pt 后停住约 0.26s ⇒ 日志 `上滑停驻 观察起手` → `上滑停驻 达阈值` → `上滑停驻 悬停确认 … 停稳 0.26s 才确认` → `右上角占位框 显示`（高亮「松手悬挂」）；松手 ⇒ `上滑停驻 松手（已就绪，无需卡片接触）⇒ 直接悬挂右上角` + `上滑停驻 收成小窗 …` + `形态 右上挂靠`；普通快速上滑回主屏（未停稳 0.26s）不弹占位框、正常回主屏。
    - **同 App 去重**：小窗开着时日志应有 `去重 tick 槽=… 目标=<A> 布局=… 前台=… 命中布局=… armed=…` 与 `去重 已就绪（目标当前不在系统全屏前台） … 依据=系统显示布局`；回桌面后从图标/多任务全屏打开同名 App A ⇒ `去重 同名 App 全屏重开 ⇒ 关闭小窗（保留全屏） 槽=… 目标=<A> 布局=… 前台=<A>` + `[host] 多会话 关闭会话（保留 App 前台）` + `[window] close 槽=…`，小窗关闭、全屏 A 正常显示（不黑屏/不改后台/不安全模式）；不同名 App 全屏打开不触发；小窗全关 ⇒ `去重 监控停止（无打开窗口）`。
    - 若日志里 `去重 tick` 显示 `布局=<nil>` 或 `命中布局=0` 而全屏 A 已打开：把 `Slip-Diagnostic.log` 末尾发我（说明 SpringBoard 16.4.1 的布局元素标识格式不同，需要按实际输出调解析）。

25. **圆弧拉伸手柄收口（v0.1.70 → v0.1.71）**：
    - 浮卡时两枚圆弧贴近卡片底角外侧 `SLCornerGripGap=-4pt`（日志 `角落拉伸手柄 … 间隙-4 …`）；
    - 浮卡静置 3s 无触摸 ⇒ 日志 `角落手柄 静置 3s 自动淡出隐藏（触摸浮卡再出现）`，两弧淡出+缩小后隐藏；
      再触摸浮卡任意位置 / 把手 / 圆弧 ⇒ `角落手柄 触摸唤醒（重新显示）`，两弧重新出现并开始新一轮 3s 计时（拖动/拉伸过程中不隐藏）；
    - 卡片靠近屏幕左/右边缘 ≤**20pt** 才隐藏近侧圆弧（只显对侧，日志 `角落手柄 侧显隐 右=… 左=…（近左边缘 ⇒ 只显右弧）`）；
      卡片底边距屏幕底部 ≤**20pt** 才两弧都隐藏（`近底边缘 ⇒ 两弧都不显`）。

24. **同 App 只留一个实例：全屏重开同名 App ⇒ 关掉悬挂小窗（v0.1.69 → v0.1.71 改系统显示布局判据）**：
    - 先把 App A 开成小窗（如从桌面下角上滑或上滑悬停悬挂），此时系统显示布局 = 桌面 ⇒ 日志 `去重 已就绪（目标当前不在系统全屏前台） … 依据=系统显示布局`；
      再从图标 / 多任务全屏打开 App A（系统显示布局切到 A 的全屏元素）：
      日志应出现 `去重 同名 App 全屏重开 ⇒ 关闭小窗（保留全屏） 槽=… 目标=<A> 布局=<A…> 前台=<A>` +
      `[host] 多会话 关闭会话（保留 App 前台） 剩=…` + `[window] close 槽=…`，小窗关闭、全屏 A 正常显示（不黑屏、不被切后台、不进安全模式）；
    - 开窗 1s 内或目标一开窗就在系统全屏布局里（如上滑悬停直接悬挂 A，布局未离开 A）⇒ 不算重开、不触发去重；
    - 悬挂的是 App B 而全屏打开 App A（不同名）⇒ 不出现 `去重 …`，B 小窗保持显示；
    - 全部小窗关闭后监控自动停：`去重 监控停止（无打开窗口）`。

23. **底部中段上滑悬停触发（v0.1.60 ~ v0.1.69；v0.1.70 移除，v0.1.71 恢复并收紧）**：
    - v0.1.71 恢复注册 `SLHomeSwipeSystemGestureRecognizer`：全屏普通 App 底部中段起手、上滑 ≥**80pt** 停稳 **0.26s**（13×0.02s 采样，漂移 ≤10pt、窗口内上移 ≤6pt）⇒ 右上角占位框高亮「松手悬挂」，松手直接收成右上角悬挂小窗；停稳前松手 / 回落 <40pt 不干预（系统正常回主屏）；普通快速上滑回主屏照常（确认前不锁系统手势）；
    - 当前小窗入口：左下 / 右下角上滑（触发区）、下角长按 0.28s 开选择器、全屏 App 上滑悬停、外部通知 `com.yxh41.slip.open` / `com.yxh41.slip.close`；
    - 安全模式回归：降级钩子只应出现 `[keeper] 降级钩子进入 … 受保护=… reasons=…`（不关窗）；若仍进安全模式，把 `Slip-Diagnostic.log` 末尾和 `SpringBoard` 的 `.ips` 发我。

22. **只在桌面有效果（v0.1.59）**：
    - 桌面触发时 `open bundle=… 前key=SBHomeScreenWindow` 属误触发（v0.1.59 起桌面应直接 `hitTest 拒 … 前台=<none>` 不触发）；
      全屏 App 里底部中段才会 `hitTest 命中 … 前台=<具体 App>` → `长按确认` → `上滑≥40pt`。
    - 打开选择器/设置页或控制中心时 `hitTest 拒 … 遮挡=1`（2090 窗让位，不抢它们的触摸）。

21. **上滑停驻确认被系统抢走（v0.1.58）**：
    - 启动后日志 `[window] 上滑停驻窗口 就绪 level=1001.5 bounds=390x844 区=底100pt …（静止按压0.06s + 上滑40pt）`。
    - 若只有 `触摸 Began` 而没有 `长按确认`：看紧随的 `确认前松手`（抬手太快）、`触摸被取消（系统手势接管）`（系统手势抢走触摸）、
      `按压确认未成立`、`0.06s 内移动 ≥26pt ⇒ 让给系统主屏手势`（起手滑太猛）；正常成功路径仍为 `长按确认` → `上滑≥40pt` → `收成小窗` → `右上角悬挂提示 显示`。

20. **上滑停驻按日志放宽（v0.1.56→v0.1.57）**：
    - 启动后日志 `[window] 上滑停驻窗口 就绪 level=1001.5 bounds=390x844 区=底100pt …（静止按压0.15s + 上滑40pt …）`。
    - 全屏 App 下从屏幕底部中段（x 117~273、底 **100pt**）**轻顿一下（约 0.15s，手不用完全静止）** 再上滑 ≥40pt。
    - 日志对照：`0.15s 内移动 ≥26pt ⇒ 让给系统主屏手势` = 起手太快（滑太猛），换成先轻顿再滑；`hitTest 拒 … 前台=<none>` = 真在主屏
      （无前台 App，正常不触发）或锁屏；`按压确认后松手 上滑=…pt（需 40pt）` = 按住了但没继续上滑够；成功看
      `长按确认 前台=…` → `上滑≥40pt ⇒ 收成 Slip 小窗 + 右上角悬挂提示 前台=…` → `收成小窗 槽=… 目标=…` → `右上角悬挂提示 显示 …`。

19. **上滑停驻无效果排查（v0.1.56）**：
    - 启动后日志应有 `[window] 上滑停驻窗口 就绪 level=1001.5 bounds=390x844 区=底56pt …`。
    - 全屏 App 下手指按住屏幕底部中段（x 117~273、底 56pt）不动 ≥0.25s，再上滑 ≥40pt。
      - 若日志是 `上滑停驻 0.25s 内移动 ≥8pt ⇒ 让给系统主屏手势`：起手就滑了，需先静止按住 0.25s 再滑。
      - 若日志是 `上滑停驻 hitTest 拒 …`：看 锁屏/有窗/前台/bounds 哪项不对。
      - 若连 `hitTest 命中`/`触摸 Began` 都没有：手势窗层级仍不够或被更高窗口盖住，把日志发我。
      - 成功后依次出现 `上滑停驻 长按确认 前台=…` → `上滑停驻 上滑≥40pt ⇒ 收成 Slip 小窗 + 右上角悬挂提示 前台=…` → `上滑停驻 收成小窗 槽=0 目标=…` + `右上角悬挂提示 显示 …`。
