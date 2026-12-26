import Foundation
import AppKit

// Drives the Stage (native port of desktop.js) headlessly with a scenario and
// dumps the same frame fields as the reference harness.
@main
struct StageTest {
    static func doubleValue(_ any: Any?) -> Double {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) ?? 0 }
        return 0
    }
    static func main() {
        setenv("CAT_RENDERER", "cg", 1)
        let args = CommandLine.arguments
        guard args.count >= 3,
              let data = try? Data(contentsOf: URL(fileURLWithPath: args[1])),
              let scenario = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { print("usage: StageTest scenario.json outDir"); exit(1) }
        let outDir = URL(fileURLWithPath: args[2])
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let w = doubleValue(scenario["width"]), h = doubleValue(scenario["height"])
        let coat = scenario["coat"] as? String ?? "black"
        let scale = doubleValue(scenario["scale"])
        let fps = doubleValue(scenario["fps"])
        let totalFrames = Int((doubleValue(scenario["durationMs"]) / 1000 * fps).rounded())
        let events = (scenario["events"] as? [[String: Any]] ?? []).sorted { doubleValue($0["t"]) < doubleValue($1["t"]) }
        let stage = Stage()
        stage.resize(width: w, height: h)
        var frames: [[String: Any]] = []
        var evIdx = 0
        for f in 0..<totalFrames {
            let now = Double(f) * (1000 / fps)
            while evIdx < events.count && doubleValue(events[evIdx]["t"]) <= now + 1e-6 {
                let ev = events[evIdx]
                evIdx += 1
                let x = doubleValue(ev["x"]), y = doubleValue(ev["y"])
                let t = doubleValue(ev["t"])
                let type = ev["type"] as? String ?? "move"
                let action: String
                var dx = 0.0, dy = 0.0
                switch type {
                case "press": action = ev["side"] as? String ?? "left"
                case "scroll": action = "scroll"; dx = doubleValue(ev["dx"]); dy = doubleValue(ev["dy"])
                case "drag": action = "drag"
                case "drop": action = "drop"
                default: action = ""
                }
                stage.input(x: x, y: y, coat: coat, scale: scale, action: action, dx: dx, dy: dy, now: t)
            }
            stage.tick(now: now)
            if f == 150 {
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 600,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = NSSize(width: 300, height: 300)
                let g = NSGraphicsContext(bitmapImageRep: rep)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = g
                let cg = g.cgContext
                stage.catView.draw(stage.catView.bounds)
                _ = cg
                NSGraphicsContext.restoreGraphicsState()
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: outDir.appendingPathComponent("stage150.png"))
                }
            }
            guard let p = stage.lastResult else { continue }
            frames.append([
                "frame": f, "time": now, "state": p.state,
                "x": p.x, "y": p.y, "scale": p.scale,
                "hotspot": ["x": p.hotspot.x, "y": p.hotspot.y],
                "pose": Pose.allProps.map { p.pose[keyPath: $0] },
            ])
        }
        let out: [String: Any] = ["frames": frames]
        if let json = try? JSONSerialization.data(withJSONObject: out) {
            try? json.write(to: outDir.appendingPathComponent("frames.json"))
        }
        print("stage frames \(frames.count)")
    }
}
