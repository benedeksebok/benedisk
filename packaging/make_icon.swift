// The app icon: two panels on a dark background. Usage: make_icon <folder.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.22, blue: 0.27, alpha: 1),
               ending: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1))!.draw(in: box(100, 100, 824, 824, 185), angle: -90)
    for (x, selected) in [(CGFloat(200), 1), (CGFloat(532), 3)] {
        NSColor(white: 1, alpha: 0.08).setFill()
        box(x, 230, 292, 564, 36).fill()
        for i in 0..<5 {
            let y = 690 - CGFloat(i) * 98
            if i == selected {
                (x < 500 ? NSColor(srgbRed: 1, green: 147 / 255, blue: 0, alpha: 1)  // #FF9300 in the active panel
                         : NSColor(srgbRed: 0.18, green: 0.48, blue: 1, alpha: 0.35)).setFill()
                box(x + 16, y - 20, 260, 80, 20).fill()
            }
            NSColor(srgbRed: 0.45, green: 0.75, blue: 1, alpha: 1).setFill()
            box(x + 36, y, 48, 40, 10).fill()
            NSColor(white: 1, alpha: i == selected ? 0.95 : 0.5).setFill()
            box(x + 104, y + 9, [140, 110, 148, 92, 126][i], 22, 11).fill()
        }
    }
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
