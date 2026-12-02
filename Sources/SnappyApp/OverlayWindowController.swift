import AppKit
import CoreGraphics
import SnappyCore

/// Transparent, click-through overlay canvas rendering either:
/// 1) A subtle iPadOS-style target highlight pill around the locked hitbox, and/or
/// 2) A full Debug HUD showing cached hitboxes, pull radii, virtual vs displayed pointer, and latency.
@MainActor
final class OverlayCanvasView: NSView {
    var screenQuartzFrame: CGRect = .zero
    var primaryScreenHeight: CGFloat = 0
    var snapshot: HitboxSnapshot = .empty
    var telemetry: TelemetryFrame?
    var config: SnapConfig = SnapConfig()

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let showDebug = config.showDebugOverlay
        let showHighlight = config.showTargetHighlight

        guard showDebug || showHighlight else { return }

        if showDebug {
            drawDebugHitboxes(ctx: ctx)
        }

        if showHighlight, let tel = telemetry, let active = tel.activeHitbox,
           (tel.phase == .locked || tel.phase == .approaching) {
            drawTargetHighlight(ctx: ctx, hitbox: active, isLocked: tel.phase == .locked)
        }

        if showDebug, let tel = telemetry {
            drawDebugPointers(ctx: ctx, telemetry: tel)
            if screenQuartzFrame.origin == .zero {
                drawDebugHUD(ctx: ctx, telemetry: tel)
            }
        }
    }

    private func quartzRectToLocal(_ rect: CGRect) -> CGRect {
        let cocoaGlobal = ScreenGeometry.quartzRectToCocoa(rect, primaryScreenHeight: primaryScreenHeight)
        let screenCocoa = ScreenGeometry.quartzRectToCocoa(screenQuartzFrame, primaryScreenHeight: primaryScreenHeight)
        return CGRect(
            x: cocoaGlobal.origin.x - screenCocoa.origin.x,
            y: cocoaGlobal.origin.y - screenCocoa.origin.y,
            width: cocoaGlobal.width,
            height: cocoaGlobal.height
        )
    }

    private func quartzPointToLocal(_ point: CGPoint) -> CGPoint {
        let cocoaGlobal = ScreenGeometry.quartzPointToCocoa(point, primaryScreenHeight: primaryScreenHeight)
        let screenCocoa = ScreenGeometry.quartzRectToCocoa(screenQuartzFrame, primaryScreenHeight: primaryScreenHeight)
        return CGPoint(
            x: cocoaGlobal.x - screenCocoa.origin.x,
            y: cocoaGlobal.y - screenCocoa.origin.y
        )
    }

    private func drawTargetHighlight(ctx: CGContext, hitbox: Hitbox, isLocked: Bool) {
        guard screenQuartzFrame.intersects(hitbox.frame) else { return }
        let localRect = quartzRectToLocal(hitbox.frame).insetBy(dx: -2, dy: -2)
        let cornerRadius = min(8.0, min(localRect.width, localRect.height) * 0.3)
        let path = CGPath(
            roundedRect: localRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )

        ctx.saveGState()
        if isLocked {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor)
            ctx.setLineWidth(1.5)
        } else {
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.06).cgColor)
            ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.30).cgColor)
            ctx.setLineWidth(1.0)
        }
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }

    private func drawDebugHitboxes(ctx: CGContext) {
        let activeID = telemetry?.activeHitbox?.id
        ctx.saveGState()
        for box in snapshot.grid.hitboxes {
            guard screenQuartzFrame.intersects(box.frame) else { continue }
            let local = quartzRectToLocal(box.frame)
            let pullR = CGFloat(PullFieldMath.pullRadius(for: box.frame, config: config))
            let pullRect = local.insetBy(dx: -pullR, dy: -pullR)

            // Faint blue pull-field boundary
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(0.75)
            let pullPath = CGPath(
                roundedRect: pullRect,
                cornerWidth: min(pullR, 18),
                cornerHeight: min(pullR, 18),
                transform: nil
            )
            ctx.addPath(pullPath)
            ctx.strokePath()

            // Hitbox outline (yellow if active, green otherwise)
            if box.id == activeID {
                ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.95).cgColor)
                ctx.setLineWidth(2.0)
            } else {
                ctx.setStrokeColor(NSColor.systemGreen.withAlphaComponent(0.65).cgColor)
                ctx.setLineWidth(1.0)
            }
            ctx.stroke(local)
        }
        ctx.restoreGState()
    }

    private func drawDebugPointers(ctx: CGContext, telemetry: TelemetryFrame) {
        ctx.saveGState()
        if screenQuartzFrame.contains(telemetry.virtualPosition) {
            let vp = quartzPointToLocal(telemetry.virtualPosition)
            ctx.setFillColor(NSColor.systemRed.withAlphaComponent(0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: vp.x - 4, y: vp.y - 4, width: 8, height: 8))
        }
        if screenQuartzFrame.contains(telemetry.displayedPosition) {
            let dp = quartzPointToLocal(telemetry.displayedPosition)
            ctx.setFillColor(NSColor.systemCyan.withAlphaComponent(0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: dp.x - 3.5, y: dp.y - 3.5, width: 7, height: 7))
        }
        ctx.restoreGState()
    }

    private func drawDebugHUD(ctx: CGContext, telemetry: TelemetryFrame) {
        let appLabel = snapshot.appName ?? snapshot.appBundleID ?? "None"
        let targetLabel = telemetry.activeHitbox?.title ?? telemetry.activeHitbox?.role ?? "-"
        let suspendText = telemetry.suspensionReason.map { " (\($0.rawValue))" } ?? ""
        let text = """
        Snappy Debug HUD
        State: \(telemetry.phase.rawValue)\(suspendText)
        App: \(appLabel) (\(snapshot.count) hitboxes)
        Target: \(targetLabel)
        Speed: \(Int(telemetry.speed)) pt/s | Tap: \(Int(telemetry.callbackLatencyMicroseconds)) µs | Scan: \(String(format: "%.1f", snapshot.scanDurationMs)) ms
        """

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let textSize = attrStr.size()
        let padding: CGFloat = 10
        let boxRect = CGRect(
            x: bounds.maxX - textSize.width - padding * 2 - 16,
            y: bounds.maxY - textSize.height - padding * 2 - 64,
            width: textSize.width + padding * 2,
            height: textSize.height + padding * 2
        )

        ctx.saveGState()
        let bgPath = CGPath(roundedRect: boxRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.addPath(bgPath)
        ctx.fillPath()
        ctx.restoreGState()

        attrStr.draw(at: CGPoint(x: boxRect.minX + padding, y: boxRect.minY + padding))
    }
}

/// Manages one click-through overlay `NSPanel` per active display.
@MainActor
final class OverlayWindowController {
    private var panels: [NSPanel] = []
    private var canvasViews: [OverlayCanvasView] = []
    private var latestSnapshot: HitboxSnapshot = .empty
    private var latestTelemetry: TelemetryFrame?
    private var latestConfig: SnapConfig = SnapConfig()

    init() {
        rebuildPanels()
    }

    func rebuildPanels() {
        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
        canvasViews.removeAll()

        let primaryHeight = ScreenGeometry.primaryDisplayHeight()
        for screen in NSScreen.screens {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.isReleasedWhenClosed = false

            let canvas = OverlayCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size))
            canvas.autoresizingMask = [.width, .height]
            canvas.primaryScreenHeight = primaryHeight
            canvas.screenQuartzFrame = ScreenGeometry.cocoaRectToQuartz(
                screen.frame,
                primaryScreenHeight: primaryHeight
            )
            canvas.snapshot = latestSnapshot
            canvas.telemetry = latestTelemetry
            canvas.config = latestConfig

            panel.contentView = canvas
            panels.append(panel)
            canvasViews.append(canvas)
        }
        updateVisibility()
    }

    func update(config: SnapConfig) {
        latestConfig = config
        for canvas in canvasViews {
            canvas.config = config
            canvas.needsDisplay = true
        }
        updateVisibility()
    }

    func update(snapshot: HitboxSnapshot) {
        latestSnapshot = snapshot
        for canvas in canvasViews {
            canvas.snapshot = snapshot
            if latestConfig.showDebugOverlay || latestConfig.showTargetHighlight {
                canvas.needsDisplay = true
            }
        }
    }

    func update(telemetry: TelemetryFrame) {
        latestTelemetry = telemetry
        guard latestConfig.showDebugOverlay || latestConfig.showTargetHighlight else { return }
        for canvas in canvasViews {
            canvas.telemetry = telemetry
            canvas.needsDisplay = true
        }
    }

    private func updateVisibility() {
        let shouldShow = latestConfig.enabled && (latestConfig.showDebugOverlay || latestConfig.showTargetHighlight)
        for panel in panels {
            if shouldShow {
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
    }
}
