import AppKit
let svg = NSImage(contentsOfFile: "assets/icon.svg")!
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let n = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        svg.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.current = nil
        let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to:
            URL(fileURLWithPath: ".build/Dashboard.iconset/" + file))
    }
}
