import XCTest

/// The language the app hears and speaks, for the phone's language and the ones
/// Apple can hear and speak (two short lists here).
final class SpeechLanguageTests: XCTestCase {
    private let recognizers = ["en-US", "en-GB", "fr-FR", "fr-BE", "nl-NL", "nl-BE", "de-DE", "zh-CN", "zh-TW", "ca-ES"]
    private let voices = ["en-US", "en-GB", "fr-FR", "nl-NL", "nl-BE", "de-DE", "zh-CN", "zh-TW", "bg-BG"]

    private func language(on phone: String) -> SpeechLanguage {
        SpeechLanguage.choose(phone: phone, recognizers: recognizers, voices: voices)
    }

    func testThePhonesLanguageIsHeardAndSpoken() {
        XCTAssertEqual(language(on: "fr-FR"), SpeechLanguage(recognizer: "fr-FR", voice: "fr-FR"))
        XCTAssertEqual(language(on: "nl-BE"), SpeechLanguage(recognizer: "nl-BE", voice: "nl-BE"))
        XCTAssertEqual(language(on: "en-GB"), SpeechLanguage(recognizer: "en-GB", voice: "en-GB"))
    }

    func testAnotherRegionOfTheLanguageIsUsedWhereThePhonesIsMissing() {
        XCTAssertEqual(language(on: "fr-BE"), SpeechLanguage(recognizer: "fr-BE", voice: "fr-FR"))
        XCTAssertEqual(language(on: "de-LU"), SpeechLanguage(recognizer: "de-DE", voice: "de-DE"))
        XCTAssertEqual(language(on: "zh-Hans-SG"), SpeechLanguage(recognizer: "zh-CN", voice: "zh-CN"))
    }

    /// Hearing one language and speaking another would confuse everyone.
    func testEnglishIsUsedForBothWhenOneIsMissing() {
        let english = SpeechLanguage(recognizer: "en-US", voice: "en-US")
        XCTAssertEqual(language(on: "bg-BG"), english, "a Bulgarian voice, but no recognizer")
        XCTAssertEqual(language(on: "ca-ES"), english, "a Catalan recognizer, but no voice")
        XCTAssertEqual(language(on: "gl-ES"), english, "neither for Galician")
    }
}
