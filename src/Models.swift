import Cocoa
import Foundation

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
    let warning: String?
    let raw_temp: Double?
    let ema_temp: Double?
    var displayTemp: String { ema_temp.map { TempUnit.fmt($0) } ?? "—" }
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
