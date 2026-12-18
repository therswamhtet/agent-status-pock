// Render test: compiles the widget sources directly, renders each UI state
// to PNG. Run with make test.
#if !RENDER_TEST
#error("Compile with -D RENDER_TEST to isolate widget preferences")
#endif
import AppKit
import Foundation

let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("dist")

func stats(_ file: String) -> (full: Int, mid: Int, faint: Int) {
    let url = outDir.appendingPathComponent(file)
    guard let img = NSImage(contentsOfFile: url.path),
          let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.bitmapData else {
        fatalError("unreadable \(file)")
    }
    let bpr = rep.bytesPerRow
    let spp = rep.samplesPerPixel
    var full = 0, mid = 0, faint = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            let offset = y * bpr + x * spp
            let r = Int(data[offset])
            let a = Int(data[offset + spp - 1])
            guard a > 200, r > 90 else { continue }
            if r > 200 { full += 1 }
            else if r > 150 { mid += 1 }
            else { faint += 1 }
        }
    }
    return (full, mid, faint)
}

/// Counts non-background pixels in a horizontal strip of the rendered bar.
/// The offscreen render scales the view into a 2x canvas, so fractions
/// are measured against the view's own width rather than the image width.
func stripLit(_ file: String, contentWidth: CGFloat, startFraction: CGFloat, endFraction: CGFloat) -> Int {
    let url = outDir.appendingPathComponent(file)
    guard let img = NSImage(contentsOfFile: url.path),
          let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let data = rep.bitmapData else {
        fatalError("unreadable \(file)")
    }
    let bpr = rep.bytesPerRow
    let spp = rep.samplesPerPixel
    let contentPixels = min(Int(contentWidth * 2), rep.pixelsWide)
    let startX = Int(CGFloat(contentPixels) * startFraction)
    let endX = Int(CGFloat(contentPixels) * endFraction)
    var lit = 0
    for y in 0..<rep.pixelsHigh {
        for x in startX..<endX {
            let offset = y * bpr + x * spp
            let r = Int(data[offset])
            let g = Int(data[offset + 1])
            let b = Int(data[offset + 2])
            let a = Int(data[offset + spp - 1])
            guard a > 200 else { continue }
            if max(r, max(g, b)) > 70 { lit += 1 }
        }
    }
    return lit
}

func snapshot(_ view: NSView, width: CGFloat, file: String) {
    let frame = NSRect(x: 0, y: 0, width: width, height: 30)
    view.frame = frame
    view.needsLayout = true
    view.layoutSubtreeIfNeeded()
    view.layer?.layoutIfNeeded()
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(width) * 2, pixelsHigh: 60,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { fatalError("no rep") }
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: width * 2, height: 60).fill()
    // Snapshot model layers after layout, independent of the display clock.
    if file.hasPrefix("render-working") {
        guard let label = view.subviews.compactMap({ $0 as? ShimmerLabel }).first,
              label.isActive else { fatalError("Expected a shimmering working label") }
        guard let mask = label.layer?.sublayers?.compactMap({ $0.mask }).first else {
            fatalError("Missing gradient mask on label with \(label.layer?.sublayers?.count ?? 0) layers")
        }
        precondition(mask.animation(forKey: "shimmerSweep") != nil, "Sweep animation missing")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.position.x = file.contains("sweep") ? 0 : -mask.bounds.width
        CATransaction.commit()
    }
    ctx.cgContext.scaleBy(x: 2, y: 2)
    view.layer!.render(in: ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("no data") }
    try! data.write(to: outDir.appendingPathComponent(file))
    print("wrote dist/\(file)")
}

func agent(_ a: AgentID, _ n: String, _ s: String, _ c: String, _ st: AgentStatus, _ l: String, _ la: Double) -> AgentSnapshot {
    AgentSnapshot(agent: a, name: n, symbol: s, color: c, status: st, label: l, tool: nil, detail: nil, lastActive: la)
}

func quota(remaining: Int, stale: Bool,
           resetsAt: TimeInterval? = Date().timeIntervalSince1970 + 6 * 86_400) -> UsageInfo {
    UsageInfo(
        remainingPercent: remaining,
        usedPercent: 100 - remaining,
        windowMinutes: 10080,
        resetsAt: resetsAt,
        planType: "pro",
        unlimited: false,
        stale: stale,
        source: stale ? "session" : "live",
        fetchedAt: 0
    )
}

func memory(usedGB: Double, percent: Int, pressure: MemoryPressure = .normal) -> MemoryInfo {
    MemoryInfo(
        usedBytes: UInt64(usedGB * 1_073_741_824),
        totalBytes: 34_359_738_368,
        usedPercent: percent,
        pressure: pressure
    )
}

func assertStableLayout() {
    let view = StatusView(frame: NSRect(x: 0, y: 0, width: StatusView.preferredWidth, height: 30))
    let states: [([AgentSnapshot], UsageInfo, MemoryInfo)] = [
        ([agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100)], quota(remaining: 20, stale: false), memory(usedGB: 12.4, percent: 68)),
        ([agent(.claude, "Claude", "sparkles", "D97757", .thinking, "Thinking", 100)], quota(remaining: 20, stale: false), memory(usedGB: 12.4, percent: 68)),
        ([agent(.claude, "Claude", "sparkles", "D97757", .needsInput, "Agent is asking a question", 100)], quota(remaining: 100, stale: false), memory(usedGB: 30.1, percent: 92, pressure: .critical)),
        ([agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100)], quota(remaining: 8, stale: true), memory(usedGB: 9.9, percent: 9)),
    ]
    var baseline: [CGFloat]?
    for (agents, usage, memory) in states {
        view.apply(agents: agents, usage: usage, memory: memory, cpuPercent: 38)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        let icon = view.subviews.compactMap { $0 as? NSImageView }.first!
        let labels = view.subviews.compactMap { $0 as? ShimmerLabel }
        let frames = [icon.frame.minX, labels[0].frame.minX, labels[1].frame.minX, labels[2].frame.minX]
        if let baseline {
            precondition(zip(frames, baseline).allSatisfy { abs($0 - $1) < 0.5 },
                         "layout moved: \(frames) vs \(baseline)")
        } else {
            baseline = frames
        }
    }
    print("layout stability: PASSED")
}

func assertPreferenceChangesHideChips() {
    let defaults = AgentPrefs.defaults
    defer {
        defaults.removePersistentDomain(forName: AgentPrefs.suiteName)
    }
    defaults.set(true, forKey: "memoryEnabled")
    defaults.set(true, forKey: "usageEnabled")
    let view = StatusView(frame: NSRect(x: 0, y: 0, width: StatusView.preferredWidth, height: 30))
    view.apply(agents: [agent(.codex, "Codex", "bolt.fill", "10A37F", .ready,
                              "Codex is ready", 100)],
               usage: quota(remaining: 21, stale: false),
               memory: memory(usedGB: 12.4, percent: 62), cpuPercent: 38)
    let labels = view.subviews.compactMap { $0 as? ShimmerLabel }
    precondition(!labels[1].isHidden && !labels[2].isHidden, "chips should start visible")
    defaults.set(false, forKey: "memoryEnabled")
    view.refreshPreferences()
    precondition(labels[1].isHidden && !labels[2].isHidden, "RAM chip did not hide immediately")
    defaults.set(false, forKey: "usageEnabled")
    view.refreshPreferences()
    precondition(labels[1].isHidden && labels[2].isHidden, "usage chip did not hide immediately")
    let agents = [agent(.claude, "Claude", "sparkles", "D97757", .working, "Claude", 110),
                  agent(.codex, "Codex", "bolt.fill", "10A37F", .working, "Codex", 100)]
    view.apply(agents: agents)
    view.cycleSelection()
    precondition(labels[0].text == "Codex")
    defaults.set(["codex": false], forKey: "enabledAgents")
    view.refreshPreferences()
    precondition(labels[0].text == "Claude")
    view.apply(agents: agents)
    precondition(labels[0].text == "Claude")
    defaults.set(["claude": false], forKey: "enabledAgents")
    view.refreshPreferences()
    precondition(labels[0].text == "Codex")
    print("chip preference changes: PASSED")
}

func assertStackSelection() {
    let defaults = StackPrefs.defaults
    defer { defaults.removePersistentDomain(forName: StackPrefs.domain) }
    defaults.set(2, forKey: "iconLimit")
    let view = AgentStackView(frame: NSRect(x: 0, y: 0, width: 315, height: 30))
    let window = NSWindow(contentRect: view.frame, styleMask: .borderless,
                          backing: .buffered, defer: false)
    window.contentView = view
    defer { window.orderOut(nil) }
    func capture(_ file: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(view, width: 315, file: file)
        precondition(stripLit(file, contentWidth: 315, startFraction: 0.11, endFraction: 0.19) > 40,
                     "missing provider icon")
        precondition(stripLit(file, contentWidth: 315, startFraction: 0.51, endFraction: 1.0) > 60,
                     "missing agent detail")
    }
    let workers = ["Review", "Build", "Check"].map {
        T3Worker(id: $0, provider: "pi", title: $0, status: "asking")
    }
    let group = T3Group(parentTitle: "Task", agents: workers)
    let other = T3Group(parentTitle: "Other", agents: [
        T3Worker(id: "other", provider: "kiro", title: "Run", status: "running")
    ])
    func update(_ groups: [T3Group]) {
        view.apply(T3StackState(connected: true, updatedAt: Date().timeIntervalSince1970, groups: groups))
    }
    update([group, other])
    let overflow = view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "+1" }
    precondition(overflow?.textColor == NSColor.systemOrange)
    capture("render-stack-asking.png")
    precondition(stripLit("render-stack-asking.png", contentWidth: 315,
                          startFraction: 0.42, endFraction: 0.50) > 15, "missing overflow count")
    view.nextWorker()
    update([group, other])
    precondition(view.toolTip == "Task: Build")
    update([other, T3Group(parentTitle: "Task", agents: [workers[1], workers[0]])])
    precondition(view.toolTip == "Task: Build")
    update([other])
    precondition(view.toolTip == "Other: Run")
    capture("render-stack-running.png")
    print("stack selection and overflow: PASSED")
}

@main
struct RenderTest {
    static func main() {
        guard dlopen(outDir.appendingPathComponent("lib/libPockKit.dylib").path, RTLD_NOW) != nil else {
            fatalError(String(cString: dlerror()))
        }
        assertStableLayout()
        assertPreferenceChangesHideChips()
        assertStackSelection()
        let statusView = StatusView(frame: NSRect(x: 0, y: 0, width: StatusView.preferredWidth, height: 30))

        let window = NSWindow(contentRect: statusView.frame, styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.contentView = statusView
        defer { window.orderOut(nil) }

        // Working (shimmering) — Claude editing, Codex idle.
        statusView.apply(agents: [
            agent(.claude, "Claude", "sparkles", "D97757", .working, "Editing code", 100),
            agent(.codex, "Codex", "bolt.fill", "10A37F", .idle, "Waiting for your request", 50),
        ])
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-working.png")

        snapshot(statusView, width: StatusView.preferredWidth, file: "render-working-sweep.png")

        // Answering (opencode violet).
        statusView.apply(agents: [
            agent(.opencode, "OpenCode", "terminal.fill", "8B5CF6", .answering, "Answering…", 200),
            agent(.claude, "Claude", "sparkles", "D97757", .idle, "Waiting for your request", 100),
        ])
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-answering.png")

        // Asking a question (yellow, breathing).
        statusView.apply(agents: [
            agent(.claude, "Claude", "sparkles", "D97757", .needsInput, "Agent is asking a question", 100),
        ])
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-question.png")

        // Ready state.
        statusView.apply(agents: [
            agent(.claude, "Claude", "sparkles", "D97757", .ready, "Claude is ready", 100),
        ])
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-ready.png")

        // No agent running.
        statusView.apply(agents: [
            agent(.claude, "Claude", "sparkles", "D97757", .idle, "No agent running", 0),
        ])
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-noagent.png")

        // Codex quota chip beside the agent status.
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: quota(remaining: 21, stale: false))
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-usage.png")

        // Low headroom (alerting tier), sourced from a recorded snapshot.
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: quota(remaining: 8, stale: true))
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-usage-low.png")

        // No reading: the right edge must stay clear.
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-usage-none.png")

        // Memory + quota chips side by side (comfortable RAM).
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: quota(remaining: 21, stale: false),
           memory: memory(usedGB: 12.4, percent: 62),
           cpuPercent: 38)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-memory.png")

        // High memory pressure (red tier).
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: quota(remaining: 21, stale: false),
           memory: memory(usedGB: 30.1, percent: 92, pressure: .critical),
           cpuPercent: 72)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-memory-high.png")

        // Memory only (no quota).
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: nil,
           memory: memory(usedGB: 18.0, percent: 75, pressure: .warning),
           cpuPercent: 24)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-memory-only.png")

        // No memory reading: right side must not invent a chip.
        statusView.apply(agents: [
            agent(.codex, "Codex", "bolt.fill", "10A37F", .ready, "Codex is ready", 100),
        ], usage: quota(remaining: 21, stale: false),
           memory: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        snapshot(statusView, width: StatusView.preferredWidth, file: "render-memory-none.png")

        // Self-checks.
        let sweep = stats("render-working-sweep.png")
        let working = stats("render-working.png")
        let noagent = stats("render-noagent.png")
        let sweepBrightness = sweep.full + sweep.mid
        let workingBrightness = working.full + working.mid
        precondition(sweepBrightness - workingBrightness > 60,
                     "shimmer band does not brighten active text enough")
        precondition(noagent.faint > 150, "no-agent text missing")

        let usageLit = stripLit("render-usage.png", contentWidth: StatusView.preferredWidth, startFraction: 0.80, endFraction: 1.0)
        let usageLowLit = stripLit("render-usage-low.png", contentWidth: StatusView.preferredWidth, startFraction: 0.80, endFraction: 1.0)
        let usageNoneLit = stripLit("render-usage-none.png", contentWidth: StatusView.preferredWidth, startFraction: 0.80, endFraction: 1.0)
        precondition(usageLit > 60, "quota chip missing from the right edge")
        precondition(usageLowLit > 60, "low-headroom quota chip missing")
        precondition(usageNoneLit < usageLit / 3, "right edge occupied without a reading")

        // Memory chip: with usage present it sits in the 55–76% slot;
        // with usage hidden it moves to the right edge.
        let memLit = stripLit("render-memory.png", contentWidth: StatusView.preferredWidth, startFraction: 0.55, endFraction: 0.76)
        let memOnlyLit = stripLit("render-memory-only.png", contentWidth: StatusView.preferredWidth, startFraction: 0.80, endFraction: 1.0)
        let memNoneLit = stripLit("render-memory-none.png", contentWidth: StatusView.preferredWidth, startFraction: 0.55, endFraction: 0.76)
        precondition(memLit > 40, "memory chip missing beside the quota chip")
        precondition(memOnlyLit > 40, "memory chip missing when quota is absent")
        precondition(memNoneLit < memLit / 3, "memory strip occupied without a reading")

        print("checks: sweep.band=\(sweepBrightness) working.base=\(workingBrightness) noagent.faint=\(noagent.faint) — PASSED")
        print("checks: usage.lit=\(usageLit) usageLow.lit=\(usageLowLit) usageNone.lit=\(usageNoneLit) — PASSED")
        print("checks: memory.lit=\(memLit) memoryOnly.lit=\(memOnlyLit) memoryNone.lit=\(memNoneLit) — PASSED")

        print("RENDER TEST DONE")
    }
}
