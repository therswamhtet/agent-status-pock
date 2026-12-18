import AppKit
import PockKit
import QuartzCore

struct T3Worker: Decodable {
    let id: String
    let provider: String
    let title: String
    let status: String
    var working: Bool { ["preparing", "starting", "running"].contains(status) }
}

struct T3Group: Decodable {
    let parentTitle: String
    let agents: [T3Worker]
}

struct T3StackState: Decodable {
    let connected: Bool
    let updatedAt: TimeInterval
    let groups: [T3Group]
}

enum StackPrefs {
    #if RENDER_TEST
    static let domain = "com.touchbar.agentstack.test.\(UUID().uuidString)"
    #else
    static let domain = "com.touchbar.agentstack"
    #endif
    static let changed = Notification.Name("AgentStackPreferencesChanged")
    static var defaults: UserDefaults { UserDefaults(suiteName: domain) ?? .standard }
    static var visible: Bool { defaults.object(forKey: "visible") == nil || defaults.bool(forKey: "visible") }
    static var iconLimit: Int {
        let value = defaults.integer(forKey: "iconLimit")
        return (2...4).contains(value) ? value : 3
    }
}

/// The same provider icons T3 Code uses, with a light sweep on active workers.
private final class WorkerIconView: NSView {
    private let base = NSImageView()
    private let bright = NSImageView()
    private let dot = NSView()
    private let sweep = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for image in [base, bright] {
            image.imageScaling = .scaleProportionallyDown
            image.wantsLayer = true
            addSubview(image)
        }
        sweep.colors = [NSColor.clear.cgColor, NSColor.white.cgColor, NSColor.clear.cgColor]
        sweep.locations = [0, 0.5, 1]
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        bright.layer?.mask = sweep
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        base.frame = bounds.insetBy(dx: 2, dy: 2)
        bright.frame = base.frame
        sweep.frame = bright.bounds
        dot.frame = NSRect(x: bounds.maxX - 7, y: 0, width: 6, height: 6)
    }

    func show(_ worker: T3Worker) {
        let resources: [String: String] = [
            "claude": "Claude", "codex": "ChatGPT", "opencode": "OpenCode",
            "antigravity": "Antigravity", "pi": "Pi", "fx": "Fx",
            "kiro": "Kiro", "muse": "Muse", "grok": "Grok",
        ]
        let name = resources[worker.provider] ?? ""
        let icon = ProviderIcons.image(named: name)
            ?? Bundle(for: type(of: self)).image(forResource: name)
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: worker.provider)
        base.image = icon
        bright.image = icon
        bright.isHidden = !worker.working
        dot.isHidden = worker.status != "asking"
        dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        base.alphaValue = worker.status == "waiting" || worker.status == "queued" ? 0.55 : 1
        sweep.removeAnimation(forKey: "logoSweep")
        if worker.working {
            let animation = CABasicAnimation(keyPath: "position.x")
            animation.fromValue = -22
            animation.toValue = 44
            animation.duration = 1.35
            animation.repeatCount = .infinity
            sweep.add(animation, forKey: "logoSweep")
        }
        toolTip = "\(worker.provider): \(worker.title)"
    }
}

final class AgentStackView: NSView {
    private let heading = NSTextField(labelWithString: "T3")
    private let detail = ShimmerLabel(frame: .zero)
    private let count = NSTextField(labelWithString: "")
    private let icons = (0..<4).map { _ in WorkerIconView(frame: .zero) }
    private var groups: [T3Group] = []
    private var groupIndex = 0
    private var workerIndex = 0
    private var selectedID: String?
    private var connected = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        heading.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        heading.textColor = .secondaryLabelColor
        heading.toolTip = "Agent Stack for T3 Code (unofficial)"
        addSubview(heading)
        detail.setFont(size: 12, weight: .medium)
        addSubview(detail)
        count.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        count.textColor = .secondaryLabelColor
        addSubview(count)
        icons.forEach(addSubview)
        let tap = NSClickGestureRecognizer(target: self, action: #selector(nextWorker))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: NSSize { NSSize(width: StackPrefs.visible ? 315 : 18, height: 30) }

    override func layout() {
        super.layout()
        heading.frame = NSRect(x: 8, y: 7, width: 25, height: 16)
        for (index, icon) in icons.enumerated() {
            icon.frame = NSRect(x: 36 + index * 24, y: 4, width: 22, height: 22)
        }
        count.frame = NSRect(x: 133, y: 8, width: 25, height: 14)
        detail.frame = NSRect(x: 160, y: 0, width: max(bounds.width - 165, 0), height: 30)
    }

    func apply(_ state: T3StackState?) {
        connected = state?.connected == true && Date().timeIntervalSince1970 - (state?.updatedAt ?? 0) < 15
        groups = connected ? state?.groups ?? [] : []
        if let selectedID,
           let group = groups.firstIndex(where: { $0.agents.contains { $0.id == selectedID } }),
           let worker = groups[group].agents.firstIndex(where: { $0.id == selectedID }) {
            groupIndex = group
            workerIndex = worker
        } else {
            selectedID = nil
            groupIndex = 0
            workerIndex = 0
        }
        render()
    }

    @objc func nextWorker() {
        guard !groups.isEmpty else { return }
        workerIndex += 1
        if workerIndex >= groups[groupIndex].agents.count {
            workerIndex = 0
            groupIndex = (groupIndex + 1) % groups.count
        }
        selectedID = groups[groupIndex].agents.isEmpty ? nil : groups[groupIndex].agents[workerIndex].id
        render()
    }

    func render() {
        let visible = StackPrefs.visible
        alphaValue = visible ? 1 : 0.12
        invalidateIntrinsicContentSize()
        heading.isHidden = !visible
        count.isHidden = !visible
        detail.isHidden = !visible
        guard visible else {
            icons.forEach { $0.isHidden = true }
            return
        }
        guard connected else {
            icons.forEach { $0.isHidden = true }
            count.stringValue = ""
            detail.text = "Connect T3 Code"
            detail.setShimmering(false)
            needsLayout = true
            return
        }
        guard !groups.isEmpty, !groups[groupIndex].agents.isEmpty else {
            icons.forEach { $0.isHidden = true }
            count.stringValue = ""
            detail.text = "No agents working"
            detail.setShimmering(false)
            needsLayout = true
            return
        }
        let workers = groups[groupIndex].agents
        let limit = StackPrefs.iconLimit
        for (index, icon) in icons.enumerated() {
            icon.isHidden = index >= min(workers.count, limit)
            if !icon.isHidden { icon.show(workers[index]) }
        }
        let overflow = workers.dropFirst(limit)
        count.stringValue = overflow.isEmpty ? "" : "+\(overflow.count)"
        count.textColor = overflow.contains { $0.status == "asking" } ? .systemOrange : .secondaryLabelColor
        let worker = workers[min(workerIndex, workers.count - 1)]
        if worker.status == "asking" {
            detail.text = "Asking for your input"
        } else if worker.working {
            detail.text = "\(worker.provider.capitalized): \(worker.title)"
        } else {
            detail.text = "\(worker.provider.capitalized) · \(worker.status.capitalized)"
        }
        detail.textColor = worker.status == "asking" ? .systemOrange : .white
        detail.setShimmering(worker.working)
        toolTip = "\(groups[groupIndex].parentTitle): \(worker.title)"
        needsLayout = true
    }
}

@objc(AgentStackWidget)
public final class AgentStackWidget: NSObject, PKWidget {
    @available(*, deprecated, message: "Identifier is read from Info.plist")
    public static var identifier = "com.touchbar.agentstack"
    @objc public var identifier = NSTouchBarItem.Identifier("com.touchbar.agentstack")
    public var customizationLabel = "Agent Stack (for T3 Code)"
    public var view: NSView!
    private let stackView = AgentStackView(frame: NSRect(x: 0, y: 0, width: 315, height: 30))
    private var timer: Timer?

    override public required init() {
        super.init()
        view = stackView
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
                                               name: StackPrefs.changed, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc public func viewWillAppear() {
        readState()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.readState() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc public func viewDidDisappear() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func preferencesChanged() { stackView.render() }

    private func readState() {
        let path = NSHomeDirectory() + "/.agentbridge/t3-stack.json"
        let state = FileManager.default.contents(atPath: path).flatMap {
            try? JSONDecoder().decode(T3StackState.self, from: $0)
        }
        stackView.apply(state)
    }
}

@objc(AgentStackPreferencePane)
final class AgentStackPreferencePane: NSViewController, PKWidgetPreference {
    static var nibName: NSNib.Name { NSNib.Name("AgentStackPreferencePane") }
    override var nibName: NSNib.Name? { Self.nibName }
    private var enabled: NSSwitch!
    private var limit: NSSegmentedControl!

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 210))
        let heading = NSTextField(labelWithString: "Agent Stack for T3 Code")
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        let note = NSTextField(labelWithString: "Unofficial companion widget. Shows T3 Code agents on this Mac.")
        note.textColor = .secondaryLabelColor
        enabled = NSSwitch()
        enabled.target = self
        enabled.action = #selector(changed)
        limit = NSSegmentedControl(labels: ["2", "3", "4"], trackingMode: .selectOne,
                                   target: self, action: #selector(changed))
        let rows: [NSView] = [
            heading, note,
            NSStackView(views: [NSTextField(labelWithString: "Show Agent Stack"), enabled]),
            NSStackView(views: [NSTextField(labelWithString: "Agent logos to show"), limit]),
        ]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
        ])
        view = root
        loadValues()
    }

    private func loadValues() {
        enabled.state = StackPrefs.visible ? .on : .off
        limit.selectedSegment = StackPrefs.iconLimit - 2
    }

    @objc private func changed() {
        StackPrefs.defaults.set(enabled.state == .on, forKey: "visible")
        StackPrefs.defaults.set(limit.selectedSegment + 2, forKey: "iconLimit")
        NotificationCenter.default.post(name: StackPrefs.changed, object: nil)
    }

    @objc func reset() {
        StackPrefs.defaults.removePersistentDomain(forName: StackPrefs.domain)
        loadValues()
        NotificationCenter.default.post(name: StackPrefs.changed, object: nil)
    }
}
