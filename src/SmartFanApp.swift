import Cocoa
import Foundation

// MARK: - Localization (Auto-detects macOS language + Manual override)

enum AppLanguage: String, CaseIterable {
    case system = "system"
    case zh = "zh"
    case en = "en"

    var isChinese: Bool {
        switch self {
        case .zh: return true
        case .en: return false
        case .system:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
        }
    }
}

final class L10n {
    static var current: AppLanguage = .system

    static func t(_ en: String, _ zh: String) -> String {
        current.isChinese ? zh : en
    }
}

// MARK: - Data Models

struct FanInfo: Codable {
    let id: Int
    let name: String
    let actual: Double
    let min: Double
    let max: Double
    let target: Double
    let forced: Bool

    var percent: Double {
        guard max > min else { return 0 }
        return Swift.max(0, Swift.min(100, (actual - min) / (max - min) * 100.0))
    }
}

struct SMCStatus: Codable {
    let force_bits: Int
    let fans: [FanInfo]
    let sensors: [String: Double]
}

struct DaemonSummary: Codable {
    let cpu_avg: Double?
    let cpu_max: Double?
    let cpu_peci: Double?
    let gpu: Double?
    let pch: Double?
    let battery: Double?
    let palm: Double?
}

struct DaemonState: Codable {
    let timestamp: Double
    let pid: Int
    let config_path: String?
    let mode: String
    let emergency: Bool
    let power_source: String
    let raw_temp: Double
    let ema_temp: Double
    let driver: String
    let duty_pct: Double?
    let summary: DaemonSummary?
}

struct Snapshot {
    let hw: SMCStatus?
    let daemon: DaemonState?
    let configMode: String

    var daemonRunning: Bool {
        guard let d = daemon else { return false }
        return Date().timeIntervalSince1970 - d.timestamp < 15.0
    }

    var activeMode: String {
        if daemonRunning, let d = daemon {
            return d.mode
        }
        return configMode
    }

    var cpuAvg: Double {
        if let s = daemon?.summary?.cpu_avg { return s }
        guard let sensors = hw?.sensors else { return 0 }
        let cores = ["TC1C", "TC2C", "TC3C", "TC4C"].compactMap { sensors[$0] }
        if !cores.isEmpty { return cores.reduce(0, +) / Double(cores.count) }
        return sensors["TC0E"] ?? 0
    }

    var cpuMax: Double {
        if let s = daemon?.summary?.cpu_max { return s }
        guard let sensors = hw?.sensors else { return 0 }
        let cores = ["TC1C", "TC2C", "TC3C", "TC4C"].compactMap { sensors[$0] }
        return cores.max() ?? cpuAvg
    }

    var peci: Double {
        if let s = daemon?.summary?.cpu_peci { return s }
        guard let sensors = hw?.sensors else { return 0 }
        return Swift.max(sensors["TC0E"] ?? 0, sensors["TC0F"] ?? 0)
    }

    var gpu: Double { hw?.sensors["TCGC"] ?? daemon?.summary?.gpu ?? 0 }
    var pch: Double { hw?.sensors["TPCD"] ?? daemon?.summary?.pch ?? 0 }

    var battery: Double {
        if let s = daemon?.summary?.battery { return s }
        guard let sensors = hw?.sensors else { return 0 }
        return ["TB0T", "TB1T", "TB2T"].compactMap { sensors[$0] }.max() ?? 0
    }

    var palm: Double {
        if let s = daemon?.summary?.palm { return s }
        guard let sensors = hw?.sensors else { return 0 }
        return ["Ts0P", "Ts1P"].compactMap { sensors[$0] }.max() ?? 0
    }
}

enum MenuBarDisplayStyle: String {
    case tempAndRpm = "temp_rpm"
    case tempOnly = "temp"
    case rpmOnly = "rpm"
}

enum ColorTheme: String, CaseIterable {
    case thermalAuto = "thermal_auto"
    case cyberCyan = "cyber_cyan"
    case emeraldGreen = "emerald_green"
    case vibrantOrange = "vibrant_orange"
    case neonPurple = "neon_purple"
    case monochrome = "monochrome"

    var label: String {
        switch self {
        case .thermalAuto: return L10n.t("🌈 Thermal Auto (Default)", "🌈 温感自动变色（默认）")
        case .cyberCyan: return L10n.t("💎 Cyber Cyan", "💎 赛博青蓝")
        case .emeraldGreen: return L10n.t("🌿 Emerald Green", "🌿 翡翠绿")
        case .vibrantOrange: return L10n.t("🔥 Vibrant Orange", "🔥 活力橙")
        case .neonPurple: return L10n.t("💜 Neon Purple", "💜 霓虹紫")
        case .monochrome: return L10n.t("⚪ Monochrome (System)", "⚪ 极简原色（跟随系统）")
        }
    }

    func menuBarColor(forTemp temp: Double) -> NSColor? {
        switch self {
        case .thermalAuto:
            return ThemeColors.colorForCPUTemp(temp)
        case .cyberCyan:
            return NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
        case .emeraldGreen:
            return NSColor(calibratedRed: 0.20, green: 0.83, blue: 0.60, alpha: 1.0)
        case .vibrantOrange:
            return NSColor(calibratedRed: 0.98, green: 0.57, blue: 0.24, alpha: 1.0)
        case .neonPurple:
            return NSColor(calibratedRed: 0.75, green: 0.52, blue: 0.99, alpha: 1.0)
        case .monochrome:
            return nil
        }
    }
}

enum ThemeColors {
    static let coolCyan = NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0)
    static let goodGreen = NSColor(calibratedRed: 0.20, green: 0.80, blue: 0.55, alpha: 1.0)
    static let warmAmber = NSColor(calibratedRed: 0.98, green: 0.58, blue: 0.22, alpha: 1.0)
    static let hotRed = NSColor(calibratedRed: 0.96, green: 0.32, blue: 0.36, alpha: 1.0)
    static let modeBlue = NSColor(calibratedRed: 0.25, green: 0.56, blue: 0.98, alpha: 1.0)
    static let modePurple = NSColor(calibratedRed: 0.69, green: 0.45, blue: 0.96, alpha: 1.0)

    static func colorForCPUTemp(_ t: Double) -> NSColor {
        if t < 55 { return coolCyan }
        if t < 70 { return goodGreen }
        if t < 82 { return warmAmber }
        return hotRed
    }

    static func colorForAuxTemp(_ t: Double, warmAt: Double, hotAt: Double) -> NSColor {
        if t < warmAt - 4 { return coolCyan }
        if t < warmAt { return goodGreen }
        if t < hotAt { return warmAmber }
        return hotRed
    }

    static func colorForMode(_ mode: String) -> NSColor {
        switch mode {
        case "balanced": return modeBlue
        case "silent": return goodGreen
        case "performance": return warmAmber
        case "full_blast": return hotRed
        case "auto": return modePurple
        default: return modeBlue
        }
    }
}

// MARK: - Custom Gradient Fan Gauge View

final class GradientBarView: NSView {
    var percent: Double = 0 {
        didSet { needsDisplay = true }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 10)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let r = bounds.height / 2.0
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.25).setFill()
        bgPath.fill()

        let clamped = Swift.max(0.0, Swift.min(100.0, percent))
        if clamped <= 0.5 {
            let minRect = NSRect(x: 0, y: 0, width: bounds.height, height: bounds.height)
            let p = NSBezierPath(roundedRect: minRect, xRadius: r, yRadius: r)
            ThemeColors.coolCyan.withAlphaComponent(0.85).setFill()
            p.fill()
            return
        }

        let fillW = Swift.max(bounds.height, bounds.width * CGFloat(clamped / 100.0))
        let fillRect = NSRect(x: 0, y: 0, width: fillW, height: bounds.height)
        let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: r, yRadius: r)

        let colors: [NSColor]
        if clamped < 35 {
            colors = [ThemeColors.coolCyan, ThemeColors.goodGreen]
        } else if clamped < 70 {
            colors = [ThemeColors.goodGreen, ThemeColors.warmAmber]
        } else {
            colors = [ThemeColors.warmAmber, ThemeColors.hotRed]
        }

        if let grad = NSGradient(colors: colors) {
            grad.draw(in: fillPath, angle: 0)
        }
    }
}

// MARK: - Colored Sensor Tile View

final class SensorTileView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "--°C")

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold)

        let stack = NSStackView(views: [titleLabel, valueLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: 140)
        ])
        update(text: "--°C", color: ThemeColors.coolCyan)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setTitle(_ title: String) {
        titleLabel.stringValue = title
    }

    func update(text: String, color: NSColor) {
        valueLabel.stringValue = text
        valueLabel.textColor = color
        layer?.backgroundColor = color.withAlphaComponent(0.10).cgColor
        layer?.borderColor = color.withAlphaComponent(0.32).cgColor
    }
}

// MARK: - Backend Bridge

final class SmartFanBackend {
    let baseDir: String
    let resourceDir: String?
    var smcToolPath: String {
        if let r = resourceDir, FileManager.default.isExecutableFile(atPath: r + "/bin/smc-tool") {
            return r + "/bin/smc-tool"
        }
        return baseDir + "/bin/smc-tool"
    }
    var configPath: String {
        let fm = FileManager.default
        // 1. Prefer the exact config_path reported by the live running daemon
        if let state = readDaemonState(),
           Date().timeIntervalSince1970 - state.timestamp < 15.0,
           let livePath = state.config_path,
           fm.fileExists(atPath: livePath) {
            return livePath
        }
        // 2. Check the installed LaunchDaemon plist so app and daemon always share the exact same config.json
        if let plistPath = Self.detectInstalledConfigPath(),
           fm.fileExists(atPath: plistPath) {
            return plistPath
        }
        // 3. Standard system install path
        if fm.fileExists(atPath: "/usr/local/share/smartfan/config.json") {
            return "/usr/local/share/smartfan/config.json"
        }
        // 4. Local/bundled fallback
        if fm.fileExists(atPath: baseDir + "/config.json") {
            return baseDir + "/config.json"
        }
        if let r = resourceDir, fm.fileExists(atPath: r + "/config.json") {
            return r + "/config.json"
        }
        return baseDir + "/config.json"
    }

    private static func detectInstalledConfigPath() -> String? {
        let plistUrl = URL(fileURLWithPath: "/Library/LaunchDaemons/com.local.smartfan.plist")
        guard let data = try? Data(contentsOf: plistUrl),
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = obj["ProgramArguments"] as? [String],
              args.count >= 2 else {
            return nil
        }
        let daemonUrl = URL(fileURLWithPath: args[1])
        let baseUrl = daemonUrl.deletingLastPathComponent().deletingLastPathComponent()
        return baseUrl.appendingPathComponent("config.json").path
    }
    var installScriptPath: String {
        if let r = resourceDir, FileManager.default.isExecutableFile(atPath: r + "/install.sh") {
            return r + "/install.sh"
        }
        return baseDir + "/install.sh"
    }
    var uninstallScriptPath: String {
        if let r = resourceDir, FileManager.default.isExecutableFile(atPath: r + "/uninstall.sh") {
            return r + "/uninstall.sh"
        }
        return baseDir + "/uninstall.sh"
    }
    let statePath = "/tmp/smartfan_state.json"
    let logPath = "/var/log/smartfan.log"

    init() {
        let fm = FileManager.default
        self.resourceDir = Bundle.main.resourcePath
        if fm.fileExists(atPath: "/usr/local/share/smartfan/config.json") {
            self.baseDir = "/usr/local/share/smartfan"
            return
        }
        if let configured = Bundle.main.infoDictionary?["SmartFanBaseDir"] as? String,
           !configured.isEmpty,
           fm.fileExists(atPath: configured + "/config.json") {
            self.baseDir = configured
            return
        }
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent().path
        if fm.fileExists(atPath: bundleParent + "/config.json") {
            self.baseDir = bundleParent
            return
        }
        self.baseDir = Bundle.main.resourcePath ?? "/usr/local/share/smartfan"
    }

    func fetchSnapshot() -> Snapshot {
        let hw = readHWStatus()
        let daemon = readDaemonState()
        let cfgMode = readConfigMode()
        return Snapshot(hw: hw, daemon: daemon, configMode: cfgMode)
    }

    private func readHWStatus() -> SMCStatus? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: smcToolPath)
        proc.arguments = ["status"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return try JSONDecoder().decode(SMCStatus.self, from: data)
        } catch {
            return nil
        }
    }

    private func readDaemonState() -> DaemonState? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: statePath)) else { return nil }
        return try? JSONDecoder().decode(DaemonState.self, from: data)
    }

    private func readConfigMode() -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let mode = obj["mode"] as? String else {
            return "balanced"
        }
        return mode
    }

    func setMode(_ mode: String) -> Bool {
        let url = URL(fileURLWithPath: configPath)
        guard let data = try? Data(contentsOf: url),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        obj["mode"] = mode
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        let tmp = URL(fileURLWithPath: configPath + ".tmp")
        do {
            try out.write(to: tmp, options: .atomic)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            return true
        } catch {
            return false
        }
    }

    func runAdminScript(_ scriptPath: String, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let escaped = scriptPath.replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = "do shell script \"\\\"\(escaped)\\\"\" with administrator privileges"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", appleScript]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            do {
                try proc.run()
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let ok = proc.terminationStatus == 0
                let msg = String(data: ok ? outData : errData, encoding: .utf8) ?? ""
                DispatchQueue.main.async {
                    completion(ok, msg.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            } catch {
                DispatchQueue.main.async {
                    completion(false, error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - Control Panel Window

final class ControlWindowController: NSWindowController {
    private let backend: SmartFanBackend
    private let onModeChanged: (String) -> Void
    private let onThemeChanged: (ColorTheme) -> Void
    private let onInstallAction: () -> Void
    private let onUninstallAction: () -> Void

    private let bannerView = NSView()
    private let statusDot = NSTextField(labelWithString: "●")
    private let statusLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    private let modeBox = NSBox()
    private let fanBox = NSBox()
    private let sensorBox = NSBox()

    private let modeSegment = NSSegmentedControl(labels: ["", "", "", "", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let modeDescLabel = NSTextField(labelWithString: "")
    private let themeLabel = NSTextField(labelWithString: "")
    private let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private let fan0Label = NSTextField(labelWithString: "")
    private let fan0Bar = GradientBarView()
    private let fan1Label = NSTextField(labelWithString: "")
    private let fan1Bar = GradientBarView()

    private let cpuTile = SensorTileView(title: "")
    private let peciTile = SensorTileView(title: "")
    private let gpuTile = SensorTileView(title: "")
    private let pchTile = SensorTileView(title: "")
    private let battTile = SensorTileView(title: "")
    private let palmTile = SensorTileView(title: "")

    private let installBtn = NSButton(title: "", target: nil, action: nil)
    private let editBtn = NSButton(title: "", target: nil, action: nil)
    private let uninstallBtn = NSButton(title: "", target: nil, action: nil)

    private let modeKeys = ["balanced", "silent", "performance", "full_blast", "auto"]
    private var currentTheme: ColorTheme

    init(
        backend: SmartFanBackend,
        currentTheme: ColorTheme,
        onModeChanged: @escaping (String) -> Void,
        onThemeChanged: @escaping (ColorTheme) -> Void,
        onInstallAction: @escaping () -> Void,
        onUninstallAction: @escaping () -> Void
    ) {
        self.backend = backend
        self.currentTheme = currentTheme
        self.onModeChanged = onModeChanged
        self.onThemeChanged = onThemeChanged
        self.onInstallAction = onInstallAction
        self.onUninstallAction = onUninstallAction

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 530, height: 505),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.center()

        super.init(window: win)
        setupUI()
        applyLocalization()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        guard let content = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        // 1. Colored Status Banner
        bannerView.wantsLayer = true
        bannerView.layer?.cornerRadius = 10
        bannerView.layer?.borderWidth = 1
        bannerView.translatesAutoresizingMaskIntoConstraints = false
        bannerView.setContentHuggingPriority(.required, for: .vertical)

        statusDot.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        statusLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let headerRow = NSStackView(views: [statusDot, statusLabel])
        headerRow.orientation = .horizontal
        headerRow.spacing = 6

        detailLabel.font = NSFont.systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor

        let bannerStack = NSStackView(views: [headerRow, detailLabel])
        bannerStack.orientation = .vertical
        bannerStack.alignment = .leading
        bannerStack.spacing = 4
        bannerStack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        bannerStack.translatesAutoresizingMaskIntoConstraints = false
        bannerView.addSubview(bannerStack)
        NSLayoutConstraint.activate([
            bannerStack.topAnchor.constraint(equalTo: bannerView.topAnchor),
            bannerStack.leadingAnchor.constraint(equalTo: bannerView.leadingAnchor),
            bannerStack.trailingAnchor.constraint(equalTo: bannerView.trailingAnchor),
            bannerStack.bottomAnchor.constraint(equalTo: bannerView.bottomAnchor)
        ])
        root.addArrangedSubview(bannerView)
        bannerView.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        bannerView.heightAnchor.constraint(equalToConstant: 64).isActive = true

        // 2. Mode & Theme Card
        configureCard(modeBox)
        let modeStack = NSStackView()
        modeStack.orientation = .vertical
        modeStack.alignment = .leading
        modeStack.spacing = 8
        modeStack.translatesAutoresizingMaskIntoConstraints = false

        modeSegment.segmentStyle = .rounded
        modeSegment.target = self
        modeSegment.action = #selector(modeSegmentChanged)
        modeSegment.translatesAutoresizingMaskIntoConstraints = false

        modeDescLabel.font = NSFont.systemFont(ofSize: 11.5)
        modeDescLabel.textColor = .secondaryLabelColor
        modeDescLabel.lineBreakMode = .byWordWrapping
        modeDescLabel.maximumNumberOfLines = 2

        themeLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        themeLabel.textColor = .secondaryLabelColor
        themePopup.target = self
        themePopup.action = #selector(themePopupChanged)
        let themeRow = NSStackView(views: [themeLabel, themePopup])
        themeRow.orientation = .horizontal
        themeRow.spacing = 8

        modeStack.addArrangedSubview(modeSegment)
        modeStack.addArrangedSubview(modeDescLabel)
        modeStack.addArrangedSubview(themeRow)
        attach(modeStack, inside: modeBox)
        root.addArrangedSubview(modeBox)
        modeBox.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        modeSegment.widthAnchor.constraint(equalTo: modeStack.widthAnchor).isActive = true

        // 3. Fans Card
        configureCard(fanBox)
        let fanStack = NSStackView()
        fanStack.orientation = .vertical
        fanStack.alignment = .leading
        fanStack.spacing = 7
        fanStack.translatesAutoresizingMaskIntoConstraints = false

        for (lbl, bar) in [(fan0Label, fan0Bar), (fan1Label, fan1Bar)] {
            lbl.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
            bar.translatesAutoresizingMaskIntoConstraints = false
            fanStack.addArrangedSubview(lbl)
            fanStack.addArrangedSubview(bar)
            bar.widthAnchor.constraint(equalTo: fanStack.widthAnchor).isActive = true
            bar.heightAnchor.constraint(equalToConstant: 10).isActive = true
        }
        attach(fanStack, inside: fanBox)
        root.addArrangedSubview(fanBox)
        fanBox.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        // 4. Sensor Tiles Card
        configureCard(sensorBox)
        let grid = NSGridView(views: [
            [cpuTile, peciTile, gpuTile],
            [pchTile, battTile, palmTile]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.translatesAutoresizingMaskIntoConstraints = false
        attach(grid, inside: sensorBox)
        root.addArrangedSubview(sensorBox)
        sensorBox.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        // 5. Action Buttons
        installBtn.bezelStyle = .rounded
        installBtn.target = self
        installBtn.action = #selector(clickedInstall)

        editBtn.bezelStyle = .rounded
        editBtn.target = self
        editBtn.action = #selector(clickedEditConfig)

        uninstallBtn.bezelStyle = .rounded
        uninstallBtn.target = self
        uninstallBtn.action = #selector(clickedUninstall)

        let btnRow = NSStackView(views: [installBtn, editBtn, uninstallBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        root.addArrangedSubview(btnRow)
    }

    private func configureCard(_ box: NSBox) {
        box.titlePosition = .aboveTop
        box.boxType = .primary
        box.translatesAutoresizingMaskIntoConstraints = false
    }

    private func attach(_ subview: NSView, inside box: NSBox) {
        guard let c = box.contentView else { return }
        c.addSubview(subview)
        NSLayoutConstraint.activate([
            subview.topAnchor.constraint(equalTo: c.topAnchor, constant: 22),
            subview.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 10),
            subview.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -10),
            subview.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -10)
        ])
    }

    func applyLocalization() {
        window?.title = L10n.t("SmartFan Control Panel", "SmartFan 智能温控面板")
        modeBox.title = L10n.t("Thermal Mode & Color Theme", "温控模式与配色")
        fanBox.title = L10n.t("Fan Speeds", "风扇转速")
        sensorBox.title = L10n.t("Live Thermal Sensors", "实时温度传感器")

        modeSegment.setLabel(L10n.t("Balanced", "均衡"), forSegment: 0)
        modeSegment.setLabel(L10n.t("Silent", "静音"), forSegment: 1)
        modeSegment.setLabel(L10n.t("Performance", "性能强冷"), forSegment: 2)
        modeSegment.setLabel(L10n.t("Full Blast", "全速"), forSegment: 3)
        modeSegment.setLabel(L10n.t("Auto", "原厂自动"), forSegment: 4)

        themeLabel.stringValue = L10n.t("Menu Bar Color:", "状态栏配色:")
        themePopup.removeAllItems()
        for t in ColorTheme.allCases {
            themePopup.addItem(withTitle: t.label)
            themePopup.lastItem?.representedObject = t.rawValue
        }
        selectThemeInPopup(currentTheme)

        cpuTile.setTitle(L10n.t("CPU Cores (Avg/Max)", "CPU 核心 (均/高)"))
        peciTile.setTitle("CPU PECI")
        gpuTile.setTitle(L10n.t("Intel iGPU", "Intel 核显"))
        pchTile.setTitle(L10n.t("PCH Chipset", "PCH 主板芯片"))
        battTile.setTitle(L10n.t("Battery", "电池温度"))
        palmTile.setTitle(L10n.t("Palm Rest", "掌托温度"))

        editBtn.title = L10n.t("Edit Curves", "编辑曲线配置")
        uninstallBtn.title = L10n.t("Uninstall Service", "卸载服务")
    }

    private func modeDescription(for mode: String) -> String {
        switch mode {
        case "balanced":
            return L10n.t(
                "Balanced: Silent below 55°C, smooth active cooling under medium/heavy load (Recommended).",
                "均衡模式：55°C 以下保持最低转速静音，中高负载平滑积极散热（推荐）"
            )
        case "silent":
            return L10n.t(
                "Silent: Stays at minimum RPM up to 62°C. Great for nighttime, meetings, or light browsing.",
                "静音模式：62°C 以下保持最低转速，适合夜间或轻度办公"
            )
        case "performance":
            return L10n.t(
                "Performance: Earlier ramp-up starting at 48°C for compiling, rendering, and sustained loads.",
                "性能强冷：更早提速压低温度，适合编译、渲染与高负载任务"
            )
        case "full_blast":
            return L10n.t(
                "Full Blast: Spins all fans at 100% maximum RPM immediately for rapid cooling.",
                "全速模式：所有风扇立刻 100% 满转，提供极限快速降温"
            )
        case "auto":
            return L10n.t(
                "Auto: Hands fan control completely back to Apple's default macOS SMC.",
                "苹果原厂自动：将风扇控制权完全交回 macOS SMC 自动管理"
            )
        default:
            return ""
        }
    }

    func selectThemeInPopup(_ theme: ColorTheme) {
        currentTheme = theme
        if let idx = ColorTheme.allCases.firstIndex(of: theme) {
            themePopup.selectItem(at: idx)
        }
    }

    func update(with snap: Snapshot) {
        let accent: NSColor
        if snap.daemonRunning, let d = snap.daemon {
            accent = d.emergency ? ThemeColors.hotRed : ThemeColors.colorForMode(d.mode)
            statusDot.textColor = d.emergency ? ThemeColors.hotRed : ThemeColors.goodGreen
            statusLabel.stringValue = d.emergency
                ? L10n.t("Thermal Protection Active (Full Speed)", "高温保护触发（全速散热中）")
                : L10n.t("SmartFan Daemon Running", "智能温控后台运行中")
            let powerStr = d.power_source == "ac"
                ? L10n.t("AC Power", "插电 (AC)")
                : L10n.t("Battery", "电池 (Battery)")
            let dutyStr = d.duty_pct.map { String(format: "%.0f%%", $0) } ?? L10n.t("System Auto", "系统自动")
            detailLabel.stringValue = L10n.t(
                "Power: \(powerStr)  ·  Effective: \(String(format: "%.1f°C", d.ema_temp)) (Driver: \(d.driver))  ·  Duty: \(dutyStr)",
                "电源: \(powerStr)  ·  有效温度: \(String(format: "%.1f°C", d.ema_temp))（主导: \(d.driver)）  ·  目标占空比: \(dutyStr)"
            )
            installBtn.title = L10n.t("Reinstall / Restart Service", "重装 / 重启后台服务")
            uninstallBtn.isEnabled = true
        } else {
            accent = ThemeColors.warmAmber
            statusDot.textColor = ThemeColors.warmAmber
            statusLabel.stringValue = L10n.t("Background Service Not Running", "后台守护服务尚未安装或未运行")
            detailLabel.stringValue = L10n.t(
                "Click \"Install / Start Service\" below to authorize once and enable smart fan control.",
                "点击下方「安装 / 启动后台服务」授权一次即可接管智能温控"
            )
            installBtn.title = L10n.t("Install / Start Service", "安装 / 启动后台服务")
            uninstallBtn.isEnabled = false
        }

        bannerView.layer?.backgroundColor = accent.withAlphaComponent(0.11).cgColor
        bannerView.layer?.borderColor = accent.withAlphaComponent(0.35).cgColor

        if let idx = modeKeys.firstIndex(of: snap.activeMode) {
            modeSegment.selectedSegment = idx
        }
        modeDescLabel.stringValue = modeDescription(for: snap.activeMode)

        if let fans = snap.hw?.fans {
            if fans.count > 0 {
                let f = fans[0]
                fan0Label.stringValue = L10n.t(
                    String(format: "Left Fan (%@): %.0f RPM  (Target %.0f · %.0f%%)", f.name, f.actual, f.target, f.percent),
                    String(format: "左风扇 (%@): %.0f RPM  （目标 %.0f · %.0f%%）", f.name, f.actual, f.target, f.percent)
                )
                fan0Bar.percent = f.percent
            }
            if fans.count > 1 {
                let f = fans[1]
                fan1Label.stringValue = L10n.t(
                    String(format: "Right Fan (%@): %.0f RPM  (Target %.0f · %.0f%%)", f.name, f.actual, f.target, f.percent),
                    String(format: "右风扇 (%@): %.0f RPM  （目标 %.0f · %.0f%%）", f.name, f.actual, f.target, f.percent)
                )
                fan1Bar.percent = f.percent
            }
        }

        cpuTile.update(
            text: String(format: "%.0f° / %.0f°C", snap.cpuAvg, snap.cpuMax),
            color: ThemeColors.colorForCPUTemp(snap.cpuMax)
        )
        peciTile.update(
            text: String(format: "%.1f°C", snap.peci),
            color: ThemeColors.colorForCPUTemp(snap.peci)
        )
        gpuTile.update(
            text: String(format: "%.1f°C", snap.gpu),
            color: ThemeColors.colorForCPUTemp(snap.gpu)
        )
        pchTile.update(
            text: String(format: "%.1f°C", snap.pch),
            color: ThemeColors.colorForAuxTemp(snap.pch, warmAt: 62, hotAt: 75)
        )
        battTile.update(
            text: String(format: "%.1f°C", snap.battery),
            color: ThemeColors.colorForAuxTemp(snap.battery, warmAt: 35, hotAt: 40)
        )
        palmTile.update(
            text: String(format: "%.1f°C", snap.palm),
            color: ThemeColors.colorForAuxTemp(snap.palm, warmAt: 34, hotAt: 38)
        )
    }

    @objc private func modeSegmentChanged() {
        let idx = modeSegment.selectedSegment
        guard idx >= 0 && idx < modeKeys.count else { return }
        onModeChanged(modeKeys[idx])
    }

    @objc private func themePopupChanged() {
        guard let raw = themePopup.selectedItem?.representedObject as? String,
              let theme = ColorTheme(rawValue: raw) else { return }
        currentTheme = theme
        onThemeChanged(theme)
    }

    @objc private func clickedInstall() { onInstallAction() }
    @objc private func clickedUninstall() { onUninstallAction() }

    @objc private func clickedEditConfig() {
        NSWorkspace.shared.open(URL(fileURLWithPath: backend.configPath))
    }
}

// MARK: - App Delegate (Menu Bar)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let backend = SmartFanBackend()
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var timer: Timer?
    private var windowController: ControlWindowController?

    private var displayStyle: MenuBarDisplayStyle = .tempOnly
    private var colorTheme: ColorTheme = .thermalAuto
    private let defaultsStyleKey = "SmartFanMenuBarDisplayStyle"
    private let defaultsThemeKey = "SmartFanColorTheme"
    private let defaultsLangKey = "SmartFanLanguage"
    private let statusAutosaveName = "SmartFanStatusItem"

    private let statusHeaderItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let detailHeaderItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let quickInstallItem = NSMenuItem(title: "", action: #selector(installDaemon), keyEquivalent: "")

    private var modeItems: [String: NSMenuItem] = [:]
    private let fan0Item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let fan1Item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let cpuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let auxSensorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    private var styleItems: [MenuBarDisplayStyle: NSMenuItem] = [:]
    private var themeItems: [ColorTheme: NSMenuItem] = [:]
    private var langItems: [AppLanguage: NSMenuItem] = [:]
    private var latestSnapshot: Snapshot?
    private let showWindowNotification = Notification.Name("com.local.smartfan.showWindow")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let myPid = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.local.smartfan.app")
            .filter { $0.processIdentifier != myPid }
        if !running.isEmpty {
            DistributedNotificationCenter.default().post(name: showWindowNotification, object: nil)
            NSApp.terminate(nil)
            return
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowWindowNotification),
            name: showWindowNotification,
            object: nil
        )

        if let savedLang = UserDefaults.standard.string(forKey: defaultsLangKey),
           let parsedLang = AppLanguage(rawValue: savedLang) {
            L10n.current = parsedLang
        }
        if CommandLine.arguments.contains("--lang=en") {
            L10n.current = .en
        } else if CommandLine.arguments.contains("--lang=zh") {
            L10n.current = .zh
        }

        if let saved = UserDefaults.standard.string(forKey: defaultsStyleKey),
           let parsed = MenuBarDisplayStyle(rawValue: saved) {
            displayStyle = parsed
        }
        if let savedTheme = UserDefaults.standard.string(forKey: defaultsThemeKey),
           let parsedTheme = ColorTheme(rawValue: savedTheme) {
            colorTheme = parsedTheme
        }

        let posKey = "NSStatusItem Preferred Position \(statusAutosaveName)"
        if UserDefaults.standard.object(forKey: posKey) == nil {
            UserDefaults.standard.set(120.0, forKey: posKey)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = statusAutosaveName
        statusItem.isVisible = true
        updateStatusBarAppearance(temp: 45, rpm: 2160)

        buildMenu()
        statusItem.menu = menu

        refreshNow()
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshNow()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        if let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--capture-screenshots=") }) {
            let outDir = String(arg.dropFirst("--capture-screenshots=".count))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.captureScreenshots(to: outDir)
                NSApp.terminate(nil)
            }
            return
        }

        if !CommandLine.arguments.contains("--background") {
            openControlPanel()
        }
    }

    private func renderViewToPNG(_ view: NSView, path: String) {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    private func renderMenuBarShowcase(to path: String) {
        let width: CGFloat = 680
        let height: CGFloat = 86
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0).cgColor
        container.layer?.cornerRadius = 12

        let bar = NSView(frame: NSRect(x: 16, y: 24, width: width - 32, height: 38))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.22, alpha: 1.0).cgColor
        bar.layer?.cornerRadius = 8
        bar.layer?.borderWidth = 1
        bar.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        container.addSubview(bar)

        let samples: [(String, NSColor)] = [
            ("46°", ThemeColors.coolCyan),
            ("64°", ThemeColors.goodGreen),
            ("76°", ThemeColors.warmAmber),
            ("87°", ThemeColors.hotRed),
            ("52°", NSColor(calibratedRed: 0.75, green: 0.52, blue: 0.99, alpha: 1.0)),
            ("48° 2160", NSColor.white)
        ]

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 22
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor)
        ])

        for (text, color) in samples {
            let itemStack = NSStackView()
            itemStack.orientation = .horizontal
            itemStack.spacing = 4
            itemStack.alignment = .centerY

            if let baseImg = NSImage(systemSymbolName: "wind", accessibilityDescription: nil) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(
                    NSImage.SymbolConfiguration(paletteColors: [color])
                )
                let iv = NSImageView(image: baseImg.withSymbolConfiguration(cfg) ?? baseImg)
                itemStack.addArrangedSubview(iv)
            }
            let lbl = NSTextField(labelWithString: text)
            lbl.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            lbl.textColor = color
            itemStack.addArrangedSubview(lbl)
            stack.addArrangedSubview(itemStack)
        }

        renderViewToPNG(container, path: path)
    }

    private func captureScreenshots(to outDir: String) {
        let snap = backend.fetchSnapshot()
        let prevLang = L10n.current

        for (lang, filename) in [(AppLanguage.en, "control-panel-en.png"), (AppLanguage.zh, "control-panel-zh.png")] {
            L10n.current = lang
            let wc = ControlWindowController(
                backend: backend,
                currentTheme: colorTheme,
                onModeChanged: { _ in },
                onThemeChanged: { _ in },
                onInstallAction: {},
                onUninstallAction: {}
            )
            wc.update(with: snap)
            if let win = wc.window, let cv = win.contentView {
                win.appearance = NSAppearance(named: .darkAqua)
                cv.wantsLayer = true
                cv.layer?.backgroundColor = NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0).cgColor
                win.layoutIfNeeded()
                renderViewToPNG(cv, path: outDir + "/" + filename)
            }
        }

        renderMenuBarShowcase(to: outDir + "/menubar-themes.png")
        L10n.current = prevLang
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openControlPanel()
        return true
    }

    @objc private func handleShowWindowNotification() {
        DispatchQueue.main.async { [weak self] in
            self?.openControlPanel()
        }
    }

    private func buildMenu() {
        // Detach reused NSMenuItems from any previous menu before rebuilding (prevents AppKit exception on language switch)
        menu?.removeAllItems()
        if menu == nil {
            menu = NSMenu()
            menu.autoenablesItems = false
        }
        modeItems.removeAll()
        styleItems.removeAll()
        themeItems.removeAll()
        langItems.removeAll()

        statusHeaderItem.title = L10n.t("Reading status...", "正在读取状态...")
        statusHeaderItem.isEnabled = false
        detailHeaderItem.isEnabled = false
        menu.addItem(statusHeaderItem)
        menu.addItem(detailHeaderItem)

        quickInstallItem.title = L10n.t("⚡ Install & Start Background Service...", "⚡ 一键安装并启动后台服务...")
        quickInstallItem.target = self
        quickInstallItem.isHidden = true
        menu.addItem(quickInstallItem)

        menu.addItem(.separator())

        let modeTitle = NSMenuItem(title: L10n.t("Thermal Mode", "温控模式"), action: nil, keyEquivalent: "")
        modeTitle.isEnabled = false
        menu.addItem(modeTitle)

        let modes: [(String, String)] = [
            ("balanced", L10n.t("🔵 Balanced", "🔵 均衡模式 (Balanced)")),
            ("silent", L10n.t("🟢 Silent", "🟢 静音模式 (Silent)")),
            ("performance", L10n.t("🟠 Performance", "🟠 性能强冷 (Performance)")),
            ("full_blast", L10n.t("🔴 Full Blast (100%)", "🔴 全速运转 (Full Blast)")),
            ("auto", L10n.t("🟣 System Auto", "🟣 苹果原厂自动 (Auto)"))
        ]
        for (key, label) in modes {
            let item = NSMenuItem(title: label, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            modeItems[key] = item
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let sensorTitle = NSMenuItem(title: L10n.t("Live Telemetry", "实时状态"), action: nil, keyEquivalent: "")
        sensorTitle.isEnabled = false
        menu.addItem(sensorTitle)

        for item in [fan0Item, fan1Item, cpuItem, auxSensorItem] {
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let openPanel = NSMenuItem(title: L10n.t("Open Control Panel...", "打开详细控制面板..."), action: #selector(openControlPanel), keyEquivalent: "o")
        openPanel.target = self
        menu.addItem(openPanel)

        // Color Theme submenu
        let themeMenuItem = NSMenuItem(title: L10n.t("Menu Bar Color", "状态栏配色"), action: nil, keyEquivalent: "")
        let themeSub = NSMenu()
        for t in ColorTheme.allCases {
            let mi = NSMenuItem(title: t.label, action: #selector(selectColorTheme(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = t.rawValue
            themeItems[t] = mi
            themeSub.addItem(mi)
        }
        themeMenuItem.submenu = themeSub
        menu.addItem(themeMenuItem)
        updateThemeCheckmarks()

        // Display style submenu
        let styleMenuItem = NSMenuItem(title: L10n.t("Menu Bar Display", "状态栏显示"), action: nil, keyEquivalent: "")
        let styleSub = NSMenu()
        let styles: [(MenuBarDisplayStyle, String)] = [
            (.tempOnly, L10n.t("Temp Only (Compact)", "仅温度（紧凑推荐）")),
            (.tempAndRpm, L10n.t("Temp + RPM", "温度 + 转速")),
            (.rpmOnly, L10n.t("RPM Only", "仅转速"))
        ]
        for (st, title) in styles {
            let mi = NSMenuItem(title: title, action: #selector(selectDisplayStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = st.rawValue
            styleItems[st] = mi
            styleSub.addItem(mi)
        }
        styleMenuItem.submenu = styleSub
        menu.addItem(styleMenuItem)
        updateStyleCheckmarks()

        // Language submenu
        let langMenuItem = NSMenuItem(title: L10n.t("Language / 语言", "语言 / Language"), action: nil, keyEquivalent: "")
        let langSub = NSMenu()
        let langs: [(AppLanguage, String)] = [
            (.system, L10n.t("Follow System", "跟随系统")),
            (.en, "English"),
            (.zh, "简体中文")
        ]
        for (lg, title) in langs {
            let mi = NSMenuItem(title: title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = lg.rawValue
            langItems[lg] = mi
            langSub.addItem(mi)
        }
        langMenuItem.submenu = langSub
        menu.addItem(langMenuItem)
        updateLangCheckmarks()

        let editCfg = NSMenuItem(title: L10n.t("Edit Config (config.json)", "编辑配置文件 (config.json)"), action: #selector(openConfig), keyEquivalent: ",")
        editCfg.target = self
        menu.addItem(editCfg)

        let openLog = NSMenuItem(title: L10n.t("View Daemon Log", "查看守护进程日志"), action: #selector(openLogFile), keyEquivalent: "")
        openLog.target = self
        menu.addItem(openLog)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: L10n.t("Quit SmartFan Menu Bar", "退出 SmartFan 菜单栏"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func updateStatusBarAppearance(temp: Double, rpm: Double) {
        guard let btn = statusItem.button else { return }

        let tempStr = String(format: "%.0f°", temp)
        let rpmStr = String(format: "%.0f", rpm)
        let text: String
        switch displayStyle {
        case .tempAndRpm: text = " \(tempStr) \(rpmStr)"
        case .tempOnly: text = " \(tempStr)"
        case .rpmOnly: text = " \(rpmStr)"
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        if let color = colorTheme.menuBarColor(forTemp: temp) {
            if let baseImg = NSImage(systemSymbolName: "wind", accessibilityDescription: "SmartFan") {
                let cfg = NSImage.SymbolConfiguration(paletteColors: [color])
                let coloredImg = baseImg.withSymbolConfiguration(cfg) ?? baseImg
                coloredImg.isTemplate = false
                btn.image = coloredImg
                btn.imagePosition = .imageLeading
            }
            btn.attributedTitle = NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: color]
            )
        } else {
            if let baseImg = NSImage(systemSymbolName: "wind", accessibilityDescription: "SmartFan") {
                baseImg.isTemplate = true
                btn.image = baseImg
                btn.imagePosition = .imageLeading
            }
            btn.attributedTitle = NSAttributedString(
                string: text,
                attributes: [.font: font]
            )
        }
    }

    private func refreshNow() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let snap = self.backend.fetchSnapshot()
            DispatchQueue.main.async {
                self.apply(snapshot: snap)
            }
        }
    }

    private func apply(snapshot: Snapshot) {
        latestSnapshot = snapshot

        let rpmVal = snapshot.hw?.fans.first?.actual ?? 0
        updateStatusBarAppearance(temp: snapshot.cpuAvg, rpm: rpmVal)

        if snapshot.daemonRunning, let d = snapshot.daemon {
            statusHeaderItem.title = d.emergency
                ? L10n.t("🔴 Thermal Override: Full Speed", "🔴 高温保护：全速散热中")
                : L10n.t("🟢 SmartFan Active", "🟢 智能温控运行中")
            let pwr = d.power_source == "ac" ? L10n.t("AC", "插电") : L10n.t("Battery", "电池")
            let duty = d.duty_pct.map { String(format: "%.0f%%", $0) } ?? L10n.t("Auto", "系统自动")
            detailHeaderItem.title = L10n.t(
                "   \(pwr) · Driver: \(d.driver) \(String(format: "%.1f°C", d.ema_temp)) · Duty \(duty)",
                "   \(pwr) · 主导: \(d.driver) \(String(format: "%.1f°C", d.ema_temp)) · 占空比 \(duty)"
            )
            detailHeaderItem.isHidden = false
            quickInstallItem.isHidden = true
        } else {
            statusHeaderItem.title = L10n.t("🟠 Background Service Inactive", "🟠 后台温控服务未启动")
            detailHeaderItem.title = L10n.t("   Click below to install & authorize once", "   点击下方一键安装授权即可接管温控")
            detailHeaderItem.isHidden = false
            quickInstallItem.isHidden = false
        }

        for (key, item) in modeItems {
            item.state = (key == snapshot.activeMode) ? .on : .off
        }

        if let fans = snapshot.hw?.fans {
            if fans.count > 0 {
                let f = fans[0]
                fan0Item.title = L10n.t(
                    String(format: "   Left Fan: %.0f RPM (%.0f%%)", f.actual, f.percent),
                    String(format: "   左风扇: %.0f RPM (%.0f%%)", f.actual, f.percent)
                )
            }
            if fans.count > 1 {
                let f = fans[1]
                fan1Item.title = L10n.t(
                    String(format: "   Right Fan: %.0f RPM (%.0f%%)", f.actual, f.percent),
                    String(format: "   右风扇: %.0f RPM (%.0f%%)", f.actual, f.percent)
                )
            }
        }
        cpuItem.title = L10n.t(
            String(format: "   CPU: Avg %.1f°C / Max %.0f°C · PECI %.1f°C", snapshot.cpuAvg, snapshot.cpuMax, snapshot.peci),
            String(format: "   CPU: 均值 %.1f°C / 最高 %.0f°C · PECI %.1f°C", snapshot.cpuAvg, snapshot.cpuMax, snapshot.peci)
        )
        auxSensorItem.title = L10n.t(
            String(format: "   iGPU %.0f°C · PCH %.0f°C · Batt %.1f°C · Palm %.1f°C", snapshot.gpu, snapshot.pch, snapshot.battery, snapshot.palm),
            String(format: "   核显 %.0f°C · PCH %.0f°C · 电池 %.1f°C · 掌托 %.1f°C", snapshot.gpu, snapshot.pch, snapshot.battery, snapshot.palm)
        )

        if let wc = windowController, wc.window?.isVisible == true {
            wc.update(with: snapshot)
        }
    }

    private func switchMode(to mode: String) {
        if backend.setMode(mode) {
            refreshNow()
        }
    }

    private func applyTheme(_ theme: ColorTheme) {
        colorTheme = theme
        UserDefaults.standard.set(theme.rawValue, forKey: defaultsThemeKey)
        updateThemeCheckmarks()
        windowController?.selectThemeInPopup(theme)
        if let snap = latestSnapshot {
            apply(snapshot: snap)
        }
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        switchMode(to: mode)
    }

    @objc private func selectColorTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let theme = ColorTheme(rawValue: raw) else { return }
        applyTheme(theme)
    }

    @objc private func selectDisplayStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let st = MenuBarDisplayStyle(rawValue: raw) else { return }
        displayStyle = st
        UserDefaults.standard.set(raw, forKey: defaultsStyleKey)
        updateStyleCheckmarks()
        if let snap = latestSnapshot {
            apply(snapshot: snap)
        }
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let lang = AppLanguage(rawValue: raw) else { return }
        L10n.current = lang
        UserDefaults.standard.set(raw, forKey: defaultsLangKey)
        buildMenu()
        statusItem.menu = menu
        windowController?.applyLocalization()
        if let snap = latestSnapshot {
            apply(snapshot: snap)
        }
    }

    private func updateStyleCheckmarks() {
        for (st, item) in styleItems {
            item.state = (st == displayStyle) ? .on : .off
        }
    }

    private func updateThemeCheckmarks() {
        for (t, item) in themeItems {
            item.state = (t == colorTheme) ? .on : .off
        }
    }

    private func updateLangCheckmarks() {
        for (lg, item) in langItems {
            item.state = (lg == L10n.current) ? .on : .off
        }
    }

    @objc private func openControlPanel() {
        if windowController == nil {
            windowController = ControlWindowController(
                backend: backend,
                currentTheme: colorTheme,
                onModeChanged: { [weak self] mode in self?.switchMode(to: mode) },
                onThemeChanged: { [weak self] theme in self?.applyTheme(theme) },
                onInstallAction: { [weak self] in self?.installDaemon() },
                onUninstallAction: { [weak self] in self?.uninstallDaemon() }
            )
        }
        windowController?.selectThemeInPopup(colorTheme)
        if let snap = latestSnapshot {
            windowController?.update(with: snap)
        }
        NSApp.activate(ignoringOtherApps: true)
        windowController?.showWindow(nil)
        windowController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func installDaemon() {
        backend.runAdminScript(backend.installScriptPath) { [weak self] ok, msg in
            self?.refreshNow()
            let alert = NSAlert()
            alert.alertStyle = ok ? .informational : .warning
            alert.messageText = ok
                ? L10n.t("SmartFan Service Started", "SmartFan 后台服务已启动")
                : L10n.t("Installation Incomplete", "安装未完成")
            alert.informativeText = ok
                ? L10n.t(
                    "SmartFan daemon is now managing your fans (Macs Fan Control was stopped to prevent conflicts).",
                    "智能温控守护进程已成功接管风扇（已自动退出 Macs Fan Control 避免冲突）。"
                )
                : (msg.isEmpty ? L10n.t("Authorization canceled or failed.", "用户取消了授权或执行失败。") : msg)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func uninstallDaemon() {
        backend.runAdminScript(backend.uninstallScriptPath) { [weak self] ok, msg in
            self?.refreshNow()
            let alert = NSAlert()
            alert.alertStyle = ok ? .informational : .warning
            alert.messageText = ok
                ? L10n.t("SmartFan Service Uninstalled", "SmartFan 后台服务已卸载")
                : L10n.t("Uninstall Incomplete", "卸载未完成")
            alert.informativeText = ok
                ? L10n.t(
                    "Fan control has been safely returned to Apple's macOS SMC.",
                    "风扇控制权已安全交回 macOS 系统 SMC 自动管理。"
                )
                : (msg.isEmpty ? L10n.t("Authorization canceled or failed.", "用户取消了授权或执行失败。") : msg)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func openConfig() {
        NSWorkspace.shared.open(URL(fileURLWithPath: backend.configPath))
    }

    @objc private func openLogFile() {
        let url = URL(fileURLWithPath: backend.logPath)
        if FileManager.default.fileExists(atPath: backend.logPath) {
            NSWorkspace.shared.open(url)
        } else {
            let alert = NSAlert()
            alert.messageText = L10n.t("No Log File Yet", "暂无日志文件")
            alert.informativeText = L10n.t("Please install and start the SmartFan service first.", "请先安装并启动 SmartFan 后台服务。")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - Main Entry

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
