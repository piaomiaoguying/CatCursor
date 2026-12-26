# 猫猫光标（macOS 纯原生版）

<p align="center"><img src="Resources/AppIcon.png" width="120" alt="猫猫光标图标"></p>

一只追着鼠标跑的小猫，住在 macOS 菜单栏。本项目是 [CatCursor](https://github.com/SpaceX-Vision/CatCursor) 的 macOS 纯原生重写版：Swift + AppKit + Metal（可切回 Core Graphics），单进程，不使用 WebView / WebKit，不联网。

## 这个版本的特殊之处

- **单进程纯原生**：去掉原版 macOS 版的 WKWebView 以及 WebContent / GPU / Networking 三个辅助进程，菜单栏、透明面板、事件监听、动画状态机和渲染全部在同一个 Swift 进程内完成。
- **Metal 路径光栅化**：猫与毛线球直接绘制到两个 300×300 的 `CAMetalLayer` 透明图层。填充采用模板缓冲 winding（stencil-then-cover），描边采用模板并集，裁剪通过离屏覆盖率遮罩实现，4× MSAA 解析为透明预乘 BGRA 纹理；路径由 CPU 展平到设备像素，顶点缓冲按帧复用。
- **Metal compute 轮廓场**：原版在 CPU 上逐帧执行的 blob 合并（`mergeBlobs`）、腿部盒式模糊、身体/腿/头/耳/尾合并、耳尾混合以及轮廓场盒式模糊全部由 Metal compute shader 完成，只把约 4.7 万个网格值拷回 CPU 提取轮廓。轮廓场用 Float32 计算，与 CPU 结果最大绝对误差约 4.6×10⁻⁶，对画面无可感知影响。
- **Core Graphics 回退**：设置环境变量 `CAT_RENDERER=cg` 可切回纯 Core Graphics / CPU 渲染路径，回退路径的输出与历史基线逐字节一致。
- **画面与原版对齐**：交互、骨骼动画、动作片段、毛线球物理和行为状态机按原版逐段移植；黑猫 / 橘猫的姿势、骨骼、毛线球轨迹与原版 JS 误差在 1e-12 量级，渲染差异仅存在于抗锯齿边缘。原版源码里的狗 / 仓鼠 / 兔子未在界面提供，本版只包含界面可选的黑猫与橘猫。
- **离线与无副作用**：无网络请求、无遥测、无更新检查；不写磁盘日志，不保存或上传鼠标轨迹；设置只写入 `UserDefaults`。鼠标监听只处理点击、拖动和滚轮，不监听键盘。
- **远程控制兼容**：检测到网易 UU 远程等远程控制会话（出现高于光标层的远程窗口或 `UURemoteServer` 窗口）时自动保留系统指针、隐藏自绘红点，小猫继续跟随系统指针并响应点击/拖动/滚轮；远程会话结束后自动恢复替换系统指针。可用 `CAT_REMOTE_COMPAT=1` 强制开启该模式。
- **验证工具齐全**：提供无头逐帧回放（`RenderTest`）、桌面交互层回放（`StageTest`）、应用自测（`--self-test`）、帧率/CPU 基准（`--benchmark` / `--benchmark-drag`）和 60 秒自动演示（`--demo`）。

## 和小猫互动

| 操作 | 效果 |
| --- | --- |
| 单击左键、右键或中键 | 小猫用对应的爪子拍一下 |
| 按住左键拖动 | 红点暂时隐藏，小猫推起毛线球；松手后红点立即恢复，毛线球滚动淡出 |
| 滚动或快速来回移动鼠标 | 触发翻滚、旋转摔跤、转圈呼噜等动作 |
| 悬停在菜单栏图标上 | 查看近期动画帧率和最长帧间隔 |

菜单栏图标菜单：暂停并恢复系统光标 / 恢复猫猫光标、黑猫 / 橘猫、小 / 中 / 大三档尺寸、退出。暂停或退出会恢复系统指针。

系统指针的临时隐藏与恢复沿用原版方案：`CGDisplayHideCursor` / `CGDisplayShowCursor`，以及非公开接口 `CGSSetConnectionProperty("SetsCursorInBackground")`、`CGCursorIsVisible` 用于后台隐藏指针。非公开接口在系统升级后若失效会自动退回显示原指针（菜单中出现「此系统保留原指针」提示），其余功能不受影响。

## 运行要求

- macOS 14 或更新版本。
- 预编译包为 Apple 芯片（arm64）；在 Intel Mac 上运行构建脚本会按本机架构编译。

## 构建

需要 Xcode 或包含 Swift 的命令行工具。在项目根目录运行：

```sh
zsh build.sh
```

脚本生成 `dist/猫猫光标.app` 和 `dist/CatCursor-Native-macOS-arm64.zip`，并打印压缩包的 SHA-256。发布包使用临时签名（ad-hoc）、未经 Apple 公证；首次打开被拦截时，请右键选择「打开」，或在「系统设置 → 隐私与安全性」中放行。

## 渲染后端与命令行参数

- 默认使用 Metal：Metal 路径光栅化 + Metal compute 轮廓场。
- `CAT_RENDERER=cg dist/猫猫光标.app/Contents/MacOS/CatCursor`：切回 Core Graphics 渲染 + CPU 轮廓场。
- `CAT_REMOTE_COMPAT=1 dist/猫猫光标.app/Contents/MacOS/CatCursor`：强制远程控制兼容模式（保留系统指针、隐藏自绘红点）；默认自动检测远程控制窗口。
- `--demo`：自动演示 60 秒（先走动、拍爪，再推毛线球、滚动翻滚、快速跑动、绕圈等），结束后自动退出并恢复系统指针；可用 `CAT_DEMO_SECONDS=10` 调整时长。演示只驱动应用内的光点，不向其他窗口发送真实鼠标事件。
- `--self-test`：模拟暂停/恢复指针、点击、拖动毛线球与淡出并检查状态，输出全为 true 表示通过。
- `--benchmark` / `--benchmark-drag`：运行 3.5 秒统计窗口，打印 `fps` 与 `worstMs` 后退出。
- `CAT_BENCH=1 .build/render-test ...`：无头逐帧基准计时；`CAT_RENDERER=metal` 可测试 Metal 离屏路径。

## 开机自启动（可选）

把 `dist/猫猫光标.app` 复制到 `/Applications/猫猫光标.app` 后，创建 `~/Library/LaunchAgents/io.github.catcursor.native.macos.plist`：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>io.github.catcursor.native.macos</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/猫猫光标.app/Contents/MacOS/CatCursor</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
```

加载并立即启动：

```sh
launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/io.github.catcursor.native.macos.plist
```

取消开机自启动：

```sh
launchctl bootout "gui/$(id -u)/io.github.catcursor.native.macos"
rm ~/Library/LaunchAgents/io.github.catcursor.native.macos.plist
```

## 性能（Apple M1，8 GB）

以下 CPU 时间均为进程（含原版的辅助进程）全部线程的用户态 + 内核态 CPU 时间，由 `wait4` 采集；实机数据为同机交替运行取中位，系统负载会让绝对数值有波动。

### 无头逐帧基准（控制器更新 + 渲染 600×600@2x，含毛线球，372 帧）

| 后端 | 平均 | p95 | 峰值 | 进程峰值内存 |
| --- | --- | --- | --- | --- |
| Core Graphics | 3.0–3.1 ms/帧 | 约 4.0 ms | 4.4–4.8 ms | 17–18 MB |
| Metal 离屏 | 1.9–2.3 ms/帧 | 3.5–3.9 ms | 5.8–10 ms（含每帧 GPU 同步等待尖峰） | — |

### 实机运行（60 fps，3.5 s 统计窗口）

| 版本 | 进程数 | 拖动总 CPU / 窗口（占单核） | 待机总 CPU / 窗口（占单核） | 峰值 RSS（拖动 / 待机） | 帧率 / 最长帧间隔 |
| --- | --- | --- | --- | --- | --- |
| 原版 macOS（WKWebView） | 4 | 1.84 s / 3.9 s（约 47%） | 1.46 s / 3.9 s（约 37%） | 约 199 / 209 MB（主进程 70–75 MB + WebKit 辅助进程 129–134 MB） | 60 fps / 约 18–19 ms |
| 原生 Core Graphics（v1.0-cg） | 1 | 1.45 s / 3.66 s（约 40%） | 1.32 s / 3.67 s（约 36%） | 47 / 44 MB | 60 fps / 约 17–23 ms |
| 原生 Metal（v2.1-metal） | 1 | 1.15 s / 3.66 s（约 31%） | 0.78 s / 3.67 s（约 21%） | 41 / 38 MB | 60 fps / 约 17–23 ms |

- Metal 版相对 Core Graphics 版：拖动总 CPU 降低约 21%，待机降低约 41%，峰值内存降低约 13–14%。
- Metal 版相对原版 WKWebView：拖动总 CPU 降低约 38%，待机降低约 47%，峰值内存约降到 1/5，进程数 4 → 1。
- 原版 WebKit 辅助进程峰值分别约为主进程 70–75 MB、WebContent / GPU / Networking 合计 129–134 MB。

### 版本迭代：v2.0-metal → v2.1-metal

v2.1-metal 把轮廓场求解从 CPU 迁到 Metal compute。同机交替 A/B（两版本分别重新打包，取中位）：

| 指标 | v2.0-metal（CPU 轮廓场） | v2.1-metal（GPU 轮廓场） | 变化 |
| --- | --- | --- | --- |
| 实机拖动总 CPU | 1.34 s | 1.14 s | −15%（另一组 5 轮复测 1.41 → 1.16 s，−18%） |
| 实机待机总 CPU | 1.07 s | 0.80 s | −25%（另一组 5 轮复测 1.16 → 0.84 s，−27%） |
| 峰值 RSS（拖动 / 待机） | 39.7 / 37.5 MB | 40.5 / 37.8 MB | 约 +0.3–0.8 MB（GPU 计算缓冲） |

### 画面一致性验证

- 黑猫 / 橘猫 372 帧场景：Metal 与 Core Graphics 快照逐像素差异为 0.24–0.39%，全部位于抗锯齿边缘（通道差异 >48 的像素 <0.05%），无可见差异。
- `CAT_RENDERER=cg` 回退路径：黑猫全部快照 PNG 的 SHA-256 与基线完全一致；`StageTest` 输出的 `stage150.png` 哈希一致。
- GPU 轮廓场与 CPU 轮廓场最大绝对误差约 4.6×10⁻⁶；姿势 / 骨骼 / 毛线球轨迹与原版 JS 的最大误差约 1e-12 量级。

## 验证与测试

细节见 [`Tests/README.md`](Tests/README.md)。主要工具：

- `Tests/RenderTest.swift`：无头回放 `scenario.json`，输出逐帧姿势 JSON 与关键帧 PNG，支持 `CAT_RENDERER=metal` 与 `CAT_BENCH=1`。
- `Tests/StageTest.swift`：驱动桌面交互层（`Stage`）回放，固定用 Core Graphics 保持快照基线稳定。
- 应用内 `--self-test`：模拟指针隐藏/恢复、点击、拖动、毛线球持有与淡出，全部输出 true 即通过。

## 目录结构

- `Sources/CatRig*.swift`：骨架求解、金属球轮廓渲染、条纹、五官、特效。
- `Sources/CatClips.swift`：全部动画片段与关键帧插值。
- `Sources/CatController*.swift`：行为状态机、手势识别、脚步与身体惯性。
- `Sources/Yarn.swift`：毛线球物理与绘制。
- `Sources/Stage.swift`、`Sources/AppMain.swift`：桌面图层、菜单栏、透明窗口、全局鼠标事件、系统指针控制与演示模式。
- `Sources/Canvas.swift`：Canvas 2D 兼容画布接口（Core Graphics / Metal 双后端）。
- `Sources/MetalCanvas.swift`：Metal 路径光栅化后端（模板填充/描边、裁剪遮罩、4× MSAA）。
- `Sources/MetalCompute.swift`：Metal compute 轮廓场求解（blob 合并、盒式模糊、耳尾混合）。
- `Sources/Buffers.swift`：CPU 热路径使用的裸指针缓冲区。
- `Tests/`：无头回放与验证工具（见 `Tests/README.md`）。
- `Resources/AppIcon.png`、`Info.plist`、`LICENSE`、`build.sh`。

## 已知限制

- 发布包未做 Apple 开发者签名和公证，只做了 ad-hoc 临时签名。
- 预编译包仅包含 arm64；其他架构需在本机运行 `zsh build.sh` 构建。
- Metal 轮廓场使用 Float32，与 Core Graphics / CPU 路径存在抗锯齿边缘级别的微小像素差异；需要逐字节一致的基线时使用 `CAT_RENDERER=cg`。
- 系统指针替换依赖非公开 CoreGraphics 接口，系统升级后可能回退到系统指针（功能仍正常）。
- 性能数字来自 Apple M1、8 GB 测试机，不同机器和系统负载下绝对值会变化。

## 许可

MIT，详见 [`LICENSE`](LICENSE)。移植自 [CatCursor](https://github.com/SpaceX-Vision/CatCursor)（Copyright (c) 2026 CatCursor contributors，MIT），图标沿用原项目。
