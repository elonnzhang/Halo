# Halo — 交互规格

> 状态: 与 v1.3+ 实现对齐 (2026-12-26). 配套 [PRODUCT.md](PRODUCT.md) / [SETTING.md](SETTING.md).
> 主语言: 中文.
>
> **实施备注**:
> - §1 触发组合键已扩展为 5 选 1 双击触发器 (⌥-L / ⌥-R / ⌘ / ⌃ / Mouse 3), 默认仍是 `⌘⌥ Space` + ⌘ 双击.
> - §2 几何参数 (Halo 直径 / 图标尺寸 / 图标距中心) 已通过 Settings 暴露为用户可调; 默认值已更新.
> - §5.3–§5.4 已落地 Action Arc 2.0（最多 3 枚自定义芯片、`1–6` 直选、零 AX `openFolder`/`openURL`、可选 AX 同应用窗口胶囊）与轮盘 / ALL 现场编排（`⌘P` 就地固定、ALL 右键菜单）.
> - §9 已落地显示器感知自动切场景与一键启动场景（Scene Portal）.
> - §11 设置面板通过侧栏直接进入七个页面。
> - §4.2 hover 窗口标签 (AX-powered) 仍为 deferred (未实现)；同应用多窗口切换由 Action Arc 旁的可选 AX 窗口胶囊提供（见 §5.3）。

## 1. 召唤（Summon）

| 触发 | 行为 |
| --- | --- |
| `⌘⌥Space`（主快捷键，默认） | **按下即召唤**（无阈值）。Halo 在鼠标位置或屏幕中心淡入（约 120ms） |
| 双击 `⌘`（单键第二入口） | 第一次 ⌘ 短按 ≤ 200ms 释放，第二次 ⌘ 按下需落在窗口内（默认 300ms，可在 Settings 中 0.15–0.50s 调整）；按下第二次 ⌘ 即召唤，松开提交 |
| 菜单栏图标点击 → `Summon Halo (<shortcut>)` | 菜单栏顶部直显当前生效召唤快捷键提示，场景子菜单标题同步显示当前活跃场景名（`Profile · <Name>`）；点击召唤后 Halo 在鼠标所在显示器中心显示，常驻直到点击瓣 / ESC / 外部点击 |

召唤位置策略：

- **At cursor（默认）**：Halo 中心吸附到鼠标当前位置，撞屏幕边缘时自动反向偏移保证完整可见
- **Screen center**：Settings 中可切换为光标所在屏幕 `visibleFrame` 的几何中心（菜单栏召唤同样居中于光标所在屏幕的 `visibleFrame`）
- 多显示器：Halo 始终出现在鼠标当前所在的显示器，屏幕归属判定支持含外边缘的闭区间匹配（`containsInclusive`）与最近显示器兜底，避免光标停在屏幕右/底边时误判到其它屏
- 召唤时保存上一个 frontmost app；cancel 时恢复，commit 时不恢复；在轮盘或 ALL 仍可见/退场过渡期间重新召唤时保留原 `previousFrontApp` 与 `summonOriginBundleID` 不被自身覆盖，且从 ALL 重新召唤回轮盘无竞态闪烁

> 历史：v0 设计有 200ms 长按阈值 + `<200ms` 短按 Quick Swap，以及 ⌘ 单键长按 1.5s 的第二入口。两者都已替换：主热键改为"按下即触发"，把短按让渡给系统 `⌘Tab`；第二入口改为双击 ⌘——原长按容易在 ⌘+c / ⌘+v 这类 chord 里误触。

## 2. 视觉布局

槽位数 **N 可配置 4–12，默认 8**。槽 0 永远在 12 点位置，其余顺时针递增。下图按 N=8 绘制；其他 N 仅角度变化，拓扑等价。

```
          slot 0 (上 / 12 点)
              ╲     ╱
       N-1 ── ⊙ ── 1
              ╱     ╲
              slot N/2 (下 / 6 点)
```

| N | 单瓣角度 | 数字键直选 | 适用场景 |
| --- | --- | --- | --- |
| 4 | 90° | 1–4 | 极简，只盯 4 个核心 app |
| 6 | 60° | 1–6 | 写作 / 设计 |
| **8（默认）** | **45°** | **1–8** | Hue 游戏原味；多数人最佳 |
| 10 | 36° | 1–9 / 0 | 重度多 app |
| 12 | 30° | `1–9` / `0` / `-` / `=` | 已接近肌肉记忆上限 |

几何参数（v1.1: 大部分已支持用户调节, 这里给出默认值）：

- Halo 外盘直径: **380 pt** 默认, 用户可调 280–440 pt (设置 → 外观)
- 中心 dead-zone 直径: **112 pt**, 显示当前 frontmost app 图标 / hover 时预览目标 app 图标 (不可调)
- 面板外框 (含呼吸 + 阴影 + label 溢出): `直径 + 200 pt`
- 面板缩放 panelScale: **1.00x** 默认, 用户可调 0.80–1.50x (整体渲染期统一缩放, hit-test 同步除以该值)
- 每瓣: `360°/N` 扇形, 瓣间 1° 角度缝隙 (沿径向切出)
- 瓣内: app icon **48 pt** 默认 (可调 36–64 pt), 居中; 形状编码状态指示器 + 已固定槽位实时 `pin.fill` 徽标
  - 实心绿点（filled dot）= app 已运行
  - 空心环（hollow ring）= app 未启动（提交时会启动）
  - 旋转红菱形（rotated red diamond）= 上一次切换失败
- 玻璃材质：macOS 26 及以上采用系统原生 **Liquid Glass**（`.glassEffect` / `GlassEffectContainer`）；macOS 13–25 回退至 `NSVisualEffectView`（`.hudWindow` 材质、`.behindWindow` 混合）
- 边框：上亮下暗的线性渐变细描边 + 12 点方向一段 specular 高光弧
- 悬停瓣：身份色低透明填充 + 身份色描边 + icon 1.08× 放大 + 身份色外溢 halo

更改 N 是 Settings 中的显式动作，不在运行时漂移。Pin 关系跟 app 走，更改 N 时 Pin 不丢失，但未 Pin 的槽位按新 N 重排。

## 3. 导航

### 3.1 鼠标

- 光标离开 dead-zone 后，按光标相对中心的角度决定选中瓣
- 距离中心 > 半径 × 1.4 时仍保持选中（hover 容差，避免抖动失选）
- 不强制点击：召唤期间方向即选中（mimic Hue 手柄方向键）
- 光标重新回到 dead-zone：选中清空，等同未选
- 滚轮 / 方向键切换槽位后，高亮由它们接管：光标静止时不会被悬停覆盖（不会回到光标下的槽，也不会因光标在 dead-zone 而清空）；光标相对接管时的位置累计移动 ≥ 4pt 后，高亮交还给悬停。点击、拖动始终以指针位置为准。隐藏、重置为 idle（如切 profile）时接管结束

### 3.2 键盘

- 方向键 ↑↓←→：按角度找最近的槽
- 方向键组合（↑+→ 等，物理上同时按）：斜向；N=4 时退化为正交
- 数字键直选：
  - N ≤ 9：`1`–`N` 直选（按上方为 1，顺时针）
  - N = 10：`1`–`9` + `0`（=10）
  - N = 11–12：`1`–`9` / `0`（=10） / `-`（=11） / `=`（=12）直选全部槽位（同样支持方向键 / Tab 步进）
- `Tab` / `Shift+Tab`：顺时针 / 逆时针单步移动
- `Return` / `Space`：提交当前选中
- `ESC`：取消
- 系统快捷键透传：轮盘与 ALL 均安全放行 `⌃Space`（切换输入法）、`⌘Space`、`⌥Space`、带修饰键的 `Return`/`Enter` 以及 `⌃←`/`⌃→`（切换 Spaces），避免拦截系统级输入与桌面切换

### 3.3 触控板

- 双指滑动：等价于鼠标移动
- 单指轻点瓣：直接提交（不需要先 hover）

## 4. 预览（hover）

### 4.1 一级反馈（hover ≥ 120ms）

- 瓣本体亮起：身份色 inner radial 渐变填充、内侧 6pt 光晕（accent @ 55% + `blur(8)`）。Unreleased 起不再画 1.4pt accent 描边，让"亮起"读为"lit from within"而不是"框选"
- 中心 dead-zone 图标淡出，**替换为该瓣 app 的图标**（让用户预览即将到达的目的地）
- Halo 玻璃材质底色微弱注入身份色（5% 混合）
- Halo 外圈薄薄一圈光晕沿屏幕径向外溢（10pt 高斯模糊 + 身份色 ×20% 透明度），让选择感"漏出"Halo 边界

### 4.2 二级反馈（hover ≥ 300ms）

仅在用户已授权 Accessibility（可选权限）时启用：

- 弧形 tooltip 沿瓣外沿展开，显示该 app 的最近 3 条窗口标题
- 文本字体：SF Pro 11pt，沿弧线排版
- 一级反馈与二级反馈可同时共存

未授权 AX 时整体降级为只显示 app 名作为单条 tooltip。

### 4.3 离开瓣

光标离开瓣或回到 dead-zone：200ms 内回弹到默认态，Halo 底色身份色淡出。

## 5. 提交与取消

### 5.1 提交

| 触发 | 条件 |
| --- | --- |
| 松开 hotkey（⌘⌥Space 或双击 ⌘ 的第二次按下） | 当前选中瓣 ≠ 中心 dead-zone |
| 鼠标点击某瓣 | 任何召唤路径都可触发（尤其是菜单栏召唤） |
| 按数字键 `1`–`9` / `0` / `-` / `=` | 直接提交对应槽位（跳过 hover 时间） |
| `Return` / `Space` | 当前选中瓣 ≠ 空 |

提交实现：

1. `state.phase = .committing(i)`，选中瓣放大到 1.06×；目标未运行进入冷启动 spinner 驻留期间启用 `.committing` 驻留锁：屏蔽滚轮 / 方向键切槽、Action Arc 展开、场景右键菜单以及对同一槽位的重复点击 / 数字键 / 确认提交（切到其它槽位、`ESC` 或切换场景仍可立即取消待启动提交）
2. **先 fire ripple、再 dismiss Halo、最后调用 `Switcher.switchTo`**（顺序关键——如果先切换，目标 App 会抢焦点让 Halo 被系统立刻隐藏，fade-out 来不及播）
3. `Switcher` 走 `NSWorkspace.openApplication(at:configuration:)`，fire-and-forget，不阻塞主线程
4. Halo fade-out 120ms；commit ripple 从 Halo 中心向外扩散 ~320ms
5. 频率统计 +1 通过 `NSWorkspaceDidActivateApplicationNotification` 异步累加

> 开发中曾因 `NSRunningApplication.activate(options:)` 在 cooperative activation 下静默失败而"松手后不切换"。已切换到 `NSWorkspace.openApplication`。

### 5.2 取消

| 触发 | 条件 |
| --- | --- |
| `ESC` | 轮盘中任何时刻直接取消；ALL 网格采用**两段式 `Esc`**——搜索栏非空时先清空搜索词，搜索栏为空时再关闭 ALL |
| 松开 hotkey 且光标在 dead-zone | 选中即空 |
| Halo 外部点击或打开 Halo 辅助窗口 | 仅菜单栏召唤模式支持外部点击取消；点击 Halo 自身辅助窗口，或打开设置 / Halo Studio / 练习场 / 欢迎引导 / 启动场景时，自动干净收起当前活跃的轮盘或 ALL 且不抢夺目标窗口焦点 |
| 失去键盘焦点（如系统弹窗强夺） | 自动取消 |
| 锁屏 / 显示器休眠 / 快速切换用户 | 自动收起轮盘或 ALL，并同步重置 Carbon 召唤热键与 `DoubleTapMonitor` 按住状态，防止解锁唤醒后触发器卡住 |

取消动作：

1. Halo 淡出（100ms，比提交快）
2. 不触发切换、不增加频率计数
3. 无 vignette 反馈，区别于提交
4. 若取消发生在 ALL 网格中，退场后自动同步刷新轮盘槽位，确保在 ALL 中用 `⌘P` 或右键固定/取消固定的变更在下一次召唤时立即生效

### 5.3 Action Arc 2.0（第二层操作弧）

指向任意已占槽位后按下 `⇧`（或右键该槽位）展开第二层操作弧，轮盘保持在底层可见，操作芯片沿该槽位外缘扇出：

- **芯片容量与布局**：3 枚内置芯片（隐藏 / 退出 / 全屏，其中仅全屏需要可选 AX 权限）+ **最多 3 枚自定义芯片**（单应用总计 4–6 枚芯片；`ActionArcGeometry` 保证相邻芯片弦距 `minChipSpacing = 66pt`，并在 4–6 枚芯片的紧凑轮盘 3/9 点方向维持 `minVerticalChipSpacing = 64pt` 的垂直间距，同时在默认 380pt 轮盘上保留经典的 `48°` 四芯片弧度；悬停时的 1.06× 抬升缩放仅作用于芯片圆盘本身，与底部胶囊标签解耦，避免标签与数字徽标重叠；自定义芯片的 SF Symbol 在 macOS 13 等旧系统缺少该符号时自动回退至对应动作类型的默认图标）。
- **数字键 `1`–`6` 直选**：Action Arc 打开期间，按 `1`–`6` 直接触发对应操作芯片；同时自动隐藏层 1 的槽位数字提示，避免按键含义歧义。
- **零 AX 自定义动作类型**：除 `keyboardShortcut`（需 AX；`KeyboardShortcut.parse(_:)` 支持全部 11 个 US ANSI 标点字面量、导航与 `F1–F20` 功能键，并与 `displaySymbols` 紧凑符号格式无损往返解析）、`runShortcut`、`appleScript` 外，新增两类无需辅助功能权限的动作：
  - `openFolder`：路径语法校验（仅允许不含 ASCII 控制字符的绝对路径或 `~` / `~/` 路径，拒绝相对路径与 `~otheruser`）在动作编辑器、运行时执行、`ConfigDoctor` 与 `.haloprofile` 导入导出（另折叠 `~` 并剔除 `/Users/` 路径）中保持一致；磁盘普通目录校验在运行时执行与 `ConfigDoctor` 中采用同一套判定，仅允许真实普通目录（拦截普通文件、脚本、`.app` 等包目录与悬空符号链接；支持在设置页直接用目录选择器选取）。
  - `openURL`：通过 `NSWorkspace` 打开网页链接或应用深链（如 `https://`、`obsidian://`、`linear://`），在动作编辑器、运行时执行、`ConfigDoctor` 与 `.haloprofile` 导入导出全链路拦截控制字符与高危协议（`file:`、`javascript:`、`data:`、`vbscript:`、`blob:`、`about:`、`applescript:`）。
- **可选 AX 同应用窗口胶囊**：若用户已授权辅助功能且目标应用当前存在 ≥ 2 个带标题窗口，Action Arc 旁浮现最多 5 枚同应用玻璃窗口胶囊（`WindowSwitcher` / `AXWindowRuntime`，后台线程查询、150ms 硬超时；高对比度模式下强化胶囊底板、描边与选中态可读性），支持点击或通过 `↑`/`↓` 聚焦并按 `Return`/`Space`（或松开召唤触发键）直接前置对应窗口。未授权 AX 时完全不调用任何 AX API 且静默隐藏；窗口标题仅驻留内存，绝不写入日志或磁盘。打开操作弧期间，槽位命中测试收敛到可视圆盘内，避免点击窗口胶囊间隙误触底层槽位；在操作弧展开时通过键盘或滚轮切换槽位会自动清空上一槽位的操作芯片悬停态，并在指针移动前屏蔽静止光标的悬停覆盖，防止 `Return` 误触旧应用芯片。
- **后台槽位实时对齐**：轮盘或操作弧展开期间，若后台应用启动或退出导致槽位顺序变化，`HaloState.reconcileSelectionAndArcAfterSlotUpdate()` 会按目标 `bundleID` 自动更新活动操作弧的槽位索引与悬停态（目标应用已移出可见槽位时干净收起操作弧），并将越界的悬停与滚轮锚点安全归位。

### 5.4 轮盘与 ALL 现场编排（Live Curation）

无需离开切换心流或打开设置窗口，即可在轮盘与 ALL 蜂窝中现场整理当前场景（完全零 AX）：

- **键盘布局感知快捷键（Layout-Aware Shortcuts）**：ALL 的 `⌘L` / `⌘P` / `⌘R` / `⌘Q`、`⌘+` / `⌘-` / `⌘0` 缩放与轮盘的 `⌘P` 均按当前系统输入键盘布局的 Command 层字符解析（优先读取 `characters` / `charactersIgnoringModifiers`，仅在非 ASCII 或空字符的输入法下回退到 ANSI 物理键位），确保 AZERTY 的 `⌘A` 绝不会误触退出应用，且 Dvorak / Dvorak-QWERTY `⌘` / Colemak / QWERTZ / JIS / 数字小键盘 / 西里尔与拼音输入法布局全部严格遵循真实按键语义。
- **`⌘P` 就地固定 / 取消固定与实时 `pin.fill` 指示**：在轮盘悬停槽位或 ALL 网格聚焦应用时按 `⌘P`，立即将该应用固定到当前场景或取消固定（当前场景为「已打开应用」实时模式时自动忽略），伴随轻触觉反馈与音效；在轮盘中固定时通过 `preferredSlot` 真正原位固定到当前悬停槽位而不会跳到首个空槽；轮盘槽位与 ALL 网格均实时展示 `pin.fill` 固定徽标，在 ALL 中修改后，无论是切回轮盘还是按 `ESC` 取消退出，都会同步刷新轮盘槽位。
- **两段式 `Esc`（ALL 网格）**：在 ALL 网格中，若当前存在活跃搜索词，首次按 `Esc` 仅清空搜索词并恢复完整蜂窝；搜索词已为空时再次按 `Esc` 才关闭 ALL 退场。
- **ALL 原生右键菜单**：在 ALL 网格中右键任意应用弹出原生 `NSMenu`，提供：
  - 固定到 / 取消固定自当前场景（实时模式除外）
  - 在访达中显示（先干净收起面板再跳转 Finder）
  - 在该应用中暂停 / 恢复 Halo（快速增删排除应用）
  - 退出应用（仅运行中应用显示）
- 菜单打开期间，ALL 暂停指针重定位、键盘导航、滚轮/捏合缩放与外部点击取消，避免误操作。

## 6. 状态机

```
                ┌─────────┐
                │ hidden  │ ◄─────────────────────┐
                └────┬────┘                       │
                     │ summon                     │
                     ▼                            │
                ┌─────────┐                       │
                │summoning│ ── 150ms ──┐          │
                └─────────┘            │          │
                                       ▼          │
                                ┌──────────┐      │
                       ┌────────┤   idle   │      │
                       │        │(center)  │      │
                       │        └────┬─────┘      │
                       │             │ direction  │
                       │             ▼            │
                       │       ┌──────────┐       │
                       │       │ hovering │       │
                       │       │  slot N  │       │
                       │       └────┬─────┘       │
                       │            │ 120ms       │
                       │            ▼             │
                       │      ┌──────────┐        │
                       │      │previewing│        │
                       │      │  slot N  │        │
                       │      └─┬───┬────┘        │
                       │ cancel │   │ commit      │
                       │        │   ▼             │
                       │        │ ┌──────────┐    │
                       │        │ │committing│    │
                       │        │ └────┬─────┘    │
                       │        │      │ 150ms    │
                       │        │      ▼          │
                       │  ┌─────▼──┐ + switch ────┤
                       └──┤cancelling│             │
                          └────┬────┘ 100ms       │
                               └─────────────────► (hidden)
```

任何状态下，`ESC` 都进入 `cancelling`。

## 7. 动画与时长

| 动效 | 时长 | 曲线 |
| --- | --- | --- |
| 召唤淡入 | 120ms | ease-out |
| 瓣 hover 亮起 | 100ms | ease-out（Unreleased: 140 → 100，更"贴手"） |
| 中心图标交换 | 140ms | ease-out + 0.96 → 1.0 scale（Unreleased: 200ms ease-in-out / 0.94→1.0 改为更脆的 echo timing） |
| 外圈 halo 光晕 | 100ms | ease-out（与 hover 同步） |
| 提交时瓣放大 | 100ms | ease-out + 1.0 → 1.06 scale |
| 提交时 vignette ripple | ~320ms | 半径扩散 + 透明度 0→峰值→0 |
| Halo 淡出（提交 / 取消） | 120ms | ease-in |
| Failed 抖动 | 40ms × 4 帧（±3pt，结束后归位；Reduce Motion 下跳过抖动直接淡出，中途取消/切场景即时归位） | linear |
| Action Arc chip pop-in | spring（response 0.30 / damping 0.72） | 22ms × index stagger |
| 空槽 dashed 呼吸 | 2.4s ease-in-out（仅 wheel hover 时） | autoreverses |
| ALL 蜂窝展开 | spring（response 0.38 / damping 0.86） | 整体 0.94 → 1 并淡入 |
| ALL 搜索重排 | spring（response 0.28 / damping 0.88） | 短促收敛 |

ALL 使用 watchOS Launchpad 风格曲面蜂窝：中央视口平台保持大片清晰无畸变的 macOS 原生图标，图标进入四周圆角曲面边界后按 C¹ smoothstep 曲线平滑缩小、沿法线向内收拢并淡出。拖动或触控板双指移动（以及平滑滚轮鼠标的上下滚动）支持 1:1 自由惯性平移（即使按住召唤修饰键也始终响应双指移动，不强行吸附回中；按住 `⇧` 键上下滚动鼠标滚轮将转为左右平移），越过边界触发 35% 橡皮筋阻尼并在松手/惯性结束后临界阻尼弹簧回弹；触控板双指捏合、经典鼠标滚轮与国际键盘布局感知的 `⌘+`/`⌘-`/`⌘0` 支持以指针为锚点的连续缩放（0.45×–1.65×）。悬停图标附带身份色底层光晕、运行中绿点、已固定 `pin.fill` 实时徽标与相邻图标微推开反馈，微标签按可用宽度平滑截断并在高对比度模式下强化底板、描边与文字对比度（同步强化搜索胶囊、选中胶囊与空状态面板对比度；VoiceOver 合并朗读「运行中，已固定」`"Running, Pinned"` 状态，并在进入、搜索、筛选与切换 ALL 时播报状态转换）；支持前缀 / 首字母缩写 / 模糊子序列搜索（`⌘⌫` 一键清空；按 `Esc` 采用两段式退场——先清空活跃搜索词，再按一次关闭 ALL），顶部搜索胶囊对长搜索词采用头部截断以始终保持右侧「运行中」筛选胶囊完整可见，并实时展示 `命中 / 总数` 计数（无匹配时以暖橙高亮提示），搜索结果平滑聚拢居中；现场管理快捷键均按当前键盘布局解析（AZERTY / Dvorak / Dvorak-QWERTY `⌘` / Colemak / QWERTZ / JIS / 西里尔 / 拼音输入法安全，非 ASCII 输入法自动回退 ANSI 键位），支持 `⌘P` 固定/取消固定、`⌘L` 仅显示运行中应用（也可点击顶部「运行中」玻璃胶囊切换）、`⌘R` 在访达中显示（先优雅退场再呼出 Finder）与 `⌘Q` 退出正在运行的选中应用（保持 ALL 打开）。入场为由内向外的径向绽放，提交时选中应用放大、周围图标向外散开淡出。Profile 切换条（`ProfileTabBar` 随轮盘面板上限宽度为每个命名场景胶囊均分文本宽度预算并尾部省略，多场景长名称也不会溢出面板）与轻量搜索胶囊固定于顶部居中，图标槽位始终稳定不跳槽；顶部场景条与搜索胶囊区域通过 `topSafeInset` 在 `HoneycombLensModel` 与 `GridState` 中统一排除蜂窝图标命中测试并下移透镜几何中心，点击或悬停顶部控件不会误触底层图标。Reduce Motion 下禁用绽放、散开、推开与弹簧惯性；轮盘底层的 `SoftMistHaloView` 氛围动效在轮盘隐藏、切入 ALL 或未激活时自动暂停以零闲置开销运行。早期的平面视口设计见 [ALL 动效设计](superpowers/specs/2026-10-13-all-watch-motion.md)。

> 所有时长统一通过 `Animation.Halo.snap / echo / surface / chipPop` 在 `Sources/HaloUI/Animation+Halo.swift` 集中维护；调参一键改，无需在 RadialView / ActionArcView / WelcomeWindow 间扫描。Reduce Motion 开启时全部 ease 时长收窄到 0.05s。

动画性能：panel `collectionBehavior` 去掉了 `.transient`，否则目标 app 前置会让系统立即 orderOut 吞掉 fade。`Switcher` 改为 fire-and-forget，CoreAnimation 不被 `DispatchGroup.wait` 阻塞，fade 真正可见。

## 8. 边界情况

| 情况 | 行为 |
| --- | --- |
| Top-N 不满 N 个 app（首次运行） | 不满槽位渲染为虚线轮廓 + "+"，提交时弹出 Pin 选择面板 |
| 目标 app 未运行 | 渲染半透明 icon + 空心状态环；提交时走 `NSWorkspace.openApplication(at:configuration:)` 启动 + 瓣内 spinner |
| 目标 app 启动失败 / bundle 已删除 / 动作或窗口前置失败 | 瓣状态指示器变为旋转红菱形、Halo 整体水平抖动 4 帧（40ms × 4，±3pt 后归位；Reduce Motion 下跳过抖动直接淡出，中途取消/切场景即时归位），频率不增加；提交、冷启动、Action Arc 动作或同应用窗口前置失败后自动恢复召唤前的前台应用，避免将 Halo 滞留在前台 |
| 同一 app 多个窗口 | 核心切换直接前置应用（零 AX）；若已授权辅助功能且该应用有 ≥ 2 个带标题窗口，展开 Action Arc 时异步在旁侧浮现最多 5 枚同应用玻璃窗口胶囊（150ms 超时，点击或 `↑`/`↓` + `Return` 直达指定窗口，标题仅驻留内存） |
| 当前 frontmost 就是要切的目标 | 不切换；Halo 直接淡出（no-op 无额外提示） |
| hotkey 在系统级被占用 | Settings → 召唤与切换行内警告提示注册失败（点「重置」可重试注册）；快捷键录制期间同步暂停 Carbon 热键与 `DoubleTapMonitor`，在完成、取消、失焦或关窗时自动恢复 |
| 用户在 Halo 显示期间断开鼠标 | 切换到键盘选中，光标位置冻结在最后位置 |
| Halo 召唤时屏幕分辨率变化 | Halo 立即重新居中到鼠标所在新显示器 |
| 召唤时间已超过 5 秒仍未提交 | 继续等待（不超时）；hotkey 一旦松开即按规则提交或取消 |
| 用户在 Settings 改 N（如 8 → 12） | 立即生效，下一次召唤就是 N 槽布局；Pin 关系保留，未 Pin 的槽按新 N 重排 |
| Pin 的 app 数量超过新 N | 超出部分的 Pin 在 Settings 警告并按 Pin 时间倒序保留前 N 个，剩余 Pin 不丢失但暂不显示 |
| N=12 时第 11、12 槽 | 支持 `-`（第 11 槽）与 `=`（第 12 槽）数字行直选，也可通过方向键 / Tab / 鼠标到达 |

## 9. 多显示器与场景自动化

- Halo 在鼠标当前所在显示器召唤（屏幕归属采用含外边缘的闭区间匹配与最近屏幕兜底；屏幕中心与菜单栏召唤均在光标所在屏幕的 `visibleFrame` 内居中）
- 频率数据全局共享，不分 display
- 提交时的屏幕 vignette 仅在召唤所在 display 上绘制，不污染其他屏
- **显示器感知自动切场景**：每个场景可独立配置显示器触发条件（`any` 任意 / `builtInOnly` 仅内置屏幕 / `externalDisplay` 连接外接显示器）。当全局自动切换开启时，Halo 监听 `NSScreen` 拓扑变化（拓扑去重 + 500ms 防抖），插拔外接屏时自动切换到匹配场景；手动切场景后仍尊重本次手动选择。
- **一键启动场景（Scene Portal）**：通过菜单栏「启动“<场景名>”」或 **设置 → 应用与场景** 中场景胶囊的右键菜单，可一键批量启动该场景内所有已固定但未运行的应用（`Switcher.launchScene`，纯本地零 AX；已运行的应用保持原样不打扰）。

## 10. 无障碍

- Halo 是 `NSAccessibilityRole.group`；每瓣与 Action Arc 芯片均暴露完整的 VoiceOver 激活与选中操作（按钮角色、应用/操作名称与选中态），练习场中的色彩记忆模式同样提供完整的 VoiceOver 选项操作，Practice Arena 支持全键盘访问（Full Keyboard Access）与目标/结果 VoiceOver 播报
- VoiceOver：召唤后朗读 "Halo 启动器，当前选中：[app 名]"
- hover 切瓣朗读新 app 名
- 提交时朗读 "切换到 [app 名]"
- **Reduce Motion**：所有过渡降级为 50ms 淡入淡出；去掉弹簧与缩放
- **Increase Contrast**：身份色不变，描边强度 +50%；瓣间缝隙与轮盘空槽轮廓/「+」标记（`EmptySlotMark`）同步加深；Action Arc 同应用窗口胶囊与 ALL 网格的图标微标签、搜索胶囊、选中状态胶囊、空状态面板同步采用高对比度校准（同时避免对 macOS 26 Liquid Glass 双重叠加底色）
- ALL 蜂窝中同时运行且已固定的应用，VoiceOver 会合并朗读状态（`"Running, Pinned"`），且进入/退出 ALL、筛选与搜索结果变化等状态转换均提供 VoiceOver 播报
- 召唤前的图标预热与设置、诊断、应用星图、分享卡及练习场内的应用图标/元数据解析均采用异步非阻塞后台加载，避免主线程卡顿
- 完整支持键盘导航，鼠标永远是可选项

## 11. 设置项

设置窗口默认 960 × 760，最小 900 × 640。侧栏可直接进入七个页面。完整规格见 [设置规格](SETTING.md)。

**召唤与切换**

1. 召唤与触发: 召唤位置 (光标 / 屏幕中心, 默认光标) · 主组合键 chord (默认 `⌘⌥ Space`, 可重绑) · 双击触发键 (五选一: ⌥ Left / ⌥ Right / ⌘ / ⌃ / Mouse 3 Middle, 默认 ⌘) · 双击间隔 (0.15–0.50s, 默认 0.30s)
2. 导航与切换: 滚轮切换槽位 · 数字键提交 (1–9 0 - =) · 召唤时高亮当前 frontmost

**外观** — Halo Studio 入口 · 主题 · 背景不透明度 · 音效 · 触觉反馈 · 方向光束 · 可读性（常显应用名称 / 大号数字编号 / 高对比模式 / 演示模式）· **面板大小** 0.80–1.50× (默认 1.0x) · Halo 直径 280–440pt (默认 380pt) · 图标尺寸 36–64pt (默认 48pt) · 图标到圆心距离 (auto-clamp) · 重置轮盘布局; ALL 网格: 边缘倾角 · 椭圆比例 · 边缘透明度

**系统** — 登录自启 (SMAppService) · 重播欢迎引导 · 重置首次提示蒙层 · 练习模式（Practice Arena，支持窗口内场景切换菜单与 `⌘[` / `⌘]` 循环切换任意场景及其 Studio 主题而不改动全局活跃场景，静息紧凑标签按所练场景的空间记忆模式独立隔离、不受全局活跃场景干扰，含个人最佳纪录与连击统计）· 配置体检（Config Doctor，含 Action Arc 2.0 失效路径/链接检测）· 导出诊断日志 · 语言 (跟随系统 / English / 简体中文, 重启生效)

槽位数量 (4 / 6 / 8 / 10 / 12, 默认 8) 与频次模型 (MFU / 平衡 / MRU, 默认平衡) 随场景保存, 在「应用与场景」页编辑.

**应用与场景**

- 顶部场景胶囊行 (自动换行) 切换场景（右键支持一键「启动场景」/ 重命名 / 复制 / 删除）; 旁边的 Show ALL 开关加入内置 ALL 场景
- 当前场景的槽位数 / 槽位来源 / 环境色 / 排序方式 / **空间记忆模式**（开启后未固定槽位留空不自动填充，静息态隐藏常显标签以强化纯方向与色彩肌肉记忆，演示模式开启时仍优先展示标签）/ 自动切换规则（前台应用 + 显示器触发器）在绑定轮盘旁编辑
- 绑定轮盘可视化编辑当前场景的槽位
- 点击空槽 → AppPickerSheet (搜索框 + `/Applications` + `/System/Applications`)
- 点击已 pin 槽 → 弹出修改身份色 / 取消 pin 的 popover
- 超过 N 的 overflow pins 在 "Hidden pins" section 列出, 恢复槽位数后自动回流

**操作** — 添加或选择应用，管理最多 3 条操作弧自定义动作（含快速模板，支持零 AX 的打开文件夹 / 打开链接以及快捷键 / 快捷指令 / AppleScript）。

**白名单**

- 列出当前被屏蔽 Halo 触发的 bundle ID; 添加应用、移除所选 / Apply recommended 一键填入 `WhitelistSuggestions.installedSubset()`
- 命中时 `HaloHotkey` + `DoubleTapMonitor` 都短路 (Carbon 注册不退回, 不会让组合键泄漏到其它应用)

**关于**

- 应用图标、版本号、GitHub / 许可证链接、运行时元数据、**诊断与排序洞察（Diagnostics & Insights）**（含活动日志、7 日排序洞察、7 日**应用星图 / App Constellation**（`.usageAndPins` 模式下选中星点支持一键 **Pin / Unpin**、`⌘P` 与 VoiceOver 操作，与当前及溢出固定项同步）与查看器内 **Export Debug Snapshot…** 匿名调试快照导出）及 "导出诊断日志" 按钮

**Accessibility 权限**: 两条触发路径都**不需要 AX**. 主组合键走 Carbon `RegisterEventHotKey`; 双击辅助路径由 `DoubleTapMonitor` 以 25 Hz 被动轮询硬件状态——左/右 Option（含修饰键冲突判定）从单次 `CGEventSource.flagsState(.combinedSessionState)` 原子快照读取，`⌘` / `⌃`（含修饰键冲突判定）从单次 `NSEvent.modifierFlags` 快照读取，中键读 `NSEvent.pressedMouseButtons` bitmask，计时统一采用单调时钟 `ProcessInfo.processInfo.systemUptime`. 三者均为被动状态查询，无需事件 tap 或辅助功能权限.

## 12. 首次运行

1. **安装后首次启动**：展示 7 步全屏互动引导（`WelcomeWindowController` / `OnboardingFlow`，标志位 `halo.welcome.shown`，详见 [Onboarding 设计稿](superpowers/specs/2026-12-24-onboarding-redesign.md)）：
   - `intro`：用户真实轮盘图标从外圈旋入并落位成发光环
   - `trigger`：点选 5 种双击触发键之一（左 ⌥ / 右 ⌥ / ⌘ / ⌃ / 鼠标中键），写入 `doubleTapTrigger`；同时保留组合键触发
   - `summon`：按键动画演示「双击 → 按住」，实时检测真实双击按住或组合键，按住时真实 `RadialView` 绽放并伴随 ripple
   - `aim`：在真实交互轮盘上点中发光目标 3 次（支持点击、从中心拖动、数字键、方向键或触发键按住松开；每次命中目标后附带 `0.42s` 稳定守卫，期间屏蔽点击、键盘与 VoiceOver 激活，避免覆盖提交动效或误触下一目标，并在高对比度下强化目标环可见度）
   - `tour`：动画演示 `Tab` 切入 ALL 蜂窝网格，以及指向应用后按 `⇧`（或右键）展开 Action Arc 四枚芯片
   - `permission`（可选）：说明核心切换无需任何权限，仅 Action Arc 的全屏与快捷键芯片需要辅助功能，可点击通过 PermissionFlow 授权或直接跳过；已授权时该步不出现
   - `finish`：粒子爆散与手势回顾，可直接开始使用或进入 Practice Arena
   - 导航与退出：`Esc` 或「跳过引导」随时退出；`←` / `→` / `Return` 翻页（`aim` 步中方向键用于选槽）；点击背景蒙层不会误关；引导内的亮起键帽与节拍圆点按 WCAG 2.1 对比度自动选定浅/深前景色，并在高对比度模式下强化键帽、触发卡片与进度点可见度；可在 **Settings → 系统 → 使用引导 → 欢迎引导 → 重新播放** 重播
2. **首次真实召唤**：在 Halo 轮盘旁（默认正下方，近屏底时自动翻转至上方，并对屏幕四边保留 `8pt` 边距钳位，超紧凑屏幕下回退至居中；窗口层级始终保持在轮盘与 Studio 背景之上）浮现 8 秒鼠标穿透提示芯片（`OnboardingOverlay` / `OnboardingChip`），动态显示当前触发键手势流（如「双击左 Option → 按住 → 选择 → 松开」）与「中心 / ESC 取消 · 数字键直选 · 第二次需按住」
3. 提示芯片 8 秒后或随 Halo 提交/取消自动淡出，仅显示一次（标志位 `halo.onboarding.shown`）；可在 **Settings → 系统 → 使用引导 → 首次提示蒙层 → 重置** 重新触发
4. 未固定槽位可按「常用排行」随切换自动填充（空槽显示 `+`，可随时点击固定），也可在场景设置中选择按「已打开应用」实时同步 Dock 应用
5. AX 权限**不**在核心路径强求：首启引导里的授权步骤完全可选，仅 Action Arc 的全屏与自定义快捷键芯片需要辅助功能权限
6. **槽位数 N 默认 8**（Hue 原味）；首启引导聚焦触发与方向肌肉记忆，不强调 N 可配，用户可在 **Settings → 应用与场景** 中按场景随时调整
