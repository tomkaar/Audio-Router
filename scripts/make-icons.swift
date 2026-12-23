// Makes every icon from one SVG: the app icon, the Raycast extension's icon, the Chrome extension's icons, the
// rounded icon in the README, and the large PNGs in assets/ (icon-app-rounded.png, icon-app-glyph.png). Rerun it
// after changing the source SVG, then rebuild what uses the icons.
//
//   swift scripts/make-icons.swift [path/to/icon.svg]     (default: assets/icon-app.svg)
//
// Arlo's moods in the menu bar and the panel header come from the bare glyphs instead, assets/svg/arlowe-<mood>-black.svg
// (see the end).
//
// The source is a full-bleed square (no rounded corners, no margin). Two shapes are made from it:
//   - rounded: the square with rounded corners, edge to edge. For small sizes and the README, where a margin wastes
//     space.
//   - macOS grid: Apple's app icon template, a rounded square of 824 px on a 1024 px canvas with a transparent margin
//     around it, like every other app in the Dock. For the app, Raycast and Chrome's large icon.
// macOS draws the SVG itself (NSImage reads SVG), so this needs nothing installed.

import AppKit

let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let sourcePath = CommandLine.arguments.dropFirst().first ?? "assets/icon-app.svg"
let source = try String(contentsOf: URL(fileURLWithPath: sourcePath, relativeTo: repo), encoding: .utf8)

// The source's own viewBox (assumed square) and everything inside its <svg> element, defs included.
guard let viewBox = source.firstMatch(of: #/viewBox="0 0 ([\d.]+) ([\d.]+)"/#), viewBox.1 == viewBox.2,
      let side = Double(viewBox.1),
      let open = source.firstMatch(of: #/<svg[^>]*>/#), let close = source.range(of: "</svg>", options: .backwards)
else { fatalError("\(sourcePath): expected one square <svg viewBox=\"0 0 N N\">") }
let inner = source[open.range.upperBound..<close.lowerBound]

/// The source scaled by `scale` around its centre and clipped to a rounded square of the given corner radius
/// (as a fraction of the canvas side, before scaling).
func shape(scale: Double, cornerRadius: Double) -> String {
    let offset = side * (1 - scale) / 2
    return """
        <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 \(side) \(side)">\
        <defs><clipPath id="icon-corners"><rect width="\(side)" height="\(side)" rx="\(side * cornerRadius)"/></clipPath></defs>\
        <g transform="translate(\(offset) \(offset)) scale(\(scale))"><g clip-path="url(#icon-corners)">\(inner)</g></g></svg>

        """
}

// Apple's grid: 824/1024 wide, corner radius 185.4 px of the 824 px square.
let macOSGrid = shape(scale: 824.0 / 1024, cornerRadius: 185.4 / 824)
let rounded = shape(scale: 1, cornerRadius: 185.4 / 824)

func write(_ text: String, to path: String) throws {
    try text.write(to: repo.appending(path: path), atomically: true, encoding: .utf8)
    print(path)
}

func render(_ svg: String, size: Int, to path: String) throws {
    try render(svg, width: size, height: size, to: path)
}

func render(_ svg: String, width: Int, height: Int, to path: String) throws {
    guard let image = NSImage(data: Data(svg.utf8)) else { fatalError("macOS couldn't read the SVG") }
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { fatalError("couldn't make a \(width) × \(height) px bitmap") }
    bitmap.size = NSSize(width: width, height: height)  // 1 point = 1 pixel
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    let url = repo.appending(path: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    print(path)
}

// README
try write(rounded, to: "assets/icon.svg")

// Large PNGs to use elsewhere (not by the build): the app icon on Apple's grid, and Arlo's listening face (the app
// icon's) on its own, black on transparent, centred on a 2:1 canvas with the glyph about three quarters of its height.
try render(macOSGrid, size: 1024, to: "assets/icon-app-rounded.png")
let face = try String(contentsOf: repo.appending(path: "assets/svg/arlowe-listening-black.svg"), encoding: .utf8)
guard let faceBox = face.firstMatch(of: #/viewBox="([\d.-]+) ([\d.-]+) ([\d.]+) ([\d.]+)"/#),
      let faceX = Double(faceBox.1), let faceY = Double(faceBox.2), let faceW = Double(faceBox.3),
      let faceH = Double(faceBox.4),
      let faceOpen = face.firstMatch(of: #/<svg[^>]*>/#), let faceClose = face.range(of: "</svg>", options: .backwards)
else { fatalError("arlowe-listening-black.svg: expected <svg viewBox=\"x y w h\">") }
let canvasH = faceH / 0.75, canvasW = canvasH * 2
let canvasX = faceX + faceW / 2 - canvasW / 2, canvasY = faceY + faceH / 2 - canvasH / 2
let faceInner = face[faceOpen.range.upperBound..<faceClose.lowerBound].replacingOccurrences(of: "currentColor", with: "#000000")
try render("""
    <svg xmlns="http://www.w3.org/2000/svg" width="1774" height="887" viewBox="\(canvasX) \(canvasY) \(canvasW) \(canvasH)">\
    <g fill="#000000">\(faceInner)</g></svg>
    """, width: 1774, height: 887, to: "assets/icon-app-glyph.png")

// App icon: the file names Assets.xcassets/AppIcon.appiconset/Contents.json lists.
let appIcon = "ArloAudioRouter/ArloAudioRouter/Assets.xcassets/AppIcon.appiconset"
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        try render(macOSGrid, size: points * scale, to: "\(appIcon)/icon_\(points)x\(points)@\(scale)x.png")
    }
}

// Raycast: one 512 px PNG (package.json "icon").
try render(macOSGrid, size: 512, to: "raycast-extension/assets/extension-icon.png")

// Chrome: the sizes in public/manifest.json "icons". Chrome wants a margin in the 128 px one, none in the small ones.
for size in [16, 32, 48] {
    try render(rounded, size: size, to: "chrome-extension/public/icons/icon-\(size).png")
}
try render(macOSGrid, size: 128, to: "chrome-extension/public/icons/icon-128.png")

// Arlo's moods (menu bar and panel header, see ArloMood.swift): one image set per mood, the SVG itself rather than
// PNGs, so it stays sharp at any size ("preserves-vector-representation"). Template images ("template-rendering-intent"):
// macOS keeps only the alpha and tints them for light and dark menu bars and the open (highlighted) state, so the
// glyph's colour doesn't matter; the black versions are used, the white ones are for elsewhere. `currentColor` becomes
// plain black: the asset compiler's SVG support for it is unreliable.
let moods = ["idle", "listening", "muted", "connecting", "confused", "sleeping", "happy", "winking"]
let moodSets = "ArloAudioRouter/ArloAudioRouter/Assets.xcassets/Arlo"
for mood in moods {
    let glyph = try String(contentsOf: repo.appending(path: "assets/svg/arlowe-\(mood)-black.svg"), encoding: .utf8)
    let set = "\(moodSets)/Arlo\(mood.prefix(1).uppercased())\(mood.dropFirst()).imageset"
    try FileManager.default.createDirectory(at: repo.appending(path: set), withIntermediateDirectories: true)
    try write(glyph.replacingOccurrences(of: "currentColor", with: "#000000"), to: "\(set)/\(mood).svg")
    try write("""
        {
          "images" : [
            { "filename" : "\(mood).svg", "idiom" : "universal" }
          ],
          "info" : { "author" : "xcode", "version" : 1 },
          "properties" : {
            "preserves-vector-representation" : true,
            "template-rendering-intent" : "template"
          }
        }

        """, to: "\(set)/Contents.json")
}
