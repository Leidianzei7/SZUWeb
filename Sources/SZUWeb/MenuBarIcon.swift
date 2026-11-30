import AppKit

/// 菜单栏图标：圆角框里的 “SZUWeb” 字样（模板图，自动适配深浅色菜单栏），
/// 右下角小徽标表示状态，避免与系统 Wi-Fi 图标混淆。
enum MenuBarIcon {
    private static var cache: [Phase: NSImage] = [:]

    private enum Badge { case none, alert, question, pause, cross, dots, lock }

    static func image(for phase: Phase) -> NSImage {
        if let cached = cache[phase] { return cached }
        let (badge, dim): (Badge, Bool) = {
            switch phase {
            case .online, .offCampus: return (.none, false)
            case .starting, .checking: return (.none, true)
            case .authenticating: return (.dots, false)
            case .offline, .blocked: return (.alert, false)
            case .paused: return (.pause, true)
            case .noAccount: return (.question, true)
            case .needsMigration: return (.lock, false)
            case .disconnected, .noCampus: return (.cross, true)
            }
        }()
        let image = draw(badge: badge, dim: dim)
        image.accessibilityDescription = "SZUWeb：\(phase.title)"
        cache[phase] = image
        return image
    }

    private static func draw(badge: Badge, dim: Bool) -> NSImage {
        let frame = CGRect(x: 1.5, y: 2.5, width: 43, height: 13)
        let size = NSSize(width: frame.maxX + (badge == .none ? 1.5 : 8), height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let alpha: CGFloat = dim ? 0.55 : 1

            // 圆角框与字标。
            cg.setStrokeColor(CGColor(gray: 0, alpha: alpha))
            cg.setLineWidth(1.5)
            cg.addPath(CGPath(roundedRect: frame, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil))
            cg.strokePath()

            let font = NSFont.systemFont(ofSize: 9.5, weight: .heavy)
            let text = NSAttributedString(string: "SZUWeb", attributes: [
                .font: font, .foregroundColor: NSColor.black.withAlphaComponent(alpha), .kern: 0.3,
            ])
            let w = text.size().width - 0.3
            let baseline = frame.midY - font.capHeight / 2
            text.draw(at: NSPoint(x: frame.midX - w / 2, y: baseline + font.descender))

            // —— 状态徽标（框右下角）——
            guard badge != .none else { return true }
            let bc = CGPoint(x: frame.maxX + 2.3, y: 4.6)
            cg.setBlendMode(.clear)
            cg.fillEllipse(in: CGRect(x: bc.x - 5.4, y: bc.y - 5.4, width: 10.8, height: 10.8))
            cg.setBlendMode(.normal)
            cg.setFillColor(CGColor(gray: 0, alpha: 1))
            cg.fillEllipse(in: CGRect(x: bc.x - 4.3, y: bc.y - 4.3, width: 8.6, height: 8.6))

            // 徽标内的镂空符号
            cg.setBlendMode(.clear)
            cg.setStrokeColor(CGColor(gray: 0, alpha: 1))
            cg.setFillColor(CGColor(gray: 0, alpha: 1))
            cg.setLineCap(.round)
            switch badge {
            case .alert:
                cg.setLineWidth(1.3)
                cg.move(to: CGPoint(x: bc.x, y: bc.y + 2.2)); cg.addLine(to: CGPoint(x: bc.x, y: bc.y - 0.3))
                cg.strokePath()
                cg.fillEllipse(in: CGRect(x: bc.x - 0.7, y: bc.y - 2.6, width: 1.4, height: 1.4))
            case .pause:
                cg.setLineWidth(1.2)
                for dx: CGFloat in [-1.1, 1.1] {
                    cg.move(to: CGPoint(x: bc.x + dx, y: bc.y + 1.8)); cg.addLine(to: CGPoint(x: bc.x + dx, y: bc.y - 1.8))
                }
                cg.strokePath()
            case .cross:
                cg.setLineWidth(1.2)
                cg.move(to: CGPoint(x: bc.x - 1.6, y: bc.y - 1.6)); cg.addLine(to: CGPoint(x: bc.x + 1.6, y: bc.y + 1.6))
                cg.move(to: CGPoint(x: bc.x - 1.6, y: bc.y + 1.6)); cg.addLine(to: CGPoint(x: bc.x + 1.6, y: bc.y - 1.6))
                cg.strokePath()
            case .dots:
                for dx: CGFloat in [-2.0, 0, 2.0] {
                    cg.fillEllipse(in: CGRect(x: bc.x + dx - 0.75, y: bc.y - 0.75, width: 1.5, height: 1.5))
                }
            case .question:
                let qFont = NSFont.systemFont(ofSize: 7, weight: .heavy)
                let q = NSAttributedString(string: "?", attributes: [.font: qFont, .foregroundColor: NSColor.black])
                let qs = q.size()
                q.draw(at: NSPoint(x: bc.x - qs.width / 2, y: bc.y - qs.height / 2 + 0.2))
            case .lock:
                cg.fill(CGRect(x: bc.x - 1.9, y: bc.y - 2.3, width: 3.8, height: 2.9))
                cg.setLineWidth(1.0)
                cg.addArc(center: CGPoint(x: bc.x, y: bc.y + 0.6), radius: 1.25, startAngle: 0, endAngle: .pi, clockwise: false)
                cg.move(to: CGPoint(x: bc.x - 1.25, y: bc.y + 0.6)); cg.addLine(to: CGPoint(x: bc.x - 1.25, y: bc.y + 0.1))
                cg.move(to: CGPoint(x: bc.x + 1.25, y: bc.y + 0.6)); cg.addLine(to: CGPoint(x: bc.x + 1.25, y: bc.y + 0.1))
                cg.strokePath()
            case .none:
                break
            }
            cg.setBlendMode(.normal)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// 调试用：把所有状态的图标渲染成一张 PNG（深浅两种菜单栏底色）。
    static func renderPreview(to url: URL) {
        let phases: [Phase] = [.online, .checking, .authenticating, .offline, .blocked, .offCampus, .noCampus, .paused, .noAccount, .needsMigration, .disconnected]
        let scale: CGFloat = 4
        let cell = NSSize(width: 66, height: 26)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * CGFloat(phases.count) * scale),
                                   pixelsHigh: Int(cell.height * 2 * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: cell.width * CGFloat(phases.count), height: cell.height * 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (row, dark) in [false, true].enumerated() {
            (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(x: 0, y: CGFloat(row) * cell.height, width: rep.size.width, height: cell.height).fill()
            for (i, phase) in phases.enumerated() {
                let img = image(for: phase)
                let tinted = NSImage(size: img.size, flipped: false) { r in
                    img.draw(in: r)
                    (dark ? NSColor.white : NSColor.black).set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(at: NSPoint(x: CGFloat(i) * cell.width + 7, y: CGFloat(row) * cell.height + 4),
                            from: .zero, operation: .sourceOver, fraction: 1)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
