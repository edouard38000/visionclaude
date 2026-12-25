import Network
import XCTest

/// Asking something while an earlier question has no answer. The app waits for
/// one answer at a time, and Claude may never give it (the connection dropped,
/// its terminal was closed), so that question must not make the app ignore every
/// later one. The session talks to a real WebSocket server inside the test.
@MainActor
final class SessionQuestionTests: XCTestCase {
    private var channel: FakeChannel!
    private var recognizer: ScriptedRecognizer!
    private var glasses: FakePhoneGlasses!
    private var session: SessionViewModel!
    private var voice: SilentVoice { session.speechManager as! SilentVoice }

    override func setUp() async throws {
        FakeComputer.start(.channel)
        channel = try FakeChannel()
        await waitUntil("the channel has a port") { channel.port != 0 }
        var config = ClaudeConfig()
        config.gatewayHost = "127.0.0.1"
        config.gatewayPort = channel.port
        recognizer = ScriptedRecognizer()
        glasses = FakePhoneGlasses()
        session = makeSession(config: config, recognizer: recognizer, glasses: glasses).session
        await connect()
    }

    override func tearDown() async throws {
        session.disconnect()
        channel.stop()
        FakeComputer.stop()
    }

    private func connect() async {
        await session.connect()
        await waitUntil("the session is connected") { session.isConnected && session.state == .idle }
    }

    /// Says `question`. The app hears it only if it listens, and Claude gets it
    /// only if the app isn't waiting for an answer.
    private func say(_ question: String, file: StaticString = #filePath, line: UInt = #line) async {
        recognizer.hear(question)
        await waitUntil("Claude got \"\(question)\"", file: file, line: line) { channel.questions.last == question }
    }

    private func ask(_ question: String, file: StaticString = #filePath, line: UInt = #line) async {
        session.startListening()
        await say(question, file: file, line: line)
    }

    // MARK: The next question is heard

    func testAfterALostConnection() async {
        await ask("What is this?")

        channel.hangUp()
        await waitUntil("the app stopped waiting for the answer") { !session.isProcessing }
        XCTAssertEqual(session.state, .disconnected)

        await waitUntil("the app connected again by itself") { session.bridge.isConnected }
        await ask("And now?")
    }

    func testAfterDisconnecting() async {
        await ask("What is this?")

        session.disconnect()
        XCTAssertFalse(session.isProcessing)

        await connect()
        await ask("And now?")
    }

    func testAfterConnectingAgain() async {
        await ask("What is this?")

        await connect()

        XCTAssertFalse(session.isProcessing)
        await ask("And now?")
    }

    func testAfterStartingANewConversation() async {
        await ask("What is this?")

        await session.resetConversation()

        XCTAssertFalse(session.isProcessing)
        await ask("And now?")
    }

    func testAfterATapOnTheMic() async {
        await ask("What is this?")
        XCTAssertEqual(session.state, .thinking)

        session.toggleListening()

        XCTAssertEqual(session.state, .listening)
        await say("And now?")
    }

    func testATypedQuestionIsSentRightAway() async {
        await ask("What is this?")

        await session.sendText("And now?")

        await waitUntil("Claude got both") { channel.questions == ["What is this?", "And now?"] }
    }

    // MARK: A question that can't be sent

    private static let notSent = "Your question didn't reach the computer. Check the connection, then ask again."

    func testAQuestionSentAfterTheConnectionDroppedSaysSo() async {
        channel.hangUp()
        await waitUntil("the app noticed") { !session.bridge.isConnected }

        await session.sendText("What is this?")

        await waitUntil("the app says it wasn't sent") { session.transcript.last?.text == Self.notSent }
        XCTAssertFalse(session.isProcessing)
    }

    func testAQuestionAskedWithoutAConnectionSaysSo() async {
        session.disconnect()

        await session.sendText("What is this?")

        await waitUntil("the app says it wasn't sent") { session.transcript.last?.text == Self.notSent }
        XCTAssertFalse(session.isProcessing)
        XCTAssertEqual(session.state, .disconnected)
    }

    // MARK: What stays one at a time

    /// The app gave up on the first question and listens again when its answer
    /// comes after all.
    func testALateAnswerIsSpokenWithoutTheAppListeningToItself() async {
        await ask("What is this?")
        session.toggleListening()

        channel.reply("A red mug.")

        await waitUntil("the answer is spoken") { voice.said == ["A red mug."] }
        XCTAssertEqual(session.transcript.last?.text, "A red mug.")
        XCTAssertFalse(session.speechManager.isListening, "it would hear its own voice as the next question")
        voice.finish()
        await waitUntil("the app listens again") { session.state == .listening }
    }

    /// In QR Scanner mode a code is asked about by itself, and the camera
    /// reports a code that stays in view again every few seconds.
    func testACodeThatStaysInViewIsAskedAboutOnce() async {
        session.modeManager.activeMode = .qrScanner
        glasses.see(code: "https://example.com")
        await waitUntil("Claude got the code") { channel.questions.count == 1 }

        glasses.see(code: "https://example.com")
        await mainRunLoopTurn()

        await session.sendText("And now?")
        await waitUntil("Claude got the typed question") { channel.questions.last == "And now?" }
        XCTAssertEqual(channel.questions.count, 2)
    }

    /// In the other modes the app offers to ask about the code.
    func testADoubleTapOnACodeAsksOnce() async throws {
        glasses.see(code: "https://example.com")
        await waitUntil("the app offers to ask about the code") { session.codeToastDetectedCode != nil }
        let code = try XCTUnwrap(session.codeToastDetectedCode)

        session.sendCodeToChat(code)
        session.sendCodeToChat(code)
        await waitUntil("Claude got the code") { channel.questions.count == 1 }

        await session.sendText("And now?")
        await waitUntil("Claude got the typed question") { channel.questions.last == "And now?" }
        XCTAssertEqual(channel.questions.count, 2)
    }

    /// The phone's own model refuses a second question while it answers one, and
    /// it always finishes, so there is nothing to give up on.
    func testThePhonesOwnModelGetsOneQuestionAtATime() async {
        var config = ClaudeConfig()
        config.brain = .phone
        let session = makeSession(config: config).session
        await session.connect()
        let first = Task { await session.sendText("What is this?") }
        await waitUntil("the phone's model thinks") { session.phoneBrain.questions.count == 1 }

        let second = Task { await session.sendText("And now?") }
        await mainRunLoopTurn()
        session.phoneBrain.finishThinking()
        await first.value
        await second.value

        XCTAssertEqual(session.phoneBrain.questions, ["What is this?"])
        XCTAssertEqual(session.transcript.last?.text, "An answer from the phone.")
    }
}

/// Claude Code's channel on this machine: a WebSocket server that greets each
/// phone like the real one, keeps the questions it gets, and answers when the
/// test says so. Everything runs on the main queue.
private final class FakeChannel: @unchecked Sendable {
    private let listener: NWListener
    private var phones: [NWConnection] = []
    private(set) var questions: [String] = []

    init() throws {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] phone in self?.greet(phone) }
        listener.start(queue: .main)
    }

    /// 0 until the server is ready.
    var port: Int { Int(listener.port?.rawValue ?? 0) }

    func reply(_ text: String) {
        for phone in phones { send(["type": "reply", "id": "r1", "text": text], to: phone) }
    }

    /// Drops every connection, as when Claude's terminal is closed. The next one is welcome.
    func hangUp() {
        for phone in phones { phone.cancel() }
        phones = []
    }

    func stop() {
        listener.cancel()
        hangUp()
    }

    private func greet(_ phone: NWConnection) {
        phones.append(phone)
        phone.start(queue: .main)
        send(["type": "status", "status": "connected"], to: phone)
        receive(from: phone)
    }

    private func receive(from phone: NWConnection) {
        phone.receiveMessage { [weak self] data, _, _, error in
            guard let self, error == nil else { return }
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let text = json["text"] as? String {
                // After the mode's instructions: "[Mode: …] …\n\nUser: <question>".
                self.questions.append(text.components(separatedBy: "\n\nUser: ").last ?? text)
            }
            self.receive(from: phone)
        }
    }

    private func send(_ json: [String: Any], to phone: NWConnection) {
        let context = NWConnection.ContentContext(
            identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]
        )
        phone.send(content: try? JSONSerialization.data(withJSONObject: json), contentContext: context,
                   completion: .idempotent)
    }
}
