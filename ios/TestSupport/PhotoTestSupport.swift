import UIKit

/// Shared synthetic image generators for PA-29 unit, UI and performance tests.
/// Pure UIKit drawing with no photo-library or filesystem access.
enum PhotoTestImages {
    static func solidPNG(color: UIColor, width: Int = 64, height: Int = 48) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.pngData() ?? Data()
    }

    static func checkerboardPNG(width: Int = 64, height: Int = 48, cell: Int = 8) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            for row in 0..<(height / cell) {
                for column in 0..<(width / cell) {
                    ((row + column) % 2 == 0 ? UIColor.white : UIColor.black).setFill()
                    context.fill(CGRect(x: column * cell, y: row * cell, width: cell, height: cell))
                }
            }
        }
        return image.pngData() ?? Data()
    }

    /// Four visually distinct synthetic patterns with different local sharpness estimates.
    static func variantPNG(variant: Int, width: Int = 640, height: Int = 480) -> Data {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            switch variant % 4 {
            case 0:
                UIColor.systemBlue.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            case 1:
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.black.setFill()
                for row in 0..<(height / 12) {
                    for column in 0..<(width / 12) where (row + column) % 2 == 0 {
                        context.fill(CGRect(x: column * 12, y: row * 12, width: 12, height: 12))
                    }
                }
            case 2:
                for index in 0..<12 {
                    let hue = CGFloat(index) / 12.0
                    UIColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).setFill()
                    context.fill(CGRect(x: 0, y: CGFloat(index) * 40, width: CGFloat(width), height: 40))
                }
            default:
                UIColor.systemTeal.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.systemOrange.setFill()
                context.fill(CGRect(x: 160, y: 120, width: 320, height: 240))
            }
        }
        return image.pngData() ?? Data()
    }
}
