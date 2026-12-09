import XCTest

// Seam 2: the phone's side of Look (ticket #6). FrameRequest.swift is compiled
// into this bundle (see project.yml).
final class FrameRequestTests: XCTestCase {
    func testReadsAFrameRequest() {
        let req = FrameRequest(json: ["type": "frame_request", "id": "vc1-1", "detail": "high"])
        XCTAssertEqual(req?.id, "vc1-1")
        XCTAssertEqual(req?.detail, .high)
    }

    func testMissingOrUnknownDetailIsNormal() {
        XCTAssertEqual(FrameRequest(json: ["type": "frame_request", "id": "a"])?.detail, .normal)
        XCTAssertEqual(FrameRequest(json: ["type": "frame_request", "id": "a", "detail": "ultra"])?.detail, .normal)
    }

    func testOtherMessagesAreNotFrameRequests() {
        XCTAssertNil(FrameRequest(json: ["type": "reply", "id": "a", "text": "hi"]))
        XCTAssertNil(FrameRequest(json: ["type": "frame_request"]))
        XCTAssertNil(FrameRequest(json: ["type": "frame_request", "id": ""]))
    }

    func testHighDetailAsksForALargerFrame() {
        let normal = FrameRequest(json: ["type": "frame_request", "id": "a"])!
        let high = FrameRequest(json: ["type": "frame_request", "id": "a", "detail": "high"])!
        XCTAssertEqual(normal.longEdge(normal: 1024), 1024)
        XCTAssertEqual(high.longEdge(normal: 1024), FrameRequest.highDetailLongEdge)
        XCTAssertEqual(high.longEdge(normal: 4000), 4000) // never smaller than the usual Frame
    }

    func testAnswerCarriesTheRequestIdAndTheImage() {
        let req = FrameRequest(json: ["type": "frame_request", "id": "vc9-3", "detail": "high"])!
        let msg = req.answer(image: Data([1, 2, 3]), source: "rayban")
        XCTAssertEqual(msg["type"] as? String, "frame")
        XCTAssertEqual(msg["request_id"] as? String, "vc9-3")
        XCTAssertEqual(msg["detail"] as? String, "high")
        XCTAssertEqual(msg["source"] as? String, "rayban")
        XCTAssertEqual(msg["image"] as? String, Data([1, 2, 3]).base64EncodedString())
    }

    func testAHighRequestAnsweredWithTheUsualFrameSaysNormal() {
        let req = FrameRequest(json: ["type": "frame_request", "id": "a", "detail": "high"])!
        XCTAssertEqual(req.answer(image: Data([1]), source: "iphone", sent: .normal)["detail"] as? String, "normal")
    }

    func testNoFrameAnswerIsValidJSONWithANullImage() throws {
        let req = FrameRequest(json: ["type": "frame_request", "id": "vc2-1"])!
        let data = try JSONSerialization.data(withJSONObject: req.noFrameAnswer())
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(back["type"] as? String, "frame")
        XCTAssertEqual(back["request_id"] as? String, "vc2-1")
        XCTAssertTrue(back["image"] is NSNull)
    }
}
