import Cocoa
import Foundation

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
        if fm.fileExists(atPath: "/usr/local/share/smartfan/settings") {
            return "/usr/local/share/smartfan/settings/config.json"
        }
        let settings = baseDir + "/settings/config.json"
        if fm.fileExists(atPath: baseDir + "/settings") { return settings }
        return baseDir + "/config.json"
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

    let statePath = "/var/run/smartfan_state.json"
    let logPath = "/var/log/smartfan.log"

    init() {
        let fm = FileManager.default
        self.resourceDir = Bundle.main.resourcePath
        if fm.fileExists(atPath: "/usr/local/share/smartfan/settings") ||
           fm.fileExists(atPath: "/usr/local/share/smartfan/config.json") {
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
        let local = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SmartFan")
        self.baseDir = local.path
        if let resource = Bundle.main.url(forResource: "config.default", withExtension: "json") {
            try? fm.createDirectory(at: local, withIntermediateDirectories: true)
            try? fm.copyItem(at: resource, to: local.appendingPathComponent("config.json"))
        }
    }

    func fetchSnapshot() -> Snapshot {
        let daemon = readDaemonState().flatMap { Date().timeIntervalSince1970 - $0.timestamp < 15 ? $0 : nil }
        let (cfgMode, manualRpm, curves) = readConfigMeta()
        // Zero-fork optimization: reuse live fans & sensors from daemon state when fresh
        if let d = daemon, let dFans = d.fans, let dSensors = d.sensors {
            let flags = dFans.reduce(0) { $0 | ($1.forced ? 1 << $1.id : 0) }
            let hw = SMCStatus(force_bits: flags, fans: dFans, sensors: dSensors)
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
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                if proc.isRunning { proc.terminate() }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return try JSONDecoder().decode(SMCStatus.self, from: data)
        } catch {
            return nil
        }
    }

    private func readDaemonState() -> DaemonState? {
        let url = URL(fileURLWithPath: statePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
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
                if let rawCurve = v["curve"] as? [[NSNumber]], rawCurve.count >= 2,
                   rawCurve.allSatisfy({ $0.count == 2 && (0...130).contains($0[0].doubleValue) &&
                       (0...100).contains($0[1].doubleValue) }) {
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
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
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
