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
