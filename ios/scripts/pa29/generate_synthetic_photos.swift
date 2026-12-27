import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct PhotoSpec {
    let name: String
    let width: Int
    let height: Int
    let dateTimeOriginal: String // EXIF "yyyy:MM:dd HH:mm:ss"
    let pattern: String
}

let specs: [PhotoSpec] = [
    PhotoSpec(name: "pa29_20261226_1230_gradient.jpg", width: 1200, height: 900, dateTimeOriginal: "2026:12:26 12:30:00", pattern: "gradient"),
    PhotoSpec(name: "pa29_20261226_2000_checker.jpg", width: 1600, height: 1200, dateTimeOriginal: "2026:12:26 20:00:00", pattern: "checker"),
    PhotoSpec(name: "pa29_20261225_0900_solid.jpg", width: 1200, height: 900, dateTimeOriginal: "2026:12:25 09:00:00", pattern: "solid"),
    PhotoSpec(name: "pa29_20261225_1030_checker.jpg", width: 1280, height: 960, dateTimeOriginal: "2026:12:25 10:30:00", pattern: "checker")
]

guard CommandLine.arguments.count > 1 else {
    fputs("usage: generate_synthetic_photos.swift <output-dir>\n", stderr)
    exit(2)
}
let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func makeImage(_ spec: PhotoSpec) -> CGImage {
    let cs = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
        data: nil,
        width: spec.width,
        height: spec.height,
        bitsPerComponent: 8,
        bytesPerRow: spec.width * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let w = CGFloat(spec.width)
    let h = CGFloat(spec.height)
    switch spec.pattern {
    case "gradient":
        let colors = [CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1), CGColor(red: 0.95, green: 0.75, blue: 0.3, alpha: 1)] as CFArray
        let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        context.fill(CGRect(x: w * 0.08, y: h * 0.45, width: w * 0.84, height: h * 0.1))
    case "checker":
        let cell: CGFloat = 24
        let cols = Int(w / cell)
        let rows = Int(h / cell)
        for r in 0..<rows {
            for c in 0..<cols {
                let white = (r + c) % 2 == 0
                context.setFillColor(white ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0.05, alpha: 1))
                context.fill(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell))
            }
        }
    default:
        context.setFillColor(CGColor(red: 0.15, green: 0.65, blue: 0.45, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1))
        context.fillEllipse(in: CGRect(x: w * 0.25, y: h * 0.25, width: w * 0.5, height: h * 0.5))
    }
    return context.makeImage()!
}

for spec in specs {
    let image = makeImage(spec)
    let url = outputDir.appendingPathComponent(spec.name)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        fputs("failed to create destination for \(spec.name)\n", stderr)
        exit(1)
    }
    let exif: [CFString: Any] = [
        kCGImagePropertyExifDateTimeOriginal: spec.dateTimeOriginal,
        kCGImagePropertyExifDateTimeDigitized: spec.dateTimeOriginal
    ]
    let tiff: [CFString: Any] = [
        kCGImagePropertyTIFFDateTime: spec.dateTimeOriginal
    ]
    let properties: [CFString: Any] = [
        kCGImagePropertyExifDictionary: exif,
        kCGImagePropertyTIFFDictionary: tiff,
        kCGImageDestinationLossyCompressionQuality: 0.85
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        fputs("failed to finalize \(spec.name)\n", stderr)
        exit(1)
    }
    // Also set file timestamps to the same synthetic local time so importers that read file dates agree.
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    if let date = formatter.date(from: spec.dateTimeOriginal) {
        try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }
    print("wrote \(url.path) \(spec.width)x\(spec.height) exif=\(spec.dateTimeOriginal) pattern=\(spec.pattern)")
}
