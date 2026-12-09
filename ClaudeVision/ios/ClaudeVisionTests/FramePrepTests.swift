import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

// Seam 2 (spec #2, ticket #8): Frame prep, image in, JPEG out.
// FramePrep.swift is compiled into this bundle (see project.yml), so no app host.
final class FramePrepTests: XCTestCase {
    /// A textured image, so JPEG quality changes the output size.
    private func noise(width: Int, height: Int) -> CIImage {
        CIFilter(name: "CIRandomGenerator")!.outputImage!
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private func decode(_ data: Data) throws -> (type: String, width: Int, height: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let type = try XCTUnwrap(CGImageSourceGetType(source)) as String
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
        let height = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)
        return (type, width, height)
    }

    func testLandscapeFrameComesOutAsJPEGAtTheLongEdgeWithAspectKept() throws {
        let data = try XCTUnwrap(FramePrep.jpeg(from: noise(width: 1920, height: 1080), longEdge: 768, jpegQuality: 0.7))
        let out = try decode(data)
        XCTAssertEqual(out.type, UTType.jpeg.identifier)
        XCTAssertEqual(out.width, 768)
        XCTAssertEqual(out.height, 432) // 1080 * 768 / 1920
    }

    func testPortraitGlassesFrameScalesByItsHeight() throws {
        let data = try XCTUnwrap(FramePrep.jpeg(from: noise(width: 720, height: 1280), longEdge: 1024, jpegQuality: 0.7))
        let out = try decode(data)
        XCTAssertEqual(out.height, 1024)
        XCTAssertEqual(out.width, 576) // 720 * 1024 / 1280
    }

    func testSmallerFrameIsNeverUpscaled() throws {
        let data = try XCTUnwrap(FramePrep.jpeg(from: noise(width: 640, height: 480), longEdge: 1024, jpegQuality: 0.7))
        let out = try decode(data)
        XCTAssertEqual(out.width, 640)
        XCTAssertEqual(out.height, 480)
    }

    func testLowerQualityGivesASmallerJPEG() throws {
        let image = noise(width: 1280, height: 720)
        let low = try XCTUnwrap(FramePrep.jpeg(from: image, longEdge: 1024, jpegQuality: 0.2))
        let high = try XCTUnwrap(FramePrep.jpeg(from: image, longEdge: 1024, jpegQuality: 0.95))
        XCTAssertLessThan(low.count, high.count)
        XCTAssertEqual(try decode(low).width, 1024)
        XCTAssertEqual(try decode(high).width, 1024)
    }

    func testUIImageOrientationIsApplied() throws {
        let cg = try XCTUnwrap(FramePrep.context.createCGImage(noise(width: 1920, height: 1080),
                                                               from: CGRect(x: 0, y: 0, width: 1920, height: 1080)))
        let rotated = UIImage(cgImage: cg, scale: 1, orientation: .right)
        let out = try decode(try XCTUnwrap(FramePrep.jpeg(from: rotated, longEdge: 1280, jpegQuality: 0.7)))
        XCTAssertEqual(out.width, 720)
        XCTAssertEqual(out.height, 1280)
    }

    func testTargetSizeRoundsAndKeepsAspect() {
        XCTAssertEqual(FramePrep.targetSize(width: 1000, height: 333, longEdge: 500).height, 167)
        XCTAssertEqual(FramePrep.targetSize(width: 1000, height: 1000, longEdge: 500).width, 500)
        XCTAssertEqual(FramePrep.targetSize(width: 1000, height: 1000, longEdge: 500).height, 500)
        XCTAssertEqual(FramePrep.targetSize(width: 1920, height: 1080, longEdge: 0).width, 1920)
    }
}
