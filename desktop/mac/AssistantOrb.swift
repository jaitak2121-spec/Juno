import AppKit
import QuartzCore

enum AssistantPhase: String, CaseIterable {
    case standby = "Standby"
    case waking = "Waking"
    case listening = "Listening"
    case thinking = "Thinking"
    case speaking = "Speaking"

    var color: NSColor {
        switch self {
        case .standby: return NSColor(srgbRed: 0.67, green: 0.63, blue: 0.95, alpha: 1)
        case .waking: return NSColor(srgbRed: 0.94, green: 0.85, blue: 1, alpha: 1)
        case .listening: return NSColor(srgbRed: 0.52, green: 0.98, blue: 0.84, alpha: 1)
        case .thinking: return NSColor(srgbRed: 0.79, green: 0.67, blue: 1, alpha: 1)
        case .speaking: return NSColor(srgbRed: 0.56, green: 0.83, blue: 1, alpha: 1)
        }
    }

    var symbol: String {
        switch self {
        case .standby, .listening: return "mic"
        case .waking: return "bolt"
        case .thinking: return "ellipsis"
        case .speaking: return "waveform"
        }
    }
}

final class AssistantStage: NSView {
    override func makeBackingLayer() -> CALayer {
        let layer = CAGradientLayer()
        layer.colors = [
            NSColor(srgbRed: 0.14, green: 0.105, blue: 0.19, alpha: 1).cgColor,
            NSColor(srgbRed: 0.033, green: 0.035, blue: 0.055, alpha: 1).cgColor
        ]
        layer.startPoint = CGPoint(x: 0.28, y: 1)
        layer.endPoint = CGPoint(x: 0.72, y: 0)
        layer.cornerRadius = 24
        layer.masksToBounds = true
        layer.borderColor = NSColor(srgbRed: 0.28, green: 0.24, blue: 0.39, alpha: 1).cgColor
        layer.borderWidth = 1
        return layer
    }
}

final class AssistantOrb: NSView {
    private var phase: AssistantPhase = .standby
    private var phaseStart = CACurrentMediaTime()
    private var timer: Timer?
    private var motionObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NSWorkspace.shared.notificationCenter
        if let motionObserver { center.removeObserver(motionObserver) }
        motionObserver = nil
        if window != nil {
            motionObserver = center.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateAnimation() }
            }
        }
        updateAnimation()
    }

    deinit {
        timer?.invalidate()
        if let motionObserver { NSWorkspace.shared.notificationCenter.removeObserver(motionObserver) }
    }

    func setPhase(_ next: AssistantPhase) {
        guard phase != next else { return }
        phase = next
        phaseStart = CACurrentMediaTime()
        updateAnimation()
    }

    private func updateAnimation() {
        timer?.invalidate()
        timer = nil
        needsDisplay = true
        guard window != nil, phase != .standby, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let animation = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.needsDisplay = true }
        }
        animation.tolerance = 0.008
        RunLoop.main.add(animation, forMode: .common)
        timer = animation
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let clock = CGFloat(timer == nil ? 0 : CACurrentMediaTime() - phaseStart)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) * 0.36
        let tint = phase.color
        let compact = min(bounds.width, bounds.height) < 72
        let energy: CGFloat
        switch phase {
        case .standby: energy = 0.02
        case .waking: energy = 0.12
        case .listening: energy = 0.09
        case .thinking: energy = 0.06
        case .speaking: energy = 0.15
        }
        let speed: CGFloat = phase == .thinking ? 1.7 : phase == .speaking ? 2.6 : 1.0
        let space = CGColorSpaceCreateDeviceRGB()
        let glow = [tint.withAlphaComponent(0.22), tint.withAlphaComponent(0.07), tint.withAlphaComponent(0)].map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: glow, locations: [0, 0.52, 1]) {
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                       endCenter: center, endRadius: radius * 1.35, options: [])
        }
        context.setLineCap(.round)
        // Three continuous, phase-shifted ribbons form a soft animated halo.
        for band in 0..<3 {
            let offset = CGFloat(band) * .pi * 2 / 3
            let curve = CGMutablePath()
            for sample in 0...96 {
                let angle = CGFloat(sample) / 96 * 2 * .pi
                let wave = sin(angle * 3 + offset + clock * speed)
                    + 0.35 * sin(angle * 5 - clock * speed * 0.7)
                let distance = radius * (0.78 + CGFloat(band) * 0.09 + wave * energy)
                let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
                if sample == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
            curve.closeSubpath()
            context.addPath(curve)
            context.setStrokeColor(tint.withAlphaComponent([0.25, 0.48, 0.9][band]).cgColor)
            context.setLineWidth(compact ? 0.8 : 1.6)
            context.strokePath()
        }
        let centerRadius = radius * 0.45
        let coreFrame = CGRect(x: center.x - centerRadius, y: center.y - centerRadius,
                               width: centerRadius * 2, height: centerRadius * 2)
        context.setFillColor(NSColor(srgbRed: 0.055, green: 0.05, blue: 0.085, alpha: 0.94).cgColor)
        context.fillEllipse(in: coreFrame)
        context.setStrokeColor(tint.withAlphaComponent(0.55).cgColor)
        context.setLineWidth(compact ? 0.6 : 1.0)
        context.strokeEllipse(in: coreFrame)
        // Signal bars are driven by the assistant phase, not invented microphone levels.
        let barCount = compact ? 3 : 5
        let spacing = centerRadius * 0.27
        for index in 0..<barCount {
            let position = CGFloat(index) - CGFloat(barCount - 1) / 2
            let height = centerRadius * (0.24 + 0.48 * (1 - abs(position) / CGFloat(barCount))
                + energy * sin(clock * speed * 3 + CGFloat(index) * 1.4))
            let x = center.x + position * spacing
            context.setStrokeColor(tint.cgColor)
            context.setLineWidth(max(1, spacing * 0.45))
            context.move(to: CGPoint(x: x, y: center.y - height))
            context.addLine(to: CGPoint(x: x, y: center.y + height))
            context.strokePath()
        }

    }
}

/// Visible feedback for a hands-free session. This panel never takes keyboard focus.
@MainActor
final class AssistantVoiceIndicator {
    private let panel: NSPanel
    private let orb = AssistantOrb()
    private let label = NSTextField(labelWithString: "")

    init() {
        let size = NSSize(width: 156, height: 48)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let surface = AssistantStage(frame: NSRect(origin: .zero, size: size))
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 24
        orb.frame = NSRect(x: 6, y: 2, width: 44, height: 44)
        label.frame = NSRect(x: 53, y: 14, width: 95, height: 20)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityLabel("Jeevan voice status")
        surface.addSubview(orb)
        surface.addSubview(label)
        panel.contentView = surface
    }

    func show(_ phase: AssistantPhase) {
        orb.setPhase(phase)
        label.stringValue = phase.rawValue
        label.textColor = phase.color
        if !panel.isVisible {
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2,
                                         y: area.maxY - panel.frame.height - 12))
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        orb.setPhase(.standby)
        panel.orderOut(nil)
    }

    func snapshot(phase: AssistantPhase, to url: URL) throws {
        orb.setPhase(phase)
        label.stringValue = phase.rawValue
        label.textColor = phase.color
        guard let view = panel.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: url)
        hide()
    }
}
