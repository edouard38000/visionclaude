import CoreImage
import CoreMedia
import UIKit
import VideoToolbox

/// Turns the glasses' compressed HEVC (hvc1) frames into pictures.
///
/// Meta's DAT only delivers `.raw` frames while the app is in the foreground;
/// `.hvc1` keeps coming with the app in the background or the phone locked,
/// but as compressed sample buffers the app has to decode itself
/// (DAT 1.1 reference, `VideoCodec`). Frames must be fed in order: HEVC
/// frames depend on the ones before them.
final class HEVCFrameDecoder: @unchecked Sendable {
    private let lock = NSLock()
    private var session: VTDecompressionSession?
    private var format: CMFormatDescription?
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// A picture for this frame, or nil while the decoder waits for a key frame
    /// or when a frame fails to decode.
    func image(from sampleBuffer: CMSampleBuffer) -> UIImage? {
        // Already decoded (a .raw stream): no decoder needed.
        if let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            return makeImage(pixels)
        }
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return nil }

        lock.lock()
        defer { lock.unlock() }
        if session == nil || !CMFormatDescriptionEqual(format, otherFormatDescription: self.format) {
            resetLocked()
            guard makeSessionLocked(format) else { return nil }
        }
        guard let session else { return nil }

        var decoded: CVImageBuffer?
        var failure: OSStatus = noErr
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            infoFlagsOut: nil
        ) { status, _, imageBuffer, _, _ in
            failure = status
            decoded = imageBuffer
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        guard status == noErr, failure == noErr else {
            // iOS can tear the hardware decoder down in the background, and a
            // damaged frame spoils the ones built on it: rebuild the decoder;
            // the next key frame brings the picture back.
            resetLocked()
            return nil
        }
        return decoded.flatMap(makeImage)
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        resetLocked()
    }

    private func makeSessionLocked(_ format: CMFormatDescription) -> Bool {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        var newSession: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: format,
            decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &newSession
        )
        guard status == noErr, let newSession else {
            print("[Meta] HEVC decoder failed to start: \(status)")
            return false
        }
        session = newSession
        self.format = format
        return true
    }

    private func resetLocked() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
    }

    private func makeImage(_ pixels: CVImageBuffer) -> UIImage? {
        let ciImage = CIImage(cvImageBuffer: pixels)
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
