import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// On-device CoreImage processor for offline upload-only wallpapers, Home Screen blur pairing,
/// palette extraction, and custom texture icon compositing.
final class ImageProcessor {
    private let ciContext = CIContext()

    func prepareLockScreenWallpaper(_ image: UIImage, targetSize: CGSize = CGSize(width: 1290, height: 2796)) -> (image: UIImage, clockContrast: String) {
        let fitted = aspectFill(image, to: targetSize)
        let contrast = estimateClockContrast(fitted)
        return (fitted, contrast)
    }

    func deriveHomeScreenWallpaper(from lockScreen: UIImage, tintHex: String) -> UIImage {
        guard let ciInput = CIImage(image: lockScreen) else { return lockScreen }

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = ciInput.clampedToExtent()
        blur.radius = 28

        let controls = CIFilter.colorControls()
        controls.inputImage = blur.outputImage?.cropped(to: ciInput.extent)
        controls.brightness = -0.12
        controls.saturation = 0.92

        guard let output = controls.outputImage,
              let cgImage = ciContext.createCGImage(output, from: ciInput.extent) else {
            return lockScreen
        }
        return UIImage(cgImage: cgImage)
    }

    func extractPalette(from image: UIImage) -> ThemePalette {
        guard let cgImage = image.cgImage else { return .default }
        let ciImage = CIImage(cgImage: cgImage)
        let avgFilter = CIFilter.areaAverage()
        avgFilter.inputImage = ciImage
        avgFilter.extent = ciImage.extent

        var bitmap = [UInt8](repeating: 0, count: 4)
        if let out = avgFilter.outputImage {
            ciContext.render(
                out,
                toBitmap: &bitmap,
                rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
        }

        let r = CGFloat(bitmap[0]) / 255.0
        let g = CGFloat(bitmap[1]) / 255.0
        let b = CGFloat(bitmap[2]) / 255.0
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let isDark = lum < 0.55

        let primaryHex = toHex(r: min(1, r * 1.25 + 0.1), g: min(1, g * 1.15 + 0.08), b: min(1, b * 1.2 + 0.08))
        let accentHex = toHex(r: max(0.15, 1.0 - r * 0.6), g: min(1, g * 0.9 + 0.25), b: min(1, b * 1.1 + 0.2))
        let surfaceHex = isDark
            ? toHex(r: r * 0.28, g: g * 0.28, b: b * 0.34)
            : toHex(r: 0.92 + r * 0.06, g: 0.92 + g * 0.06, b: 0.92 + b * 0.06)

        return ThemePalette(
            primary: primaryHex,
            accent: accentHex,
            surface: surfaceHex,
            textOnSurface: isDark ? "#F8FAFC" : "#111827",
            widgetStyle: isDark ? .glassDark : .glassLight
        )
    }

    /// Composite a crisp SF Symbol glyph over a user-uploaded texture or palette gradient for offline icon packs.
    func renderIcon(symbolName: String, palette: ThemePalette, backgroundTexture: UIImage?) -> UIImage {
        let size = CGSize(width: 512, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            if let texture = backgroundTexture {
                aspectFill(texture, to: size).draw(in: rect)
                UIColor(Color(hex: palette.surface)).withAlphaComponent(0.42).setFill()
                ctx.fill(rect)
            } else {
                let colors = [
                    UIColor(Color(hex: palette.surface)).cgColor,
                    UIColor(Color(hex: palette.primary)).withAlphaComponent(0.65).cgColor,
                ] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.cgContext.drawLinearGradient(
                        gradient,
                        start: .zero,
                        end: CGPoint(x: size.width, y: size.height),
                        options: []
                    )
                }
            }

            let borderPath = UIBezierPath(roundedRect: rect.insetBy(dx: 24, dy: 24), cornerRadius: 96)
            UIColor(Color(hex: palette.textOnSurface)).withAlphaComponent(0.18).setStroke()
            borderPath.lineWidth = 6
            borderPath.stroke()

            let symConfig = UIImage.SymbolConfiguration(pointSize: 180, weight: .semibold)
            if let symbol = UIImage(systemName: symbolName, withConfiguration: symConfig)?
                .withTintColor(UIColor(Color(hex: palette.textOnSurface)), renderingMode: .alwaysOriginal) {
                let symSize = symbol.size
                let origin = CGPoint(x: (size.width - symSize.width) / 2, y: (size.height - symSize.height) / 2)
                symbol.draw(at: origin)
            }
        }
    }

    private func aspectFill(_ image: UIImage, to size: CGSize) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let drawW = image.size.width * scale
            let drawH = image.size.height * scale
            let origin = CGPoint(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2)
            image.draw(in: CGRect(origin: origin, size: CGSize(width: drawW, height: drawH)))
        }
    }

    private func estimateClockContrast(_ image: UIImage) -> String {
        guard let cg = image.cgImage else { return "light" }
        let clockRect = CGRect(x: 0, y: Int(Double(cg.height) * 0.08), width: cg.width, height: Int(Double(cg.height) * 0.24))
        guard let cropped = cg.cropping(to: clockRect) else { return "light" }
        let ci = CIImage(cgImage: cropped)
        let avg = CIFilter.areaAverage()
        avg.inputImage = ci
        avg.extent = ci.extent
        var rgba = [UInt8](repeating: 0, count: 4)
        if let out = avg.outputImage {
            ciContext.render(out, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        let lum = (0.2126 * Double(rgba[0]) + 0.7152 * Double(rgba[1]) + 0.0722 * Double(rgba[2])) / 255.0
        return lum < 0.56 ? "light" : "dark"
    }

    private func toHex(r: CGFloat, g: CGFloat, b: CGFloat) -> String {
        String(format: "#%02X%02X%02X", Int(max(0, min(255, r * 255))), Int(max(0, min(255, g * 255))), Int(max(0, min(255, b * 255))))
    }
}
