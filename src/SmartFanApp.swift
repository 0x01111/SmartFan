import Cocoa
import Foundation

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
        t.tolerance = 0.2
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

    private var refreshing = false

    private func refreshNow() {
        guard !refreshing else { return }
        refreshing = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let snap = self.backend.fetchSnapshot()
            DispatchQueue.main.async {
                self.refreshing = false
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
                "   \(pwr) · Driver: \(d.driver) \(d.displayTemp) · Duty \(duty)",
                "   \(pwr) · 主导: \(d.driver) \(d.displayTemp) · 占空比 \(duty)"
            )
            if let warning = d.warning {
                statusHeaderItem.title = "⚠ " + warning
                if d.ema_temp == nil { detailHeaderItem.title = "—" }
            }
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

        let fans = snapshot.hw?.fans ?? []
        if fans.isEmpty {
            fan0Item.title = "—"
        } else {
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
