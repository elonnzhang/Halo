# 首启 Onboarding 重设计

> 状态：已实现（2026-12-24）。替换原单卡片 `WelcomeOverlay`。

## 范围

`WelcomeWindowController` 的对外接口不变：`showIfNeeded` / `showAgain` / `halo.welcome.shown`，入口还是首启和 Settings → General →「重播」。卡片内容换成 7 步全屏引导：

| 步骤 | 内容 | 交互 |
| --- | --- | --- |
| intro | 用户真实轮盘的图标从外圈旋入，落位成发光环，环随后自绘完成 | 无 |
| trigger | 5 种双击触发键卡片（⌥左 / ⌥右 / ⌘ / ⌃ / 中键），写入 `prefs.doubleTapTrigger` | 点选 |
| summon | 按键动画演示「双击→按住」；实时检测，按住时真实 `RadialView` 绽放 + ripple，松开或按组合键记为完成 | 真实手势 |
| aim | 真实 `RadialView`（Practice overlay），点中发光目标 3 次 | 点击 / 拖动 / 数字键 / 方向键 / 触发键按住松开 |
| tour | 纯插画：Tab 把迷你轮盘折成蜂窝（ALL），⇧ 扇出 4 个 chip（Action Arc） | 无 |
| permission | 可选辅助功能授权，说明核心切换不需要；已授权时整步不出现 | 按钮调起 PermissionFlow |
| finish | 粒子爆散 + 手势回顾，可进 Practice Arena | — |

## 决定

- **状态机放在 HaloCore**（`OnboardingFlow`）：步骤列表、前进/后退边界、交互步是否完成、aim 命中计数，都是纯值类型，由 `OnboardingFlowTests` 覆盖。
- **布局数学放在 HaloUI**（`OnboardingGeometry`）：环、旋入起点、蜂窝、粒子终点，确定性输出，由 `OnboardingGeometryTests` 覆盖。
- **独立检测器**：引导期间 `pauseHotkeyForOnboarding()` 会停掉全局热键和 `DoubleTapMonitor`，所以 `OnboardingModel` 自己起一个 `DoubleTapMonitor`（轮询，不需要 AX），chord 用本地 keyDown monitor 检测。关闭时先 `stop()` 再淡出，热键立即恢复。
- **复用真实轮盘**：summon / aim 两步用独立 `HaloState` + `RadialPracticeOverlay`，与 Practice Arena 一致，不改 `RadialView`。槽位快照来自 `AppDelegate.wheelSnapshot()`，经 `PracticeArenaModel.buildVisuals` 转换。
- **授权时让位**：调起 PermissionFlow 前把 overlay 从 `.modalPanel` 降到 `.normal` 并 `orderBack`；轮询 `AXPermissionGate.isTrusted`（1s）检测到授权后恢复层级。离开该步也会恢复。
- **不因点击蒙层关闭**：多步流程误触代价高；Esc / 「跳过引导」随时退出。←/→/Return 翻页（aim 步里方向键用于选槽，Return 前进）。
- **配色**：极光背景取轮盘里的彩色身份色（≥3 个才用），否则用固定蓝/紫/青/粉；最近一次召唤或命中的 App 颜色会把主光斑拉过去。
- **动效预算**：没有全屏 `TimelineView` / `repeatForever`。极光只在换步时用 spring 迁移；tour / summon 的演示循环用 `.task` 驱动，离开该步就取消。Reduce Motion 下所有动画收窄到 0.05s，演示直接停在结束态，粒子不渲染。
- **材质**：macOS 26 用 `glassEffect` 加一层主题色底板；macOS 13–25 沿用原来的「主题底板 + hudWindow」兜底，`.behindWindow` 采样的是桌面，所以底板必须保留。

## 风险

- summon 检测依赖 `DoubleTapMonitor` 的轮询状态机；中键路径与键盘路径共用同一个实现，未单独做端到端测试。
- PermissionFlow 面板与降级后的 overlay 的层级关系只按代码推演过，需要在一台未授权的机器上手动走一遍。
- 极光用 4 个大圆加 `blur` 再 `drawingGroup`，在 5K / 多屏下首帧的成本未测量。
