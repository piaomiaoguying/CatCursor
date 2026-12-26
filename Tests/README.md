# 验证工具

`RenderTest.swift` 与 `StageTest.swift` 是无头验证程序，按 `scenario.json` 回放指针事件并输出逐帧姿势与快照，用于与原版或历史基线逐帧比对。

```sh
# 渲染 + 姿势快照（输出 frames.json 与关键帧 PNG）
CORE=$(ls Sources/*.swift | grep -v AppMain.swift)
xcrun swiftc -O -target arm64-apple-macosx14.0 $CORE Tests/RenderTest.swift -o .build/render-test
.build/render-test Tests/scenario.json out/

# Stage（桌面交互层）回放
xcrun swiftc -O -target arm64-apple-macosx14.0 $CORE Tests/StageTest.swift -o .build/stage-test
.build/stage-test Tests/scenario.json stage-out/
```

# Metal 离屏回放（默认 Core Graphics；也可用 CAT_RENDERER=metal 对比）
CAT_RENDERER=metal .build/render-test Tests/scenario.json out-metal/

`StageTest.swift` 内部固定使用 Core Graphics 以保持快照基线稳定。

`scenario.json` 字段：`width`/`height`/`dpr`/`coat`/`scale`/`fps`/`durationMs`/`snapshots` 与 `events`（`move`/`press`/`scroll`/`drag`/`drop`）。
