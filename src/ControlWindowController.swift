import Cocoa
import Foundation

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
                "Power: \(powerStr)  ·  Effective: \(d.displayTemp) (Driver: \(d.driver))  ·  Duty: \(dutyStr)",
                "电源: \(powerStr)  ·  有效温度: \(d.displayTemp)（主导: \(d.driver)）  ·  目标占空比: \(dutyStr)"
            )
            if let warning = d.warning {
                statusDot.textColor = ThemeColors.hotRed
                statusLabel.stringValue = "⚠ " + warning
                statusLabel.toolTip = warning
                if d.ema_temp == nil { detailLabel.stringValue = "—" }
            } else {
                statusLabel.toolTip = nil
            }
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

        let fans = snap.hw?.fans ?? []
        if fans.isEmpty {
            fan0Label.stringValue = "—"
            fan0Bar.percent = 0
        } else {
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
