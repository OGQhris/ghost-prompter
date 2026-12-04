// Draws the 1024×1024 app icon: a dark rounded tile with lines of "script"
// and the yellow reading-line arrows. Usage: make_icon <output.png>
import AppKit

let size: CGFloat = 1024
guard CommandLine.arguments.count > 1,
      let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
else { fatalError("usage: make_icon <output.png>") }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Tile (Apple's icon grid: 824pt tile centered in 1024)
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.20, green: 0.21, blue: 0.27, alpha: 1),
           ending: NSColor(srgbRed: 0.06, green: 0.06, blue: 0.09, alpha: 1))!
    .draw(in: tilePath, angle: -90)

// Lines of text; the one on the reading line is brightest
let lines: [(y: CGFloat, width: CGFloat, alpha: CGFloat)] = [
    (690, 520, 0.28), (590, 600, 1.0), (490, 470, 0.55), (390, 560, 0.4), (290, 380, 0.25),
]
for line in lines {
    let rect = NSRect(x: 512 - line.width / 2 + 10, y: line.y - 26, width: line.width, height: 52)
    NSColor(white: 1, alpha: line.alpha).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 26, yRadius: 26).fill()
}

// Reading-line arrows
NSColor.systemYellow.setFill()
for (outer, inner) in [(CGFloat(170), CGFloat(225)), (854, 799)] {
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: outer, y: 590 - 44))
    arrow.line(to: NSPoint(x: inner, y: 590))
    arrow.line(to: NSPoint(x: outer, y: 590 + 44))
    arrow.close()
    arrow.fill()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
