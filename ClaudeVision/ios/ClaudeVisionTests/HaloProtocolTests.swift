import UIKit
import XCTest

/// The Halo wire-format codec (ticket #19), host-less: photo and mic packets
/// decode to a JPEG and PCM, speaker audio encodes to the expected writes,
/// and malformed or truncated packets are rejected without a crash.
final class HaloProtocolTests: XCTestCase {

    // MARK: Messages

    func testDecodesPrintsAndDataPackets() throws {
        XCTAssertEqual(try HaloMessage.decode(Data("vc ready".utf8)), .print("vc ready"))
        XCTAssertEqual(try HaloMessage.decode(Data([0x01, 0x07, 0xFF, 0xD8])), .imageChunk(Data([0xFF, 0xD8])))
        XCTAssertEqual(try HaloMessage.decode(Data([0x01, 0x08])), .imageEnd)
        XCTAssertEqual(try HaloMessage.decode(Data([0x01, 0x05, 0x10, 0x00])), .audioChunk(Data([0x10, 0x00])))
        XCTAssertEqual(try HaloMessage.decode(Data([0x01, 0x06])), .audioEnd)
    }

    func testRejectsMalformedPackets() {
        XCTAssertThrowsError(try HaloMessage.decode(Data())) { XCTAssertEqual($0 as? HaloProtocolError, .emptyPacket) }
        XCTAssertThrowsError(try HaloMessage.decode(Data([0x01]))) { XCTAssertEqual($0 as? HaloProtocolError, .truncated) }
        XCTAssertThrowsError(try HaloMessage.decode(Data([0x01, 0x07]))) { XCTAssertEqual($0 as? HaloProtocolError, .truncated) }
        XCTAssertThrowsError(try HaloMessage.decode(Data([0x01, 0x05]))) { XCTAssertEqual($0 as? HaloProtocolError, .truncated) }
        XCTAssertThrowsError(try HaloMessage.decode(Data([0x01, 0x99, 0x00]))) {
            XCTAssertEqual($0 as? HaloProtocolError, .unknownMessage(0x99))
        }
    }

    func testRandomPacketsNeverCrash() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<5_000 {
            let length = Int.random(in: 0...40, using: &rng)
            var bytes = (0..<length).map { _ in UInt8.random(in: 0...255, using: &rng) }
            if !bytes.isEmpty && Bool.random(using: &rng) { bytes[0] = 0x01 }
            _ = try? HaloMessage.decode(Data(bytes))
            var photo = HaloPhotoAssembler()
            try? photo.append(Data(bytes))
            _ = try? photo.finish()
            _ = try? HaloPCM.samples(fromPCM16LE: Data(bytes))
        }
    }

    // MARK: Photo

    func testPhotoChunksDecodeToTheJPEG() throws {
        let jpeg = try Self.photoJPEG()
        var photo = HaloPhotoAssembler()
        for packet in Self.photoPackets(jpeg) {
            switch try HaloMessage.decode(packet) {
            case .imageChunk(let chunk): try photo.append(chunk)
            case .imageEnd: break
            default: XCTFail("unexpected message")
            }
        }
        let result = try photo.finish()
        XCTAssertEqual(result, jpeg)
        let image = try XCTUnwrap(UIImage(data: result))
        XCTAssertEqual(image.size.width * image.scale, 640)
        XCTAssertEqual(image.size.height * image.scale, 480)
    }

    func testTruncatedPhotoIsRejected() throws {
        let jpeg = try Self.photoJPEG()
        var photo = HaloPhotoAssembler()
        try photo.append(jpeg.prefix(jpeg.count / 2))
        XCTAssertThrowsError(try photo.finish()) { XCTAssertEqual($0 as? HaloProtocolError, .notAJPEG) }

        var notJPEG = HaloPhotoAssembler()
        try notJPEG.append(Data("hello world".utf8))
        XCTAssertThrowsError(try notJPEG.finish()) { XCTAssertEqual($0 as? HaloProtocolError, .notAJPEG) }

        XCTAssertThrowsError(try HaloPhotoAssembler().finish())
    }

    func testOversizedPhotoIsRejected() throws {
        var photo = HaloPhotoAssembler()
        try photo.append(Data(count: HaloPhotoAssembler.maxBytes))
        XCTAssertThrowsError(try photo.append(Data([0]))) { XCTAssertEqual($0 as? HaloProtocolError, .photoTooLarge) }
    }

    // MARK: Audio

    func testMicPacketsDecodeToPCM() throws {
        // -32768, 0, 16384, 32767 as 16-bit little-endian.
        let packet = Data([0x01, 0x05, 0x00, 0x80, 0x00, 0x00, 0x00, 0x40, 0xFF, 0x7F])
        guard case .audioChunk(let pcm) = try HaloMessage.decode(packet) else { return XCTFail("not audio") }
        let samples = try HaloPCM.samples(fromPCM16LE: pcm)
        XCTAssertEqual(samples, [-1, 0, 0.5, Float(32_767) / 32_768])

        let buffer = try XCTUnwrap(HaloPCM.buffer(from: samples))
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(buffer.frameLength, 4)
    }

    func testHalfASampleIsRejected() {
        XCTAssertThrowsError(try HaloPCM.samples(fromPCM16LE: Data([0x00, 0x01, 0x02]))) {
            XCTAssertEqual($0 as? HaloProtocolError, .oddPCMLength(3))
        }
    }

    func testAudioBufferEncodesToTheExpectedPackets() throws {
        let pcm = HaloPCM.pcm16LE(from: [-1, 0, 0.5, 1, 2])
        XCTAssertEqual(pcm, Data([0x01, 0x80, 0x00, 0x00, 0x00, 0x40, 0xFF, 0x7F, 0xFF, 0x7F]))

        let packets = HaloPCM.speakerPackets(pcm, maxLength: 5)
        XCTAssertEqual(packets, [Data([0x01, 0x80, 0x00, 0x00]), Data([0x00, 0x40, 0xFF, 0x7F]), Data([0xFF, 0x7F])])
    }

    func testSpeakerPacketsKeepWholeSamples() {
        let pcm = Data((0..<1_001).map { UInt8($0 & 0xFF) } + [0])
        for max in [2, 3, 20, 241, 512] {
            let packets = HaloPCM.speakerPackets(pcm, maxLength: max)
            XCTAssertEqual(packets.reduce(Data(), +), pcm)
            XCTAssertTrue(packets.allSatisfy { $0.count <= Swift.max(2, max) && $0.count % 2 == 0 })
        }
    }

    func testReplyVoiceBecomesSpeakerPCM() throws {
        let wav = try Data(contentsOf: try XCTUnwrap(Bundle(for: Self.self).url(forResource: "utterance", withExtension: "wav")))
        let pcm = try HaloPCM.speakerPCM(from: wav)
        // 1.15 s at 16 kHz, 2 bytes a sample.
        XCTAssertEqual(Double(pcm.count) / 2 / 16_000, 1.15, accuracy: 0.05)
        XCTAssertThrowsError(try HaloPCM.speakerPCM(from: Data("not audio".utf8))) {
            XCTAssertEqual($0 as? HaloProtocolError, .undecodableAudio)
        }
    }

    // MARK: Commands and the Lua app

    func testCommandPackets() {
        XCTAssertEqual(HaloCommand.capture(quality: 3).packet, Data([0x01, 0x0D, 3]))
        XCTAssertEqual(HaloCommand.capture(quality: 9).packet, Data([0x01, 0x0D, 4]))
        XCTAssertEqual(HaloCommand.micStart(sampleRateKHz: 16).packet, Data([0x01, 0x30, 16]))
        XCTAssertEqual(HaloCommand.micStop.packet, Data([0x01, 0x31]))
        XCTAssertEqual(HaloCommand.speakerStart(sampleRateKHz: 16, volume: 120).packet, Data([0x01, 0x40, 16, 100]))
        XCTAssertEqual(HaloCommand.speakerStop.packet, Data([0x01, 0x41]))
    }

    func testLuaUploadFitsTheLinkAndRebuildsTheApp() {
        for maxLength in [60, 182, 244, 509] {
            let statements = HaloLuaApp.uploadStatements(maxLength: maxLength)
            XCTAssertTrue(statements.allSatisfy { $0.utf8.count <= maxLength }, "MTU \(maxLength)")
            let writes = statements.dropFirst().dropLast()
            let body = writes.map { String($0.dropFirst("f:write(\"".count).dropLast("\");print(1)".count)) }.joined()
            XCTAssertEqual(Self.unescape(body), HaloLuaApp.source)
        }
    }

    func testLuaChunksNeverSplitAnEscape() {
        let pieces = HaloLuaApp.chunks(HaloLuaApp.escape("a\\b\"c\nd'e\tf"), maxBytes: 2)
        for piece in pieces {
            let trailing = piece.reversed().prefix { $0 == "\\" }.count
            XCTAssertEqual(trailing % 2, 0, piece)
        }
        XCTAssertEqual(Self.unescape(pieces.joined()), "a\\b\"c\nd'e\tf")
    }

    // MARK: Helpers

    static func photoJPEG(size: CGSize = CGSize(width: 640, height: 480)) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 100, y: 100, width: 200, height: 150))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.6))
    }

    /// The LUA RX notifications Halo sends for one photo.
    static func photoPackets(_ jpeg: Data, chunk: Int = 240) -> [Data] {
        var packets: [Data] = []
        var start = jpeg.startIndex
        while start < jpeg.endIndex {
            let end = min(start + chunk, jpeg.endIndex)
            packets.append(Data([0x01, 0x07]) + jpeg[start..<end])
            start = end
        }
        return packets + [Data([0x01, 0x08])]
    }

    static func unescape(_ text: String) -> String {
        var out = ""
        var escaping = false
        for ch in text {
            if escaping {
                switch ch {
                case "n": out += "\n"
                case "t": out += "\t"
                default: out.append(ch)
                }
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else {
                out.append(ch)
            }
        }
        return out
    }
}
