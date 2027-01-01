# Halo

一款 macOS 上的环形启动器，灵感源自解谜游戏《Hue》的色环机制。一个手势在常用应用间切换：按下热键，指向方向，松开。

单一、自包含的 macOS 应用。**核心切换流程不需要辅助功能（Accessibility）权限**。

[English README](README.md) · [CHANGELOG](CHANGELOG.md)

![Halo](./attachment/halo.png)
![Halo](./attachment/launcher.png)

## 状态

**v1.4.0**（2027-01-01）—— 全链路可靠性、视觉打磨与多国键盘输入深化（3,069 项自动化测试全绿）：Wheel、ALL Launchpad、Action Arc、Practice Arena、Halo Studio、Settings、Config Doctor 与 `.haloprofile` 导入导出全链路 Bundle ID 大小写一致性；ALL 滚轮与缩放自动剥离按住中的呼出 `⇧` 并完整支持多国键盘布局（JIS、瑞士、德语 QWERTZ、法语 AZERTY、捷克、Dvorak、数字小键盘、ISO `§`）；Action Arc 同应用窗口胶囊基于标题追踪与就近匹配并增加提交防护；分享卡片与「降低透明度」WCAG AA/AAA 对比度升级；Halo Studio 感知 OKLCH 色域映射、净变更图层统计与无空转 Undo/Redo；同时延续 watchOS Launchpad ALL 网格、Halo Studio、场景自动切换、互动式练习场、Config Doctor、[PermissionFlow](https://github.com/jaywcjlove/PermissionFlow) 辅助功能引导、macOS 13+ 与 macOS 26 完整 Liquid Glass。

## 安装

需要 **macOS 13（Ventura）及以上**。通用二进制（Apple Silicon + Intel）。Liquid Glass 表面在 macOS 26（Tahoe）点亮，更早的 macOS 自动回退到 `NSVisualEffectView`，视觉配方保持一致。

### Homebrew

```sh
brew install --cask elonnzhang/tap/halo
```

*（当前为 ad-hoc 签名版本：如首次打开触发 Gatekeeper 拦截，安装时可附加 `--no-quarantine`，或执行 `xattr -dr com.apple.quarantine /Applications/Halo.app`。）*

### 从源码构建

```sh
make install           # release 构建 + ad-hoc 签名 + 拷贝到 /Applications
open /Applications/Halo.app
```

或构建可分发的 zip：

```sh
make dist              # 产出 dist/Halo-vX.Y.Z.zip（版本号取自 Info.plist）
```

## 使用

### 轮盘（layer 1）

1. 按 **`⌘ ⌥ Space`**（或双击你配置的辅助键 —— ⌥左 / ⌥右 / ⌘ / ⌃ / 鼠标中键）。
2. 移动光标 —— 或按方向键 / 数字键 —— 高亮目标槽位。
3. 松开热键 —— 或点击 / 按 `Return` —— 完成切换。`ESC` 取消。

全新安装默认启用实时的**已打开应用（Running Dock Apps）**场景，自动镜像当前 Dock 中已打开的应用，并在打开超过 12 个应用时自动扩展为 2–3 层同心圆环（最多 36 个槽位）。后台图标预热会提前填充共享图标缓存，让召唤更顺滑，环境雾光渲染（`SoftMistHaloView`）在隐藏、进入 ALL 或失活时自动暂停。在轮盘高亮槽位上按 `⌘P` 支持真正原地固定/取消固定而无需收起轮盘；冷启动应用时保留短暂的 `.committing` 停留锁以保持提交反馈清晰，且重新召唤（含无竞态的 ALL → 轮盘重新召唤）始终保留此前的前台应用上下文。点击 Halo 自身的辅助窗口或打开设置、Halo Studio、练习场、欢迎引导、启动场景时，会自动干净收起活跃的轮盘或 ALL 且不抢夺焦点；轮盘与 ALL 安全透传 `⌃Space`（输入法切换）、`⌘Space`、`⌥Space`、带修饰键的 `Return`/`Enter` 以及 `⌃←`/`⌃→`（Spaces 切换）；提交、冷启动、Action Arc 动作或同应用窗口前置失败时自动恢复此前的前台应用，不会把 Halo 滞留在前台。多显示器召唤采用含外边缘的闭区间屏幕路由（并在光标所在屏幕的 `visibleFrame` 内居中），锁屏、显示器休眠或快速切换用户时自动收起面板并重置触发器按住状态；轮盘槽位与 Action Arc 芯片均提供完整的 VoiceOver 激活与选中操作，高对比度模式下同步强化空槽轮廓、应用首字母徽章（monogram）与 `+` 标记。切换或新建基于使用频率的排序场景后，最常用的 **N** 个槽位（4 / 6 / 8 / 10 / 12，支持 `1`–`9`、`0`、`-`、`=` 直选）将由过去 7 天激活频率（仅 MFU / 平衡 / 仅 MRU）与固定槽位共同填充。在「设置 → 应用与场景」可将特定应用钉到槽位、切换槽位来源或覆写其身份色。

### Action Arc（layer 2）

轮盘召唤期间按 **⇧** 或点右键，会在光标所在槽位周围扇出芯片：**Quit · Fullscreen · Hide** 以及最多 **3 枚自定义操作**。光标悬停松开触发键，或直接按数字键 **`1`–`6`** 即可执行（键盘或滚轮切槽时自动清空残留的芯片悬停态）；点别处取消。自定义操作支持无需辅助功能权限的**打开文件夹**（动作编辑器、运行时、Config Doctor 与 `.haloprofile` 导入导出共享绝对/`~`/`~/` 路径语法校验并拒绝 ASCII 控制字符、相对路径与 `~otheruser`，运行时与 Config Doctor 进一步执行一致的磁盘普通目录校验，拦截文件、脚本、`.app` 等包目录与悬空符号链接）与**打开链接**（含网页与应用深链，在动作编辑器、运行时执行、Config Doctor 与 `.haloprofile` 导入导出全链路拦截控制字符及 `file:`、`javascript:`、`data:`、`vbscript:`、`blob:`、`about:` 等高危协议），以及 **Run Shortcut**、**AppleScript** 和**键盘快捷键**，在「设置 → 操作」中编辑。

Fullscreen / 键盘快捷键 chip 需要辅助功能权限，未授权时 chip 会变暗并显示黄色提示。若已授权且目标应用有多个窗口，Action Arc 旁侧还会异步浮出最多 5 条玻璃窗口胶囊，支持点击或按 **`↑`/`↓`** 聚焦并按 **`Return`**（或松开触发键）直达特定窗口（标题仅驻留内存，不落盘、不写日志）。Halo 其它路径仍然不需要辅助功能。

### ALL 网格（layer 0）

watchOS 风格的全屏蜂窝网格，把全部安装的应用平铺出来 —— 用于轮盘 top-N 不够时。

- **进入** —— 在轮盘召唤期间按 Tab 切到 ALL profile，或直接点击轮盘顶部那个蜂窝图标 pill。
- **搜索** —— 直接打字，支持按应用名称与 bundle ID 做模糊与首字母缩写匹配（`⌘⌫` 一键清空）；命中应用会在中央平台重排成紧凑群簇。
- **导航** —— 光标悬停原地选中；方向键在相邻 cell 间步进，并将选中的应用平移至视野内。
- **启动** —— `Return` / `Space` / 点击；松开召唤键后 ALL 保持打开。
- **现场编排与快捷操作** —— 轮盘或 ALL 中按 `⌘P` 原地固定/取消固定到当前场景；ALL 中按 `⌘L`（或点击顶部「运行中」玻璃胶囊）一键只看当前正在运行的应用，按 `⌘R` 在访达中显示、按 `⌘Q` 退出正在运行的选中应用（保持 ALL 打开），可自适应收缩并支持头部截断的搜索胶囊在输入或筛选时实时显示 `命中 / 总数` 计数，同时始终保持「运行中」筛选胶囊可见；右键任意应用可固定/取消固定、在访达中显示、屏蔽/恢复 Halo 或退出应用。
- **平移与缩放** —— 触控板双指滑动或直接拖拽支持带边界橡皮筋回弹的自由惯性平移；触控板捏合、鼠标滚轮或按国际键盘布局感知的 `⌘+` / `⌘-` / `⌘0`（兼容 AZERTY、QWERTZ、Dvorak、JIS、数字小键盘、西里尔与拼音输入法）支持以光标为锚点的 Digital Crown 连续缩放与重置。图标微标签按空间平滑截断，高对比度模式下同步强化微标签、胶囊与空状态可读性，VoiceOver 会合并朗读「运行中，已固定」（`"Running, Pinned"`）状态并播报全部 ALL 进入、筛选与搜索状态转换。
- **取消** —— 两段式 `ESC`（搜索栏非空时先清空搜索词，再次按 `ESC` 关闭 ALL）。

应用按使用频率排序（最常用的在中心），并通过 watchOS 风格曲面边界平台透镜呈现（演化自 [onevra](https://github.com/oneo-me/onevra) 的 `honeycomb.go`，MIT）：宽阔的中央平台保持完整尺寸与清晰度，进入四周曲面边界的图标平滑缩小、向内收拢并朝视口边缘淡出。曲面倾角、视口范围和边缘透明度可在「设置 → 外观 → ALL 网格」调整；ALL pill 在「设置 → 应用与场景 → 显示 ALL」开关。

### 菜单栏

点击菜单栏图标可无需键盘直接召唤（`Summon Halo (<shortcut>)` 实时显示当前快捷键提示）、在 `Profile · <Name>` 菜单中查看并切换当前活跃场景、一键**启动此场景**、快速开关**演示模式**、一键排除当前前台应用、快速直达 **Halo Studio…** 与**练习模式…**，或打开设置。

## 设置（菜单栏 → 设置…）

侧栏可直接打开七个页面（亦支持国际键盘布局感知的 `⌘1`–`⌘7` 快捷键切换，以及全局 `⌘/` 随时打开快捷键速查表）。设置、Halo Studio、练习模式与 Pin 选择器均支持多显示器与紧凑屏幕下的 `visibleFrame` 自动适配与钳位，并在显示器拓扑或分辨率变化时实时重新钳位（保留贴边/平铺位置，切回更大屏幕时自动恢复默认最小尺寸下限；设置窗口默认 960 × 760，最小 900 × 640，可缩放），无边框的欢迎引导蒙层则通过 `SecondaryWindowPlacement` 路由至光标所在屏幕的完整 `screen.frame`。

- **召唤与切换** —— 设置快捷键（录制期间同步暂停全局 Carbon 热键与双击监听，并在完成、取消、失焦或关窗时自动恢复；含非阻塞的系统快捷键冲突提示与行内注册失败警告，点「重置」可重试注册）、召唤位置、双击间隔和轮盘导航，或直接打开当前场景。录制快捷键时按 Esc 可取消。
- **外观** —— 调整主题、背景不透明度、音效与触觉反馈、方向光束、可读性选项（含不覆盖原有偏好的**演示模式 / Presenter mode**，开启时受影响的光束与可读性开关会显示行内临时覆盖提示）、轮盘尺寸和 ALL 网格的透镜效果。
- **应用与场景** —— 用绑定轮盘把应用钉到槽位（设置页、自动切换规则、分享卡与空槽 **Pin 选择器**均采用异步非阻塞应用目录、元数据与图标加载，Pin 选择器支持模糊与首字母缩写搜索排序，搜索时最佳匹配项以强调色高亮并附带 VoiceOver 提示，按 `Return` 直选首项、按 `Esc` 先清空搜索再关闭），支持固定槽位顺/逆时针整体旋转、拖放互换与无障碍单步调位；每个槽位弹窗内可改身份色、单步调位、取消 pin 或一键直达该应用的 Action Arc 自定义操作配置。顶部一排会自动换行的场景胶囊（所有场景始终可见）在多个 **profile** 之间切换（支持拖拽或无障碍**左移 / 右移**调序）；每个场景各自记住 pin、槽位数、环境色、排序方式（MFU / 平衡 / MRU）、可选的**空间记忆模式**（锁定固定方位，不按频率自动填充或重排未固定槽位）、可选的前台应用与显示器自动切换规则，并支持一键**启动此场景**；`⋯` 或右键菜单支持离主线程导入导出 `.haloprofile` 并弹出温和的确认 Toast（预览图标与目录异步非阻塞加载，含隐私安全的自定义操作迁移）与导出支持多圈的实时 Retina 视觉分享卡。胶囊旁的 **Show ALL** 开关加入内置的 ALL 场景。
- **操作** —— 为每个应用配置最多 3 枚 Action Arc 自定义芯片（打开文件夹 / 打开链接 / 键盘快捷键 / Run Shortcut / AppleScript），侧栏显示动作计数徽标并提供行右键菜单（**添加自定义操作…**、**在访达中显示**、**复制 Bundle ID**、**移除全部**），支持 `⌫` 键盘删除与 5 秒冲突安全**撤销（Undo）** Toast、一键**复制**、上移/下移调整 `4`–`6` 快捷键顺序、同应用重复快捷键冲突提示、常用模板，以及支持自动聚焦名称、SF Symbol 实时校验（无效名称自动回退默认图标）与 8 枚常用 SF Symbol 一键快捷选择的动作编辑器。
- **排除应用** —— 在指定 bundle ID 内屏蔽 Halo 触发（IDE、设计工具、远程桌面、游戏），支持行右键菜单、`⌫` 键盘删除，重复选择已排除应用时弹出 Toast 提示。「应用推荐」按系统中实际安装的应用过滤（列表非空时支持无损**添加缺失项**增量合并）；页面顶部会显示本会话最近拦截 Halo 的应用与拦截次数，并支持一键**恢复 Halo**。
- **系统** —— 管理登录自启（与 `SMAppService.mainApp.status` 实时同步，注册/注销失败时自动回滚并弹出 Toast 提示，处于 `.requiresApproval` 状态时行内展示「打开登录项…」直达按钮）、语言、使用引导（含离主线程非阻塞轮盘图标预热、WCAG 自适应高对比度视觉优化、瞄准练习步每次命中目标后的 0.42s 稳定守卫以屏蔽提交动效期间的额外点击/键盘/VoiceOver 激活，首次引导蒙层「重置」按钮随显示状态实时禁用并在重置后弹出 Toast 确认）、互动手感训练场（Practice Arena，支持全键盘访问（Full Keyboard Access）、VoiceOver 目标/结果播报与色彩记忆选项操作，适配浅色/深色/高对比度的 WCAG-AA 命中、失误、纪录与提速配色及异步图标预热，内置窗口内场景切换菜单与 `⌘[` / `⌘]` 循环切换任意场景、其 Studio 主题及按场景隔离的紧凑标签设置而不改动全局活跃场景，`⌘1`–`⌘3` 切换模式、`⌘R` 重开与 `⌘C` 复制成绩，含各模式个人最佳纪录、最近 12 局反应时间趋势折线图与连击统计）、**Config Doctor 2.2** 配置体检（与运行时保持一致的磁盘普通目录与路径语法校验，检出非普通目录或格式非法的「打开文件夹」目标——含文件、脚本、`.app` 包目录、悬空符号链接、控制字符与 `~otheruser`——及无效或高危协议的「打开链接」，以及已卸载的自动切换触发应用和跨场景冲突/被遮蔽的前台应用与显示器自动切换规则）和诊断日志导出。
- **关于** —— 版本号、GitHub / 许可证链接、运行时元数据、内置**键盘快捷键**速查表（**查看快捷键…** 或全局 `⌘/`，高对比度下强化键帽胶囊边框与底色）、诊断与排序洞察查看器（列表与**应用星图**均采用异步非阻塞图标加载，支持输入法安全的两段式 `Esc` 先清空日志搜索或取消星点选中再关闭，支持 `⌘F` 聚焦活动日志筛选框——位于洞察页时自动切回——含支持点击错误计数胶囊一键切换仅看错误与直达 `halo.log` 在访达中显示的活动日志、7 天排序洞察、7 天**应用星图 / App Constellation**（选中星点支持一键 **Pin / Unpin** 及 `⌘P` 快捷键，同步更新当前与溢出固定项）、一键**清空 7 天使用记录…** 与离主线程本地匿名调试快照 **Export Debug Snapshot…**）及诊断日志导出。

规格文档：[产品设计](docs/PRODUCT.md) · [交互规格](docs/INTERACTION.md) · [视觉规格](docs/VISUAL.md) · [设置规格](docs/SETTING.md)。主要工作语言是中文。

## Halo Studio 主题工坊

从「设置 → 外观 → 打开主题工坊」进入。点击缩略图试用荷塘、春樱或星空，使用离线 OKLCH **主题工坊**（5 套精选预设、3 档氛围选择器 **鲜活 / 静谧 / 午夜**（Vibrant / Calm / Midnight）实时按当前色相重调和，或黄金角**随机色相生成**，`⌘Z` 可撤销），或单独在「背景」页选择样式与导入图片。在「轮盘」页编辑轮廓和导入纹理，点选应用设计单瓣，在预览中拖动时钟和任务状态并自动避开轮盘落位（位于默认位置时「还原位置」自动禁用）。画布下方的槽位数仅用于预览，选择 18 或 36 可查看双圈或三圈效果。点击「应用到场景」保存。通过文件菜单导入 `.halotheme` 预览，导出时可选择是否附带图片。

在「单瓣」页，白框标出正在编辑的应用。点击应用菜单旁的左右箭头，或按 `⌘[`、`⌘]` 切换应用。按 `Esc` 返回「轮盘」页。

如需生成主题，请展开画布下方的「用 Agent 设计」，启动本机 Ollama，选择 Codex CLI（自动跨标准路径与按语义化版本排序的 NVM 目录探测），输入已安装的本地模型名称并点击「测试生成」。锁定想保留的图层，再描述要改动的内容。生成图片需另选本机 stable-diffusion.cpp 的 `sd-cli` 和模型文件。Claude Code 和 agy 可检测版本，离线推理能力待验证。已保存的主题可以独立运行。

## 开发

```sh
make build             # debug 构建
make test              # 单元测试（HaloCoreTests + HaloUITests）
make check             # 13 项自动化仓库不变量检查（本地化对齐/孤立键/Check #12 缺失 NSLocalizedString 键、HaloCore/AX/隐私/onChange 守卫、全部 4,565+ 个 macOS 13.0 之后新增 SF Symbol 校验、部署目标与版本一致、Markdown 链接、git diff --check，以及 Check #13 脚本语法与 parse_perf_log.py --self-test）
make app               # 产出 dist/Halo.app（release，ad-hoc 签名）
make smoke             # 基于 dist/Halo.app 临时副本运行黄金路径 UI 冒烟测试
make bench             # 基于 HALO_PERF_LOG=1 输出黄金路径关键阶段耗时（p50/p95/max ms）
make clean             # 清除 .build 和 dist
```

## 项目结构

```
Sources/HaloCore        无 UI 内核：engine、usage、OKLCH、prefs、profiles、actions、perf signpost
Sources/HaloUI          SwiftUI 视图 + Carbon 热键 + DoubleTapMonitor + 网格 + arc + NSPanel
Sources/HaloApp         AppDelegate、设置窗口、各标签、Pin 选择器、登录项（SMAppService）
Tests/Halo{Core,UI}Tests  纯逻辑 + 视图层几何 / 状态测试
Resources/              Info.plist、*.lproj/Localizable.strings（en + zh-Hans）、Halo.icns
scripts/                build-app.sh、smoke.sh、bench-perf.sh、check-invariants.sh、notarize.sh、render-icon.swift
docs/                   产品 / 交互 / 视觉 / 设置规格（中文）
```

## 权限

Halo 核心切换 **不需要辅助功能权限**。两条触发路径都是被动状态查询：Carbon `RegisterEventHotKey` 主热键；`CGEventSource.flagsState` + `NSEvent.pressedMouseButtons` 轮询双击辅助键。激活追踪走 `NSWorkspace` 通知。无 event tap、不读辅助功能树、无输入监控。

仅当你触发了需要权限的 Action Arc chip（Fullscreen toggle、自定义键盘快捷键）时才会请求辅助功能。未授权时 chip 会变暗显示黄色提示。触发变暗的 chip 会打开「系统设置 → 隐私与安全性 → 辅助功能」，并在窗口旁浮出一个跟随窗口的小面板——把面板里的 Halo 拖进列表即可授权。该引导由 [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow) 提供。若系统已授予辅助功能权限且目标应用存在多个窗口，Action Arc 还会异步提供可选同应用窗口胶囊以便直达特定窗口（核心切换流程从不弹窗索要权限；窗口标题仅驻留内存，不写日志、不落盘）。

## 数据与隐私

Halo 在本机运行。点击生成时，工坊把创作需求交给指定的本机工具。Codex 通过本机回环地址调用 Ollama，检测工具和生图进程禁用网络。主题、诊断日志与匿名调试快照均仅导出为本地文件，由用户决定是否分享。

存了什么：`com.halo.launcher` 下的 user defaults（槽位配置、热键、pin、覆写、profile、Custom 动作、7 天使用日志）、`~/Library/Logs/Halo/` 下的文本活动日志、启用自启时通过 `SMAppService.mainApp` 注册的 macOS 登录项。日志包含切换过的应用 bundle ID —— 不含应用内容、按键、窗口标题、截图（即使已授权辅助功能启用 Action Arc 同应用窗口胶囊，窗口标题也仅驻留内存，绝不写日志、不落盘）。

完整存储清单、重置与卸载脚本、perf 埋点 env：[docs/STORAGE.md](docs/STORAGE.md)。

## 许可

MIT —— 见 [LICENSE](LICENSE)。

Halo 内置 [PermissionFlow](https://github.com/jaywcjlove/PermissionFlow)（MIT，© 小弟调调）；其许可证随应用分发，位于 `Contents/Resources/PermissionFlow-LICENSE.txt`。
