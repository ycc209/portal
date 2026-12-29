// Draws the app icon: a white doorway with its door standing open. Usage: icon <folder.iconset>
import AppKit

let folder = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func draw(_ c: CGContext) {
    func color(_ r: Int, _ g: Int, _ b: Int) -> CGColor { CGColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
    func fill(_ path: CGPath, _ top: CGColor, _ bottom: CGColor) {
        c.saveGState(); c.addPath(path); c.clip()
        let box = path.boundingBox
        c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: nil)!,
                             start: CGPoint(x: box.midX, y: box.maxY), end: CGPoint(x: box.midX, y: box.minY), options: [])
        c.restoreGState()
    }
    fill(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil), color(92, 200, 255), color(24, 112, 232))
    // The doorway, with light inside.
    let left: CGFloat = 332, right: CGFloat = 692, floor: CGFloat = 250, shoulder: CGFloat = 600
    let doorway = CGMutablePath()
    doorway.move(to: CGPoint(x: left, y: floor)); doorway.addLine(to: CGPoint(x: left, y: shoulder))
    doorway.addArc(center: CGPoint(x: (left + right) / 2, y: shoulder), radius: (right - left) / 2, startAngle: .pi, endAngle: 0, clockwise: true)
    doorway.addLine(to: CGPoint(x: right, y: floor)); doorway.closeSubpath()
    fill(doorway, color(255, 250, 214), color(255, 214, 92))
    // The door: hinged on the left, swung toward the viewer, so its free edge is taller and nearer.
    let door = CGMutablePath()
    door.move(to: CGPoint(x: left, y: floor)); door.addLine(to: CGPoint(x: left, y: shoulder))
    door.addQuadCurve(to: CGPoint(x: 508, y: 770), control: CGPoint(x: 350, y: 742))
    door.addLine(to: CGPoint(x: 508, y: 196)); door.closeSubpath()
    c.setShadow(offset: CGSize(width: 14, height: -8), blur: 34, color: CGColor(gray: 0, alpha: 0.28))
    c.addPath(door); c.setFillColor(.white); c.fillPath()
    c.setShadow(offset: .zero, blur: 0, color: nil)
    fill(door, color(255, 255, 255), color(226, 238, 250))
    c.setFillColor(color(24, 112, 232)); c.fillEllipse(in: CGRect(x: 446, y: 442, width: 34, height: 40))
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw(c)
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try! png.write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
