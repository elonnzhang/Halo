# Halo 设置看板设计文档

本文档定义 Halo 设置面板（`HaloApp/SettingsWindow.swift` 承载）的信息结构、配置项与默认策略。设计目标是让用户在不理解内部概念的情况下，能快速完成"如何召唤 Halo、Halo 如何呈现、在哪些应用里被抑制"的基础设置。

## 1. 总体结构

窗口采用固定 200pt 的原生列表侧栏和独立详情区：macOS 26 及以上由系统分栏视图呈现为悬浮玻璃列，更早的系统使用手工分栏加材质底。默认 960 × 760，最小 900 × 640。保留标准窗口按钮和顶部拖动区域，逻辑窗口标题随页面切换。设置、Halo Studio、练习模式（Practice Arena）、Pin 选择器与欢迎引导均采用统一的多显示器辅助窗口定位（`SecondaryWindowPlacement`）：按含外边缘的闭区间归属规则路由到光标所在屏幕；其中设置、Halo Studio、练习模式与 Pin 选择器会自动按该屏幕 `visibleFrame` 适配与钳位（在 1280×800 紧凑屏或竖屏上不会裁剪溢出，且全屏窗口不受钳位干扰），并在显示器拓扑、分辨率或缩放变化（`NSApplication.didChangeScreenParametersNotification`）时实时重新钳位已打开的窗口（保留贴边/平铺窗口位置，切回更大屏幕时自动恢复各窗口的 `defaultMinContentSize` 最小尺寸下限），无边框的欢迎引导蒙层则按目标屏幕完整 `screen.frame` 全屏铺展。重新打开已运行的 Halo 会显示设置并保留本次会话调整过的尺寸：窗口已可见或已最小化时原地前置/取消最小化，不跳回屏幕中心；仅从关闭状态打开时在光标所在屏幕居中，关闭窗口时会清除当前活跃的 Toast。

每个页面的页头（图标、标题、一行说明和页面操作）固定在详情区顶部，没有描边和底色。页面内容从页头下方滚过时，macOS 26 及以上用系统滚动边缘效果把经过的内容模糊并淡出到背景色，页头的文字和控件保持清晰、可以点击；更早的系统上页头静止排在内容上方。「操作」与「排除应用」两页的列表在卡片内滚动，没有内容经过页头。

| 侧栏页面 | 内容 |
|---|---|
| 召唤与切换（默认页） | 快捷键、召唤位置、双击、导航以及当前场景入口 |
| 外观 | 主题、背景、音效、触觉反馈、方向光束、可读性与演示模式、轮盘布局与 ALL 网格 |
| 应用与场景 | 场景（含一键启动场景）、槽位绑定、环境色、排序方式与自动切换规则（含显示器触发器） |
| 操作 | 为各应用管理操作弧的自定义操作（上限 3 条 + 快速模板 + 零 AX 类型） |
| 排除应用 | 在指定应用内暂停召唤 Halo |
| 系统 | 登录自启、语言、使用引导、练习模式、配置体检与导出诊断日志 |
| 关于 | 版本、链接、运行信息、内置快捷键速查表、诊断与排序洞察（含 7 日应用星图与匿名调试快照导出） |

支持使用国际键盘布局感知的 `⌘1`–`⌘7` 快捷键在七个侧栏页面间直达切换（兼容 AZERTY / QWERTZ / Dvorak / Dvorak-QWERTY `⌘` / JIS / 数字小键盘 / 西里尔与拼音输入法），以及全局 `⌘/` 随时打开快捷键速查表（当存在模态弹窗或正在录制快捷键时自动屏蔽，避免在背后误触）。

## 2. 召唤与切换、外观、系统

三个页面直接从侧栏进入（也可按 `⌘1`、`⌘2`、`⌘6` 直达），使用原生分组表单。快捷键录制时，按 Esc、点击取消或离开页面会结束录制；录制期间按下的 `⌘1`–`⌘7` 会转发给捕获框作为快捷键输入，不会误切侧栏页面。导航分组末行显示当前场景名，点击可进入「应用与场景」。

### 2.1 召唤位置与场景设置

| 配置项 | 位置 | 控件 | 默认 | 说明 |
|---|---|---|---|---|
| 槽位数量 | 应用与场景，当前场景 | Segmented(`4 / 6 / 8 / 10 / 12`) | `8` | 决定 Halo 一次性展示的方向数 |
| 召唤位置 | 召唤与切换 | Segmented(`光标 / 屏幕中心`) | `光标` | 影响召唤后视线/手感的连续性 |
| 频次模型 | 应用与场景，当前场景 | Segmented(`MFU / Balanced / MRU`) | `Balanced` | 控制空槽如何被自动填充：高频优先、混合、近期优先 |

设计说明：
- 槽位数量改变会立即触发 `AppDelegate.applyPreferences()` 重排绑定，因此提供 `4–12` 即可，过多反而破坏角度可辨识度。
- "频次模型"在「应用与场景」中直接展示，并由每个场景独立保存；可从「召唤与切换」直接进入「应用与场景」。

### 2.2 触发键

| 配置项 | 控件 | 默认 | 说明 |
|---|---|---|---|
| 召唤快捷键 | Chord capture | `⌘⌥ Space` | 按下召唤、松开提交所在槽位；录制期间同时暂停全局 Carbon 热键与 `DoubleTapMonitor`（完成、按 `Esc`/取消、窗口失焦或关闭时自动恢复）；若绑定到常见系统占用快捷键（如 `⌘Space`、`⌃Space`、`⌘Tab`、`⌘Q`/`⌘W`/`⌘C` 等），行下展示非阻塞琥珀色冲突提示；若系统级注册失败（已被其他应用或 macOS 占用），行内展示注册失败警告，点「重置」可重试注册 |
| 重置到默认 | Button | — | 回到 `⌘⌥ Space` |
| 双击触发键 | Popup | `⌘ Command` | 第二条触发路径所用的键，见下表五选一 |
| 双击间隔 | Slider `0.15 – 0.50s` | `0.30s` | 两次点按之间必须落入的窗口；超出视为单击，不召唤 |

#### 双击触发键候选

| 选项 | 显示标签 | 状态查询源（25 Hz 被动 HID 轮询，零 AX） | 适用 |
|---|---|---|---|
| `.leftOption` | `⌥ Option (Left)` | `CGEventSource.flagsState(.combinedSessionState)`（`NX_DEVICELALTKEYMASK`, `0x20`） | 重度使用 `⌘` 类编辑快捷键的人，把左 ⌥ 让给 Halo |
| `.rightOption` | `⌥ Option (Right)` | `CGEventSource.flagsState(.combinedSessionState)`（`NX_DEVICERALTKEYMASK`, `0x40`） | 中文输入习惯用左手、右手 ⌥ 几乎空闲的人 |
| `.command` | `⌘ Command` | `NSEvent.modifierFlags.contains(.command)` | 默认；与现有 `DoubleTapMonitor` 行为一致 |
| `.control` | `⌃ Control` | `NSEvent.modifierFlags.contains(.control)` | 接受 emacs 风格 `⌃` 习惯，且不常用 Mission Control 自定义快捷键的人 |
| `.middleMouse` | `Mouse 3 (Middle)` | `NSEvent.pressedMouseButtons`（中键位 `1 << 2`） | 配有可编程鼠标的桌面用户；可绕开所有键盘修饰冲突 |

交互逻辑：
- **主触发**：按住自定义 chord 召唤 Halo，移动鼠标/方向键到目标扇区，松开任一修饰键提交。
- **辅助触发**：单独双击上面选中的键。`DoubleTapMonitor` 通过 25 Hz（40 ms，10% 合并容差）`Timer` 被动轮询硬件状态，并使用单调时钟 `ProcessInfo.processInfo.systemUptime` 计算首次点按时长与双击间隔（不受系统时钟跳变影响）；系统睡眠/唤醒时自动重置瞬态状态机。按住第二次期间可继续导航，松开即提交；修饰键组合尾键松开、长按超时、命中白名单抑制或在按住期间取消/提交后，需先完全松开触发键才会重新进入待机。
- 左/右 Option 通过 `CGEventSource.flagsState(.combinedSessionState)` 读取设备相关位掩码（`NX_DEVICELALTKEYMASK = 0x20` / `NX_DEVICERALTKEYMASK = 0x40`）区分，不依赖 `NSEvent.modifierFlags`（后者仅暴露设备无关高位），并将对侧 Option 与其它修饰键一并视为组合键而拒绝误触。
- 中键路径不依赖任何 modifier，因此和键盘组合键完全正交；但与浏览器/终端的"中键粘贴 / 新标签"语义冲突，UI 上需提示用户先在白名单里排除这些 App。
- chord capture 行 chip 在采集态使用 Liquid Glass tint（系统强调色），明确"现在请按下组合键"，并支持 ANSI 标点、方向/导航键与 `F1–F20` 的完整键名显示及 VoiceOver 快捷键朗读；捕获框失去焦点时安全取消录制，不会触发「取消」按钮反弹。

设计建议：
- chord 至少需要一个修饰键，否则 capture 视图直接 `NSSound.beep()` 拒绝。
- 默认 `⌘⌥ Space` chord + `⌘` 双击的组合保留现状，已升级用户无感知。新增的左右 Option / Control / Mouse 3 选项默认收起在 Popup 后面，避免新用户被淹没。
- 不建议主 chord 默认是 `⌥ Any`（与 IDE 冲突太严重，见 §4 白名单设计动机）。
- 选择 `.middleMouse` 时，"双击间隔"语义仍然成立——两次中键按下之间必须落入窗口；这是和键盘路径行为对齐的关键。

实现钩子：
- `AppPreferences` 持有 `doubleTapTrigger: DoubleTapTrigger` 枚举与 `doubleTapGap`（沿用 `cmdDoubleTapGap` 存储键以保持迁移兼容）。
- `DoubleTapMonitor` 使用统一的 25 Hz 被动 HID 轮询 `Timer`（无需事件 tap、无需辅助功能权限）：左/右 Option 及其修饰键冲突检测从单次 `CGEventSource.flagsState(.combinedSessionState)` 快照原子读取，⌘/⌃ 及其修饰键冲突检测从单次 `NSEvent.modifierFlags` 快照读取，中键查询 `NSEvent.pressedMouseButtons`，计时统一基于单调 `ProcessInfo.processInfo.systemUptime`。
- 切换 `trigger` 或系统睡眠/唤醒时仅重置内部状态机（`resetState()`），无需重建事件 tap 或重启定时器。

### 2.3 导航与切换

Halo 召唤后，除了"移动鼠标到目标方向"这条主路径外，还提供两条辅助选择路径：

| 配置项 | 控件 | 默认 | 说明 |
|---|---|---|---|
| 滚轮切换槽位 | Toggle | 开 | 鼠标滚轮 / 触控板双指上下，按滚动方向在当前 Halo 内依次切换槽位 |
| 数字键提交 | Toggle | 开 | 直接按 `1 2 3 … 9 0 - =` 选中并提交对应槽位，等价于松开触发键 |
| 召唤时高亮 frontmost | Toggle | 开 | 召唤瞬间把"选中"落在当前 frontmost App 所在的槽；该 App 未被 pin 时回落到 12 点方向 |

交互逻辑：

- **滚轮切换**：以"选中槽"为锚点，向下滚（`deltaY < 0`）顺时针前进一格，向上滚（`deltaY > 0`）逆时针。需要做事件去抖（建议 `> 4` 行才视为一次"切换"），避免触控板惯性滚出多格。滚动期间不消费事件转发给系统，因为 Halo 是 overlay 焦点窗，无下游接收方。
- **数字键映射**：`1 2 3 4 5 6 7 8 9 0 - =` 对应槽 1–12。槽位数量小于 12 时多余键无效；按下任一映射键即立即提交，与"松开触发键提交"语义一致。
  - 数字键提交不要求继续按住触发键，但触发键仍在按下态时按数字键，也走同一路径，方便单手操作。
  - `0 / - / =` 在国际键盘上位置一致，无需根据 layout 适配。
- **从当前应用开始滚动**：召唤时如果 frontmost 的 bundle ID 在 `pinnedBundleIDs` 中，把它对应的 slot index 设为初始选中；否则用 slot 0（北向）。这让"先 Halo，再滚一格切回上一个 App"成为可能。

实现钩子：
- `AppPreferences` 增 `scrollToSwitch: Bool` / `numberKeyCommit: Bool` / `highlightFrontmostOnSummon: Bool`。
- `HaloState` 暴露 `advanceSelection(by: Int)` 与 `commit(slotIndex: Int)`，由 `HaloWindow` 的 scrollWheel / keyDown 事件转发调用。
- 召唤路径里把"初始选中索引"从硬编码 0 改为基于 frontmost 计算。

### 2.4 外观与轮盘布局

| 配置项 | 控件 | 默认 | 范围 | 说明 |
|---|---|---|---|---|
| 面板大小 | Slider `x` | `1.00x` | `0.80 – 1.50`，step `0.05` | 一个统一的缩放系数，乘到下面三项之上 |
| Halo 直径 | Slider `pt` | `380` | `280–440` | 整个圆环外径（缩放前的基准值） |
| 图标尺寸 | Slider `pt` | `48` | `36–64` | 单个 App 图标大小（缩放前的基准值） |
| 图标到圆心距离 | Slider `pt` | 自动 | `iconRadiusBounds` 计算 | 图标在径向上的位置（缩放前的基准值） |
| 重置布局 | Button | — | — | 一键回到默认四联值（含 `1.00x`） |

设计说明：
- "面板大小"是一个**渲染期统一缩放**，等价于在 Halo 视图根节点套一个 `scaleEffect(panelScale)`，不会改变三项基准 slider 的存储值。这样高 DPI 显示器、低视力用户能一键放大，而不破坏精细微调过的直径/图标尺寸比例。
- 布局变更不会立刻在设置面板内预览，需要"召唤一次 Halo"才能看到。在 Section footer 用 callout 提醒：`Summon Halo to see size changes take effect.`
- "图标到圆心距离"的上下限随 Halo 直径与图标尺寸动态变化（避免图标互相重叠或滑出环外），由 `AppPreferences.iconRadiusBounds` 计算，UI 端不允许越界。
- `panelScale` 取 `0.80 – 1.50`：再小会让 hit-test 扇区角度精度不足，再大会在 13" 屏幕上溢出可见范围。

### 2.4.1 ALL 网格

位于「外观」页轮盘布局下方，控制 ALL 的透镜蜂窝。

| 配置项 | 控件 | 默认 | 范围 | 说明 |
|---|---|---|---|---|
| 边缘倾角 | Slider `°` | `27°` | `0 – 60`，step `1` | 图标在屏幕边缘转离视线的最大角度；`0` 为平面 |
| 匹配屏幕比例 | Switch | 开 | — | 开启时透镜椭圆取屏幕宽高比（上限 `2.2`） |
| 椭圆比例 | Slider | `1.60 : 1` | `1.00 – 2.20`，step `0.05` | 仅在关闭「匹配屏幕比例」时显示；沿屏幕长边拉伸，`1 : 1` 为正圆 |
| 边缘透明度 | Slider `%` | `36%` | `0 – 80%`，step `2%` | 离中心越远越淡，沿同一椭圆计算；`0` 不淡化。只影响显示，不影响点击 |
| 重置 ALL 网格 | Button | — | — | 恢复以上四项默认值 |

存储键：`halo.prefs.allNew.tilt`、`halo.prefs.allNew.ellipseAuto`、`halo.prefs.allNew.ellipseRatio`、`halo.prefs.allNew.rimFade`。修改后 ALL 打开时即时生效。

### 2.4.2 Halo Studio 主题工坊

「外观 → 打开主题工坊」会显示当前场景的独立草稿。可以试用内置风格、一键切换离线 OKLCH **Theme Forge** 五套精选预设、通过 3 档氛围选择器（**鲜活 / 静谧 / 午夜**）实时按当前色相重调和，或点击「随机色相生成」按黄金角步进生成新配色（`⌘Z` 撤销），拖动控制点设计轮廓（控制点与滑块支持 VoiceOver 可调步进与百分比朗读，高对比度模式下同步强化「已编辑」胶囊、色块与缩略图磁贴描边以及轮廓拖拽手柄双层外缘，并将本地生成工具按钮组纳入原生 Liquid Glass 容器），为单个应用设置外缘、颜色、图标比例和底座，并使用本地图片作为纹理或背景。全屏预览仅用于体验选中反馈。时钟和 Agent 状态在召唤后停留约 400 ms 时显示，并自动避开轮盘与操作弧；拖动小组件支持中断恢复与避让落位（不会跳进轮盘或保存被遮挡的坐标），当两个小组件均处于默认位置时「还原位置」按钮保持禁用。状态组件仅反映工坊发起的任务。

在「单瓣」页，画布上的白框标出当前应用。点击应用菜单旁的箭头或按 `⌘[`、`⌘]`，按槽位顺序循环切换应用，跳过空位和重复应用。缩小预览后，若当前应用被隐藏，点「显示全部槽位」即可重新定位。主动选中预览范围外的应用时，画布会自动恢复实际槽位数。全屏试选后仍可继续编辑原应用。单瓣和轮廓编辑都可以点「完成」返回轮盘页。生成任务运行时，`Esc` 优先取消生成，其他时候可用它结束编辑。

每个场景拥有独立的草稿和撤销历史，单瓣滑块按「应用 + 属性」合并连续拖动撤销步骤。锁定限制生成修改，手动仍可编辑。导入和生成只更新预览，点击「应用到场景」才保存；导入或生成非轮廓主题时自动重置 `showHandles`，避免残留轮廓控制点叠加在非轮廓画布上。详见 [主题工坊设计](superpowers/specs/2026-12-23-halo-studio-design.md)。

### 2.5 反馈、可读性与演示模式

「外观」页顶部与「可读性」分组提供以下已落地的感官反馈与演示辅助开关：

| 分组 | 配置项 | 控件 | 默认 | 说明 |
|---|---|---|---|---|
| 顶部常规 | 启用音效 | Toggle | 开 | 控制召唤、切槽与提交时的系统音效（`soundEffectsEnabled`） |
| 顶部常规 | 触觉反馈 | Toggle | 开 | 跨瓣滑动、切换 Action Arc、提交与 ALL 边界回弹时的零权限触控板反馈；需 Force Touch 触控板（`hapticFeedbackEnabled`） |
| 顶部常规 | 方向光束 | Toggle | 开 | 从中心 hub 向悬停槽位投射柔和的身份色窄角光束；随 Reduce Motion 自动隐藏（`directionalBeamEnabled`） |
| 可读性 | 常显应用名称 | Toggle | 关 | 无需悬停，在轮盘外缘常显精简应用名（`alwaysShowSlotLabels`） |
| 可读性 | 大号数字编号 | Toggle | 关 | 放大单环外缘 `1–9` 快捷键数字编号，便于快速扫视（`largeSlotNumbers`） |
| 可读性 | 高对比模式 | Toggle | 关 | 增强轮盘底板、描边与文字对比度；系统开启「增强对比度」时自动激活（`highContrastWheel`） |
| 可读性 | 演示模式（Presenter mode） | Toggle | 关 | 适合录屏或演示：通过只读有效属性临时常显应用名称、放大槽位数字并强化方向光束，**不覆盖**上述真实偏好，关闭后立刻无损恢复原设置（`presenterModeEnabled`）；开启期间受影响的外观开关（方向光束、常显应用名称、大号数字编号）轻微弱化并显示「当前由演示模式临时覆盖」行内提示；也可在菜单栏直接快速切换 |

以下动效开关仍保留为后续设想：

| 待引入项 | 类型 | 建议默认 | 说明 |
|---|---|---|---|
| 启用旋转动画 | Switch | 关 | 召唤/切换时圆环转入；与"响应优先"的产品价值有冲突，默认关 |
| 鼠标移出环外取消选中 | Switch | 开 | 防止鼠标越界仍然提交 |
| 隐藏当前 Halo 名称 | Switch | 关 | 控制圆心是否显示选中 App 名称 |

### 2.6 启动、使用引导与诊断

| 配置项 | 控件 | 默认 | 说明 |
|---|---|---|---|
| 开机自启 | Toggle | 关 | 通过 `LoginItemManager.apply(enabled:)` 注册 / 注销 `SMAppService.mainApp` 登录项（macOS 13+）；页面显示或窗口重新获得焦点时与 `SMAppService.mainApp.status` 实时同步，操作失败时按系统真实状态自动回滚并弹出 Toast 提示，处于 `.requiresApproval` 状态时在行下展示警告与「打开登录项…」按钮直达系统设置 |
| 重播欢迎引导 | Button | — | 重新展示多步 onboarding（`WelcomeWindow` + `OnboardingView`，瞄准步每次命中目标后附带 `0.42s` 稳定守卫，期间屏蔽点击、键盘与 VoiceOver 激活以防覆盖提交动效或误触下一目标） |
| 重置 onboarding 蒙层 | Button | — | 让首次召唤的浮层提示再次出现；尚未显示过时按钮保持实时禁用态，点击重置后弹出 Toast 确认「下次召唤 Halo 时将再次显示首次引导提示」 |
| 练习模式 | Button | — | 打开 Practice Arena 交互轮盘练习窗口（窗口高度自动按屏幕 `visibleFrame` 适配，在 1280×800 等紧凑屏幕上自动切换为紧凑可滚动布局并在纵向滚动时停用滚轮切槽；完整支持全键盘访问（Full Keyboard Access）、目标与结果 VoiceOver 播报以及色彩记忆模式的 VoiceOver 选项操作；命中/失误反馈采用适配浅色、深色与高对比度外观的 WCAG-AA 配色，并异步预热槽位图标），内置窗口内场景切换菜单与 `⌘[` / `⌘]` 快捷切换（可按任意场景及其专属 Studio 主题练习，不改动全局 `activeProfileID`），支持 `⌘1`–`⌘3` 切换练习模式（引导 / 速度训练 / 色彩记忆）、`⌘R` 重新开始、`⌘C` 复制结算成绩摘要，并记录各模式个人最佳纪录、最近 12 局反应时间趋势折线图与连击统计（最快中位/单次反应时间、最佳准确率、最长连击，并可按模式或全部清除本机纪录） |
| 配置体检（Config Doctor 2.2） | Button | — | 异步离主线程扫描（`ConfigDoctorSheet.rescan()`）失效固定槽位、白名单、已卸载应用动作、失效自动切换触发应用、跨场景冲突（被遮蔽）的前台应用与显示器自动切换规则，以及 **Action Arc 2.0 失效动作路径/链接**（`openFolder` 路径为空、含控制字符、使用相对路径/`~otheruser` 或目标非普通目录——含普通文件、脚本与 `.app` 等包目录；`openURL` 链接无效、含控制字符或使用 `file:`/`javascript:`/`data:`/`vbscript:`/`blob:`/`about:`/`applescript:` 等高危协议）；勾选对应分类后精准清理坏项并保留同应用下其它健康配置，支持按 `Esc` 关闭 |
| 导出诊断日志 | Button | — | 导出本地诊断日志（含 Halo/macOS 版本与硬件信息），以 `0600` 权限原子写入 `~/Downloads/Halo-diagnostic-<ts>.log`（同名冲突自动递增 `-2.log` 后缀且不覆盖已有文件）并在 Finder 中选中 |

> 匿名调试快照导出（**Export Debug Snapshot…**）位于 **关于 → 诊断与排序洞察（Diagnostics & Insights）** 查看器顶部，详见 §5。

设计说明：
- 隐藏 Dock 图标在 Halo 中是**默认开启**的（应用以 `.accessory` 政策运行），无需暴露开关。打开设置时临时升级为 `.regular` 使窗口可见，关闭后回到 `.accessory`。
- 因此参考文档中"隐藏 Dock 图标"的警告不适用 Halo，但需要在 Welcome 文案里说明菜单栏图标是唯一入口。

### 2.7 语言

| 配置项 | 控件 | 默认 | 说明 |
|---|---|---|---|
| 显示语言 | Popup(`系统 / English / 简体中文`) | `系统` | 写入 `AppleLanguages` 偏好，需重启生效 |

footer 必须明确："Restart Halo for the language change to take effect."

## 3. 应用与场景、操作

### 3.0 场景切换器

「应用与场景」页顶部是场景（profile）切换器：所有场景以**自动换行的胶囊（chip）**排列，不再横向滚动，所以无论有多少个场景都全部可见，也不需要任何"可以滚动"的提示。切换器随页面纵向滚动，不固定在顶部；窗口变宽时胶囊自动并入更少的行（换行规则见 `FlowGeometry`，由 `FlowGeometryTests` 覆盖）。

| 元素 | 行为 |
|---|---|
| 胶囊 | 色点 + 名称；高 28pt、间距 8pt、最宽 176pt（更长的名称截断，悬停提示显示全名、模式与显示器触发摘要）。选中态用场景环境色的淡底与描边，未设环境色时为中性灰，与下方卡片同色 |
| 单击 / 双击 | 单击立即切换；双击就地重命名（回车提交、Esc 取消；点击其它胶囊或离开本页会保留已输入的名称）。双击未选中的胶囊时，第一下已切换到它（与 Finder 一致）；只想改名不切换，用右键菜单或辅助功能的「重命名…」 |
| 拖动 | 拖到另一个胶囊上即移到它的位置，并显示插入标记。顺序即召唤时 Tab / ⇧Tab 切换场景的顺序 |
| 右键菜单 | 未选中的胶囊多一项「切换到 …」，此外提供 **一键「启动场景」（Launch Scene）**、重命名、复制、左移 / 右移调序、删除（至少保留一个场景）；胶囊同时提供对应的辅助功能操作 |
| 「⋯」菜单 | 管理当前场景：启动场景、重命名、复制、左移 / 右移调序、分享卡片（`ProfileCardSheet` 默认自动匹配当前系统的浅色 / 深色外观，异步非阻塞加载应用图标与元数据，支持 `⌘C` 复制图片与 `Return` 导出 `@2x` PNG）、导入导出（`.haloprofile` 导入在选定文件后离主线程异步读取、解码并检测应用安装状态构建预览，进行期间禁用重复导入入口；导入与导出完成后均弹出轻量 Toast 确认）与删除 |
| 键盘 | 胶囊用按钮实现：打开系统的「键盘导航」后可用 Tab 聚焦、空格切换 |
| `＋ 新建` | 紧跟最后一个胶囊，弹窗新建（空白或复制当前场景）。新建或复制后自动切换到新场景 |
| 顶部一行 | 左侧页面标题，右侧场景计数、「显示 ALL」开关与管理菜单 |

**一键启动场景（Launch Scene / Scene Portal）**：按固定顺序批量启动该场景所有已固定但尚未运行的应用（纯本地零 AX；已运行的应用保持原样）。两条入口的反馈策略有所区分：
- **设置 → 应用与场景**（场景胶囊右键菜单或辅助功能操作「启动此场景」）：批量启动结束后在设置窗口内弹出 Toast 摘要（展示新启动、已运行或失败数量）。
- **菜单栏**（「启动场景」/「启动「<场景名>」场景」）：执行静默后台批量启动，不弹 Toast，结果直接写入本地活动日志（`HaloLog.switcher`）。

### 3.1 当前场景卡片与自动切换规则

场景切换器下方的卡片跟随当前场景的环境色。

- 左侧小圆 + `circle.dashed.inset.filled` 系统符号
- 中部：当前场景名称 + 摘要文案 `N pinned · M slots`
- 右侧提供逆时针 / 顺时针固定槽位旋转按钮（`↺` / `↻`，仅在「常用排行与固定」模式且存在固定槽位时显示）及 destructive "Clear all" 按钮（弹确认 Alert）
- **空间记忆模式（Spatial memory mode）**：在「常用排行与固定」来源下按场景开关；开启后未固定槽位保持空位不再按 7 天频次自动填充或重排，静息态轮盘也不渲染常显标签（悬停或演示模式开启时仍正常显示），设置随 `.haloprofile` 导出导入与复制场景保留。
- **自动切换规则（Auto-Switch Rules）**：可为每个场景配置前台应用触发列表与 **显示器触发器（Display Trigger）**（`任意` / `仅内置屏幕` / `外接显示器`，对应 `BindingProfile.displayTrigger`）。同一非 `任意` 显示器触发器由单个场景独占，分配给新场景时会自动从原场景移出并弹出 Toast 提示（与前台应用触发器保持一致）。全局自动切换关闭时，即使场景仅配置了显示器触发器也会展示「自动切换已暂停」提示。开启全局自动切换后，外接显示器插拔（500ms 防抖）或触发应用激活时自动切到对应场景；显示器触发器随 `.haloprofile` 导出与导入保留。

### 3.2 绑定轮盘

`BindingWheelView` 居中渲染当前槽位预览（每个槽位提供本地化的 1-based VoiceOver 编号标签与操作提示）：

- 点击空槽 → 弹出 `AppPickerSheet`（与召唤轮盘空槽 `PinPickerView` 共用 `AppListPicker`，异步离主线程扫描应用目录并加载图标、绝不阻塞主线程，支持模糊与首字母缩写排序；输入搜索词时最佳匹配磁贴以强调色边框/底色高亮并附带 VoiceOver「最佳搜索匹配，按 Return 键即可选择」提示；按 `Return` 直选首个匹配项，按 `Esc` 先清空搜索词再关闭；打开空槽选择器时锁定来源场景 ID，确认后通过 `setPinnedBundleID(_:at:for:)` 写入原场景，即使期间前台应用或外接显示器触发了自动切场景也不会误写入其它场景）
- 点击已 pin 槽位 → 弹出 `SlotEditPopover` 操作菜单（修改 identity color / 单步逆时针或顺时针调位 / 直达该应用的 Action Arc 自定义操作编辑入口 / 取消 pin）；颜色选择器默认实时展示应用提取的真实识别色，仅在用户实际改色时才写入覆盖值，不产生误写；同时支持拖放互换与 VoiceOver 旁白单步调位操作
- 空槽在召唤时由频次模型自动填充

### 3.3 隐藏 Pin

当用户调小 `Slot count` 后，超出新槽位数的 pin 不会被丢弃，而是进入 `overflowPinnedBundleIDs`，在 "Hidden pins" Section 列出。提升槽位数后会自动回流。

### 3.4 操作页（Action Arc 2.0）

点击「添加应用」后选择应用，右侧进入该应用的多动作管理列表：

- **侧栏计数、右键菜单、`⌫` 删除与安全撤销**：左侧应用列表为每个已配置应用显示等宽动作计数徽标，未安装应用使用对齐的 `app.dashed` 占位图标；行右键菜单提供「添加自定义操作…」「在访达中显示」「复制 Bundle ID」与「移除此应用的所有自定义操作」；选中行按 `⌫` 可快捷删除该应用的全部自定义操作。删除单条或全部自定义操作后均弹出 5 秒**撤销（Undo）** Toast，撤销时以合并方式还原（单条按原位置插回、全部还原与新增项去重合并），绝不覆盖 5 秒窗口内对同一应用做出的后续新增或编辑。
- **上限、容量、复制与排序**：每个应用可绑定**最多 3 条自定义动作**（列表中展示 `N/3` 计数），在 Action Arc 上与 3 枚内置芯片组成 4–6 枚芯片并支持 `1–6` 数字键直选；列表中可通过上移 / 下移按钮调整顺序（同步决定操作弧 `4`/`5`/`6` 键映射），也可通过行按钮或右键菜单一键**复制**动作（达上限自动禁用）；超出前 3 条的既有配置不会显示在操作弧上。非 AppleScript 动作会随 `.haloprofile` 隐私安全导出并无损导入（不覆盖目标机器已有自定义操作）。
- **快速模板、自动聚焦、SF Symbol 实时校验、重复快捷键提示与即时试运行**：打开新建/编辑动作弹窗时自动聚焦 **Label（名称）** 输入框；顶部提供自适应换行的常用模板（**Downloads**、**Desktop**、**Documents**、**New Window**）；图标区提供 **SF Symbol 实时校验**（输入无效或当前 macOS 版本不可用的名称时行内提示，并在 Action Arc 上自动回退至该动作类型的默认图标，兼容 macOS 13 回退）以及 **8 枚一键常用 SF Symbol 快捷芯片**（`bolt.fill` / `terminal.fill` / `folder.fill` / `link` / `sparkles` / `command` / `doc.text.fill` / `magnifyingglass`）；选择「键盘快捷键」且与同应用下其它自定义动作规范化等价（如 `cmd+shift+n` 与 `⇧⌘N`）时行内展示非阻塞冲突提示；页脚提供 **Test** 试运行按钮与行内状态反馈（未授权 AX 时原地提示「需要辅助功能权限」，不会打断弹窗）。
- **动作类型（优先零 AX）**：
  - **Open Folder**（零 AX）：打开本地目录，支持绝对路径、`~` / `~/` 展开与原生目录选择器；路径语法校验（不含 ASCII 控制字符，拒绝相对路径与 `~otheruser`）在动作编辑器、运行时执行、`ConfigDoctor` 与 `.haloprofile` 导入导出（另折叠 `~` 并剔除 `/Users/` 路径）中保持一致，磁盘普通目录校验由运行时与 `ConfigDoctor` 共同执行（仅允许普通目录，拦截文件、脚本、`.app` 等包目录与悬空符号链接）。
  - **Open URL**（零 AX）：打开网页或应用深链（需显式 scheme，如 `https://`、`obsidian://`）；在动作编辑器、运行时执行、`ConfigDoctor` 与 `.haloprofile` 导入导出全链路拦截控制字符及高危协议（`file:`、`javascript:`、`data:`、`vbscript:`、`blob:`、`about:`、`applescript:`）。
  - **Keyboard Shortcut**（需可选 AX）：向目标应用发送可解析的键盘快捷键。
  - **Run Shortcut**：按快捷指令名称执行系统 Shortcuts。
  - **AppleScript**：多行脚本输入；焦点位于脚本编辑器内时，按 `Return` 正常换行、按 `⌘Return` 提交保存，切离脚本编辑器或切换至其它动作类型后恢复 `Return` 直接保存。
- 通过轮盘或操作弧的空操作入口进入时，列表自动定位到对应应用，保存后立即写入 `halo.prefs.actionBindings.v1`。

## 4. 排除应用（原「白名单」）

### 4.1 价值与场景

Halo 的核心触发路径之一是 `⌥` 或包含 `⌥` 的 chord，但 `⌥` 是高频修饰键，在以下场景容易和原生快捷键冲突：

- **IDE / 编辑器**：Xcode、VS Code、JetBrains 全家桶、Sublime、Cursor — `⌥-click`、`⌥-drag` 是多光标/列选择
- **设计工具**：Figma、Sketch、Illustrator、Photoshop — `⌥` 是复制 / 临时取色
- **3D / 游戏**：Blender、Unity、Roblox Studio、各类原生游戏 — `⌥` 是旋转视角或绑定动作
- **远程桌面 / 虚拟化**：Parallels、VMware、Microsoft Remote Desktop、Citrix — 任何召唤都意味着把按键吃掉，远端进程收不到

白名单的语义是：**当前 frontmost 应用属于白名单时，HaloHotkey 与 DoubleTapMonitor 都直接忽略事件，不召唤 Halo**。

### 4.2 数据模型

新增偏好键 `halo.prefs.whitelist.v1`（`[String]`，存 bundle ID）：

```swift
public var whitelistedBundleIDs: [String]
public func isHaloSuppressed(forFrontmost bundleID: String?) -> Bool
```

抑制判定在 `HaloHotkey` 回调与 `DoubleTapMonitor` 轮询状态机入口内联调用，确保事件不被消费、能正常下传给目标 App。

### 4.3 UI 结构

右上角的「添加应用」打开应用选择器（若所选应用已在排除列表中，将直接选中该行并弹出「『<应用名>』已在排除列表中」Toast 提示）。列表按添加顺序显示图标、名称与应用标识符，支持单选、键盘导航与 `⌫` 删除，行右键提供「在访达中显示」「复制 Bundle ID」「移除」菜单。底部可移除选中项、查看数量或应用推荐。列表为空时，推荐按钮移至空状态说明下方。列表非空时，应用推荐弹窗提供「添加缺失项」（无损增量合并）与「替换」（覆盖当前列表）两种选项。

### 4.4 推荐白名单（用户驱动，非自动种子）

> **v1.1 落地说明**：本节标题原写"首次启动种子"，但 v1.1 最终实现**不**在首启时自动种入任何白名单——避免误判用户习惯。`WhitelistSuggestions.installedSubset()` 只在用户主动点击 Settings → 白名单 → 「应用推荐」按钮时, 把下表中**当前系统已安装的** bundle ID 写入白名单。这与 §6 默认配置策略中"白名单：种子推荐空(v1)"的描述对齐。

下表是推荐集的内容(在系统里存在才生效, 避免空 icon 占位)：

| 类型 | Bundle ID |
|---|---|
| Apple IDE | `com.apple.dt.Xcode` |
| VS Code 系 | `com.microsoft.VSCode` `com.todesktop.230313mzl4w4u92` (Cursor) `com.vscodium` |
| JetBrains | `com.jetbrains.intellij` `com.jetbrains.pycharm` `com.jetbrains.WebStorm` `com.jetbrains.goland` `com.jetbrains.rider` `com.jetbrains.AppCode` |
| 设计 | `com.figma.Desktop` `com.bohemiancoding.sketch3` `com.adobe.illustrator` `com.adobe.Photoshop` |
| 3D / 游戏引擎 | `org.blenderfoundation.blender` `com.unity3d.UnityEditor5.x` `com.Roblox.RobloxStudio` |
| 远程桌面 | `com.parallels.desktop.console` `com.vmware.fusion` `com.microsoft.rdc.macos` |

> 实际 bundle ID 以仓库中预置的 `WhitelistSuggestions.swift` 为准；上表用于产品文档，落地时按用户系统已安装的子集生效。

### 4.5 与「应用与场景」的关系

白名单与「应用与场景」是**正交**的两个维度：

- **应用与场景**：定义 Halo 召唤时**展示**哪些 App（pin + 频次填充）
- **白名单 Tab**：定义 Halo 在**哪些 App 内**完全不召唤（不论 pin 状态）

两者偏好独立持久化，不互相覆盖。如果用户在 Cursor 里 pin 了 Xcode，但又把 Xcode 加进白名单，那么"在 Xcode 内不召唤 Halo"成立、"在 Cursor 内召唤 Halo 时仍能看到 Xcode 槽位"也成立。

## 5. 关于

使用应用图标和版本号，提供 GitHub 和 MIT 许可证链接，支持复制运行信息（Swift 版本、Bundle ID、日志 Subsystem），并提供内置快捷键速查表与两项本地诊断入口：

- **键盘快捷键速查表（Keyboard Shortcuts）**：点击「查看快捷键…」或在设置窗口任意页面按全局 `⌘/` 即可打开 `KeyboardShortcutsSheet`，实时展示当前已配置的召唤快捷键，以及轮盘、Action Arc、ALL 应用网格、设置与练习场的全部快捷键（支持 `Return` 或 `Esc` 关闭，高对比度模式下同步强化键帽胶囊描边与底色）。
- **诊断与排序洞察（Diagnostics & Insights）**：点击「查看日志与洞察…」打开 `DiagnosticViewerSheet`，包含「活动日志」与「7 日排序洞察」两个标签页（列表与应用星图均采用异步离主线程图标与元数据加载，不阻塞主线程）：支持输入法安全的两段式 `Esc`（搜索框处于输入法组合态时不抢占；日志搜索非空或应用星图已锁定选中星点时先清空搜索或取消星点选中，再按一次才关闭查看器）；按 `⌘F` 可随时聚焦活动日志筛选框（当前位于「7 日排序洞察」时会自动切回「活动日志」）；活动日志底部展示条目计数、可点击的**错误计数分诊胶囊**（高对比度样式，一键切换仅看 ERROR / 恢复全部级别）以及可点击的 `halo.log` 直达**在访达中显示**按钮，从洞察切回日志时自动刷新日志内容与文件状态；7 日排序洞察提供 7 日**应用星图（App Constellation）**（内圈显示当前轮盘槽位应用，外圈显示候补应用，支持悬停查看、点击锁定星点详情及 VoiceOver 选中查看激活次数与占比；在「常用排行与固定」`.usageAndPins` 模式下选中星点后，信息栏提供一键 **Pin / Unpin（固定 / 取消固定）** 按钮，并支持 `⌘P` 快捷键与 VoiceOver 对应操作，与当前固定槽位及溢出隐藏固定列表保持同步）；查看器顶部提供 **Export Debug Snapshot…** 按钮，通过本地 `NSSavePanel` 在后台线程完成 JSON 编码与原子写入并导出默认匿名的 `halo-debug-snapshot.json`（`DebugSessionSnapshot`），不含真实 bundle ID、本地路径、窗口标题或脚本原文，绝不联网发送；同时在 7 日洞察与星图标签顶部提供一键 **Clear 7-day usage…（清空 7 天使用记录…）** 重置按钮（经二次确认后仅清空本机最近 7 天的激活记录，不影响固定应用与场景配置）。（另见 §2.6：系统页的「配置体检」`ConfigDoctorSheet` 同样采用离主线程异步重新扫描并支持按 `Esc` 关闭。）
- **导出诊断日志**：以 `0600` 权限原子导出本地诊断日志至 `~/Downloads/Halo-diagnostic-<ts>.log`（同名冲突自动递增 `-2.log` 后缀，避免覆盖已有文件）并在 Finder 中选中。

## 6. 默认配置策略

Halo 倾向于"开箱即用、低惊讶"：

- 触发：`⌘⌥ Space` chord + `⌘` 双击两条路径都开启，避免单一路径冲突时无法召唤。
- 召唤位置：光标处，减少视线跳跃。
- 频次模型：Balanced，新用户能立刻看到熟悉的 App，老用户能看到近期切换的。
- 动效：默认启用短促克制的过渡动效（响应优先，无独立动效开关），并在全部轮盘、ALL 网格与设置表面自动完整尊重 macOS「减弱动态效果（Reduce Motion）」。
- 自启：关，避免未授权前提下静默驻留菜单栏。
- 白名单：种子推荐空（v1）或最小集（v1.1+），让用户自己决定要不要排除哪些工具。

## 7. 风险与后续方向

主要风险与已落实的缓解措施：

1. **触发键冲突**：即使排除应用列表存在，用户仍可能在未排除的 App 中遇到修饰键冲突。当前已通过首启引导的 5 选 1 双击触发器选择、设置页快捷键捕获的非阻塞系统快捷键冲突提示，以及「排除应用」顶部本会话最近拦截诊断横幅（支持一键恢复 Halo）进行缓解；后续可按需补充常用组合键模板快速切换。
2. **排除应用首启空集**：默认不自动预置排除应用，避免误判用户习惯；用户可随时在「排除应用」点击「应用推荐」按已安装应用无损增量导入（`Add missing`）或替换（`Replace`）。后续可考虑在首次引导检测到已运行 IDE 时提供可选的一键加入提示。
