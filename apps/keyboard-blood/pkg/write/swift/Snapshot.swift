import AppKit
import SeptemberKit

/// Draws the windows of Write over a picture of the keyboard, with no window
/// on the screen.

/// The pixels for each point, as in the snapshots of the Swift app.
private let scale = 2.0

/// Draws the paper with the newest document of `folder`, or the desk, above
/// the keyboard in the PNG at `path`, and writes the picture over it. The
/// floor and the bar count from the bottom left of the picture.
@_cdecl("write_snapshot") @MainActor
public func snapshot(
    _ path: UnsafePointer<UInt8>?, _ pathLength: UInt64, _ folder: UnsafePointer<UInt8>?, _ folderLength: UInt64,
    _ barX: Double, _ barY: Double, _ barWidth: Double, _ barHeight: Double, _ floor: Double,
    _ width: Double, _ height: Double, _ margin: Double, _ desk: Bool, _ dark: Bool
) -> Bool {
    let path = text(path, pathLength)
    guard let keyboard = NSBitmapImageRep(data: (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()) else {
        return false
    }
    keyboard.size = NSSize(width: Double(keyboard.pixelsWide) / scale, height: Double(keyboard.pixelsHigh) / scale)
    NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    open(folder, folderLength, nil, 0, false)
    guard let write = Host.shared.write else { return false }
    // With a paper open, Write shows the paper. Without one, it shows the desk.
    if !desk { write.start() }
    write.show(
        from: CGRect(x: barX, y: barY, width: barWidth, height: barHeight), floor: floor,
        screen: CGRect(x: 0, y: 0, width: width, height: height), margin: margin)
    let windows = desk ? [write.desk.window] : write.papers.map(\.window)
    let top = windows.map(\.frame.maxY).reduce(keyboard.size.height, max) + margin

    guard let picture = bitmap(NSSize(width: width, height: top)) else { return false }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
    for window in windows {
        guard let view = window.contentView, let content = bitmap(view.bounds.size) else { return false }
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: content)
        NSGraphicsContext.saveGraphicsState()
        // AppKit draws the shadow of a paper on the screen.
        if !desk {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(Tokens.writeCardShadow)
            shadow.shadowBlurRadius = Metrics.Desk.spacing
            shadow.shadowOffset = NSSize(width: 0, height: -Metrics.Desk.actionGap)
            shadow.set()
        }
        content.draw(
            in: window.frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
    keyboard.draw(
        in: NSRect(origin: .zero, size: keyboard.size), from: .zero, operation: .sourceOver, fraction: 1,
        respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    guard let data = picture.representation(using: .png, properties: [:]) else { return false }
    return (try? data.write(to: URL(fileURLWithPath: path))) != nil
}

private func bitmap(_ size: NSSize) -> NSBitmapImageRep? {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)
    rep?.size = size
    return rep
}
