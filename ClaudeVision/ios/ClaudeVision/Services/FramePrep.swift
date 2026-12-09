import CoreImage
import ImageIO
import UIKit

/// Frame prep (spec #2, ticket #8): every Frame, from the glasses or the phone
/// camera, is resized here before upload. Image in, JPEG out, with its long edge
/// at most `longEdge` pixels (aspect kept, never upscaled) at `jpegQuality`.
/// Built only on Apple's Core Image and ImageIO, with one shared CIContext.
enum FramePrep {
    /// PLACEHOLDER: the test-script ticket (#12) sets the real default from its
    /// report. Starting candidates in spec #2: 768, 1024, 1280, full.
    static let placeholderLongEdge = 1024

    /// One context for every Frame: creating a CIContext is expensive.
    static let context = CIContext(options: [.cacheIntermediates: false])

    /// The size `width` x `height` scales to so its long edge is at most
    /// `longEdge`, aspect kept, rounded to whole pixels. Never upscales.
    static func targetSize(width: Int, height: Int, longEdge: Int) -> (width: Int, height: Int) {
        let long = max(width, height)
        guard longEdge > 0, long > longEdge else { return (width, height) }
        let scale = Double(longEdge) / Double(long)
        let w = width >= height ? longEdge : max(1, Int((Double(width) * scale).rounded()))
        let h = height > width ? longEdge : max(1, Int((Double(height) * scale).rounded()))
        return (w, h)
    }

    /// Resizes `image` to the long edge and encodes it as JPEG at `jpegQuality` (0...1).
    static func jpeg(from image: CIImage, longEdge: Int, jpegQuality: Double) -> Data? {
        let extent = image.extent.integral
        guard !extent.isInfinite, extent.width > 0, extent.height > 0 else { return nil }
        let source = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let size = targetSize(width: Int(extent.width), height: Int(extent.height), longEdge: longEdge)

        var output = source
        if size.width != Int(extent.width) || size.height != Int(extent.height) {
            let scaleY = Double(size.height) / Double(extent.height)
            let scaleX = Double(size.width) / Double(extent.width)
            let lanczos = CIFilter(name: "CILanczosScaleTransform")!
            // Clamped first so the edge pixels don't fade into transparency.
            lanczos.setValue(source.clampedToExtent(), forKey: kCIInputImageKey)
            lanczos.setValue(scaleY, forKey: kCIInputScaleKey)
            lanczos.setValue(scaleX / scaleY, forKey: kCIInputAspectRatioKey)
            guard let scaled = lanczos.outputImage else { return nil }
            output = scaled
        }
        output = output.cropped(to: CGRect(x: 0, y: 0, width: size.width, height: size.height))

        let quality = min(max(jpegQuality, 0), 1)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let options = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
        return context.jpegRepresentation(of: output, colorSpace: colorSpace, options: options)
    }

    /// UIImage entry point (glasses Frames arrive as UIImage); applies its orientation.
    static func jpeg(from image: UIImage, longEdge: Int, jpegQuality: Double) -> Data? {
        let ciImage: CIImage
        if let cg = image.cgImage {
            ciImage = CIImage(cgImage: cg)
        } else if let ci = image.ciImage {
            ciImage = ci
        } else {
            return nil
        }
        let oriented = ciImage.oriented(CGImagePropertyOrientation(image.imageOrientation))
        return jpeg(from: oriented, longEdge: longEdge, jpegQuality: jpegQuality)
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
