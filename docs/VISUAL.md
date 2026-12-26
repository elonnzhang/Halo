# Halo, 视觉规格

> 状态: 与 v1.3+ 实现对齐 (2026-12-25). 配套 [PRODUCT.md](PRODUCT.md) / [INTERACTION.md](INTERACTION.md) / [SETTING.md](SETTING.md).
> 主语言: 中文.
>
> **实施备注**:
> - §2 几何参数表已更新: Halo 直径 / 图标尺寸 / 图标到圆心距离 / 面板缩放 panelScale 全部用户可调，并补充动态多环 760pt 安全上限。
> - §3.10 补充 Hue 方向光束、触觉阻尼与演示模式（Presenter Mode）视觉约束。
> - §4.2 已删除 Hue-8 fallback (本节文字已更新).
> - §8 资产清单中 "8 色 fallback 调色板" 行已移除, 与 §4.2 一致.

## 1. 视觉主张

**Liquid glass radial Halo.** 一块凸面玻璃浮盘，12 点方向一道 specular 高光弧，12 点稍偏左上模拟光源，中心 deadzone 是向内凹陷的 lens。默认态几乎全透明——瓣间 1° 角度缝隙本身就是视觉分割，不靠描边。身份色只在两个时刻介入：hover 瞬间瓣内亮起身份色玻璃 + 身份色外溢 halo，以及 commit 瞬间的 vignette ripple。

与 macOS Tahoe（System 26）的 Control Center / Spotlight 同一视觉语言：
- 顶部 rim 的亮边高光（specular）
- 玻璃"沾色"——hover 时整盘带极轻的身份色染色（~5%）
- 底部自然变暗，暗示玻璃厚度而非画一层黑底
- 中心呈凹陷 lens 状，上缘内阴影

参照同类（按属性借鉴而非整体抄袭）：

| 参照 | 借来的属性 | 不借的属性 |
| --- | --- | --- |
| macOS Tahoe 26 Control Center | 顶部 specular 弧 + 内容感知染色 | 堆叠的白色 tile 布局 |
| visionOS 浮板 | 凹凸玻璃 + rim light + 底部衰减 | 高饱和立体图形 |
| Raycast HUD | 细线分割、无重描边、深灰 + 玻璃 | 列表式信息密度 |
| Hue 游戏色环 | 8 槽方位 + 色相记忆 | 高饱和默认态 |

## 2. N 槽几何（默认 8）

槽位数 **N 可配置 4–12**。槽 0 永远对准 12 点；其余顺时针递增。下图按 N=8 绘制；其他 N 同心拓扑等价，只是每瓣角度变化。

```
          0 (北 / 12 点)
       ┌────────────┐
   7   │            │   1
       │            │
       │   ⊙ deadzone   ← 中心 dead-zone, ⌀112pt
       │   (112pt)  │     显示当前 frontmost app
       │            │
       │            │
   5   │            │   3
       └────────────┘
          4 (南 / 6 点)
```

### 角度与键位（随 N 变化）

| 维度 | N=4 | N=6 | N=8 | N=10 | N=12 |
| --- | --- | --- | --- | --- | --- |
| 单瓣角度 | 90° | 60° | 45° | 36° | 30° |
| 单瓣可视面积 | 巨大 | 大 | 适中 | 紧凑 | 极紧凑 |
| 键位直选 | 1–4 | 1–6 | 1–8 | 1–9 / 0 | 1–9 / 0 / - / = |
| 11、12 槽位直选键 | n/a | n/a | n/a | n/a | `-` / `=`（亦支持方向键 / Tab） |

### 固定参数（v1.1: 已支持用户调节, 默认值如下）

> v1.0 这一节标的是 hardcoded `Halo 外盘直径 320 pt`。v1.1 后所有几何项都通过 设置 → 外观调节, 并且整体可用 `面板大小` slider 套一层 0.80–1.50× 缩放。下表给出**默认值**与**用户可调范围**。

| 维度 | 默认值 | 可调范围 | 备注 |
| --- | --- | --- | --- |
| Halo 外盘直径 | **380 pt** | 280–440 pt | 用户在 Settings 中可调; 不随 N 变化, 瓣自适应 |
| 内圈直径 (deadzone) | **112 pt** | 固定 | 不可调; 中心图标居中显示当前应用 |
| 图标尺寸 | **48 pt** | 36–64 pt | 用户可调 |
| 图标到圆心距离 | 自动计算 | `[deadzone+iconHalf+4, visibleOuter-iconHalf-4]` | 上下限随直径 / 图标尺寸联动, 越界自动 clamp |
| 面板缩放 panelScale | **1.00x** | 0.80–1.50x | 渲染期统一倍率, 命中测试同步除以该值 |
| 面板外框 | `直径 + 200 pt` | — | 含 halo 溢出 + 阴影 + 弧外 label |
| 瓣间缝隙 | 1° 角度切缝 | 固定 | 沿径向切出, 非 stroke |
| 外盘描边 | 0.6–0.8 pt 渐变 | 固定 | 上亮下暗 + 顶部 specular 高光弧 |
| 角度起点 | -90° | 固定 | 槽 0 始终对准 12 点 |
| 单瓣角度公式 | `360°/N` | 固定 | 自动计算 |
| Icon 尺寸 | 48 × 48 | 瓣内居中显示 |
| Label 字体 | SF Pro Medium 12pt | 浮在瓣外沿弧外 28pt |

### 槽位编号

顺时针，永远从 12 点起：

- N=8：0=北 1=东北 2=东 3=东南 4=南 5=西南 6=西 7=西北
- N=4：0=北 1=东 2=南 3=西
- N=12：每 30° 一个，0=12 点位置，1 = 12 点顺时针 30°，依此类推

### 多环同心布局与 760pt 安全上限

当场景采用「已打开应用」实时模式且应用数超过 12 个时，轮盘自动切换为同心多环（`RadialGeometry.ringLayout`），相邻环间保留 `2pt` 缝隙并按单槽等面积原则分配环带半径：

| 槽数范围 | 同心环数 | 环分配策略 | 图标尺寸与画布约束 |
| --- | --- | --- | --- |
| `1–12` | 1 环 | `[N]`（沿用经典单环几何） | 保持用户配置的 `iconSize`（默认 `48pt`） |
| `13–20` | 2 环 | 内环 ≤ 外环（如 `13 → [6,7]`、`20 → [8,12]`） | 默认 `48pt` 图标下总画布仍在安全上限内，保持配置的 `iconSize` |
| `21–36` | 3 环 | 内 ≤ 中 ≤ 外（如 `24 → [6,8,10]`、`36 → [8,12,16]`） | 受 `760pt` 总画布上限约束，图标在 `[28pt, iconSize]` 间平滑缩放，保证零重叠 |

- **760pt 安全上限（`RadialGeometry.maxLiveTotalDiameter = 760`）**：将未缩放的实时多环总画布限制在 `760pt` 以内（圆盘外径 ≤ `560pt`，预留顶部场景切换条与外缘标签空间），确保在 1280×800 与 1440×900 笔记本屏幕上完整呈现而不溢出可见区域。
- **最低图标下限（`minLiveIconSize = 28pt`）**：即便在 36 槽满载或用户调大基准图标时，图标也平滑缩小到可读下限以上，避免拥挤裁切。

## 3. 状态枚举

每个状态都有"视觉"与"行为"两栏。视觉描述 Halo 当下渲染；行为描述驱动该状态进入的事件。

### 3.1 Idle（召唤完成，无 hover）

```
   ╭──────────────────╮
   │ ⌀380pt liquid    │
   │  glass disc       │
   │  ┌─ 顶部 specular 弧
   │  ⌒     ─ (12 点方向)
   │                   │
   │    ⊙ 凹陷 lens    │
   │     ⌀112pt       │
   │                   │
   │  N 瓣几乎透明    │
   │  1° 角度缝隙    │
   ╰──────────────────╯
```

玻璃层（由外到内，从下至上堆叠）：

1. **Base blur**：`NSVisualEffectView` + `.hudWindow` + `.behindWindow`，桌面内容透过来
2. **Depth radial**：`RadialGradient` 从 UnitPoint(0.42, 0.34) 起——中心 white@9%、中段 white@2%、外缘 black@22%，模拟凸面受光
3. **Content-aware tint**：hover 时整盘叠一层身份色 @5%（blendMode `.plusLighter`），hover 消失时 220ms ease-out 淡出
4. **Bottom weight**：`LinearGradient` 从 center 到 bottom，透明 → black@26%，让底半部"坠下去"
5. **Rim stroke**：`strokeBorder` 线性渐变 top-to-bottom，white@34% → 10% → 2%，宽 0.8pt
6. **Specular arc**：12 点方向 -135° … -45° 的 `SpecularArc`，中间 white@78%、两端透明，`blur(0.35)`，宽 1.1pt

瓣（SectorShape）Idle 态：
- 填色：white@1.5%（几乎不可见）
- 描边：white@3%，0.5pt（只在瓣 active 时变身份色 1.4pt）
- 瓣间分隔：靠 `slotGapDegrees: 1.0` 的角度切缝，不靠描边

中心 lens（⌀112pt）：
1. 填色：black@48%
2. 上缘 inner shadow：`Circle.stroke(LinearGradient top → clear, width 3)` + `blur(2.6)`
3. Lens rim：`strokeBorder` 渐变 white@24% → 6%，0.8pt
4. Lens 顶部 specular：`SpecularArc(-120°, -60°)`，white@48%，0.7pt
5. 中心图标：deadzone × 0.62 ≈ 69pt，居中

### 3.2 Hovering（光标进入瓣）

- 瓣背景：身份色 ×10% alpha
- 瓣描边：1.4pt 身份色
- 内侧光晕：身份色 ×55% stroke 宽 6pt + `blur(4)`，用 sector 形状做 mask，形成玻璃内部被点亮的感觉
- Icon：1.08× 放大
- 整盘：content-aware tint 身份色 @5% 淡入
- 外圈 halo：`RadialGradient(identity@32% → 0)`，`blur(18)`，延伸出 Halo 边缘

### 3.3 Preview（hover ≥ 120ms，已确认意图）

```
   ╭──────────────────╮
   │  瓣 N：              │
   │    bg = identity×14%  │
   │    stroke = identity 2pt │
   │    inner glow 6pt     │
   │  中心 icon:           │
   │    跨越淡入到 app N    │
   │  Halo 外圈：           │
   │    身份色 halo 10pt 高斯 │
   ╰──────────────────╯
```

- 瓣背景：身份色 ×14% alpha
- 瓣内侧光晕：6 pt 高斯，身份色 ×20%
- Halo 整体玻璃底色：注入身份色 ×5%
- 外圈光晕：10pt 高斯模糊，身份色 ×20% 透明度沿径向外溢
- 中心 dead-zone：原 frontmost 图标 fade-out + 目标 app 图标 fade-in（cross-fade 200ms，scale 0.95 → 1.0）

### 3.4 Committing（松开 hotkey / 点击 / 数字键）

```
   ╭──────────────────╮
   │  瓣 N 放大 1.0 → 1.1× │
   │  Halo opacity 1 → 0   │
   │  150ms ease-out      │
   ╰──────────────────╯
            ↓
   屏幕中心向外：身份色 vignette ripple
   - 半径 280 → 600 pt
   - 不透明度 0 → 0.12 → 0
   - 180ms ease-out
   - 不阻挡点击（pointer-events: none）
```

- Halo 整体淡出与 ripple 同步起跑
- ripple 是一个全屏覆盖层 `position: fixed; inset: 0`，内绘 `radial-gradient(circle at center, identity 0%, transparent 60%)`，整体 scale + opacity 双轴动画

### 3.5 Cancelling（ESC / dead-zone 释放 / 失焦）

- Halo 淡出 100ms ease-in
- 无 ripple，无颜色残留
- 区别于 commit：用户感受到"什么都没发生"

### 3.6 Empty slot（Top-N 不满）

```
       ╭────────╮
       │  + + + │   虚线轮廓 `1pt dashed rgba(255,255,255,0.18)`
       │   ＋    │   中心 "+" 符号 `rgba(255,255,255,0.32)`
       │  + + +  │   呼吸动画：opacity 0.32 ⇄ 0.48，2.4s ease-in-out
       ╰────────╯
```

> 呼吸动画**只在轮盘被 hover 时启动**（任意 sector 进入 hover 即触发，cursor 离开整个轮盘后 200ms ease-out 平滑回到 idle）。Halo 处于 idle 状态时空槽完全静止，不再每槽跑一个 `repeatForever` 动画。Reduce Motion 开启时永远静止，仅以"较亮"色态作为"wheel 被 hover"的静态提示。

提交空瓣 → 弹出 Pin 选择面板（普通 macOS sheet），允许从运行中的 app 列表里钉一个到该槽。

### 3.7 Launching（目标 app 未运行）

- 瓣符号：半透明 `rgba(255,255,255,0.45)`
- 状态点：灰 `rgba(255,255,255,0.30)`
- commit 后：瓣内 6×6 spinner，最多 1.5s，超时 → Failed

### 3.8 Failed（上次切换失败 / app 已卸载）

- 状态点：红 `#FF453A`
- commit 时：Halo 整体 80ms 水平摇晃 × 2（不变形，仅 transform: translateX(±3pt)）
- 频率计数不增加

### 3.9 首启引导与首次召唤提示（Onboarding）

首启引导已由原单卡/全屏黑蒙层演进为两阶段（详见 [Onboarding 设计稿](superpowers/specs/2026-12-24-onboarding-redesign.md)）：

1. **首次启动 7 步全屏互动引导**（`WelcomeWindowController` / `OnboardingView`）
   - **极光背景**：4 枚大圆光斑 + `blur` + `drawingGroup`，取色自当前轮盘的身份色（至少 3 个彩色槽位时采用，否则回退蓝/紫/青/粉）；最近召唤或命中的 App 身份色会把主光斑拉向该色相，只在换步时以 spring 迁移，无全屏 `TimelineView` / `repeatForever`。
   - **材质**：卡片底板在所有 macOS 版本统一采用非玻璃半透明材质板（`VisualEffectBackground`，`.hudWindow` + `.withinWindow`）叠加深/浅色底板与顶部弯月高光，避免内部 macOS 26 Liquid Glass 控件与嵌入式 `RadialView` 产生玻璃叠玻璃（glass-on-glass）嵌套；开启 **Increase Contrast** 时提高底板不透明度、隐藏弯月高光并加粗描边。
   - **步骤视觉**：`intro` 真实图标旋入成环 → `trigger` 5 张触发键卡片 → `summon` / `aim` 直接复用真实 `RadialView`（`RadialPracticeOverlay`）与绽放 ripple → `tour` 轮盘折成 ALL 蜂窝与 Action Arc 扇出插画 → `permission`（已授权时跳过）→ `finish` 粒子爆散与手势回顾。
   - **无障碍与交互**：点击背景蒙层不关闭，支持 `Esc` / 跳过按钮退出；Reduce Motion 开启时动画收窄至 `0.05s`，演示停在结束态，粒子不渲染。

2. **首次真实召唤浮动提示芯片**（`OnboardingOverlay` / `OnboardingChip`）
   - 非全屏遮罩，而是定位在 Halo 轮盘下方（近底边自动翻至上方）的 `368×86pt` 圆角胶囊芯片（`cornerRadius: 12pt`，双层柔和投影，鼠标穿透 `ignoresMouseEvents = true`）；四边均按可见屏留 `8pt` 边距钳位（超紧凑屏幕下回退至居中），避免左右或顶部裁切。
   - **内容**：首行以图标展示当前触发键的四步手势流（如「双击左 Option → 按住 → 选择 → 松开」），次行展示 `Center / ESC` 胶囊标签与「取消 · 数字键直选 · 第二次需按住」。
   - **材质与退场**：macOS 26 使用 `.glassEffect(.regular)`，macOS 13–25 使用 `hudWindow` + 主题 tint；高对比模式下增强底板不透明度与描边；8s 后自动淡出（`0.11s` ease-in），或在 Halo 提交/取消时立即淡出；Reduce Motion 下缩短入/退场时长并移除位移。

### 3.10 方向光束、触觉阻尼与演示模式

1. **Hue 方向光束（Directional Light Beam）**
   - 悬停已占槽位时，从中心 hub 外缘向目标槽位图标内缘（距图标边缘留 `4pt` 缓冲）投射一道柔和的身份色窄角光束（半角 `14°`，高对比模式收紧为 `12°`），单环与同心多环均可精准追踪槽位所在环半径。
   - **层级**：严格位于圆盘/植物主题底板之上、扇区图标与中心 hub 之下，确保外环光束绝不冲刷或遮挡内环图标。
   - **零 blur 渲染**：采用 `RadialGradient` 叠 `AngularGradient` 楔形遮罩（深色下 `.plusLighter`、浅色下 `.normal`），**无任何高斯模糊 pass**，在 120 Hz ProMotion 与 macOS 13–25 / macOS 26 上开销极低且观感一致。
   - **无障碍与动效**：跨槽切换时以 `snap` 曲线做透明度交叉淡化（避免光束长距离旋转扫过整盘）；系统开启 **Reduce Motion** 时自动隐藏。

2. **触觉阻尼（Tactile Haptics）**
   - 走零权限 `NSHapticFeedbackManager.defaultPerformer`，无 Force Touch 触控板的机型静默无操作，受 `外观 → 触觉反馈` 开关控制。
   - 通道分工：跨槽 / Action Arc 芯片悬停触发 `.alignment`，展开或切换 Action Arc 触发 `.levelChange`，提交槽位/动作触发 `.generic`，ALL 网格边界橡皮筋回弹触发 `.alignment`。
   - **防抖阻尼（`HapticTimingGate`）**：按通道独立执行 `25ms` 最小间隔节流（单通道上限 40 次/秒），既防止快速划过多环轮盘时触控板糊成连续蜂鸣，又保证高优先级的 `.levelChange` / `.generic` 提交触感不被扫槽吞掉。

3. **演示模式（Presenter Mode）**
   - 面向录屏、直播与现场分享的临时视觉增强开关（`外观 → 可读性 → 演示模式`）。
   - 开启后仅通过 `effectiveAlwaysShowSlotLabels` / `effectiveLargeSlotNumbers` / `effectiveDirectionalBeamEnabled` 三个只读计算属性在渲染期生效，**绝不改写**用户的原始偏好设置，关闭即刻无损恢复：
     - 常显所有已占槽位的精简应用名称标签；
     - 在单环轮盘上放大外缘 `1–9 / 0 / - / =` 快捷键编号并附带高辨识底圈；
     - 强制启用方向光束并适度提高峰值不透明度（峰值 `+0.10`，上限 `0.46`），仍保持零 blur 且尊重 Reduce Motion。

## 4. 调色与身份色

### 4.1 中性色调色板（Liquid glass）

| Token | Value | 用途 |
| --- | --- | --- |
| `halo-glass-light` | `white @ 9%` | 凸面高光（depth gradient 亮端） |
| `halo-glass-mid` | `white @ 2%` | 中段过渡 |
| `halo-glass-edge` | `black @ 22%` | 凸面暗端（rim 向内的过渡） |
| `halo-weight` | `black @ 26%` | 底部 weight 渐变，玻璃"坠感" |
| `halo-rim-top` | `white @ 34%` | rim stroke 顶端（受光） |
| `halo-rim-mid` | `white @ 10%` | rim stroke 中段 |
| `halo-rim-bot` | `white @ 2%` | rim stroke 底端（阴影） |
| `halo-specular-peak` | `white @ 88%` | 12 点 specular 弧中段亮度（Unreleased: 78 → 88，让高光在 OLED weight-shadow 上仍读得到） |
| `hub-fill` | `black @ 32%` | 中心 lens 基底（Unreleased: 48 → 32，hub 不再像"黑洞"，凹陷感由 rim + inner shadow 承担） |
| `hub-inner-shadow` | `black @ 40%` | 上缘内阴影 gradient 头端（Unreleased: 55 → 40，配合 hub-fill 弱化） |
| `hub-rim-top` | `white @ 24%` | lens rim 顶端 |
| `hub-rim-bot` | `white @ 6%` | lens rim 底端 |
| `hub-specular` | `white @ 48%` | lens 顶部 specular |
| `slot-idle-fill` | `white @ 1.5%` | 瓣默认填色（近乎不可见） |
| `label-capsule-fill` | `white @ 6% over hudWindow blur` | 弧外 label 胶囊 |
| `label-capsule-rim` | `white @ 28% → 4%` 线性 | 胶囊 rim stroke |
| `text-primary` | `white @ 96%` | label 主文本 |
| `text-secondary` | `white @ 55%` | 预留 |
| `text-tertiary` | `white @ 30%` | 占位 / 提示 |

身份色接入点（见 §4.2 / §4.3）：
- 瓣 hover fill：`accent @ 10%`
- 瓣 preview fill：`accent @ 16%`
- 瓣 active 内发光：`accent @ 55%` 6pt stroke + `blur(8)` masked by sector（Unreleased: blur 4 → 8，让"光晕"散开成"lit from within"，不再像贴片）
- 整盘 content tint：`accent @ 5%` `plusLighter`
- 外圈 halo：`accent @ 32% → 0%` radial，`blur(18)`
- commit vignette ripple：`accent`（见 §6）

> Unreleased 起，瓣 idle stroke 与 active 1.4pt 硬 accent stroke 都已移除。idle 状态完全靠 `SectorShape` 的 1° 角度间隙做"分槽"提示；active 状态靠上面的 inner glow + sector hover fill + slot icon 1.08× 缩放共同表达，避免在玻璃盘上生硬地画 8 条径向线。

### 4.2 取色策略（v1.1：移除 Hue-8 与饱和度兜底）

> **每个 app 的身份色 = 它自己 icon 提取出来的颜色。** 不再有固定 Hue-8 调色板，不再有"饱和度过低就借色"的兜底。Spotify 永远是 Spotify 自己的绿，Slack 永远是 Slack 自己的粉；Dia / Notion / Terminal 这类柔和或近灰度的 icon 也展示它们提取出来的淡色，而不是被替换成 palette 里的鲜艳色。

提取算法（`DominantColorExtractor`）：24-bin 色相直方图，按 `chroma × alpha` 加权，排除：
- alpha ≤ 0.5（透明边）
- 像素 chroma ≤ 0.04（近灰度像素）
- 像素 lightness ≤ 0.20 或 ≥ 0.92（纯黑/纯白背景）

返回提取胜出 bin 的加权 RGB 平均值的 OKLCH 表示。

### 4.3 身份色注入规则

- **默认源**：app icon dominant color（见 §4.2）
- **空槽 / 提取彻底失败**：chroma-0 中性灰（`oklch(65% 0 0)`），sector 不带色相
- **冲突阈值**：两槽身份色色相差 < `360°/N × 0.6` 即视为冲突
  - N=4 → 阈值 54°
  - N=6 → 阈值 36°
  - N=8 → 阈值 27°
  - N=10 → 阈值 21.6°
  - N=12 → 阈值 18°
- **冲突解算**：按真实激活频次锁定，高频保留原色，低频沿色相环推 `360°/N × 0.4` 度（仅推 hue，不动 lightness / chroma）。chroma-0 中性槽不参与推送。
- **用户覆盖**：Settings 中的 colorwell 始终最高优先级——任何 app 都可以手动指定身份色或重置回 icon 提取色

### 4.4 冲突解算示例

```
slot 1 (Figma):       oklch(60% 0.24 295)   purple
slot 2 (Slack):       oklch(58% 0.24 5)     red-pink, hue 5°
                                              ↓
       色相差 = |295 - 5| ≈ 70°, 不冲突 → 保留
```

```
slot 3 (Notion):      oklch(70% 0.18 45)    orange
slot 4 (Reminders):   oklch(70% 0.18 55)    orange-ish, hue 55°
                      色相差 = 10° < 27°（默认 N=8 冲突阈值），冲突
                                              ↓
高频是 slot 3 (Notion) → slot 3 保留 hue 45°
低频是 slot 4 (Reminders) → 推 +18°（360°/8 × 0.4）：hue 55° → 73°，得 oklch(70% 0.18 73)
```

## 5. 字体与节奏

### 5.1 字体栈

| 用途 | 字体 | 备注 |
| --- | --- | --- |
| App 内 UI（Halo / Settings） | SF Pro Text / SF Pro Display | macOS native，与系统 HUD 一致 |
| Mockup 网页 display | Geist 500/700 | 留性格 |
| Mockup 网页 body | Geist 400 | 同家族 |
| 等宽 / 键位 / Token | JetBrains Mono 400/500 | Tokens、`⌘⌥Space` 等 |

### 5.2 字号阶梯（mockup 网页内）

| Token | px | line-height | 用途 |
| --- | --- | --- | --- |
| `--fs-hero` | 56 | 1.05 | 页面顶部主标 |
| `--fs-h1` | 32 | 1.15 | section 标题 |
| `--fs-h2` | 20 | 1.3 | 子节 |
| `--fs-body` | 14 | 1.55 | 正文 |
| `--fs-caption` | 12 | 1.4 | 注释、状态名 |
| `--fs-mono-sm` | 11 | 1.3 | token 值 |

Halo 内部字号：
- 弧外 label（hover 时显示的 app 名）：SF Pro Medium 12pt，`rgba(255,255,255,0.94)`
- 瓣内无文字；状态仅靠图标 + 状态点表达

### 5.3 间距与圆角

| Token | px |
| --- | --- |
| `--r-halo` | 140 (即半径) |
| `--r-slot-outer` | 4 (瓣外角微圆) |
| `--r-deadzone` | 36 (即半径) |
| `--r-card` | 14 (mockup spec card) |
| `--r-pill` | 999 (状态切换胶囊按钮) |
| `--sp-1` | 4 |
| `--sp-2` | 8 |
| `--sp-3` | 12 |
| `--sp-4` | 16 |
| `--sp-5` | 24 |
| `--sp-6` | 32 |
| `--sp-7` | 48 |
| `--sp-8` | 64 |

## 6. 切换反馈：Vignette Ripple

```
t = 0ms
   屏幕中心 (Halo 召唤位置)
   ●  半径 280pt，不透明度 0
   
t = 90ms (峰值)
   ◯  半径 420pt，不透明度 0.12
   
t = 180ms (落地)
   ○  半径 600pt，不透明度 0
   
       移除节点
```

- 实现：`<div class="ripple" style="--c: identity-color">` 全屏覆盖
- CSS：`radial-gradient(circle at center, var(--c) 0%, transparent 60%)`
- 动画：transform: scale + opacity 双关键帧
- pointer-events: none，不阻挡任何 app 输入
- z-index 高于 Halo，低于系统 menu bar
- **Reduce Motion**：`HaloWindow` 在开启系统「减弱动态效果」时跳过提交 ripple；`RippleView` 本身在 Reduce Motion 下亦退化为无缩放的 `1.0` 比例柔和着色淡入淡出（`0.05s` / `0.04s`）。

ripple 不在 hover/preview 阶段出现；它专门标记"我刚刚做出了选择"这一瞬间。

## 7. 暗色与浅色

Halo 通过 `AppearanceMode` 支持 **自动跟随系统（`.system`，默认）**、**浅色（`.light`）** 与 **深色（`.dark`）** 三档外观，可在 `设置 → 外观` 中随时切换：

1. **自适应玻璃与前景墨色**：macOS 26 使用原生 Liquid Glass，macOS 13–25 使用 `NSVisualEffectView` 兜底；暗色与浅色模式各自校准了圆盘底色、外圈 rim 对比度、中心 lens 深度与外缘标签墨色，在亮/暗桌面上均保持清晰可读。
2. **光束与身份色适配**：方向光束在深色模式下采用 `.plusLighter` 叠加、浅色模式下切换为 `.normal` 混合，避免浅色底上出现过曝；高对比度开关（及系统「增强对比度」）会进一步收紧边线与标签胶囊底板。
3. **显式锁定**：需要固定风格（例如始终深色 HUD 观感或与浅色主题搭配）时，可将 `AppearanceMode` 从默认 `.system` 显式设为 `.dark` 或 `.light`。

## 8. 资产清单

| 资产 | 状态 | 备注 |
| --- | --- | --- |
| 8 槽几何 SVG | 在 `mockups/halo.html` 中由 JS 生成 | 后续可固化为 `.svg` 资源 |
| Settings 视觉稿 | 已落地 | 见 `mockups/halo-settings.html`(v1.1) |
| 菜单栏图标 | TBD | template image(黑白 PDF) |
| App icon 占位符号集(mockup) | 见 `mockups/halo.html` | ✈ 𝐅 # ✓ ◇ ♫ ◎ ▷ |
