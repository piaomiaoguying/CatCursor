# 猫猫光标（macOS 纯原生版）

一只追着鼠标跑的小猫，住在 macOS 菜单栏。本项目是 [CatCursor](https://github.com/SpaceX-Vision/CatCursor) 的 macOS 纯原生重写版：Swift + AppKit + Metal（默认，可切回 Core Graphics），单进程，不使用 WebView / WebKit，不联网。

## 与原版的关系

- 交互、动画片段、毛线球物理与状态机按原版逐段移植；黑猫 / 橘猫的配色、动作与视觉效果与原版一致。
- 去掉了 WKWebView 及 WebContent / GPU / Networking 辅助进程，猫与毛线球由 Metal 路径光栅化直接渲染到两个 300×300 的透明图层；轮廓场合并、模糊与耳尾混合也由 Metal compute shader 计算（设置环境变量 `CAT_RENDERER=cg` 可切换回纯 Core Graphics / CPU 渲染）。
- 原版源码中的狗 / 仓鼠 / 兔子并未在界面中提供，本版只包含界面可选的黑猫与橘猫。

## 和小猫互动

| 操作 | 效果 |
| --- | --- |
| 单击左键、右键或中键 | 小猫用对应的爪子拍一下 |
| 按住左键拖动 | 红点暂时隐藏，小猫推起毛线球；松手后红点立即恢复，毛线球滚动淡出 |
| 滚动或快速来回移动鼠标 | 触发翻滚、旋转摔跤、转圈呼噜等动作 |
| 悬停在菜单栏图标上 | 查看近期动画帧率和最长帧间隔 |

菜单栏图标菜单：暂停并恢复系统光标 / 恢复猫猫光标、黑猫 / 橘猫、小 / 中 / 大三档尺寸、退出。暂停或退出会恢复系统指针。

## 运行要求

- macOS 14 或更新版本，Apple 芯片（预编译包为 arm64；在 Intel Mac 上运行构建脚本会按本机架构构建）。

## 构建

需要 Xcode 或包含 Swift 的命令行工具。在项目根目录运行：

```sh
zsh build.sh
```

脚本生成 `dist/猫猫光标.app` 和 `dist/CatCursor-Native-macOS-arm64.zip`，并打印压缩包的 SHA-256。发布包使用临时签名、未经 Apple 公证；首次打开被拦截时，请右键选择「打开」，或在「系统设置 → 隐私与安全性」中放行。

## 使用与数据

- 应用不显示 Dock 图标，常驻菜单栏。
- 设置（配色、尺寸）保存在 `UserDefaults`；不写磁盘日志，不保存或上传鼠标轨迹。
- 应用完全离线运行：无网络请求、无遥测、无更新检查。

## 性能（Apple M1，8 GB）

- 无头逐帧基准（控制器更新 + 渲染 600×600@2x，含毛线球，372 帧）：Core Graphics 平均约 3.0–3.1 ms/帧（p95 约 4.0 ms，峰值约 4.4–4.8 ms，进程峰值内存约 17–18 MB）；Metal 离屏平均约 1.9–2.3 ms/帧。
- 实机 60 fps（Metal 默认与 `CAT_RENDERER=cg` 同机交替测量，统计所有线程总 CPU 时间，取 5 轮中位）：
  - 总 CPU：Metal 拖动约 1.15 s / 3.66 s 窗口（约 31% 单核），待机约 0.78 s / 3.67 s（约 21% 单核）；Core Graphics 版约 1.45 s / 1.32 s，Metal 降低约 21%（拖动）/ 41%（待机）。
  - 峰值 RSS：Metal 约 41 MB（拖动）/ 38 MB（待机），Core Graphics 约 47 MB / 44 MB，降低约 13–14%。
  - 两者均维持 60 fps（最长帧间隔约 17–23 ms）。
- 画面一致性：黑猫 / 橘猫 372 帧场景中，Metal 与 Core Graphics 快照的逐像素差异为 0.24–0.39%，全部位于抗锯齿边缘（通道差异 >48 的像素 <0.05%）；GPU 计算的轮廓场与 CPU 结果最大绝对误差约 4.6×10⁻⁶。
- 原版 macOS（WKWebView）同机同法对比：4 个进程（主进程 + WebContent / GPU / Networking），拖动总 CPU 中位 1.84 s / 3.9 s（约 47% 单核），待机中位 1.46 s / 3.9 s（约 37%），合计 RSS 约 200 MB（主进程约 70–75 MB，WebKit 辅助进程约 129–134 MB）；两者均维持 60 fps。

## 目录结构

- `Sources/CatRig*.swift`：骨架求解、金属球轮廓渲染、条纹、五官、特效。
- `Sources/CatClips.swift`：全部动画片段与关键帧插值。
- `Sources/CatController*.swift`：行为状态机、手势识别、脚步与身体惯性。
- `Sources/Yarn.swift`：毛线球物理与绘制。
- `Sources/Stage.swift`、`Sources/AppMain.swift`：桌面图层、菜单栏、透明窗口、全局鼠标事件与系统指针控制。
- `Sources/Canvas.swift`：Canvas 2D 兼容画布接口（Core Graphics / Metal 双后端）。
- `Sources/MetalCanvas.swift`：Metal 路径光栅化后端（模板填充/描边、裁剪遮罩、4× MSAA）。
- `Sources/MetalCompute.swift`：Metal compute 轮廓场求解（blob 合并、盒式模糊、耳尾混合）。
- `Tests/`：无头回放与验证工具（见 `Tests/README.md`）。
- `Resources/AppIcon.png`、`Info.plist`、`build.sh`。

## 隐私与系统接口

- 鼠标监听使用全局 / 本地 `NSEvent` 监视器，仅处理点击、拖动与滚轮，不监听键盘，不记录轨迹。
- 系统指针的临时隐藏与恢复沿用原版方案：`CGDisplayHideCursor` / `CGDisplayShowCursor`，`CGSSetConnectionProperty("SetsCursorInBackground")` 与 `CGCursorIsVisible` 用于后台隐藏指针。后两者为非公开 CoreGraphics 接口，系统升级后若失效会自动退回显示原指针（菜单中出现「此系统保留原指针」提示），其余功能不受影响。

## 许可

MIT，详见 `LICENSE`。移植自 CatCursor（Copyright (c) 2026 CatCursor contributors，MIT），图标沿用原项目。
