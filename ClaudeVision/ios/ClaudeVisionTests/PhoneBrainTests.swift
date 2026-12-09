import XCTest

/// Phone-only Brain (#32): runtime choice, prompt building and the
/// download-size gate. Host-less: no model, no network.
final class PhoneBrainTests: XCTestCase {

    // MARK: - Runtime

    func testAppleModelAnswersWhenReadyOnIOS27() {
        XCTAssertEqual(PhoneRuntime.choose(osMajorVersion: 27, appleModel: .available), .appleOnDevice)
    }

    func testMLXModelAnswersWhenAppleModelCant() {
        for state in [AppleModelState.notEnabled, .notReady, .deviceNotEligible, .noImageInput] {
            XCTAssertEqual(PhoneRuntime.choose(osMajorVersion: 28, appleModel: state), .mlx(.default), "\(state)")
        }
    }

    func testOlderIOSHasNoPhoneBrain() {
        guard case .unsupported(let reason) = PhoneRuntime.choose(osMajorVersion: 26, appleModel: .available) else {
            return XCTFail("iOS 26 can't send images through Foundation Models")
        }
        XCTAssertTrue(reason.contains("iOS 27"))
    }

    // MARK: - Download-size gate

    private let size: Int64 = 1_261_853_827
    private let plenty: Int64 = 50_000_000_000

    func testAsksFirstWithTheSize() {
        let gate = DownloadGate.decide(sizeBytes: size, freeBytes: plenty, online: true, downloaded: false, userConfirmedSize: nil)
        XCTAssertEqual(gate, .confirm(sizeBytes: size))
    }

    func testStartsOnlyAfterTheShownSizeIsConfirmed() {
        let gate = DownloadGate.decide(sizeBytes: size, freeBytes: plenty, online: true, downloaded: false, userConfirmedSize: size)
        XCTAssertEqual(gate, .start(sizeBytes: size))
    }

    func testABiggerDownloadThanTheOneConfirmedAsksAgain() {
        let gate = DownloadGate.decide(sizeBytes: size, freeBytes: plenty, online: true, downloaded: false, userConfirmedSize: size - 1)
        XCTAssertEqual(gate, .confirm(sizeBytes: size))
    }

    func testNeverStartsWithAnUnknownSize() {
        for unknown in [nil, Int64(0)] {
            let gate = DownloadGate.decide(sizeBytes: unknown, freeBytes: plenty, online: true, downloaded: false, userConfirmedSize: size)
            XCTAssertEqual(gate, .sizeUnknown)
        }
    }

    func testWaitsForTheInternet() {
        let gate = DownloadGate.decide(sizeBytes: size, freeBytes: plenty, online: false, downloaded: false, userConfirmedSize: size)
        XCTAssertEqual(gate, .offline)
    }

    func testDownloadsOnlyOnce() {
        let gate = DownloadGate.decide(sizeBytes: size, freeBytes: plenty, online: false, downloaded: true, userConfirmedSize: nil)
        XCTAssertEqual(gate, .alreadyDownloaded)
    }

    func testNeedsTheFilesPlusHeadroomFree() {
        let tight = size + DownloadGate.headroomBytes - 1
        XCTAssertEqual(
            DownloadGate.decide(sizeBytes: size, freeBytes: tight, online: true, downloaded: false, userConfirmedSize: size),
            .notEnoughSpace(sizeBytes: size, freeBytes: tight)
        )
        XCTAssertEqual(
            DownloadGate.decide(sizeBytes: size, freeBytes: tight + 1, online: true, downloaded: false, userConfirmedSize: size),
            .start(sizeBytes: size)
        )
    }

    func testUnknownFreeSpaceDoesNotBlock() {
        let gate = DownloadGate.decide(sizeBytes: size, freeBytes: nil, online: true, downloaded: false, userConfirmedSize: nil)
        XCTAssertEqual(gate, .confirm(sizeBytes: size))
    }

    func testSizeTextIsReadable() {
        XCTAssertTrue(DownloadGate.sizeText(size).contains("GB"))
    }

    // MARK: - Download size from the Hub

    func testDownloadSizeSumsTheFilesTheLoaderFetches() throws {
        let json = """
        {"sha":"01af461c","siblings":[
          {"rfilename":".gitattributes","size":1570},
          {"rfilename":"README.md","size":565},
          {"rfilename":"config.json","size":1408},
          {"rfilename":"merges.txt","size":1671853},
          {"rfilename":"model.safetensors","size":1245868907},
          {"rfilename":"tokenizer.json","size":11420371}
        ]}
        """
        let size = PhoneModel.downloadSize(fromHubInfo: Data(json.utf8))
        XCTAssertEqual(size, 1408 + 1_671_853 + 1_245_868_907 + 11_420_371)
    }

    func testDownloadSizeIsNilWithoutSizes() {
        let json = #"{"siblings":[{"rfilename":"model.safetensors"}]}"#
        XCTAssertNil(PhoneModel.downloadSize(fromHubInfo: Data(json.utf8)))
        XCTAssertNil(PhoneModel.downloadSize(fromHubInfo: Data("not json".utf8)))
    }

    func testDefaultModelIsPinnedAndLicensed() {
        let model = PhoneModel.default
        XCTAssertEqual(model.revision.count, 40, "a full commit sha, never a branch")
        XCTAssertEqual(model.license, "Apache-2.0")
        XCTAssertTrue(model.hubInfoURL.absoluteString.contains(model.revision))
        XCTAssertGreaterThan(model.knownSizeBytes, 0)
    }

    // MARK: - Prompt

    func testInstructionsAskForShortSpokenAnswersAndCarryTheMode() {
        let text = PhonePrompt.instructions(modeName: "Shopping", modeContext: "  Compare prices.  ")
        XCTAssertTrue(text.contains("one to three short sentences"))
        XCTAssertTrue(text.contains("No markdown"))
        XCTAssertTrue(text.hasSuffix("Mode Shopping: Compare prices."))
    }

    func testInstructionsSkipAnEmptyMode() {
        let text = PhonePrompt.instructions(modeName: "General", modeContext: " \n")
        XCTAssertFalse(text.contains("Mode"))
    }

    func testPromptSaysWhetherThereIsAPicture() {
        XCTAssertEqual(PhonePrompt.prompt(question: "What is this?", hasImage: true),
                       "The picture is what the glasses see now.\nWhat is this?")
        XCTAssertEqual(PhonePrompt.prompt(question: " What time is it? ", hasImage: false),
                       "No picture this time.\nWhat time is it?")
    }

    func testLongInputIsCutOnAWordBoundary() {
        let long = String(repeating: "word ", count: 400)
        let prompt = PhonePrompt.prompt(question: long, hasImage: false)
        let question = prompt.components(separatedBy: "\n")[1]
        XCTAssertLessThanOrEqual(question.count, PhonePrompt.maxQuestion + 1)
        XCTAssertTrue(question.hasSuffix("word…"))

        let context = String(repeating: "x", count: 2000)
        let instructions = PhonePrompt.instructions(modeName: "M", modeContext: context)
        XCTAssertTrue(instructions.contains(String(repeating: "x", count: PhonePrompt.maxModeContext) + "…"))
    }

    func testPhoneIsAlwaysTheLastStepOfTheOrder() {
        let order = BrainRouter.defaultOrder(chosen: .claudeCode, offered: [])
        XCTAssertEqual(order.last, .phone)
    }
}
