# Halo — 产品设计

> 状态: v1.3.0+ 实现对齐 (2026-12-26). 文档基线 = 实现; 与 [INTERACTION.md](INTERACTION.md) / [VISUAL.md](VISUAL.md) / [SETTING.md](SETTING.md) 配套.
> 主语言: 中文.
>
> **v1.3.0 实施备注**:
> - §7 取色策略已删除 Hue-8 调色板降级（每个 app 直接使用自身 icon 提取的 OKLCH 主色，低饱和图标保留原淡色，提取失败回退 chroma-0 中性色），冲突解算按 `360°/N × 0.6` 阈值与 `+360°/N × 0.4` 单次推角执行，详见 [VISUAL.md §4.2–4.3](VISUAL.md)。
> - 多 Profile 切换（含按前景应用与外接显示器拓扑自动切换、Spatial Memory Mode、实时「已打开应用」多环模式）、音效与触觉反馈、动效与 Reduce Motion、Action Arc 2.0（含可选 AX 同应用窗口胶囊）、ALL 蜂窝启动台、Halo Studio 主题工坊、Practice Arena 练习场、`.haloprofile` 导入导出与 Config Doctor 均已落地。
> - 触发器：单击 chord（默认 `⌘⌥ Space`）+ 双击辅助键（5 选 1：`⌥-L` / `⌥-R` / `⌘` / `⌃` / Mouse 3 Middle，默认 `⌘`）；单环 12 槽支持 `1–9 / 0 / - / =` 直选。
> - 最低系统要求为 macOS 13+，开机自启采用 `SMAppService.mainApp` 登录项注册（非 LaunchAgent）。

## 1. 概览

Halo 是一个 macOS 径向应用启动器（radial launcher），灵感来自解谜游戏 *Hue* 的色环切换机制。按住快捷键召唤一个圆形 Halo，方向定向高频或已打开应用（单环 **N 可配置 4–12，默认 8**；实时「已打开应用」默认场景可在超过 12 个打开应用时自动扩展至 2–3 同心环、最多 36 槽），松开即切过去。

**形态：独立 macOS App。** 开箱即用，核心切换链路（轮盘、双击触发、菜单栏、`NSWorkspace` 切换）完全不需要辅助功能权限（AX）。AX 仅作为可选能力限定在 Action Arc 的**全屏切换芯片**、**键盘快捷键自定义芯片**，以及**已授权 AX 时展示的同应用窗口胶囊**（核心切换路径从不请求 AX）。

## 2. 为什么要做

`⌘Tab` 是线性列表，按住才能看见，松开就走人 — 一旦记错位置就要重新唤起；Dock 要鼠标横扫；Raycast 类要键入。这三类都没有为"我有 6–8 个 app 真的天天用"这个普遍场景提供一个**纯肌肉记忆**的入口。

Halo 把 Hue 游戏里"色 = 上下文"的把戏借过来：**每个高频 app 占圆环里一个固定方位 + 一个稳定身份色**，位置 + 颜色 = 一次性识别，无需眼睛扫描列表，方向键 / 鼠标方向都能击中。

## 3. 灵感：Hue 的核心机制

游戏 *Hue*（Curve Digital, 2016）的核心是 8 色色环：玩家旋转色盘把世界染色，与当前色相同的障碍融入背景消失。Halo 借三件事：

1. **径向 ≠ 线性**：8 个方向比一维序列承载更多肌肉记忆。
2. **选中即整体染色**：被选 app 的身份色短暂接管视觉环境，给出强反馈。
3. **可逆**：来回切只是换色，没有破坏操作。

## 4. 目标用户与场景

| 是 | 不是 |
| --- | --- |
| 每天反复在 5–10 个固定 app 之间切换的工程师 / 设计师 / 写作者 | 偶尔用、一周一次的长尾 app 用户（这是 Spotlight / Raycast 的事） |
| 已有 Dock / `⌘Tab` 肌肉记忆但觉得不够快的人 | 完全不在意切换效率、靠 Mission Control 的人 |
| 想用方位 + 颜色双通道形成肌肉记忆的人 | 重度多 Space / Stage Manager 用户（Halo 不竞争，是补位） |

典型路径：写代码（Cursor）→ 看文档（Safari）→ 回消息（Slack / Telegram）→ 看图（Figma）→ 回代码 ↻

## 5. 架构

- Bundle id：`com.halo.launcher`
- `LSUIElement = true`，无 Dock 图标，只在菜单栏有一个小图标
- 切换实现：优先读取已运行实例的 `bundleURL`，否则通过 `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)` 解析应用路径，对已运行与冷启动目标统一走 `NSWorkspace.shared.openApplication(at:configuration:completionHandler:)`（因 macOS 14+ 协作激活会静默丢弃 `LSUIElement` 代理发起的 `NSRunningApplication.activate(options:)`，且 `NSWorkspace.launchApplication(_:)` 已废弃）
- **不需要 Accessibility 权限**就能完成全部核心切换能力（轮盘、双击触发、菜单栏、`NSWorkspace` 激活/启动、ALL 启动台、Open Folder / Open URL / Shortcuts / AppleScript 自定义动作）
- AX 仅限定在三处可选能力：Action Arc 的**全屏切换芯片**、**键盘快捷键自定义芯片**，以及**在用户已授权 AX 且目标应用存在多窗口时展示的同应用窗口胶囊**（窗口标题仅驻留内存，绝不写入日志或磁盘；核心切换从不触发 AX 授权提示）
- 频率统计监听 `NSWorkspaceDidActivateApplicationNotification`，本地 `UserDefaults` 持久化，**完全无网络**
- 不写第三方 app 的任何状态；不修改其他 app 的窗口几何；不挂全局 input hook

### 5.1 模块划分

```
HaloApp           ← 独立 App target（main entry、菜单栏图标、Settings 窗口）
HaloCore          ← 核心库（无 UI 依赖，可单测）
  ├ HaloEngine        Top-N 频率选择、Pin 优先级
  ├ UsageStore        UserDefaults 持久化、衰减、统计
  ├ AppIdentityColor  Icon 取色 + 冲突解算
  └ Switcher          NSWorkspace 切换封装
HaloUI            ← SwiftUI 视图
  ├ RadialView        N 瓣几何与渲染（N 来自配置）
  ├ HaloWindow        Halo NSWindow + level / behavior
  └ Hotkey            全局快捷键注册（Carbon HotKey 或等价方案）
```

切换由 `Switcher.switchTo(bundleID:)` 一个入口完成。UI 与频率 / 取色解耦，便于单测。

## 6. Top-N 频率模型

```
score(app) = α · normalize(activations_7d)
           + β · recency_decay(last_used)
           + γ · pin_bonus
α = 0.6, β = 0.3, γ = ∞ if pinned
```

- 监听 `NSWorkspaceDidActivateApplicationNotification` 累计激活次数
- 7 天滚动窗口；7 天外指数衰减
- **槽位数 N 可配置 4–12，默认 8**
- 槽位分配：前 `⌈N × 0.6⌉` 走 **MFU**（最常用），后 `⌊N × 0.4⌋` 走 **MRU**（最近用过但 MFU 没排进的兜底）
  - N=4: 3 MFU + 1 MRU
  - N=6: 4 MFU + 2 MRU
  - N=8: 5 MFU + 3 MRU （默认）
  - N=10: 6 MFU + 4 MRU
  - N=12: 8 MFU + 4 MRU
- 用户可 **Pin** 任意 app 到固定槽位（替代该槽的自动选择）
- 设置只暴露三档：`MFU only` / `Balanced（默认）` / `MRU only`，不暴露 α / β 数值
- 更改 N：Pin 关系跟 app 走，不丢失；未 Pin 的槽位按新 N 重排

## 7. 应用身份色

- 默认通过 `DominantColorExtractor` 从 app icon 自动提取 OKLCH 主色（24-bin 色相直方图，按 `chroma × alpha` 加权）
- **无 Hue-8 调色板降级**：低饱和图标保留自身淡色；仅当图标无法读取或全灰度无色度像素时回退为 chroma-0 中性色（`oklch(65% 0 0)`），不向其他色相借色
- 冲突解算（`IdentityConflictResolver`）：按真实激活频次排序，两槽身份色色相差 `< 360° / N × 0.6`（例如默认 `N=8` 时阈值 `27°`）即视为冲突；高频槽锁定原色，低频冲突槽沿色相环单次推送 `+360° / N × 0.4`（默认 `N=8` 时 `+18°`），每轮最多推一次以防止级联漂移；chroma-0 中性槽不参与推送
- 用户可在 Settings 覆盖任意 app 的身份色，覆盖项始终最高优先级

## 8. 核心基线范围（含已演进能力）

以下能力构成 Halo 的核心产品基线，现已全部在 v1.3.0 中落地：

1. 全局 hotkey 长按召唤、松开提交、ESC 取消（支持 Carbon 组合键 + 5 选 1 双击辅助键）
2. N 瓣径向 Halo（**N=4–12，Settings 可配，默认 8**；实时「已打开应用」场景自动扩展 2–3 同心环至最多 36 槽），槽位稳定，按身份色高亮
3. Top-N 频率排序 + Pin + 多 Profile 切换（含按应用焦点/外接显示器自动切换、Spatial Memory Mode）
4. 鼠标方向 + 键盘方向 + 键位直选（`1–9 / 0 / - / =` 覆盖单环全部 12 槽）
5. 独立 macOS App（macOS 13+）+ 菜单栏图标 + `SMAppService.mainApp` 登录项自启（非 LaunchAgent）
6. Settings 窗口：Controls、Appearance（`AppearanceMode`、音效与触觉、方向光束、ALL 透镜、Halo Studio）、Apps & Profiles、Actions（Action Arc 2.0）、Excluded Apps、System（Practice Arena、Config Doctor）、About（Ranking Insights & Activity Log）
7. 首次运行引导（7 步全屏互动引导 + 首次召唤 8 秒浮动提示芯片，详见 [Onboarding 设计稿](superpowers/specs/2026-12-24-onboarding-redesign.md)）

## 9. 明确非目标

- 不做命令面板（Raycast / Alfred 已经做得很好）
- 不做文件 / Web 搜索
- 不做 plugin / extension 生态
- 不做云同步（v1 本机 `UserDefaults`；跨设备 v0.4 再说）
- 不做 Touch Bar / Apple Watch 入口
- 不替代 `⌘Tab`：用户应该可以两者并存

## 10. 命名与品牌

- 项目名 / 产品名：**Halo**（圆环、光晕；与"染色"反馈呼应；好记）
- Bundle id：`com.halo.launcher`
- 中文称呼：**Halo 启动器**
- 视觉基调：Liquid Glass 自适应玻璃材质（`AppearanceMode` 支持 `.system` / `.light` / `.dark`，默认 `.system`）、身份色高亮、动效短促克制并完整尊重 Reduce Motion

## 11. 路线图

| 版本 | 状态 | 内容 |
| --- | --- | --- |
| v0.1 – v1.1 | 已发布 | 召唤与切换、Top-N（4–12）、Pin、OKLCH 身份色、Excluded Apps、5 选 1 双击触发、`1–9 / 0 / - / =` 键位直选、Settings |
| v1.2 – v1.3.0 | 已发布 | 多 Profile（含应用焦点与外接显示器自动切换、实时「已打开应用」多环、Spatial Memory Mode）、音效与触觉反馈、Action Arc 2.0（含可选 AX 同应用窗口胶囊）、watchOS 风格 ALL 蜂窝启动台、Halo Studio、Practice Arena、`.haloprofile` 导入导出、Config Doctor、`SMAppService.mainApp` 登录项、macOS 26 Liquid Glass |
| 后续规划 | 评估中 | 跨设备 Pin / 配色同步（iCloud KV-Store） |
| 后续规划 | 评估中 | Mac App Store 上架可行性评估（核心路径不依赖 AX，需权衡可选 AX 芯片形态） |

## 12. 风险与未决

| # | 项 | 备注 |
| --- | --- | --- |
| R1 | hotkey 与系统 / 其他 App 冲突 | Settings 提供系统快捷键冲突提示与改键 |
| R2 | 自动取色对部分应用（深色 icon、纯灰）效果差 | chroma-0 中性回退 + 用户手动颜色覆盖 |
| R3 | `NSWorkspace.activate` 在某些 sandbox 应用下行为不一致 | v0.1 验证 Safari / Cursor / Slack / Figma / 终端 / Mail / Notes / Finder 八个常见目标 |
| R4 | 频率统计冷启动期数据不足 | 首次运行引导 Pin；7 天前虚线槽 + "+" |
| R5 | 长按 hotkey 与"短按 = Quick Swap"如何不打架 | 200ms 阈值；超过即进入 Halo，未超过则按短按语义切上一个 app |
| R6 | 用户频繁改 N 会扰乱已建立的肌肉记忆 | 默认从 8 起步，建议至少 2 周后再调整；Settings 改 N 时弹一次提示"会重排未 Pin 槽位"；Pin 跟 app 走，不丢失 |
