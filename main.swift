import AppKit
import Foundation

func logDebug(_ message: String) {
    NSLog("[AntigravityTokenMonitor] %@", message)
}

final class QuotaRingView: NSView {
    var remaining: Double = 1.0 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) / 2 - 7
        guard radius > 0 else { return }

        let background = NSBezierPath()
        background.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        background.lineWidth = 7
        NSColor.separatorColor.withAlphaComponent(0.45).setStroke()
        background.stroke()

        let progress = max(0, min(1, remaining))
        if progress > 0 {
            let foreground = NSBezierPath()
            foreground.appendArc(
                withCenter: center,
                radius: radius,
                startAngle: 270,
                endAngle: 270 + CGFloat(progress * 360),
                clockwise: false
            )
            foreground.lineWidth = 7
            foreground.lineCapStyle = .round
            NSColor.systemGreen.setStroke()
            foreground.stroke()
        }

        let percentage = String(format: "%.0f%%", progress * 100)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        let textSize = percentage.size(withAttributes: attributes)
        percentage.draw(
            at: CGPoint(x: center.x - textSize.width / 2, y: center.y - textSize.height / 2),
            withAttributes: attributes
        )
    }
}

final class QuotaBucketRowView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let ringView = QuotaRingView(frame: .zero)

    init(bucket: QuotaBucket) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.stringValue = bucket.displayName ?? (bucket.window == "weekly" ? "Weekly Limit" : "Five Hour Limit")

        detailLabel.font = NSFont.systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        let resetDate = AntigravityFetcher.parseISODate(bucket.resetTime)
        if AntigravityFetcher.isValidResetDate(resetDate) {
            let countdown = AntigravityFetcher.countdown(to: resetDate)
            let absolute = AntigravityFetcher.absoluteResetTime(bucket.resetTime)
            detailLabel.stringValue = "将在 \(countdown) 后重置 · \(absolute)"
        } else if (bucket.remainingFraction ?? 0) >= 0.999 {
            detailLabel.stringValue = "当前满额 · 尚未触发重置"
        } else {
            detailLabel.stringValue = "重置时间未知"
        }

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        ringView.remaining = (bucket.remainingFraction ?? 0).clamped(to: 0...1)
        ringView.translatesAutoresizingMaskIntoConstraints = false
        ringView.setContentHuggingPriority(.required, for: .horizontal)
        ringView.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(textStack)
        addSubview(ringView)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 62),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: ringView.leadingAnchor, constant: -12),
            ringView.trailingAnchor.constraint(equalTo: trailingAnchor),
            ringView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 54),
            ringView.heightAnchor.constraint(equalToConstant: 54)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class QuotaGroupCardView: NSView {
    init(group: QuotaGroup) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 13

        let title = NSTextField(labelWithString: group.displayName ?? "Model Limits")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .labelColor

        let subtitle = NSTextField(labelWithString: "Models share these limits")
        subtitle.font = NSFont.systemFont(ofSize: 9)
        subtitle.textColor = .secondaryLabelColor
        if let desc = group.description, !desc.isEmpty {
            subtitle.toolTip = desc
        }

        let header = NSStackView(views: [title, subtitle])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 3
        header.heightAnchor.constraint(equalToConstant: 38).isActive = true

        let rows = (group.buckets ?? []).prefix(2).map { QuotaBucketRowView(bucket: $0) }
        let content = NSStackView(views: [header] + rows.flatMap { row -> [NSView] in
            rows.first === row ? [row] : [separator(), row]
        })
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 0
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])

        heightAnchor.constraint(equalToConstant: 184).isActive = true
    }

    private func separator() -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

final class QuotaDashboardViewController: NSViewController {
    var onRefresh: (() -> Void)?
    var onQuit: (() -> Void)?
    var onToggleLaunchAtLogin: ((Bool) -> Void)?

    private var currentData: ParsedUsageData?
    private var pendingError: String?
    private var pendingRefreshing = false
    private let accountLabel = NSTextField(labelWithString: "")
    private let updatedLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let cardsStack = NSStackView()
    private let launchCheckbox = NSButton(checkboxWithTitle: "登录时启动", target: nil, action: nil)

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        preferredContentSize = NSSize(width: 430, height: 540)

        let title = NSTextField(labelWithString: "Antigravity Quota")
        title.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        title.textColor = .labelColor

        accountLabel.font = NSFont.systemFont(ofSize: 10)
        accountLabel.textColor = .secondaryLabelColor
        updatedLabel.font = NSFont.systemFont(ofSize: 9)
        updatedLabel.textColor = .tertiaryLabelColor

        let headerText = NSStackView(views: [title, accountLabel, updatedLabel])
        headerText.orientation = .vertical
        headerText.alignment = .leading
        headerText.spacing = 4

        statusLabel.font = NSFont.systemFont(ofSize: 10)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping

        cardsStack.orientation = .vertical
        cardsStack.alignment = .leading
        cardsStack.spacing = 12
        cardsStack.setHuggingPriority(.defaultLow, for: .vertical)

        let refreshButton = NSButton(title: "刷新", target: self, action: #selector(refreshClicked))
        refreshButton.bezelStyle = .rounded
        refreshButton.controlSize = .regular

        launchCheckbox.target = self
        launchCheckbox.action = #selector(launchToggled(_:))
        launchCheckbox.state = launchAtLoginEnabled() ? .on : .off

        let quitButton = NSButton(title: "退出", target: self, action: #selector(quitClicked))
        quitButton.bezelStyle = .rounded

        let actions = NSStackView(views: [refreshButton, launchCheckbox, NSView(), quitButton])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 10

        let root = NSStackView(views: [headerText, statusLabel, cardsStack, actions])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)

        headerText.setContentHuggingPriority(.required, for: .vertical)
        statusLabel.setContentHuggingPriority(.required, for: .vertical)
        statusLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        statusLabel.heightAnchor.constraint(equalToConstant: 18).isActive = true
        cardsStack.setContentHuggingPriority(.required, for: .vertical)
        cardsStack.setContentCompressionResistancePriority(.required, for: .vertical)
        actions.setContentHuggingPriority(.required, for: .vertical)
        actions.setContentCompressionResistancePriority(.required, for: .vertical)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            headerText.widthAnchor.constraint(equalTo: root.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: root.widthAnchor),
            cardsStack.widthAnchor.constraint(equalTo: root.widthAnchor),
            actions.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])

        render()
    }

    func update(data: ParsedUsageData?, error: String?, isRefreshing: Bool) {
        currentData = data
        pendingError = error
        pendingRefreshing = isRefreshing
        guard isViewLoaded else { return }
        render()
    }

    private func render() {
        guard isViewLoaded else { return }
        cardsStack.arrangedSubviews.forEach { cardsStack.removeArrangedSubview($0); $0.removeFromSuperview() }

        if let data = currentData {
            accountLabel.stringValue = data.userTierName.isEmpty ? "状态：已连接" : "订阅：\(data.userTierName)"
            updatedLabel.stringValue = "数据来源：\(data.sourceName) · \(timeString(Date()))"
            statusLabel.stringValue = pendingError.map { "最近一次刷新失败：\($0)" } ?? "每 30 秒自动刷新"
            statusLabel.textColor = pendingError == nil ? .secondaryLabelColor : .systemOrange

            for group in data.quotaGroups {
                let card = QuotaGroupCardView(group: group)
                cardsStack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: cardsStack.widthAnchor).isActive = true
            }
        } else {
            accountLabel.stringValue = "尚未获取到额度数据"
            updatedLabel.stringValue = "数据来源：agy CLI / Antigravity"
            statusLabel.stringValue = pendingRefreshing ? "正在连接 Antigravity…" : (pendingError ?? "点击刷新获取数据")
            statusLabel.textColor = pendingError == nil ? .secondaryLabelColor : .systemOrange
        }
    }

    @objc private func refreshClicked() {
        onRefresh?()
    }

    @objc private func quitClicked() {
        onQuit?()
    }

    @objc private func launchToggled(_ sender: NSButton) {
        onToggleLaunchAtLogin?(sender.state == .on)
    }

    private func timeString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }

    private func launchAtLoginEnabled() -> Bool {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(
            "Library/LaunchAgents/com.antigravity.tokenmonitor.plist"
        )
        return FileManager.default.fileExists(atPath: path)
    }
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let fetcher = AntigravityFetcher()
    private var timer: Timer?
    private var currentData: ParsedUsageData?
    private var lastErrorMessage: String?
    private var isRefreshing = false
    private var popover: NSPopover!
    private var dashboard: QuotaDashboardViewController!
    private var outsideClickMonitor: Any?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.title = "连接中…"
            button.target = self
            button.action = #selector(togglePopover)
            button.toolTip = "Antigravity 额度"
        }

        dashboard = QuotaDashboardViewController()
        dashboard.onRefresh = { [weak self] in self?.refreshData() }
        dashboard.onQuit = { [weak self] in self?.quitApp() }
        dashboard.onToggleLaunchAtLogin = { [weak self] enabled in self?.setLaunchAtLogin(enabled: enabled) }

        popover = NSPopover()
        popover.contentViewController = dashboard
        popover.behavior = .transient
        popover.animates = true

        refreshData()
        timer = Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(refreshData), userInfo: nil, repeats: true)
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            removeOutsideClickMonitor()
        } else {
            dashboard.update(data: currentData, error: lastErrorMessage, isRefreshing: isRefreshing)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            installOutsideClickMonitor()
            refreshData()
        }
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
            self.removeOutsideClickMonitor()
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    @objc private func refreshData() {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastErrorMessage = nil
        dashboard.update(data: currentData, error: nil, isRefreshing: true)

        fetcher.fetchUsage { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRefreshing = false
                switch result {
                case .success(let data):
                    self.currentData = data
                    self.lastErrorMessage = nil
                    self.updateStatusItem(data: data)
                case .failure(let error):
                    self.lastErrorMessage = error.description
                    if let button = self.statusItem.button {
                        button.title = self.currentData == nil ? "未连接" : "数据过期"
                        button.toolTip = error.description
                    }
                }
                self.dashboard.update(data: self.currentData, error: self.lastErrorMessage, isRefreshing: false)
            }
        }
    }

    private func updateStatusItem(data: ParsedUsageData) {
        let geminiGroup = data.quotaGroups.first { ($0.displayName ?? "").lowercased().contains("gemini") }
            ?? data.quotaGroups.first
        let fiveHour = geminiGroup?.buckets?.first { $0.window == "5h" }
            ?? geminiGroup?.buckets?.first
        let remaining = fiveHour?.remainingPercentage ?? data.remainingPercentage
        let resetDate = AntigravityFetcher.parseISODate(fiveHour?.resetTime)
        if AntigravityFetcher.isValidResetDate(resetDate) {
            let countdown = AntigravityFetcher.countdown(to: resetDate)
            statusItem.button?.title = String(format: "%.0f%% · %@", remaining, countdown)
            statusItem.button?.toolTip = String(format: "Gemini 5 小时余量 %.1f%% · %@ 后重置", remaining, countdown)
        } else {
            statusItem.button?.title = String(format: "%.0f%%", remaining)
            statusItem.button?.toolTip = String(format: "Gemini 5 小时余量 %.1f%%", remaining)
        }
    }

    private func setLaunchAtLogin(enabled: Bool) {
        let path = (NSHomeDirectory() as NSString).appendingPathComponent(
            "Library/LaunchAgents/com.antigravity.tokenmonitor.plist"
        )
        let fileManager = FileManager.default
        if enabled {
            let executable = Bundle.main.executablePath ?? "/Applications/AntigravityTokenMonitor.app/Contents/MacOS/AntigravityTokenMonitor"
            let content = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>Label</key><string>com.antigravity.tokenmonitor</string>
            <key>ProgramArguments</key><array><string>\(executable)</string></array>
            <key>RunAtLoad</key><true/>
            </dict></plist>
            """
            let directory = (path as NSString).deletingLastPathComponent
            try? fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try? content.write(toFile: path, atomically: true, encoding: .utf8)
        } else {
            try? fileManager.removeItem(atPath: path)
        }
    }

    private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
