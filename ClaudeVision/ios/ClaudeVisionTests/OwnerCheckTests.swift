import XCTest

// Seam 2, owner check (ticket #10): a Voiceprint and an Utterance embedding in,
// accept or reject at the threshold out. Fixture embeddings are built so their
// cosine similarity to the Voiceprint is known exactly.
final class OwnerCheckTests: XCTestCase {
    private let dim = 192

    /// Unit vector along axis `i`.
    private func axis(_ i: Int) -> [Float] {
        var v = [Float](repeating: 0, count: dim)
        v[i] = 1
        return v
    }

    /// Unit vector whose cosine similarity to `axis(0)` is exactly `similarity`.
    private func utterance(similarTo similarity: Float) -> [Float] {
        var v = [Float](repeating: 0, count: dim)
        v[0] = similarity
        v[1] = (1 - similarity * similarity).squareRoot()
        return v
    }

    private var voiceprint: Voiceprint { Voiceprint(embedding: axis(0), recordedAt: Date(timeIntervalSince1970: 0)) }

    func testAcceptsAnUtteranceAboveTheThreshold() {
        let verdict = OwnerCheck.verdict(utterance: utterance(similarTo: 0.8), voiceprint: voiceprint, threshold: 0.5)
        XCTAssertTrue(verdict.isOwner)
    }

    func testAcceptsAnUtteranceExactlyAtTheThreshold() {
        // A power of two keeps the fixture exact in Float.
        let verdict = OwnerCheck.verdict(utterance: utterance(similarTo: 0.5), voiceprint: voiceprint, threshold: 0.5)
        XCTAssertTrue(verdict.isOwner, "\(verdict)")
    }

    func testRejectsAnUtteranceJustBelowTheThreshold() {
        let verdict = OwnerCheck.verdict(utterance: utterance(similarTo: 0.49), voiceprint: voiceprint, threshold: 0.5)
        XCTAssertFalse(verdict.isOwner)
        guard case .notOwner(let score) = verdict else { return XCTFail("\(verdict)") }
        XCTAssertEqual(score, 0.49, accuracy: 1e-5)
    }

    func testRejectsAnotherSpeaker() {
        let verdict = OwnerCheck.verdict(utterance: axis(7), voiceprint: voiceprint, threshold: 0.5)
        XCTAssertEqual(verdict, .notOwner(score: 0))
    }

    func testTheThresholdComesFromConfig() {
        let same = utterance(similarTo: 0.6)
        XCTAssertTrue(OwnerCheck.verdict(utterance: same, voiceprint: voiceprint, threshold: 0.55).isOwner)
        XCTAssertFalse(OwnerCheck.verdict(utterance: same, voiceprint: voiceprint, threshold: 0.65).isOwner)
    }

    func testScoreDoesNotDependOnEmbeddingLength() {
        let scaled = utterance(similarTo: 0.7).map { $0 * 3 }
        guard case .owner(let score) = OwnerCheck.verdict(utterance: scaled, voiceprint: voiceprint, threshold: 0.5)
        else { return XCTFail() }
        XCTAssertEqual(score, 0.7, accuracy: 1e-5)
    }

    func testNeverAcceptsWhatCannotBeCompared() {
        XCTAssertEqual(OwnerCheck.verdict(utterance: [], voiceprint: voiceprint, threshold: -1), .invalid)
        XCTAssertEqual(OwnerCheck.verdict(utterance: [1, 0], voiceprint: voiceprint, threshold: -1), .invalid)
        let silence = [Float](repeating: 0, count: dim)
        XCTAssertEqual(OwnerCheck.verdict(utterance: silence, voiceprint: voiceprint, threshold: -1), .invalid)
        var nan = axis(0)
        nan[3] = .nan
        XCTAssertEqual(OwnerCheck.verdict(utterance: nan, voiceprint: voiceprint, threshold: -1), .invalid)
    }

    func testEnrollmentAveragesWindowsIntoAUnitEmbedding() throws {
        let embedding = try XCTUnwrap(OwnerCheck.enrollmentEmbedding(from: [axis(0), axis(1)]))
        XCTAssertEqual(embedding[0], 1 / Float(2).squareRoot(), accuracy: 1e-6)
        XCTAssertEqual(embedding[1], 1 / Float(2).squareRoot(), accuracy: 1e-6)
        XCTAssertNil(OwnerCheck.enrollmentEmbedding(from: []))
        XCTAssertNil(OwnerCheck.enrollmentEmbedding(from: [axis(0), [1, 0]]))
    }

    func testEnrollmentWindowsDropAShortTail() {
        XCTAssertEqual(OwnerCheck.enrollmentWindows(sampleCount: 24, windowLength: 10), [0..<10, 10..<20])
        XCTAssertEqual(OwnerCheck.enrollmentWindows(sampleCount: 25, windowLength: 10), [0..<10, 10..<20, 20..<25])
        XCTAssertEqual(OwnerCheck.enrollmentWindows(sampleCount: 0, windowLength: 10), [])
    }

    func testOwnerOnlyListeningIsOffByDefaultAndOldSettingsStillLoad() throws {
        XCTAssertFalse(OwnerVoiceConfig().enabled)
        let decoded = try JSONDecoder().decode(OwnerVoiceConfig.self, from: Data(#"{"enabled":true}"#.utf8))
        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.threshold, OwnerVoiceConfig().threshold)
    }

    // MARK: - Trimming the Utterance to its words

    func testTrimsTheSilenceBeforeAndAfterTheWords() {
        // 20 s of waiting, then words from 20.0 s to 21.0 s, at 100 samples/s.
        let spans = [SpeechSpan(start: 20.0, duration: 0.4), SpeechSpan(start: 20.5, duration: 0.5)]
        let range = OwnerCheck.speechSampleRange(spans: spans, pad: 0.3, sampleRate: 100, firstSample: 0, sampleCount: 2_300)
        XCTAssertEqual(range, 1_970..<2_130)
    }

    func testTrimAccountsForAudioDroppedFromTheFront() {
        // The buffer dropped the first 1,000 samples: index 0 is 10 s in.
        let spans = [SpeechSpan(start: 20.0, duration: 1.0)]
        let range = OwnerCheck.speechSampleRange(spans: spans, pad: 0, sampleRate: 100, firstSample: 1_000, sampleCount: 1_300)
        XCTAssertEqual(range, 1_000..<1_100)
    }

    func testTrimIsClampedToTheAudio() {
        let spans = [SpeechSpan(start: 0.1, duration: 2.0)]
        let range = OwnerCheck.speechSampleRange(spans: spans, pad: 0.5, sampleRate: 100, firstSample: 0, sampleCount: 150)
        XCTAssertEqual(range, 0..<150)
    }

    func testNoTrimWithoutUsableWordTimings() {
        XCTAssertNil(OwnerCheck.speechSampleRange(spans: [], pad: 0.3, sampleRate: 100, firstSample: 0, sampleCount: 100))
        XCTAssertNil(OwnerCheck.speechSampleRange(spans: [SpeechSpan(start: 0, duration: 0)], pad: 0.3,
                                                   sampleRate: 100, firstSample: 0, sampleCount: 100))
        // Words entirely before the kept audio.
        XCTAssertNil(OwnerCheck.speechSampleRange(spans: [SpeechSpan(start: 1, duration: 1)], pad: 0,
                                                   sampleRate: 100, firstSample: 1_000, sampleCount: 100))
    }

    // MARK: - Leaving silence out of the Voiceprint

    func testEnrollmentSkipsSilentWindows() {
        let loud = (0..<10).map { $0 % 2 == 0 ? Float(0.2) : -0.2 }
        let quiet = [Float](repeating: 0.0005, count: 10)
        let soft = [Float](repeating: 0.1, count: 10)
        let samples = loud + quiet + soft
        let windows = OwnerCheck.enrollmentWindows(sampleCount: samples.count, windowLength: 10)
        XCTAssertEqual(OwnerCheck.voicedWindows(windows, in: samples), [0..<10, 20..<30])
    }

    func testEnrollmentOfOnlySilenceHasNoWindows() {
        let silence = [Float](repeating: 0, count: 30)
        let windows = OwnerCheck.enrollmentWindows(sampleCount: 30, windowLength: 10)
        XCTAssertEqual(OwnerCheck.voicedWindows(windows, in: silence), [])
        XCTAssertNil(OwnerCheck.enrollmentEmbedding(from: []))
    }
}
