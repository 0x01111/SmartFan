import Cocoa
import Foundation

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
