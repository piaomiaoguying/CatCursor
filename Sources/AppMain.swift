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
    var selfTestStarted = false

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

        ready = true
        move()
    }

    @objc func refresh(_ clock: CADisplayLink) {
        if benchmarkDrag {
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
        if hidden && now >= nextCheck {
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
        if dragging {
            if dot.isVisible { dot.orderOut(nil) }
        } else if !dot.isVisible {
            dot.orderFrontRegardless()
        }
        if drawn && supported && !hidden { hidden = CGDisplayHideCursor(0) == .success }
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
