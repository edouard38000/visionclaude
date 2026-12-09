import AVFoundation
import Foundation

// The Brilliant Labs Halo wire format (ticket #19), kept apart from
// CoreBluetooth so it is tested without the glasses.
//
// Source: Brilliant Labs' "Talking to Halo Over Bluetooth" and Lua API docs
// (github.com/brilliantlabsAR/docs, ISC) and the brilliant_sdk message
// modules (github.com/brilliantlabsAR/brilliant_sdk, BSD-3-Clause):
// - Host -> Halo on LUA TX: a Lua statement as UTF-8, a 0x01-prefixed data
//   packet (handed to `frame.bluetooth.receive_callback`), or a one-byte
//   control signal (0x03 break, 0x04 reset).
// - Halo -> host on LUA RX: `print()` output as UTF-8, or a 0x01-prefixed
//   data packet from `frame.bluetooth.send()`.
// - Host -> Halo on AUDIO TX: raw speaker audio (no prefix), after
//   `frame.speaker.start()`.
// Inside data packets the first byte is a message code; the codes follow
// brilliant_sdk's defaults (0x07/0x08 photo, 0x05/0x06 audio).

/// Halo's GATT ids (Halo Lua Service).
enum HaloUUID {
    static let service = "7A230001-5475-A6A4-654C-8431F6AD49C4"
    /// Host writes Lua and data.
    static let luaTX = "7A230002-5475-A6A4-654C-8431F6AD49C4"
    /// Host is notified of prints and data.
    static let luaRX = "7A230003-5475-A6A4-654C-8431F6AD49C4"
    /// Host streams speaker audio.
    static let audioTX = "7A230005-5475-A6A4-654C-8431F6AD49C4"
    /// Halo advertises as "Halo XX".
    static let namePrefix = "Halo"
}

enum HaloProtocolError: Error, Equatable {
    case emptyPacket
    case truncated
    case unknownMessage(UInt8)
    case oddPCMLength(Int)
    case photoTooLarge
    case notAJPEG
    case undecodableAudio
}

/// The byte that marks a data packet (as opposed to Lua or a print).
let haloDataMarker: UInt8 = 0x01

/// Single-byte control signals on LUA TX.
enum HaloControl {
    /// Interrupts a running script (back to the REPL).
    static let interrupt = Data([0x03])
    /// Restarts the Lua runtime.
    static let reset = Data([0x04])
}

/// Message codes inside data packets.
enum HaloMessageCode {
    // Host -> Halo (handled by `HaloLuaApp`).
    static let capture: UInt8 = 0x0D
    static let micStart: UInt8 = 0x30
    static let micStop: UInt8 = 0x31
    static let speakerStart: UInt8 = 0x40
    static let speakerStop: UInt8 = 0x41
    // Halo -> host.
    static let audioChunk: UInt8 = 0x05
    static let audioEnd: UInt8 = 0x06
    static let imageChunk: UInt8 = 0x07
    static let imageEnd: UInt8 = 0x08
}

/// A host -> Halo command for the VisionClaude Lua app.
enum HaloCommand: Equatable {
    /// Quality index 0...4 (VERY_LOW ... VERY_HIGH).
    case capture(quality: UInt8)
    /// 16-bit PCM at `sampleRateKHz` (8 or 16).
    case micStart(sampleRateKHz: UInt8)
    case micStop
    /// 16-bit mono PCM at `sampleRateKHz`, volume 0...100.
    case speakerStart(sampleRateKHz: UInt8, volume: UInt8)
    case speakerStop

    /// The packet to write on LUA TX.
    var packet: Data {
        switch self {
        case .capture(let quality):
            return Data([haloDataMarker, HaloMessageCode.capture, min(quality, 4)])
        case .micStart(let rate):
            return Data([haloDataMarker, HaloMessageCode.micStart, rate])
        case .micStop:
            return Data([haloDataMarker, HaloMessageCode.micStop])
        case .speakerStart(let rate, let volume):
            return Data([haloDataMarker, HaloMessageCode.speakerStart, rate, min(volume, 100)])
        case .speakerStop:
            return Data([haloDataMarker, HaloMessageCode.speakerStop])
        }
    }
}

/// A Halo -> host notification on LUA RX.
enum HaloMessage: Equatable {
    case print(String)
    case imageChunk(Data)
    case imageEnd
    case audioChunk(Data)
    case audioEnd

    /// Decodes one LUA RX notification. Throws on an empty, truncated or
    /// unknown data packet; never traps.
    static func decode(_ packet: Data) throws -> HaloMessage {
        let bytes = [UInt8](packet)
        guard let first = bytes.first else { throw HaloProtocolError.emptyPacket }
        guard first == haloDataMarker else {
            return .print(String(decoding: bytes, as: UTF8.self))
        }
        guard bytes.count >= 2 else { throw HaloProtocolError.truncated }
        let payload = Data(bytes[2...])
        switch bytes[1] {
        case HaloMessageCode.imageChunk:
            guard !payload.isEmpty else { throw HaloProtocolError.truncated }
            return .imageChunk(payload)
        case HaloMessageCode.imageEnd:
            return .imageEnd
        case HaloMessageCode.audioChunk:
            guard !payload.isEmpty else { throw HaloProtocolError.truncated }
            return .audioChunk(payload)
        case HaloMessageCode.audioEnd:
            return .audioEnd
        case let code:
            throw HaloProtocolError.unknownMessage(code)
        }
    }
}

/// Builds the JPEG of one Look from its chunks.
struct HaloPhotoAssembler {
    /// Halo holds a capture in a 128 KB buffer; anything bigger is garbage.
    static let maxBytes = 128 * 1024

    private(set) var bytes = Data()

    mutating func append(_ chunk: Data) throws {
        guard bytes.count + chunk.count <= Self.maxBytes else { throw HaloProtocolError.photoTooLarge }
        bytes.append(chunk)
    }

    /// The finished JPEG: starts with SOI (FF D8) and has an EOI (FF D9).
    func finish() throws -> Data {
        let b = [UInt8](bytes)
        guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { throw HaloProtocolError.notAJPEG }
        var hasEOI = false
        var i = b.count - 1
        while i >= 3 {
            if b[i - 1] == 0xFF && b[i] == 0xD9 { hasEOI = true; break }
            i -= 1
        }
        guard hasEOI else { throw HaloProtocolError.notAJPEG }
        return bytes
    }
}

/// 16-bit little-endian mono PCM, the format the mic sends and the speaker takes.
enum HaloPCM {
    static let sampleRate: Double = 16_000

    /// Samples in -1...1 from PCM bytes. Throws on a half sample.
    static func samples(fromPCM16LE data: Data) throws -> [Float] {
        guard data.count % 2 == 0 else { throw HaloProtocolError.oddPCMLength(data.count) }
        let b = [UInt8](data)
        var out = [Float](repeating: 0, count: b.count / 2)
        for i in 0..<out.count {
            let v = Int16(bitPattern: UInt16(b[2 * i]) | UInt16(b[2 * i + 1]) << 8)
            out[i] = Float(v) / 32_768
        }
        return out
    }

    /// PCM bytes from samples, clamped to -1...1.
    static func pcm16LE(from samples: [Float]) -> Data {
        var out = Data(capacity: samples.count * 2)
        for s in samples {
            let v = Int16((max(-1, min(1, s)) * 32_767).rounded())
            let u = UInt16(bitPattern: v)
            out.append(UInt8(u & 0xFF))
            out.append(UInt8(u >> 8))
        }
        return out
    }

    /// Splits speaker audio into AUDIO TX writes of at most `maxLength`
    /// bytes, each a whole number of samples.
    static func speakerPackets(_ pcm: Data, maxLength: Int) -> [Data] {
        let size = max(2, maxLength - maxLength % 2)
        var packets: [Data] = []
        var start = pcm.startIndex
        while start < pcm.endIndex {
            let end = min(start + size, pcm.endIndex)
            packets.append(Data(pcm[start..<end]))
            start = end
        }
        return packets
    }

    /// One mono Float32 buffer for the app's mic pipeline.
    static func buffer(from samples: [Float], sampleRate: Double = sampleRate) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    /// Any audio file iOS can read (the Reply voice is MP3) as 16-bit mono
    /// PCM at `sampleRate`, ready for `speakerPackets`.
    static func speakerPCM(from encoded: Data, sampleRate: Double = sampleRate) throws -> Data {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("halo-reply-\(UUID().uuidString)")
        try encoded.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw HaloProtocolError.undecodableAudio }
        let source = file.processingFormat
        guard file.length > 0,
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(file.length)),
              let target = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let converter = AVAudioConverter(from: source, to: target)
        else { throw HaloProtocolError.undecodableAudio }
        try file.read(into: input)

        let capacity = AVAudioFrameCount(Double(input.frameLength) * sampleRate / source.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw HaloProtocolError.undecodableAudio
        }
        var fed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            if fed { outStatus.pointee = .endOfStream; return nil }
            fed = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, let channel = output.floatChannelData?[0] else {
            throw HaloProtocolError.undecodableAudio
        }
        return pcm16LE(from: Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength))))
    }
}
