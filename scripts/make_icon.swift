// swift scripts/make_icon.swift <输出目录.iconset> [预览.png] [Windows/Linux 图标目录]
// 白色圆角底板，单行字标 “SZUWeb”，下方一条细分隔线。
import AppKit

let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let previewPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
try? FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)

let ink = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)
let gray = NSColor(srgbRed: 0.45, green: 0.45, blue: 0.49, alpha: 1)

/// 连续曲率圆角矩形（超椭圆，接近 macOS 图标外形）。
func squircle(_ rect: NSRect, exponent n: CGFloat = 5) -> NSBezierPath {
    let path = NSBezierPath()
    let a = rect.width / 2, b = rect.height / 2
    for i in 0...720 {
        let t = CGFloat(i) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let p = NSPoint(x: rect.midX + a * (c >= 0 ? 1 : -1) * pow(abs(c), 2 / n),
                        y: rect.midY + b * (s >= 0 ? 1 : -1) * pow(abs(s), 2 / n))
        i == 0 ? path.move(to: p) : path.line(to: p)
    }
    path.close()
    return path
}

func render(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    let s = size / 1024

    // macOS 图标网格：824×824，四周留白 100
    let rect = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = squircle(rect)

    // 底板与投影
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
    shadow.shadowBlurRadius = 26 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    NSColor.white.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [.white, NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1)])!.draw(in: rect, angle: -90)

    // SZU 用粗黑，Web 用细灰，以大写字母高度垂直居中。
    let u = rect.width / 100
    let fontSize = 21 * u
    let bold = NSFont.systemFont(ofSize: fontSize, weight: .bold)
    let light = NSFont.systemFont(ofSize: fontSize, weight: .light)
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let text = NSMutableAttributedString(string: "SZU", attributes: [.font: bold, .foregroundColor: ink, .kern: 0.4 * u])
    text.append(NSAttributedString(string: "Web", attributes: [.font: light, .foregroundColor: gray, .kern: 0.4 * u]))
    text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
    let baseline = rect.minY + 52 * u - bold.capHeight / 2
    text.draw(in: NSRect(x: rect.minX, y: baseline + bold.descender, width: rect.width, height: text.size().height))

    // 细分隔线
    let line = NSBezierPath()
    line.move(to: NSPoint(x: rect.midX - 15 * u, y: rect.minY + 33 * u))
    line.line(to: NSPoint(x: rect.midX + 15 * u, y: rect.minY + 33 * u))
    line.lineWidth = max(1.9 * u, 1)
    line.lineCapStyle = .round
    gray.withAlphaComponent(0.6).setStroke()
    line.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // 内描边
    let rim = squircle(rect.insetBy(dx: 1 * s, dy: 1 * s))
    rim.lineWidth = max(2 * s, 0.5)
    NSColor.black.withAlphaComponent(0.08).setStroke()
    rim.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = CGFloat(base * scale)
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let data = render(size: px).representation(using: .png, properties: [:])!
        try! data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    }
}
if let previewPath {
    try! render(size: 1024).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: previewPath))
}
if CommandLine.arguments.count > 3 {
    let dir = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let sizes = [16, 24, 32, 48, 64, 128, 256]
    let frames = sizes.map { render(size: CGFloat($0)).representation(using: .png, properties: [:])! }
    try frames.last!.write(to: dir.appendingPathComponent("SZUWeb.png"))

    // ICO 目录项指向同一套字标的各尺寸 PNG，256 像素在宽高字段中编码为零。
    var ico = Data()
    func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { ico.append(contentsOf: $0) }
    }
    appendLE(UInt16(0)); appendLE(UInt16(1)); appendLE(UInt16(frames.count))
    var offset = 6 + 16 * frames.count
    for (size, png) in zip(sizes, frames) {
        let edge = UInt8(truncatingIfNeeded: size)
        ico.append(contentsOf: [edge, edge, 0, 0])
        appendLE(UInt16(1)); appendLE(UInt16(32))
        appendLE(UInt32(png.count)); appendLE(UInt32(offset))
        offset += png.count
    }
    for frame in frames { ico.append(frame) }
    try ico.write(to: dir.appendingPathComponent("SZUWeb.ico"))
}
print("已生成 \(output)")
