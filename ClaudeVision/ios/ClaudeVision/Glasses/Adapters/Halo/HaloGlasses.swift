import AVFoundation
import Combine
import UIKit

/// Brilliant Labs Halo over native BLE (ticket #19): one 640x480 photo per
/// Look, the Halo mic as 16 kHz PCM, and the Reply voice on its
/// bone-conduction speakers. Halo has no Swift SDK; this is a CoreBluetooth
/// port of its documented protocol (`HaloProtocol`, `HaloLuaApp`).
@MainActor
final class HaloGlasses: ObservableObject, Glasses {
    let id = "halo"
    let displayName = "Brilliant Labs Halo"
    let icon = "eyeglasses"
    /// The channel server treats "rayban" as "glasses".
    let channelSource = "rayban"
    let capabilities = GlassesCapabilities(
        camera: .photoPerLook, mic: .pcmStream, speaker: .device,
        maxPhotoSize: CGSize(width: 640, height: 480), isWearable: true
    )

    @Published private(set) var connectionStatus: GlassesStatus = .disconnected
    @Published private(set) var latestImage: UIImage?

    private let transport: HaloTransport
    /// Plays the Reply voice at real-time speed (the app) or as fast as the
    /// transport takes it (tests).
    private let realTime: Bool
    private let replyTimeout: TimeInterval
    private var maxLength = 20
    private var connectTask: Task<Void, Never>?

    private let printReply = HaloReply<String>()
    private let photoReply = HaloReply<Data>()
    private var photo = HaloPhotoAssembler()
    private var lookInFlight = false
    private var mic: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var micSession = 0
    private var playbackSession = 0

    /// Speaker volume, 0...100.
    var volume: UInt8 = 80
    /// Camera quality index, 0...4 (HIGH by default, about 47 KB a photo).
    var photoQuality: UInt8 = 3

    init(transport: HaloTransport? = nil, realTime: Bool = true, replyTimeout: TimeInterval = 10) {
        self.transport = transport ?? CoreBluetoothHaloTransport()
        self.realTime = realTime
        self.replyTimeout = replyTimeout
        self.transport.onPacket = { [weak self] in self?.handle($0) }
        self.transport.onDisconnect = { [weak self] in self?.linkDropped() }
    }

    // MARK: State

    var status: GlassesStatus { connectionStatus }
    var statusPublisher: AnyPublisher<GlassesStatus, Never> { $connectionStatus.eraseToAnyPublisher() }

    func start() throws {
        switch connectionStatus {
        case .connecting, .connected: return
        default: break
        }
        connectionStatus = .connecting
        connectTask = Task { [weak self] in await self?.connect() }
    }

    func stop() {
        connectTask?.cancel()
        connectTask = nil
        endSession()
        transport.disconnect()
        connectionStatus = .disconnected
    }

    /// Connects, uploads the Lua app and starts it.
    private func connect() async {
        do {
            maxLength = try await transport.connect()
            try Task.checkCancellation()
            // Stop whatever runs on Halo (e.g. a main.lua loop) to get the REPL.
            try await transport.writeLua(HaloControl.interrupt)
            try await Task.sleep(nanoseconds: realTime ? 200_000_000 : 0)
            for statement in HaloLuaApp.uploadStatements(maxLength: maxLength) {
                try await lua(statement, expect: HaloLuaApp.okLine)
            }
            try await lua(HaloLuaApp.runStatement, expect: HaloLuaApp.readyLine)
            try Task.checkCancellation()
            connectionStatus = .connected
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            transport.disconnect()
            connectionStatus = .error(error.localizedDescription)
        }
    }

    /// Runs one Lua statement and waits for it to print `expect`, skipping
    /// a few stray lines (e.g. the error an interrupted script prints).
    private func lua(_ statement: String, expect: String) async throws {
        printReply.arm()
        try await transport.writeLua(Data(statement.utf8))
        for _ in 0..<5 {
            if try await printReply.wait(timeout: replyTimeout) == expect { return }
            printReply.arm()
        }
        throw HaloLinkError.timeout
    }

    private func linkDropped() {
        connectTask?.cancel()
        connectTask = nil
        endSession()
        connectionStatus = .disconnected
    }

    /// Fails what waits on Halo and ends the mic stream, so the app goes back
    /// to the iPhone mic.
    private func endSession() {
        printReply.finish(.failure(GlassesError.notConnected))
        photoReply.finish(.failure(GlassesError.notConnected))
        mic?.finish()
        mic = nil
        playbackSession += 1
    }

    // MARK: Packets

    private func handle(_ packet: Data) {
        let message: HaloMessage
        do {
            message = try HaloMessage.decode(packet)
        } catch {
            // A malformed packet spoils a photo in flight; anything else is dropped.
            photoReply.finish(.failure(error))
            return
        }
        switch message {
        case .print(let text):
            printReply.finish(.success(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        case .imageChunk(let chunk):
            do { try photo.append(chunk) } catch { photoReply.finish(.failure(error)) }
        case .imageEnd:
            photoReply.finish(Result { try photo.finish() })
        case .audioChunk(let pcm):
            guard let mic, let samples = try? HaloPCM.samples(fromPCM16LE: pcm),
                  let buffer = HaloPCM.buffer(from: samples) else { return }
            mic.yield(buffer)
        case .audioEnd:
            mic?.finish()
            mic = nil
        }
    }

    // MARK: Camera

    var preview: GlassesPreview { .images }
    var latestPreviewImage: UIImage? { latestImage }
    var previewImagePublisher: AnyPublisher<UIImage?, Never> { $latestImage.eraseToAnyPublisher() }

    func look() async throws -> UIImage {
        guard connectionStatus.isConnected else { throw GlassesError.notConnected }
        while lookInFlight { try await Task.sleep(nanoseconds: 20_000_000) }
        lookInFlight = true
        defer { lookInFlight = false }

        photo = HaloPhotoAssembler()
        photoReply.arm()
        try await transport.writeLua(HaloCommand.capture(quality: photoQuality).packet)
        let jpeg = try await photoReply.wait(timeout: replyTimeout)
        guard let image = UIImage(data: jpeg) else { throw HaloProtocolError.notAJPEG }
        latestImage = image
        return image
    }

    // MARK: Mic

    func micBuffers() -> AsyncStream<AVAudioPCMBuffer>? {
        guard connectionStatus.isConnected else { return nil }
        mic?.finish()
        micSession += 1
        let session = micSession
        let (stream, continuation) = AsyncStream<AVAudioPCMBuffer>.makeStream()
        mic = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.micEnded(session) }
        }
        Task { try? await transport.writeLua(HaloCommand.micStart(sampleRateKHz: 16).packet) }
        return stream
    }

    private func micEnded(_ session: Int) {
        guard session == micSession else { return }
        mic = nil
        guard connectionStatus.isConnected else { return }
        Task { try? await transport.writeLua(HaloCommand.micStop.packet) }
    }

    // MARK: Speaker

    func play(audio: Data) async throws {
        guard connectionStatus.isConnected else { throw GlassesError.notConnected }
        playbackSession += 1
        let session = playbackSession
        let pcm = try await Task.detached { try HaloPCM.speakerPCM(from: audio) }.value
        let packets = HaloPCM.speakerPackets(pcm, maxLength: min(maxLength, 240))

        try await transport.writeLua(HaloCommand.speakerStart(sampleRateKHz: 16, volume: volume).packet)
        let bytesPerSecond = HaloPCM.sampleRate * 2
        let started = Date()
        var sent = 0
        for packet in packets {
            guard session == playbackSession else { break }
            if realTime {
                // Stay at most 250 ms ahead of the speaker.
                let ahead = Double(sent) / bytesPerSecond - Date().timeIntervalSince(started)
                if ahead > 0.25 { try await Task.sleep(nanoseconds: UInt64((ahead - 0.25) * 1_000_000_000)) }
            }
            try await transport.writeAudio(packet)
            sent += packet.count
        }
        if realTime, session == playbackSession {
            let left = Double(sent) / bytesPerSecond - Date().timeIntervalSince(started)
            if left > 0 { try await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
        }
        if connectionStatus.isConnected {
            try? await transport.writeLua(HaloCommand.speakerStop.packet)
        }
    }

    func stopPlayback() {
        playbackSession += 1
        guard connectionStatus.isConnected else { return }
        Task { try? await transport.writeLua(HaloCommand.speakerStop.packet) }
    }
}

/// One reply awaited from Halo: armed before the request is written (the
/// reply can land during the write), then awaited with a timeout.
@MainActor
final class HaloReply<Value> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var early: Result<Value, Error>?
    private var armed = false
    private var generation = 0

    func arm() {
        generation += 1
        armed = true
        early = nil
    }

    func wait(timeout: TimeInterval) async throws -> Value {
        if let early {
            self.early = nil
            armed = false
            return try early.get()
        }
        let current = generation
        return try await withCheckedThrowingContinuation { c in
            continuation = c
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, self.generation == current else { return }
                self.finish(.failure(HaloLinkError.timeout))
            }
        }
    }

    func finish(_ result: Result<Value, Error>) {
        guard armed else { return }
        guard let c = continuation else {
            if early == nil { early = result }
            return
        }
        continuation = nil
        armed = false
        generation += 1
        c.resume(with: result)
    }
}
