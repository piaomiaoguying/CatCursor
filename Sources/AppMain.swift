import Cocoa
import QuartzCore

// Native macOS menu bar app. Mirrors the shell and interaction model of the
// original CatCursor (MIT License, Copyright (c) 2026 CatCursor contributors).

func enableBackgroundCursor() -> Bool {
    let handle = dlopen(nil, 0)
    guard let get = dlsym(handle, "CGSMainConnectionID"),
        let set = dlsym(handle, "CGSSetConnectionProperty")
    else { return false }
    let id = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)()
    let property = unsafeBitCast(
        set, to: (@convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32).self)
    return property(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
}

func makeOverlayPanel(_ rect: NSRect, level: Int) -> NSPanel {
    let panel = NSPanel(
        contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
        defer: false)
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.cursorWindow)) + level)
    panel.animationBehavior = .none
    return panel
}

final class LaserView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let red = NSColor(srgbRed: 1, green: 0.045, blue: 0.08, alpha: 1)
        NSGradient(
            starting: red.withAlphaComponent(0.8), ending: red.withAlphaComponent(0)
        )!.draw(in: NSBezierPath(ovalIn: bounds), relativeCenterPosition: .zero)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 7, dy: 7)).fill()
        red.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 8.5, dy: 8.5)).fill()
        NSColor.white.withAlphaComponent(0.85).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 11, dy: 11)).fill()
    }
}

struct DemoPhase {
    enum Kind {
        case hold(x: Double, y: Double)
        case line(x0: Double, y0: Double, x1: Double, y1: Double, drag: Bool)
        case orbit(cx: Double, cy: Double, rx: Double, ry: Double, a0: Double, turns: Double, drag: Bool)
        case click(side: String, x: Double, y: Double)
        case scroll(x: Double, y: Double, dy: Double, every: Double)
    }
    let dur: Double
    let kind: Kind

    var drag: Bool {
        switch kind {
        case .line(_, _, _, _, let d): return d
        case .orbit(_, _, _, _, _, _, let d): return d
        default: return false
        }
    }

    func pos(at t: Double) -> (x: Double, y: Double) {
        let u = dur > 0 ? min(1, max(0, t / dur)) : 0
        switch kind {
        case .hold(let x, let y), .click(_, let x, let y), .scroll(let x, let y, _, _):
            return (x, y)
        case .line(let x0, let y0, let x1, let y1, _):
            return (x0 + (x1 - x0) * u, y0 + (y1 - y0) * u)
        case .orbit(let cx, let cy, let rx, let ry, let a0, let turns, _):
            let a = a0 + 2 * Double.pi * turns * u
            return (cx + rx * cos(a), cy + ry * sin(a))
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let dot: NSPanel
    let panel: NSPanel
    let stage = Stage()
    let supported: Bool
    let cursorVisible: (() -> Bool)?
    let defaults = UserDefaults.standard
    let benchmarkDrag = CommandLine.arguments.contains("--benchmark-drag")
    let benchmark = CommandLine.arguments.contains("--benchmark")
    let selfTest = CommandLine.arguments.contains("--self-test")
    let demo = CommandLine.arguments.contains("--demo")
    var selfTestStarted = false
    var demoPhases: [DemoPhase] = []
    var demoStart: TimeInterval = 0
    var demoPhaseIdx = 0
    var demoPhaseStart: TimeInterval = 0
    var demoDuration = 60.0
    var demoLeft = false
    var demoClickDone = false
    var demoScrollNext: TimeInterval = 0

    let remoteEnv = ProcessInfo.processInfo.environment["CAT_REMOTE_COMPAT"]
    var remoteCompat = false
    var nextRemoteCheck: TimeInterval = 0
    var nextCheck: TimeInterval = 0
    var hidden = false
    var paused = false
    var ready = false
    var drawn = false
    var screen: NSRect?
    var previous: NSPoint?
    var pressOrigin: NSPoint?
    var dragging = false
    var timer: CADisplayLink?
    var monitors: [Any] = []

    var coat: String { defaults.string(forKey: "coat") ?? "black" }
    var scale: Double { defaults.double(forKey: "scale") }

    override init() {
        dot = makeOverlayPanel(NSRect(x: 0, y: 0, width: 24, height: 24), level: 0)
        panel = makeOverlayPanel(.zero, level: -1)
        supported = enableBackgroundCursor()
        let handle = dlopen(nil, 0)
        if let sym = dlsym(handle, "CGCursorIsVisible") {
            cursorVisible = unsafeBitCast(sym, to: (@convention(c) () -> Bool).self)
        } else {
            cursorVisible = nil
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        defaults.register(defaults: ["scale": 0.78])
        status.button?.image =
            NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "猫猫光标")
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "猫猫光标")
        menu()
        dot.contentView = LaserView(frame: dot.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 24, height: 24))
        panel.contentView = stage.stageView
        stage.stageView.autoresizingMask = [.width, .height]

        stage.onFirstDraw = { [weak self] in
            guard let self = self else { return }
            self.drawn = true
            self.previous = nil
            if self.selfTest {
                if !self.selfTestStarted {
                    self.selfTestStarted = true
                    self.move()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.runSelfTest() }
                }
            } else {
                self.move()
            }
        }
        stage.onFpsReport = { [weak self] info in
            guard let self = self else { return }
            let pretty = "猫咪动画 · " + info.replacingOccurrences(of: "worstMs", with: "最长帧间隔 (ms)")
            self.status.button?.toolTip = pretty
            if self.benchmarkDrag || self.benchmark {
                print(info)
                fflush(stdout)
                self.quit()
            }
        }
        if benchmarkDrag || benchmark || selfTest {
            stage.statsEnabled = true
        }

        let mask: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .otherMouseDown,
            .scrollWheel,
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: mask, handler: { [weak self] e in self?.event(e) })
        {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: mask,
            handler: { [weak self] e in
                self?.event(e)
                return e
            })
        {
            monitors.append(local)
        }

        let clock = panel.displayLink(target: self, selector: #selector(refresh(_:)))
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        timer = clock
        clock.add(to: .main, forMode: .common)

        if !selfTest { remoteCompat = detectRemoteActive() }
        ready = true
        move()
    }

    // Remote-control sessions (e.g. UU Remote) need the OS cursor to stay visible;
    // hiding/owning the cursor breaks their phone-side pointer. Above-cursor-layer
    // windows (or a UURemoteServer window) indicate an active remote session.
    func detectRemoteActive() -> Bool {
        if let v = remoteEnv { return v == "1" }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let cursorLevel = Int(CGWindowLevelForKey(.cursorWindow))
        for w in list {
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            let b = w[kCGWindowBounds as String] as? [String: Any]
            let wd = (b?["Width"] as? Double) ?? 0
            let ht = (b?["Height"] as? Double) ?? 0
            if owner.contains("UURemoteServer") && wd >= 300 && ht >= 200 { return true }
            if layer > cursorLevel && wd >= 300 && ht >= 200 && owner != "Window Server" && !owner.contains("猫猫光标") {
                return true
            }
        }
        return false
    }

    func setRemoteCompat(_ active: Bool) {
        if active == remoteCompat { return }
        remoteCompat = active
        if active {
            if hidden {
                CGDisplayShowCursor(0)
                hidden = false
            }
            dot.orderOut(nil)
        } else {
            hidden = false
        }
    }

    @objc func refresh(_ clock: CADisplayLink) {
        let now = clock.timestamp
        if !selfTest && now >= nextRemoteCheck {
            nextRemoteCheck = now + 0.25
            setRemoteCompat(detectRemoteActive())
        }
        if demo {
            demoStep(clock.timestamp)
        } else if benchmarkDrag {
            let t = clock.timestamp
            move(
                testPoint: NSPoint(x: 650 + 220 * sin(t * 3), y: 480 + 100 * cos(t * 2)),
                testLeft: true)
        } else if !selfTest {
            move()
        }
        if !paused {
            stage.tick(now: CACurrentMediaTime() * 1000)
        }
    }

    private func demoBuild() {
        func hold(_ dur: Double, _ x: Double, _ y: Double) -> DemoPhase {
            DemoPhase(dur: dur, kind: .hold(x: x, y: y))
        }
        func line(_ dur: Double, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ drag: Bool = false) -> DemoPhase {
            DemoPhase(dur: dur, kind: .line(x0: x0, y0: y0, x1: x1, y1: y1, drag: drag))
        }
        func orbit(_ dur: Double, _ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ a0: Double, _ turns: Double, _ drag: Bool = false) -> DemoPhase {
            DemoPhase(dur: dur, kind: .orbit(cx: cx, cy: cy, rx: rx, ry: ry, a0: a0, turns: turns, drag: drag))
        }
        func click(_ dur: Double, _ side: String, _ x: Double, _ y: Double) -> DemoPhase {
            DemoPhase(dur: dur, kind: .click(side: side, x: x, y: y))
        }
        func scroll(_ dur: Double, _ x: Double, _ y: Double, _ dy: Double, _ every: Double) -> DemoPhase {
            DemoPhase(dur: dur, kind: .scroll(x: x, y: y, dy: dy, every: every))
        }
        demoPhases = [
            hold(0.8, 1024, 560),
            line(1.2, 1024, 560, 1150, 560),
            orbit(2.0, 1080, 560, 70, 40, 0, 1),
            click(1.2, "left", 1150, 560),
            click(1.2, "right", 1150, 560),
            click(1.2, "both", 1150, 560),
            line(0.6, 1150, 560, 1344, 520),
            orbit(7.2, 1024, 520, 320, 150, 0, 1, true),
            hold(1.6, 1344, 520),
            line(0.6, 1344, 520, 650, 520),
            orbit(2.0, 830, 520, 180, 110, Double.pi, 2),
            line(0.6, 650, 520, 1430, 520),
            hold(1.0, 1430, 520),
            scroll(2.2, 1430, 520, 95, 0.07),
            hold(1.4, 1430, 520),
            click(1.0, "left", 1430, 520),
            click(1.0, "right", 1430, 520),
            click(1.0, "both", 1430, 520),
            line(0.7, 1430, 520, 664, 560),
            orbit(8.5, 1024, 560, 360, 160, Double.pi, -1, true),
            hold(1.5, 664, 560),
            line(0.6, 664, 560, 1520, 580),
            line(0.6, 1520, 580, 520, 580),
            line(0.6, 520, 580, 1450, 560),
            orbit(2.0, 1300, 560, 150, 100, 0, 2),
            scroll(2.0, 1450, 560, 85, 0.07),
            hold(1.3, 1450, 560),
            click(0.9, "left", 1450, 560),
            click(0.9, "right", 1450, 560),
            click(0.9, "both", 1450, 560),
            line(0.4, 1450, 560, 1274, 560),
            orbit(6.0, 1024, 560, 250, 110, 0, 1, true),
            hold(1.6, 1274, 560),
            orbit(2.4, 1024, 560, 250, 80, 0, 1),
            hold(0.7, 1274, 560),
            click(0.3, "left", 1274, 560),
        ]
        if let s = ProcessInfo.processInfo.environment["CAT_DEMO_SECONDS"], let v = Double(s), v > 0 {
            demoDuration = v
        } else {
            demoDuration = demoPhases.reduce(0) { $0 + $1.dur }
        }
    }

    private func demoStep(_ ts: TimeInterval) {
        if demoStart == 0 {
            demoStart = ts
            demoBuild()
            demoPhaseIdx = 0
            demoPhaseStart = 0
            demoLeft = false
            demoClickDone = false
            print("demo start, duration", demoDuration)
            fflush(stdout)
        }
        let t = ts - demoStart
        if t >= demoDuration {
            if demoLeft { demoLeft = false }
            print("demo end")
            fflush(stdout)
            quit()
            return
        }
        while demoPhaseIdx < demoPhases.count && t >= demoPhaseStart + demoPhases[demoPhaseIdx].dur {
            demoPhaseStart += demoPhases[demoPhaseIdx].dur
            demoPhaseIdx += 1
            demoClickDone = false
            if demoPhaseIdx < demoPhases.count, case .scroll = demoPhases[demoPhaseIdx].kind {
                demoScrollNext = demoPhaseStart
            }
        }
        if demoPhaseIdx >= demoPhases.count {
            quit()
            return
        }
        let ph = demoPhases[demoPhaseIdx]
        let local = t - demoPhaseStart
        let pp = ph.pos(at: local)
        let np = NSPoint(x: pp.x, y: pp.y)
        switch ph.kind {
        case .click(let side, let x, let y):
            if !demoClickDone {
                demoClickDone = true
                if demoLeft {
                    move(testPoint: np, testLeft: false)
                    demoLeft = false
                }
                move(side, testPoint: NSPoint(x: x, y: y), testLeft: false)
            } else {
                move(testPoint: np, testLeft: false)
            }
        case .scroll(let x, let y, let dy, let every):
            if t + 1e-4 >= demoScrollNext {
                move("scroll", 0, dy, testPoint: NSPoint(x: x, y: y), testLeft: false)
                demoScrollNext += every
            } else {
                move(testPoint: np, testLeft: false)
            }
        default:
            if ph.drag {
                if !demoLeft {
                    move("left", testPoint: np, testLeft: true)
                    demoLeft = true
                } else {
                    move(testPoint: np, testLeft: true)
                }
            } else {
                if demoLeft {
                    move(testPoint: np, testLeft: false)
                    demoLeft = false
                } else {
                    move(testPoint: np, testLeft: false)
                }
            }
        }
    }

    func menu() {
        let m = NSMenu()
        func item(_ title: String, _ action: Selector?, _ tag: Int = 0, _ checked: Bool = false) {
            let i = m.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
            i.tag = tag
            i.state = checked ? .on : .off
        }
        item(paused ? "恢复猫猫光标" : "暂停并恢复系统光标", #selector(toggle))
        if !supported { m.addItem(withTitle: "此系统保留原指针", action: nil, keyEquivalent: "") }
        m.addItem(.separator())
        item("黑猫", #selector(color(_:)), 0, coat == "black")
        item("橘猫", #selector(color(_:)), 1, coat == "orange")
        m.addItem(.separator())
        for (n, title) in [(55, "小"), (78, "中"), (116, "大")] {
            item(title, #selector(size(_:)), n, scale == Double(n) / 100)
        }
        m.addItem(.separator())
        item("退出猫猫光标", #selector(quit))
        status.menu = m
    }

    @objc func quit() { NSApp.terminate(nil) }

    @objc func color(_ item: NSMenuItem) {
        defaults.set(item.tag == 0 ? "black" : "orange", forKey: "coat")
        previous = nil
        menu()
    }

    @objc func size(_ item: NSMenuItem) {
        defaults.set(Double(item.tag) / 100, forKey: "scale")
        previous = nil
        menu()
    }

    @objc func toggle() {
        paused.toggle()
        if paused { restore() } else { move() }
        menu()
    }

    func restore() {
        if hidden {
            CGDisplayShowCursor(0)
            hidden = false
        }
        dot.orderOut(nil)
        panel.orderOut(nil)
        previous = nil
        pressOrigin = nil
        dragging = false
        screen = nil
        if ready { stage.stop() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        monitors.forEach(NSEvent.removeMonitor)
        restore()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        screen = nil
        previous = nil
    }

    func event(_ e: NSEvent) {
        if demo { return }
        switch e.type {
        case .scrollWheel: move("scroll", Double(e.scrollingDeltaX), Double(-e.scrollingDeltaY))
        case .leftMouseUp, .leftMouseDragged: move()
        case .leftMouseDown: move(e.modifierFlags.contains(.control) ? "right" : "left")
        case .rightMouseDown: move("right")
        default: move("both")
        }
    }

    func move(
        _ action: String = "", _ dx: Double = 0, _ dy: Double = 0, testPoint: NSPoint? = nil,
        testLeft: Bool? = nil
    ) {
        guard ready, !paused else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !remoteCompat && hidden && now >= nextCheck {
            nextCheck = now + 0.008
            if cursorVisible?() == true {
                CGDisplayShowCursor(0)
                hidden = CGDisplayHideCursor(0) == .success
            }
        }
        let p = testPoint ?? NSEvent.mouseLocation
        let left = testLeft ?? (NSEvent.pressedMouseButtons & 1 != 0)
        let wasDragging = dragging
        if left {
            if let start = pressOrigin {
                if hypot(p.x - start.x, p.y - start.y) >= 3 { dragging = true }
            } else {
                pressOrigin = p
            }
        } else {
            dragging = false
            pressOrigin = nil
        }
        guard p != previous || !action.isEmpty || dragging != wasDragging else { return }
        previous = p
        dot.setFrameOrigin(NSPoint(x: p.x - 12, y: p.y - 12))
        if remoteCompat {
            if dot.isVisible { dot.orderOut(nil) }
        } else if dragging {
            if dot.isVisible { dot.orderOut(nil) }
        } else if !dot.isVisible {
            dot.orderFrontRegardless()
        }
        if !remoteCompat && drawn && supported && !hidden { hidden = CGDisplayHideCursor(0) == .success }
        guard
            let frame = NSScreen.screens.first(where: { $0.frame.contains(p) })?.frame ?? screen
                ?? NSScreen.main?.frame
        else { return }
        if screen != frame {
            screen = frame
            panel.setFrame(frame, display: true)
            stage.resize(width: Double(frame.width), height: Double(frame.height))
            panel.orderFrontRegardless()
            stage.stop()
        }
        let command = dragging ? "drag" : (wasDragging ? "drop" : action)
        stage.input(
            x: Double(p.x - frame.minX), y: Double(frame.maxY - p.y),
            coat: coat, scale: scale, action: command, dx: dx, dy: dy,
            now: CACurrentMediaTime() * 1000)
    }

    func runSelfTest() {
        let active = hidden && cursorVisible?() == false
        toggle()
        let restored = !dot.isVisible && !panel.isVisible && cursorVisible?() == true
        toggle()
        let resumed = dot.isVisible && panel.isVisible && cursorVisible?() == false
        print("hide", active, "pause", restored, "resume", resumed)
        let p = NSPoint(x: 400, y: 480)
        let q = NSPoint(x: 450, y: 480)
        move("left", testPoint: p, testLeft: true)
        let click = dot.isVisible
        move(testPoint: q, testLeft: true)
        let drag = !dot.isVisible && dragging
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self else { return }
            print("click", click, "drag", drag, "yarn", self.stage.hasHeldYarn)
            self.move(testPoint: q, testLeft: false)
            print("laser restored", self.dot.isVisible && !self.dragging)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
                guard let self = self else { return }
                print("fade", !self.stage.yarnActive && self.stage.ballHidden)
                fflush(stdout)
                self.quit()
            }
        }
        fflush(stdout)
    }
}

@main
struct CatCursorMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
