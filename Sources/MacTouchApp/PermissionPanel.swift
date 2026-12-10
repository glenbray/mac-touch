import AppKit
import IOKit.hid
import MacTouchCore
import MacTouchOutput

enum PermissionProbe {
    static var snapshot: PermissionSnapshot {
        PermissionSnapshot(inputMonitoring: IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted,
                           accessibility: EventPoster.accessibilityGranted)
    }
}

/// The app icon, as a drag source for the bundle URL. Dropping it on a Privacy list adds the app.
final class AppIconDragView: NSView, NSDraggingSource {
    let bundleURL: URL
    let icon: NSImage
    init(bundleURL: URL) {
        self.bundleURL = bundleURL
        icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        super.init(frame: NSRect(x: 0, y: 0, width: 64, height: 64))
        icon.size = NSSize(width: 64, height: 64)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 64).isActive = true
        heightAnchor.constraint(equalToConstant: 64).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) { icon.draw(in: bounds) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

/// Floating panel kept beside System Settings: draggable app icon, one row per permission
/// with a live tick, and a Relaunch button when macOS needs one.
final class PermissionPanel: NSObject, NSWindowDelegate {
    let panel: NSPanel
    var onOpen: ((PermissionKind) -> Void)?
    var onRelaunch: (() -> Void)?
    var onSkipRelaunch: (() -> Void)?
    var onClose: (() -> Void)?
    private let instruction = NSTextField(wrappingLabelWithString: "")
    private var marks: [PermissionKind: NSTextField] = [:]
    private var buttons: [PermissionKind: NSButton] = [:]
    private let relaunchRow = NSStackView()
    private var lastSettingsFrame: CGRect?
    private var placed = false
    static let size = CGSize(width: 320, height: 290)

    override init() {
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.title = "mac-touch permissions"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let icon = AppIconDragView(bundleURL: Bundle.main.bundleURL)
        instruction.alignment = .center
        instruction.font = .systemFont(ofSize: 13)
        let stack = NSStackView(views: [icon, instruction])
        stack.orientation = .vertical; stack.spacing = 10; stack.alignment = .centerX
        for kind in PermissionKind.allCases {
            let mark = NSTextField(labelWithString: "")
            mark.font = .systemFont(ofSize: 16, weight: .bold)
            mark.setContentHuggingPriority(.required, for: .horizontal)
            let label = NSTextField(labelWithString: kind.title)
            let button = NSButton(title: "Open Settings", target: self, action: #selector(openPressed(_:)))
            button.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
            button.bezelStyle = .rounded
            marks[kind] = mark; buttons[kind] = button
            let row = NSStackView(views: [mark, label, NSView(), button])
            row.orientation = .horizontal; row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: Self.size.width - 40).isActive = true
            stack.addArrangedSubview(row)
        }
        let relaunch = NSButton(title: "Relaunch mac-touch", target: self, action: #selector(relaunchPressed))
        relaunch.bezelStyle = .rounded; relaunch.keyEquivalent = "\r"
        let skip = NSButton(title: "Not now", target: self, action: #selector(skipPressed))
        skip.bezelStyle = .rounded
        relaunchRow.setViews([relaunch, skip], in: .center); relaunchRow.spacing = 8
        stack.addArrangedSubview(relaunchRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(frame: NSRect(origin: .zero, size: Self.size))
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            stack.widthAnchor.constraint(equalToConstant: Self.size.width - 40)
        ])
        instruction.preferredMaxLayoutWidth = Self.size.width - 40
        panel.contentView = content
    }

    func update(step: PermissionStep, snapshot: PermissionSnapshot) {
        for kind in PermissionKind.allCases {
            let granted = snapshot.isGranted(kind)
            marks[kind]?.stringValue = granted ? "✓" : "○"
            marks[kind]?.textColor = granted ? .systemGreen : .secondaryLabelColor
            buttons[kind]?.isHidden = granted
        }
        switch step {
        case .grant(let kind):
            instruction.stringValue = "Drag the mac-touch icon into the \(kind.title) list in System Settings, then switch it on. \(kind.title) is still needed."
            relaunchRow.isHidden = true
        case .relaunch:
            instruction.stringValue = "Both permissions are on. Relaunch mac-touch so macOS applies Input Monitoring."
            relaunchRow.isHidden = false
        case .finished:
            instruction.stringValue = "All set."
            relaunchRow.isHidden = true
        }
    }

    func show() {
        if !panel.isVisible { placed = false; lastSettingsFrame = nil }
        reposition()
        panel.orderFrontRegardless()
    }

    /// Writes the panel's content as a PNG, for the permission-panel snapshot self-test.
    func writeSnapshot(to path: String) -> Bool {
        guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(panel.windowNumber), [.boundsIgnoreFraming]) else { return false }
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }

    func close() { panel.delegate = nil; panel.orderOut(nil); panel.delegate = self }

    /// Moves the panel beside System Settings when that window moves; leaves it alone otherwise,
    /// so a panel the user dragged elsewhere stays put.
    func reposition() {
        let settings = Self.settingsWindowFrame()
        guard !placed || settings != lastSettingsFrame else { return }
        if settings == nil && placed { return }
        placed = true; lastSettingsFrame = settings
        let screen = settings.flatMap { frame in NSScreen.screens.first { $0.frame.intersects(frame) } } ?? NSScreen.main ?? NSScreen.screens[0]
        panel.setFrame(PermissionPanelPlacement.frame(panelSize: Self.size, settings: settings, screen: screen.visibleFrame), display: true)
    }

    /// System Settings' main window, in AppKit coordinates.
    static func settingsWindowFrame() -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first else { return nil }
        let rects = list.compactMap { info -> CGRect? in
            guard let owner = info[kCGWindowOwnerName as String] as? String, owner == "System Settings" || owner == "System Preferences",
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict), bounds.width > 200, bounds.height > 200 else { return nil }
            return CGRect(x: bounds.minX, y: primary.frame.height - bounds.maxY, width: bounds.width, height: bounds.height)
        }
        return rects.max { $0.width * $0.height < $1.width * $1.height }
    }

    @objc private func openPressed(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let kind = PermissionKind(rawValue: raw) else { return }
        onOpen?(kind)
    }
    @objc private func relaunchPressed() { onRelaunch?() }
    @objc private func skipPressed() { onSkipRelaunch?() }
    func windowWillClose(_ notification: Notification) { onClose?() }
}

/// Opens the right Settings pane for the first missing permission, shows the panel, and
/// polls until everything is granted. The app keeps running while it waits.
final class PermissionFlow {
    private var guide = PermissionGuide()
    private let panel = PermissionPanel()
    private var timer: Timer?
    private var openedKind: PermissionKind?
    private(set) var isActive = false
    private var completion: (() -> Void)?
    private var cancellation: (() -> Void)?

    func start(completion: (() -> Void)?, onCancel: (() -> Void)?) {
        guard !isActive else { return }
        isActive = true; guide = PermissionGuide(); openedKind = nil
        self.completion = completion; cancellation = onCancel
        panel.onOpen = { NSWorkspace.shared.open($0.settingsURL) }
        panel.onRelaunch = { [weak self] in self?.relaunch() }
        panel.onSkipRelaunch = { [weak self] in self?.guide.dismissRelaunch(); self?.tick() }
        panel.onClose = { [weak self] in self?.cancel() }
        tick()
        guard isActive else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }

    func writeSnapshot(to path: String) -> Bool { panel.writeSnapshot(to: path) }

    private func tick() {
        guard isActive else { return }
        let snapshot = PermissionProbe.snapshot
        let step = guide.next(snapshot)
        if step == .finished { finish(); return }
        if case .grant(let kind) = step, kind != openedKind {
            openedKind = kind
            NSWorkspace.shared.open(kind.settingsURL)
        }
        panel.update(step: step, snapshot: snapshot)
        panel.show()
    }

    private func stop() {
        isActive = false; timer?.invalidate(); timer = nil; panel.close()
    }
    private func finish() { let done = completion; stop(); completion = nil; cancellation = nil; done?() }
    private func cancel() {
        guard isActive else { return }
        let handler = cancellation; stop(); completion = nil; cancellation = nil; handler?()
    }

    /// Starts a fresh copy through LaunchServices after this one has quit, keeping its arguments.
    private func relaunch() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1.5; exec /usr/bin/open -n \"$0\" --args \"$@\"", Bundle.main.bundlePath] + CommandLine.arguments.dropFirst()
        try? process.run()
        stop(); NSApp.terminate(nil)
    }
}
