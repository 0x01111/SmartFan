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

enum TempUnit: String, CaseIterable {
    case celsius = "c"
    case fahrenheit = "f"

    static var current: TempUnit = .celsius

    var symbol: String { self == .celsius ? "°C" : "°F" }

    func convert(_ c: Double) -> Double {
        self == .celsius ? c : (c * 9.0 / 5.0 + 32.0)
    }

    static func fmt(_ c: Double, decimals: Int = 1) -> String {
        let v = current.convert(c)
        return decimals == 0
            ? String(format: "%.0f%@", v, current.symbol)
            : String(format: "%.\(decimals)f%@", v, current.symbol)
    }

    static func fmtShort(_ c: Double) -> String {
        String(format: "%.0f°", current.convert(c))
    }
}

// MARK: - Launch at Login (User LaunchAgent, no sudo needed)

enum LaunchAtLoginManager {
    private static var plistPath: String {
        NSHomeDirectory() + "/Library/LaunchAgents/com.local.smartfan.app.plist"
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistPath)
    }

    static func setEnabled(_ enabled: Bool) -> Bool {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(atPath: plistPath)
            return true
        }
        let dir = (plistPath as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let preferredExec = "/Applications/SmartFan.app/Contents/MacOS/SmartFan"
        let execPath = fm.isExecutableFile(atPath: preferredExec)
            ? preferredExec
            : (Bundle.main.executablePath ?? preferredExec)

        let plist: [String: Any] = [
            "Label": "com.local.smartfan.app",
            "ProgramArguments": [execPath, "--background"],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return false
        }
        do {
            try data.write(to: URL(fileURLWithPath: plistPath), options: .atomic)
            return true
        } catch {
            return false
        }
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
    let ssd: Double?
    let heatsink: Double?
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
    let sensors: [String: Double]?
    let fans: [FanInfo]?
}

struct Snapshot {
    let hw: SMCStatus?
    let daemon: DaemonState?
    let configMode: String
    let manualRpm: Double
    let curves: [String: [[Double]]]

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

    var ssd: Double {
        if let s = daemon?.summary?.ssd { return s }
        guard let sensors = hw?.sensors else { return 0 }
        return ["TH0a", "TH0b", "TH0c", "TH0P"].compactMap { sensors[$0] }.max() ?? 0
    }

    var heatsink: Double {
        if let s = daemon?.summary?.heatsink { return s }
        guard let sensors = hw?.sensors else { return 0 }
        return ["Th1H", "Th2H"].compactMap { sensors[$0] }.max() ?? 0
    }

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

    func value(for sensor: MenuBarSensor) -> Double {
        switch sensor {
        case .cpuAvg: return cpuAvg
        case .cpuMax: return cpuMax
        case .peci: return peci
        case .gpu: return gpu
        case .ssd: return ssd
        case .battery: return battery
        case .palm: return palm
        }
    }
}

enum MenuBarDisplayStyle: String, CaseIterable {
    case twoLine = "two_line"
    case tempOnly = "temp"
    case tempAndRpm = "temp_rpm"
    case rpmOnly = "rpm"

    var label: String {
        switch self {
        case .twoLine: return L10n.t("Two-Line Compact (Temp / RPM)", "双行紧凑（上温度 / 下转速）")
        case .tempOnly: return L10n.t("Temp Only (Compact)", "仅温度（紧凑）")
        case .tempAndRpm: return L10n.t("Temp + RPM (Single Line)", "温度 + 转速（单行）")
        case .rpmOnly: return L10n.t("RPM Only", "仅转速")
        }
    }
}

enum MenuBarSensor: String, CaseIterable {
    case cpuAvg = "cpu_avg"
    case cpuMax = "cpu_max"
    case peci = "peci"
    case gpu = "gpu"
    case ssd = "ssd"
    case battery = "battery"
    case palm = "palm"

    var label: String {
        switch self {
        case .cpuAvg: return L10n.t("CPU Core Average", "CPU 核心均值")
        case .cpuMax: return L10n.t("CPU Hottest Core", "CPU 最高核")
        case .peci: return "CPU PECI"
        case .gpu: return L10n.t("Intel iGPU", "Intel 核显")
        case .ssd: return L10n.t("Internal SSD", "内置 SSD 硬盘")
        case .battery: return L10n.t("Battery", "电池温度")
        case .palm: return L10n.t("Palm Rest", "掌托温度")
        }
    }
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
    static let modePink = NSColor(calibratedRed: 0.95, green: 0.38, blue: 0.68, alpha: 1.0)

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
        case "manual": return modePink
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

// MARK: - Live Thermal Curve Chart View

final class ThermalCurveView: NSView {
    var mode: String = "balanced"
    var curvePoints: [[Double]] = [[55, 0], [65, 20], [75, 50], [83, 80], [88, 100]]
    var liveTemp: Double = 50.0
    var liveDuty: Double = 0.0
    var accentColor: NSColor = ThemeColors.modeBlue

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 112)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Chart card background
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor.black.withAlphaComponent(0.18).setFill()
        bgPath.fill()
        NSColor.white.withAlphaComponent(0.08).setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        let padL: CGFloat = 34
        let padR: CGFloat = 14
        let padT: CGFloat = 12
        let padB: CGFloat = 20
        let plotW = max(10, bounds.width - padL - padR)
        let plotH = max(10, bounds.height - padT - padB)

        let minT = 35.0
        let maxT = 100.0

        func xForTemp(_ t: Double) -> CGFloat {
            let clamped = Swift.max(minT, Swift.min(maxT, t))
            return padL + CGFloat((clamped - minT) / (maxT - minT)) * plotW
        }

        func yForDuty(_ p: Double) -> CGFloat {
            let clamped = Swift.max(0.0, Swift.min(100.0, p))
            return padB + CGFloat(clamped / 100.0) * plotH
        }

        // Subtle grid lines & axis labels
        let axisAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        for p in [0.0, 50.0, 100.0] {
            let y = yForDuty(p)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: padL, y: y))
            line.line(to: NSPoint(x: padL + plotW, y: y))
            NSColor.white.withAlphaComponent(0.08).setStroke()
            line.lineWidth = 1
            line.stroke()

            let lbl = String(format: "%.0f%%", p)
            lbl.draw(at: NSPoint(x: 4, y: y - 5), withAttributes: axisAttrs)
        }

        for t in [40.0, 60.0, 80.0, 100.0] {
            let x = xForTemp(t)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: padB))
            line.line(to: NSPoint(x: x, y: padB + plotH))
            NSColor.white.withAlphaComponent(0.06).setStroke()
            line.lineWidth = 1
            line.stroke()

            let lbl = TempUnit.fmtShort(t)
            lbl.draw(at: NSPoint(x: x - 11, y: 4), withAttributes: axisAttrs)
        }

        // Build polyline points
        var pts: [NSPoint] = []
        if mode == "full_blast" {
            pts = [NSPoint(x: xForTemp(minT), y: yForDuty(100)), NSPoint(x: xForTemp(maxT), y: yForDuty(100))]
        } else if mode == "manual" {
            pts = [NSPoint(x: xForTemp(minT), y: yForDuty(liveDuty)), NSPoint(x: xForTemp(maxT), y: yForDuty(liveDuty))]
        } else if mode == "auto" {
            let msg = L10n.t("Managed by macOS AppleSMC", "由 macOS 原厂 SMC 自动控制")
            let msgAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: ThemeColors.modePurple.withAlphaComponent(0.85)
            ]
            let sz = msg.size(withAttributes: msgAttrs)
            msg.draw(at: NSPoint(x: padL + (plotW - sz.width) / 2, y: padB + (plotH - sz.height) / 2), withAttributes: msgAttrs)
        } else if !curvePoints.isEmpty {
            let first = curvePoints[0]
            pts.append(NSPoint(x: xForTemp(minT), y: yForDuty(first[1])))
            for p in curvePoints where p.count >= 2 {
                pts.append(NSPoint(x: xForTemp(p[0]), y: yForDuty(p[1])))
            }
            let last = curvePoints[curvePoints.count - 1]
            pts.append(NSPoint(x: xForTemp(maxT), y: yForDuty(last[1])))
        }

        if pts.count >= 2 {
            // Gradient fill under curve
            let fillPath = NSBezierPath()
            fillPath.move(to: NSPoint(x: pts.first!.x, y: padB))
            for p in pts { fillPath.line(to: p) }
            fillPath.line(to: NSPoint(x: pts.last!.x, y: padB))
            fillPath.close()

            if let grad = NSGradient(
                starting: accentColor.withAlphaComponent(0.03),
                ending: accentColor.withAlphaComponent(0.28)
            ) {
                grad.draw(in: fillPath, angle: 90)
            }

            // Stroke curve line
            let strokePath = NSBezierPath()
            strokePath.move(to: pts[0])
            for p in pts.dropFirst() { strokePath.line(to: p) }
            accentColor.setStroke()
            strokePath.lineWidth = 2.0
            strokePath.lineJoinStyle = .round
            if mode == "manual" {
                let dash: [CGFloat] = [5, 3]
                strokePath.setLineDash(dash, count: 2, phase: 0)
            }
            strokePath.stroke()

            // Curve control vertices
            if mode != "manual" && mode != "full_blast" {
                for p in curvePoints where p.count >= 2 {
                    let pt = NSPoint(x: xForTemp(p[0]), y: yForDuty(p[1]))
                    let dot = NSBezierPath(ovalIn: NSRect(x: pt.x - 2.5, y: pt.y - 2.5, width: 5, height: 5))
                    accentColor.setFill()
                    dot.fill()
                }
            }
        }

        // Live operating point glow dot
        let livePt = NSPoint(x: xForTemp(liveTemp), y: yForDuty(liveDuty))
        let dotColor = ThemeColors.colorForCPUTemp(liveTemp)

        // Vertical guide line at live temp
        let guide = NSBezierPath()
        guide.move(to: NSPoint(x: livePt.x, y: padB))
        guide.line(to: livePt)
        dotColor.withAlphaComponent(0.35).setStroke()
        let gDash: [CGFloat] = [2, 2]
        guide.setLineDash(gDash, count: 2, phase: 0)
        guide.lineWidth = 1
        guide.stroke()

        // Outer halo + inner bright dot
        let halo = NSBezierPath(ovalIn: NSRect(x: livePt.x - 7, y: livePt.y - 7, width: 14, height: 14))
        dotColor.withAlphaComponent(0.30).setFill()
        halo.fill()

        let core = NSBezierPath(ovalIn: NSRect(x: livePt.x - 4, y: livePt.y - 4, width: 8, height: 8))
        dotColor.setFill()
        core.fill()
        NSColor.white.setStroke()
        core.lineWidth = 1.2
        core.stroke()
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
        titleLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold)

        let stack = NSStackView(views: [titleLabel, valueLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 9, bottom: 7, right: 9)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: 118)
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
        if let state = readDaemonState(),
           Date().timeIntervalSince1970 - state.timestamp < 15.0,
           let livePath = state.config_path,
           fm.fileExists(atPath: livePath) {
            return livePath
        }
        if let plistPath = Self.detectInstalledConfigPath(),
           fm.fileExists(atPath: plistPath) {
            return plistPath
        }
        if fm.fileExists(atPath: "/usr/local/share/smartfan/config.json") {
            return "/usr/local/share/smartfan/config.json"
        }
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
        let daemon = readDaemonState()
        let (cfgMode, manualRpm, curves) = readConfigMeta()
        // Zero-fork optimization: reuse live fans & sensors from daemon state when fresh
        if let d = daemon,
           Date().timeIntervalSince1970 - d.timestamp < 15.0,
           let dFans = d.fans, !dFans.isEmpty,
           let dSensors = d.sensors, !dSensors.isEmpty {
            let hw = SMCStatus(force_bits: d.mode == "auto" ? 0 : 3, fans: dFans, sensors: dSensors)
            return Snapshot(hw: hw, daemon: d, configMode: cfgMode, manualRpm: manualRpm, curves: curves)
        }
        let hw = readHWStatus()
        return Snapshot(hw: hw, daemon: daemon, configMode: cfgMode, manualRpm: manualRpm, curves: curves)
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

    private func readConfigMeta() -> (String, Double, [String: [[Double]]]) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ("balanced", 3500, [:])
        }
        let mode = obj["mode"] as? String ?? "balanced"
        let manualRpm = (obj["manual_rpm"] as? NSNumber)?.doubleValue ?? 3500.0
        var curves: [String: [[Double]]] = [:]
        if let profiles = obj["profiles"] as? [String: [String: Any]] {
            for (k, v) in profiles {
                if let rawCurve = v["curve"] as? [[NSNumber]] {
                    curves[k] = rawCurve.map { $0.map { $0.doubleValue } }
                }
            }
        }
        return (mode, manualRpm, curves)
    }

    static let defaultCurves: [String: [[Double]]] = [
        "balanced": [[55, 0], [65, 20], [75, 50], [83, 80], [88, 100]],
        "silent": [[62, 0], [72, 18], [80, 45], [88, 80], [93, 100]],
        "performance": [[48, 10], [58, 35], [68, 65], [78, 90], [83, 100]]
    ]

    func updateProfileCurve(mode: String, startTemp: Double, maxTemp: Double) -> Bool {
        let url = URL(fileURLWithPath: configPath)
        guard let data = try? Data(contentsOf: url),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var profiles = obj["profiles"] as? [String: Any],
              var prof = profiles[mode] as? [String: Any] else {
            return false
        }
        let baseCurve = Self.defaultCurves[mode] ?? [[55, 0], [65, 20], [75, 50], [83, 80], [88, 100]]
        let oldMin = baseCurve.first?[0] ?? 55.0
        let oldMax = baseCurve.last?[0] ?? 88.0
        let oldSpan = max(1.0, oldMax - oldMin)
        let newSpan = max(10.0, maxTemp - startTemp)

        let newCurve: [[Double]] = baseCurve.map { pt in
            let ratio = (pt[0] - oldMin) / oldSpan
            let t = (startTemp + ratio * newSpan).rounded()
            return [t, pt[1]]
        }
        prof["curve"] = newCurve
        profiles[mode] = prof
        obj["profiles"] = profiles

        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        return writeConfigBytes(out, to: url)
    }

    private func writeConfigBytes(_ data: Data, to url: URL) -> Bool {
        // Direct in-place write works even when config.json (0666) lives inside a root-owned directory (0755)
        do {
            let fh = try FileHandle(forWritingTo: url)
            defer { try? fh.close() }
            try fh.truncate(atOffset: 0)
            fh.write(data)
            return true
        } catch {
            do {
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                return false
            }
        }
    }

    func resetProfileCurve(mode: String) -> Bool {
        guard let def = Self.defaultCurves[mode],
              let first = def.first?[0],
              let last = def.last?[0] else { return false }
        return updateProfileCurve(mode: mode, startTemp: first, maxTemp: last)
    }

    func setMode(_ mode: String, manualRpm: Int? = nil) -> Bool {
        let url = URL(fileURLWithPath: configPath)
        guard let data = try? Data(contentsOf: url),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        obj["mode"] = mode
        if let rpm = manualRpm {
            obj["manual_rpm"] = rpm
        }
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        return writeConfigBytes(out, to: url)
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
    private let onModeChanged: (String, Int?) -> Void
    private let onCurveChanged: (String, Double, Double) -> Void
    private let onCurveReset: (String) -> Void
    private let onThemeChanged: (ColorTheme) -> Void
    private let onLoginToggle: (Bool) -> Void
    private let onInstallAction: () -> Void
    private let onUninstallAction: () -> Void

    private let bannerView = NSView()
    private let statusDot = NSTextField(labelWithString: "●")
    private let statusLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    private let modeBox = NSBox()
    private let fanBox = NSBox()
    private let sensorBox = NSBox()

    private let modeSegment = NSSegmentedControl(labels: ["", "", "", "", "", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let modeDescLabel = NSTextField(labelWithString: "")
    private let curveView = ThermalCurveView()
    private let startTempLabel = NSTextField(labelWithString: "")
    private let startTempStepper = NSStepper()
    private let maxTempLabel = NSTextField(labelWithString: "")
    private let maxTempStepper = NSStepper()
    private let resetCurveBtn = NSButton(title: "", target: nil, action: nil)
    private var curveTuneRow = NSStackView()
    private let themeLabel = NSTextField(labelWithString: "")
    private let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let loginCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    private let fan0Label = NSTextField(labelWithString: "")
    private let fan0Bar = GradientBarView()
    private let fan1Label = NSTextField(labelWithString: "")
    private let fan1Bar = GradientBarView()
    private let manualSliderLabel = NSTextField(labelWithString: "")
    private let manualSlider = NSSlider(value: 3500, minValue: 2160, maxValue: 6156, target: nil, action: nil)

    private let cpuTile = SensorTileView(title: "")
    private let peciTile = SensorTileView(title: "")
    private let gpuTile = SensorTileView(title: "")
    private let ssdTile = SensorTileView(title: "")
    private let pchTile = SensorTileView(title: "")
    private let heatsinkTile = SensorTileView(title: "")
    private let battTile = SensorTileView(title: "")
    private let palmTile = SensorTileView(title: "")

    private let installBtn = NSButton(title: "", target: nil, action: nil)
    private let editBtn = NSButton(title: "", target: nil, action: nil)
    private let uninstallBtn = NSButton(title: "", target: nil, action: nil)

    private let modeKeys = ["balanced", "silent", "performance", "manual", "full_blast", "auto"]
    private var currentTheme: ColorTheme
    private var currentMode: String = "balanced"
    private var isDraggingSlider = false

    init(
        backend: SmartFanBackend,
        currentTheme: ColorTheme,
        onModeChanged: @escaping (String, Int?) -> Void,
        onCurveChanged: @escaping (String, Double, Double) -> Void,
        onCurveReset: @escaping (String) -> Void,
        onThemeChanged: @escaping (ColorTheme) -> Void,
        onLoginToggle: @escaping (Bool) -> Void,
        onInstallAction: @escaping () -> Void,
        onUninstallAction: @escaping () -> Void
    ) {
        self.backend = backend
        self.currentTheme = currentTheme
        self.onModeChanged = onModeChanged
        self.onCurveChanged = onCurveChanged
        self.onCurveReset = onCurveReset
        self.onThemeChanged = onThemeChanged
        self.onLoginToggle = onLoginToggle
        self.onInstallAction = onInstallAction
        self.onUninstallAction = onUninstallAction

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 722),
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
        root.spacing = 11
        root.edgeInsets = NSEdgeInsets(top: 14, left: 20, bottom: 14, right: 20)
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
        bannerView.heightAnchor.constraint(equalToConstant: 62).isActive = true

        // 2. Mode, Live Curve & Theme Card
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

        curveView.translatesAutoresizingMaskIntoConstraints = false

        startTempLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        startTempLabel.textColor = .secondaryLabelColor
        startTempStepper.minValue = 40
        startTempStepper.maxValue = 75
        startTempStepper.increment = 1
        startTempStepper.valueWraps = false
        startTempStepper.target = self
        startTempStepper.action = #selector(curveStepperChanged)

        maxTempLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        maxTempLabel.textColor = .secondaryLabelColor
        maxTempStepper.minValue = 65
        maxTempStepper.maxValue = 98
        maxTempStepper.increment = 1
        maxTempStepper.valueWraps = false
        maxTempStepper.target = self
        maxTempStepper.action = #selector(curveStepperChanged)

        resetCurveBtn.bezelStyle = .rounded
        resetCurveBtn.controlSize = .small
        resetCurveBtn.target = self
        resetCurveBtn.action = #selector(clickedResetCurve)

        curveTuneRow = NSStackView(views: [startTempLabel, startTempStepper, maxTempLabel, maxTempStepper, NSView(), resetCurveBtn])
        curveTuneRow.orientation = .horizontal
        curveTuneRow.spacing = 8
        curveTuneRow.translatesAutoresizingMaskIntoConstraints = false

        themeLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        themeLabel.textColor = .secondaryLabelColor
        themePopup.target = self
        themePopup.action = #selector(themePopupChanged)

        loginCheckbox.target = self
        loginCheckbox.action = #selector(loginCheckboxChanged)
        loginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off

        let themeRow = NSStackView(views: [themeLabel, themePopup, NSView(), loginCheckbox])
        themeRow.orientation = .horizontal
        themeRow.spacing = 8
        themeRow.translatesAutoresizingMaskIntoConstraints = false

        modeStack.addArrangedSubview(modeSegment)
        modeStack.addArrangedSubview(modeDescLabel)
        modeStack.addArrangedSubview(curveView)
        modeStack.addArrangedSubview(curveTuneRow)
        modeStack.addArrangedSubview(themeRow)
        attach(modeStack, inside: modeBox)
        root.addArrangedSubview(modeBox)
        modeBox.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        modeSegment.widthAnchor.constraint(equalTo: modeStack.widthAnchor).isActive = true
        curveView.widthAnchor.constraint(equalTo: modeStack.widthAnchor).isActive = true
        curveView.heightAnchor.constraint(equalToConstant: 110).isActive = true
        curveTuneRow.widthAnchor.constraint(equalTo: modeStack.widthAnchor).isActive = true
        themeRow.widthAnchor.constraint(equalTo: modeStack.widthAnchor).isActive = true

        // 3. Fans + Manual RPM Slider Card
        configureCard(fanBox)
        let fanStack = NSStackView()
        fanStack.orientation = .vertical
        fanStack.alignment = .leading
        fanStack.spacing = 6
        fanStack.translatesAutoresizingMaskIntoConstraints = false

        for (lbl, bar) in [(fan0Label, fan0Bar), (fan1Label, fan1Bar)] {
            lbl.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
            bar.translatesAutoresizingMaskIntoConstraints = false
            fanStack.addArrangedSubview(lbl)
            fanStack.addArrangedSubview(bar)
            bar.widthAnchor.constraint(equalTo: fanStack.widthAnchor).isActive = true
            bar.heightAnchor.constraint(equalToConstant: 10).isActive = true
        }

        manualSliderLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        manualSliderLabel.textColor = .secondaryLabelColor
        manualSlider.isContinuous = true
        manualSlider.target = self
        manualSlider.action = #selector(manualSliderChanged)
        manualSlider.translatesAutoresizingMaskIntoConstraints = false
        let sliderRow = NSStackView(views: [manualSliderLabel, manualSlider])
        sliderRow.orientation = .horizontal
        sliderRow.spacing = 10
        sliderRow.translatesAutoresizingMaskIntoConstraints = false
        fanStack.addArrangedSubview(sliderRow)
        sliderRow.widthAnchor.constraint(equalTo: fanStack.widthAnchor).isActive = true

        attach(fanStack, inside: fanBox)
        root.addArrangedSubview(fanBox)
        fanBox.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true

        // 4. 4x2 Colored Sensor Tiles Card (8 real sensors incl. SSD & Heatsink)
        configureCard(sensorBox)
        let grid = NSGridView(views: [
            [cpuTile, peciTile, gpuTile, ssdTile],
            [pchTile, heatsinkTile, battTile, palmTile]
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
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
        modeBox.title = L10n.t("Thermal Mode, Live Curve & Appearance", "温控模式、实时曲线与外观")
        fanBox.title = L10n.t("Fan Speeds & Manual RPM", "风扇转速与手动定速")
        sensorBox.title = L10n.t("Live Thermal Sensors", "实时温度传感器")

        modeSegment.setLabel(L10n.t("Balanced", "均衡"), forSegment: 0)
        modeSegment.setLabel(L10n.t("Silent", "静音"), forSegment: 1)
        modeSegment.setLabel(L10n.t("Performance", "性能强冷"), forSegment: 2)
        modeSegment.setLabel(L10n.t("Manual", "手动定速"), forSegment: 3)
        modeSegment.setLabel(L10n.t("Full Blast", "全速"), forSegment: 4)
        modeSegment.setLabel(L10n.t("Auto", "原厂自动"), forSegment: 5)

        themeLabel.stringValue = L10n.t("Menu Bar Color:", "状态栏配色:")
        loginCheckbox.title = L10n.t("Launch at Login", "开机自启菜单栏")
        resetCurveBtn.title = L10n.t("Reset Curve", "恢复默认曲线")
        themePopup.removeAllItems()
        for t in ColorTheme.allCases {
            themePopup.addItem(withTitle: t.label)
            themePopup.lastItem?.representedObject = t.rawValue
        }
        selectThemeInPopup(currentTheme)

        cpuTile.setTitle(L10n.t("CPU (Avg/Max)", "CPU (均/高)"))
        peciTile.setTitle("CPU PECI")
        gpuTile.setTitle(L10n.t("Intel iGPU", "Intel 核显"))
        ssdTile.setTitle(L10n.t("SSD Flash", "SSD 固态硬盘"))
        pchTile.setTitle(L10n.t("PCH Chipset", "PCH 主板芯片"))
        heatsinkTile.setTitle(L10n.t("Heatsink", "散热片"))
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
        case "manual":
            return L10n.t(
                "Manual: Holds fans at your chosen RPM below (emergency full-speed protection at ≥92°C still active).",
                "手动定速：将风扇平滑固定在下方滑块设定的转速（≥92°C 高温保护依然生效）"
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

    func syncLoginCheckbox() {
        loginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off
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
                "Power: \(powerStr)  ·  Effective: \(TempUnit.fmt(d.ema_temp)) (Driver: \(d.driver))  ·  Duty: \(dutyStr)",
                "电源: \(powerStr)  ·  有效温度: \(TempUnit.fmt(d.ema_temp))（主导: \(d.driver)）  ·  目标占空比: \(dutyStr)"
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

        currentMode = snap.activeMode
        if let idx = modeKeys.firstIndex(of: snap.activeMode) {
            modeSegment.selectedSegment = idx
        }
        modeDescLabel.stringValue = modeDescription(for: snap.activeMode)

        // Update live thermal curve chart & curve tuner controls
        curveView.mode = snap.activeMode
        curveView.accentColor = ThemeColors.colorForMode(snap.activeMode)
        if let c = snap.curves[snap.activeMode] {
            curveView.curvePoints = c
        } else if let c = snap.curves["balanced"] {
            curveView.curvePoints = c
        }
        curveView.liveTemp = snap.daemon?.ema_temp ?? snap.cpuAvg
        curveView.liveDuty = snap.daemon?.duty_pct ?? (snap.hw?.fans.first?.percent ?? 0)
        curveView.needsDisplay = true

        let editableCurve = ["balanced", "silent", "performance"].contains(snap.activeMode)
        let startT = curveView.curvePoints.first?[0] ?? 55.0
        let maxT = curveView.curvePoints.last?[0] ?? 88.0
        startTempStepper.doubleValue = startT
        maxTempStepper.doubleValue = maxT
        startTempStepper.isEnabled = editableCurve
        maxTempStepper.isEnabled = editableCurve
        resetCurveBtn.isEnabled = editableCurve
        startTempLabel.stringValue = L10n.t("Start: \(TempUnit.fmt(startT, decimals: 0))", "起转: \(TempUnit.fmt(startT, decimals: 0))")
        maxTempLabel.stringValue = L10n.t("Full: \(TempUnit.fmt(maxT, decimals: 0))", "满速: \(TempUnit.fmt(maxT, decimals: 0))")

        if let fans = snap.hw?.fans {
            if fans.count > 0 {
                let f = fans[0]
                let prefix = fans.count == 1
                    ? L10n.t("Fan", "风扇")
                    : L10n.t("Left Fan", "左风扇")
                fan0Label.stringValue = L10n.t(
                    String(format: "%@ (%@): %.0f RPM  (Target %.0f · %.0f%%)", prefix, f.name, f.actual, f.target, f.percent),
                    String(format: "%@ (%@): %.0f RPM  （目标 %.0f · %.0f%%）", prefix, f.name, f.actual, f.target, f.percent)
                )
                fan0Bar.percent = f.percent
                manualSlider.minValue = f.min
                manualSlider.maxValue = f.max
            }
            let hasSecondFan = fans.count > 1
            fan1Label.isHidden = !hasSecondFan
            fan1Bar.isHidden = !hasSecondFan
            if hasSecondFan {
                let f = fans[1]
                fan1Label.stringValue = L10n.t(
                    String(format: "Right Fan (%@): %.0f RPM  (Target %.0f · %.0f%%)", f.name, f.actual, f.target, f.percent),
                    String(format: "右风扇 (%@): %.0f RPM  （目标 %.0f · %.0f%%）", f.name, f.actual, f.target, f.percent)
                )
                fan1Bar.percent = f.percent
            }
        }

        if !isDraggingSlider {
            manualSlider.doubleValue = snap.manualRpm
            manualSliderLabel.stringValue = L10n.t(
                String(format: "Manual RPM: %.0f", snap.manualRpm),
                String(format: "手动定速: %.0f RPM", snap.manualRpm)
            )
        }

        cpuTile.update(
            text: "\(TempUnit.fmtShort(snap.cpuAvg)) / \(TempUnit.fmt(snap.cpuMax, decimals: 0))",
            color: ThemeColors.colorForCPUTemp(snap.cpuMax)
        )
        peciTile.update(
            text: TempUnit.fmt(snap.peci),
            color: ThemeColors.colorForCPUTemp(snap.peci)
        )
        gpuTile.update(
            text: TempUnit.fmt(snap.gpu),
            color: ThemeColors.colorForCPUTemp(snap.gpu)
        )
        ssdTile.update(
            text: snap.ssd > 0 ? TempUnit.fmt(snap.ssd) : "--",
            color: ThemeColors.colorForAuxTemp(snap.ssd, warmAt: 52, hotAt: 62)
        )
        pchTile.update(
            text: TempUnit.fmt(snap.pch),
            color: ThemeColors.colorForAuxTemp(snap.pch, warmAt: 62, hotAt: 75)
        )
        heatsinkTile.update(
            text: TempUnit.fmt(snap.heatsink),
            color: ThemeColors.colorForAuxTemp(snap.heatsink, warmAt: 50, hotAt: 65)
        )
        battTile.update(
            text: TempUnit.fmt(snap.battery),
            color: ThemeColors.colorForAuxTemp(snap.battery, warmAt: 35, hotAt: 40)
        )
        palmTile.update(
            text: TempUnit.fmt(snap.palm),
            color: ThemeColors.colorForAuxTemp(snap.palm, warmAt: 34, hotAt: 38)
        )
    }

    @objc private func modeSegmentChanged() {
        let idx = modeSegment.selectedSegment
        guard idx >= 0 && idx < modeKeys.count else { return }
        let mode = modeKeys[idx]
        if mode == "manual" {
            onModeChanged(mode, Int(manualSlider.doubleValue.rounded()))
        } else {
            onModeChanged(mode, nil)
        }
    }

    @objc private func manualSliderChanged() {
        let rpm = Int((manualSlider.doubleValue / 50.0).rounded() * 50.0)
        manualSliderLabel.stringValue = L10n.t(
            "Manual RPM: \(rpm)",
            "手动定速: \(rpm) RPM"
        )
        let event = NSApp.currentEvent
        if event?.type == .leftMouseUp || event?.type == .keyUp {
            isDraggingSlider = false
            onModeChanged("manual", rpm)
        } else {
            isDraggingSlider = true
        }
    }

    @objc private func curveStepperChanged() {
        var startT = startTempStepper.doubleValue
        var maxT = maxTempStepper.doubleValue
        if maxT < startT + 10 {
            maxT = min(98, startT + 10)
            startT = max(40, maxT - 10)
            startTempStepper.doubleValue = startT
            maxTempStepper.doubleValue = maxT
        }
        onCurveChanged(currentMode, startT, maxT)
    }

    @objc private func clickedResetCurve() {
        onCurveReset(currentMode)
    }

    @objc private func themePopupChanged() {
        guard let raw = themePopup.selectedItem?.representedObject as? String,
              let theme = ColorTheme(rawValue: raw) else { return }
        currentTheme = theme
        onThemeChanged(theme)
    }

    @objc private func loginCheckboxChanged() {
        onLoginToggle(loginCheckbox.state == .on)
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

    private var displayStyle: MenuBarDisplayStyle = .twoLine
    private var menuBarSensor: MenuBarSensor = .cpuAvg
    private var colorTheme: ColorTheme = .thermalAuto

    private let defaultsStyleKey = "SmartFanMenuBarDisplayStyle"
    private let defaultsSensorKey = "SmartFanMenuBarSensor"
    private let defaultsThemeKey = "SmartFanColorTheme"
    private let defaultsLangKey = "SmartFanLanguage"
    private let defaultsUnitKey = "SmartFanTempUnit"
    private let statusAutosaveName = "SmartFanStatusItem"

    private let statusHeaderItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let detailHeaderItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let quickInstallItem = NSMenuItem(title: "", action: #selector(installDaemon), keyEquivalent: "")

    private var modeItems: [String: NSMenuItem] = [:]
    private let fan0Item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let fan1Item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let cpuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let auxSensorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let loginMenuItem = NSMenuItem(title: "", action: #selector(toggleLaunchAtLoginMenu), keyEquivalent: "")

    private var styleItems: [MenuBarDisplayStyle: NSMenuItem] = [:]
    private var sensorItems: [MenuBarSensor: NSMenuItem] = [:]
    private var themeItems: [ColorTheme: NSMenuItem] = [:]
    private var langItems: [AppLanguage: NSMenuItem] = [:]
    private var unitItems: [TempUnit: NSMenuItem] = [:]
    private var latestSnapshot: Snapshot?
    private let showWindowNotification = Notification.Name("com.local.smartfan.showWindow")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let myPid = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.local.smartfan.app")
            .filter { $0.processIdentifier != myPid }
        if !running.isEmpty && !CommandLine.arguments.contains(where: { $0.hasPrefix("--capture-screenshots=") }) {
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

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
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
        if let savedSensor = UserDefaults.standard.string(forKey: defaultsSensorKey),
           let parsedSensor = MenuBarSensor(rawValue: savedSensor) {
            menuBarSensor = parsedSensor
        }
        if let savedTheme = UserDefaults.standard.string(forKey: defaultsThemeKey),
           let parsedTheme = ColorTheme(rawValue: savedTheme) {
            colorTheme = parsedTheme
        }
        if let savedUnit = UserDefaults.standard.string(forKey: defaultsUnitKey),
           let parsedUnit = TempUnit(rawValue: savedUnit) {
            TempUnit.current = parsedUnit
        }

        let posKey = "NSStatusItem Preferred Position \(statusAutosaveName)"
        if UserDefaults.standard.object(forKey: posKey) == nil {
            UserDefaults.standard.set(120.0, forKey: posKey)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = statusAutosaveName
        statusItem.isVisible = true
        updateStatusBarAppearance(temp: 48, rpm: 2160)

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

    @objc private func handleSystemWake() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.refreshNow()
        }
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
        menu?.removeAllItems()
        if menu == nil {
            menu = NSMenu()
            menu.autoenablesItems = false
        }
        modeItems.removeAll()
        styleItems.removeAll()
        sensorItems.removeAll()
        themeItems.removeAll()
        langItems.removeAll()
        unitItems.removeAll()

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
            ("manual", L10n.t("🩷 Manual RPM", "🩷 手动定速 (Manual)")),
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
        for st in MenuBarDisplayStyle.allCases {
            let mi = NSMenuItem(title: st.label, action: #selector(selectDisplayStyle(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = st.rawValue
            styleItems[st] = mi
            styleSub.addItem(mi)
        }
        styleMenuItem.submenu = styleSub
        menu.addItem(styleMenuItem)
        updateStyleCheckmarks()

        // Sensor submenu
        let sensorMenuItem = NSMenuItem(title: L10n.t("Menu Bar Sensor", "状态栏传感器"), action: nil, keyEquivalent: "")
        let sensorSub = NSMenu()
        for s in MenuBarSensor.allCases {
            let mi = NSMenuItem(title: s.label, action: #selector(selectMenuBarSensor(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = s.rawValue
            sensorItems[s] = mi
            sensorSub.addItem(mi)
        }
        sensorMenuItem.submenu = sensorSub
        menu.addItem(sensorMenuItem)
        updateSensorCheckmarks()

        // Temperature Unit submenu
        let unitMenuItem = NSMenuItem(title: L10n.t("Temperature Unit", "温度单位"), action: nil, keyEquivalent: "")
        let unitSub = NSMenu()
        let units: [(TempUnit, String)] = [
            (.celsius, L10n.t("Celsius (°C)", "摄氏度 (°C)")),
            (.fahrenheit, L10n.t("Fahrenheit (°F)", "华氏度 (°F)"))
        ]
        for (u, title) in units {
            let mi = NSMenuItem(title: title, action: #selector(selectTempUnit(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = u.rawValue
            unitItems[u] = mi
            unitSub.addItem(mi)
        }
        unitMenuItem.submenu = unitSub
        menu.addItem(unitMenuItem)
        updateUnitCheckmarks()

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

        loginMenuItem.title = L10n.t("Launch at Login", "开机自启菜单栏")
        loginMenuItem.target = self
        loginMenuItem.state = LaunchAtLoginManager.isEnabled ? .on : .off
        menu.addItem(loginMenuItem)

        let editCfg = NSMenuItem(title: L10n.t("Edit Config (config.json)", "编辑配置文件 (config.json)"), action: #selector(openConfig), keyEquivalent: ",")
        editCfg.target = self
        menu.addItem(editCfg)

        let openLog = NSMenuItem(title: L10n.t("View Daemon Log", "查看守护进程日志"), action: #selector(openLogFile), keyEquivalent: "")
        openLog.target = self
        menu.addItem(openLog)

        let checkUpd = NSMenuItem(title: L10n.t("Check for Updates...", "检查更新..."), action: #selector(checkForUpdates), keyEquivalent: "")
        checkUpd.target = self
        menu.addItem(checkUpd)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: L10n.t("Quit SmartFan Menu Bar", "退出 SmartFan 菜单栏"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func makeTwoLineStatusImage(temp: Double, rpm: Double, color: NSColor?) -> NSImage {
        let size = NSSize(width: 48, height: 22)
        let img = NSImage(size: size, flipped: false) { rect in
            let textColor = color ?? NSColor.labelColor
            let rpmColor = (color ?? NSColor.labelColor).withAlphaComponent(0.82)

            if let baseSym = NSImage(systemSymbolName: "wind", accessibilityDescription: nil) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [textColor]))
                let sym = baseSym.withSymbolConfiguration(cfg) ?? baseSym
                sym.draw(in: NSRect(x: 1, y: 4, width: 15, height: 14))
            }

            let tempStr = TempUnit.fmtShort(temp)
            let rpmStr = rpm >= 1000 ? String(format: "%.1fk", rpm / 1000.0) : String(format: "%.0f", rpm)

            let topAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: textColor
            ]
            let botAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium),
                .foregroundColor: rpmColor
            ]

            tempStr.draw(at: NSPoint(x: 19, y: 10.5), withAttributes: topAttrs)
            rpmStr.draw(at: NSPoint(x: 19, y: 1.0), withAttributes: botAttrs)
            return true
        }
        img.isTemplate = (color == nil)
        return img
    }

    private func updateStatusBarAppearance(temp: Double, rpm: Double) {
        guard let btn = statusItem.button else { return }

        let color = colorTheme.menuBarColor(forTemp: temp)
        if displayStyle == .twoLine {
            btn.attributedTitle = NSAttributedString(string: "")
            btn.image = makeTwoLineStatusImage(temp: temp, rpm: rpm, color: color)
            btn.imagePosition = .imageOnly
            return
        }

        let tempStr = TempUnit.fmtShort(temp)
        let rpmStr = String(format: "%.0f", rpm)
        let text: String
        switch displayStyle {
        case .tempAndRpm: text = " \(tempStr) \(rpmStr)"
        case .tempOnly: text = " \(tempStr)"
        case .rpmOnly: text = " \(rpmStr)"
        case .twoLine: text = ""
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        if let c = color {
            if let baseImg = NSImage(systemSymbolName: "wind", accessibilityDescription: "SmartFan") {
                let cfg = NSImage.SymbolConfiguration(paletteColors: [c])
                let coloredImg = baseImg.withSymbolConfiguration(cfg) ?? baseImg
                coloredImg.isTemplate = false
                btn.image = coloredImg
                btn.imagePosition = .imageLeading
            }
            btn.attributedTitle = NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: c]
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
        let barTemp = snapshot.value(for: menuBarSensor)
        updateStatusBarAppearance(temp: barTemp, rpm: rpmVal)

        if snapshot.daemonRunning, let d = snapshot.daemon {
            statusHeaderItem.title = d.emergency
                ? L10n.t("🔴 Thermal Override: Full Speed", "🔴 高温保护：全速散热中")
                : L10n.t("🟢 SmartFan Active", "🟢 智能温控运行中")
            let pwr = d.power_source == "ac" ? L10n.t("AC", "插电") : L10n.t("Battery", "电池")
            let duty = d.duty_pct.map { String(format: "%.0f%%", $0) } ?? L10n.t("Auto", "系统自动")
            detailHeaderItem.title = L10n.t(
                "   \(pwr) · Driver: \(d.driver) \(TempUnit.fmt(d.ema_temp)) · Duty \(duty)",
                "   \(pwr) · 主导: \(d.driver) \(TempUnit.fmt(d.ema_temp)) · 占空比 \(duty)"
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
                let prefix = fans.count == 1
                    ? L10n.t("Fan", "风扇")
                    : L10n.t("Left Fan", "左风扇")
                fan0Item.title = String(format: "   %@: %.0f RPM (%.0f%%)", prefix, f.actual, f.percent)
            }
            let hasSecondFan = fans.count > 1
            fan1Item.isHidden = !hasSecondFan
            if hasSecondFan {
                let f = fans[1]
                fan1Item.title = L10n.t(
                    String(format: "   Right Fan: %.0f RPM (%.0f%%)", f.actual, f.percent),
                    String(format: "   右风扇: %.0f RPM (%.0f%%)", f.actual, f.percent)
                )
            }
        }
        cpuItem.title = L10n.t(
            "   CPU: Avg \(TempUnit.fmt(snapshot.cpuAvg)) / Max \(TempUnit.fmt(snapshot.cpuMax, decimals: 0)) · PECI \(TempUnit.fmt(snapshot.peci)) · SSD \(TempUnit.fmt(snapshot.ssd, decimals: 0))",
            "   CPU: 均值 \(TempUnit.fmt(snapshot.cpuAvg)) / 最高 \(TempUnit.fmt(snapshot.cpuMax, decimals: 0)) · PECI \(TempUnit.fmt(snapshot.peci)) · SSD \(TempUnit.fmt(snapshot.ssd, decimals: 0))"
        )
        auxSensorItem.title = L10n.t(
            "   iGPU \(TempUnit.fmt(snapshot.gpu, decimals: 0)) · PCH \(TempUnit.fmt(snapshot.pch, decimals: 0)) · Batt \(TempUnit.fmt(snapshot.battery)) · Palm \(TempUnit.fmt(snapshot.palm))",
            "   核显 \(TempUnit.fmt(snapshot.gpu, decimals: 0)) · PCH \(TempUnit.fmt(snapshot.pch, decimals: 0)) · 电池 \(TempUnit.fmt(snapshot.battery)) · 掌托 \(TempUnit.fmt(snapshot.palm))"
        )

        if let wc = windowController, wc.window?.isVisible == true {
            wc.update(with: snapshot)
        }
    }

    private func switchMode(to mode: String, manualRpm: Int? = nil) {
        if backend.setMode(mode, manualRpm: manualRpm) {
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

    private func setLaunchAtLogin(_ enabled: Bool) {
        _ = LaunchAtLoginManager.setEnabled(enabled)
        loginMenuItem.state = LaunchAtLoginManager.isEnabled ? .on : .off
        windowController?.syncLoginCheckbox()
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

    @objc private func selectMenuBarSensor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let sensor = MenuBarSensor(rawValue: raw) else { return }
        menuBarSensor = sensor
        UserDefaults.standard.set(raw, forKey: defaultsSensorKey)
        updateSensorCheckmarks()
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

    @objc private func selectTempUnit(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let unit = TempUnit(rawValue: raw) else { return }
        TempUnit.current = unit
        UserDefaults.standard.set(raw, forKey: defaultsUnitKey)
        updateUnitCheckmarks()
        if let snap = latestSnapshot {
            apply(snapshot: snap)
        }
    }

    @objc private func toggleLaunchAtLoginMenu() {
        setLaunchAtLogin(!LaunchAtLoginManager.isEnabled)
    }

    private func updateUnitCheckmarks() {
        for (u, item) in unitItems { item.state = (u == TempUnit.current) ? .on : .off }
    }

    private func updateStyleCheckmarks() {
        for (st, item) in styleItems { item.state = (st == displayStyle) ? .on : .off }
    }

    private func updateSensorCheckmarks() {
        for (s, item) in sensorItems { item.state = (s == menuBarSensor) ? .on : .off }
    }

    private func updateThemeCheckmarks() {
        for (t, item) in themeItems { item.state = (t == colorTheme) ? .on : .off }
    }

    private func updateLangCheckmarks() {
        for (lg, item) in langItems { item.state = (lg == L10n.current) ? .on : .off }
    }

    @objc private func openControlPanel() {
        if windowController == nil {
            windowController = ControlWindowController(
                backend: backend,
                currentTheme: colorTheme,
                onModeChanged: { [weak self] mode, rpm in self?.switchMode(to: mode, manualRpm: rpm) },
                onCurveChanged: { [weak self] mode, startT, maxT in
                    if self?.backend.updateProfileCurve(mode: mode, startTemp: startT, maxTemp: maxT) == true {
                        self?.refreshNow()
                    }
                },
                onCurveReset: { [weak self] mode in
                    if self?.backend.resetProfileCurve(mode: mode) == true {
                        self?.refreshNow()
                    }
                },
                onThemeChanged: { [weak self] theme in self?.applyTheme(theme) },
                onLoginToggle: { [weak self] on in self?.setLaunchAtLogin(on) },
                onInstallAction: { [weak self] in self?.installDaemon() },
                onUninstallAction: { [weak self] in self?.uninstallDaemon() }
            )
        }
        windowController?.selectThemeInPopup(colorTheme)
        windowController?.syncLoginCheckbox()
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

    @objc private func checkForUpdates() {
        let currentVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.0"
        guard let url = URL(string: "https://api.github.com/repos/0x01111/SmartFan/releases/latest") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue("SmartFan/\(currentVer)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, _, err in
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                guard err == nil,
                      let data = data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = obj["tag_name"] as? String else {
                    alert.alertStyle = .warning
                    alert.messageText = L10n.t("Update Check Failed", "检查更新失败")
                    alert.informativeText = L10n.t("Could not reach GitHub Releases. Please check your network.", "无法连接到 GitHub Releases，请检查网络连接。")
                    alert.runModal()
                    return
                }
                let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                let htmlUrl = obj["html_url"] as? String ?? "https://github.com/0x01111/SmartFan/releases"
                if latest.compare(currentVer, options: .numeric) == .orderedDescending {
                    alert.alertStyle = .informational
                    alert.messageText = L10n.t("New Version Available: \(tag)", "发现新版本：\(tag)")
                    alert.informativeText = L10n.t("Current version: v\(currentVer). Open GitHub Releases to download the latest DMG installer?", "当前版本：v\(currentVer)。是否前往 GitHub Releases 下载新版安装包？")
                    alert.addButton(withTitle: L10n.t("Download", "前往下载"))
                    alert.addButton(withTitle: L10n.t("Later", "稍后"))
                    if alert.runModal() == .alertFirstButtonReturn, let releaseUrl = URL(string: htmlUrl) {
                        NSWorkspace.shared.open(releaseUrl)
                    }
                } else {
                    alert.alertStyle = .informational
                    alert.messageText = L10n.t("SmartFan is Up to Date", "已是最新版本")
                    alert.informativeText = L10n.t("You are running SmartFan v\(currentVer) (latest: \(tag)).", "当前运行的 SmartFan v\(currentVer) 已是最新版本（最新：\(tag)）。")
                    alert.runModal()
                }
            }
        }.resume()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Screenshot Renderer for Documentation

    private func renderViewToPNG(_ view: NSView, path: String) {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }

    private func renderMenuBarShowcase(to path: String) {
        let width: CGFloat = 700
        let height: CGFloat = 86
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0).cgColor
        container.layer?.cornerRadius = 12

        let bar = NSView(frame: NSRect(x: 16, y: 22, width: width - 32, height: 42))
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.22, alpha: 1.0).cgColor
        bar.layer?.cornerRadius = 8
        bar.layer?.borderWidth = 1
        bar.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        container.addSubview(bar)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 20
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor)
        ])

        // Two-line compact samples (cool, normal, warm, hot)
        let twoLineSamples: [(Double, Double, NSColor)] = [
            (46, 2160, ThemeColors.coolCyan),
            (64, 2950, ThemeColors.goodGreen),
            (76, 4400, ThemeColors.warmAmber),
            (87, 6156, ThemeColors.hotRed),
            (52, 2400, NSColor(calibratedRed: 0.75, green: 0.52, blue: 0.99, alpha: 1.0))
        ]
        for (t, r, c) in twoLineSamples {
            let iv = NSImageView(image: makeTwoLineStatusImage(temp: t, rpm: r, color: c))
            stack.addArrangedSubview(iv)
        }

        // Single-line sample
        let singleStack = NSStackView()
        singleStack.orientation = .horizontal
        singleStack.spacing = 4
        singleStack.alignment = .centerY
        if let baseImg = NSImage(systemSymbolName: "wind", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(
                NSImage.SymbolConfiguration(paletteColors: [NSColor.white])
            )
            singleStack.addArrangedSubview(NSImageView(image: baseImg.withSymbolConfiguration(cfg) ?? baseImg))
        }
        let lbl = NSTextField(labelWithString: "48° 2160")
        lbl.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        lbl.textColor = .white
        singleStack.addArrangedSubview(lbl)
        stack.addArrangedSubview(singleStack)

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
                onModeChanged: { _, _ in },
                onCurveChanged: { _, _, _ in },
                onCurveReset: { _ in },
                onThemeChanged: { _ in },
                onLoginToggle: { _ in },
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
}

// MARK: - Main Entry

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
