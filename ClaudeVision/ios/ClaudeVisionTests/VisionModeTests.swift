import XCTest
@testable import ClaudeVision

// Seam 2 starts here (spec #2, ticket #3): pure Swift units tested without screens.
final class VisionModeTests: XCTestCase {
    func testModesAreEqualWhenTheirIdsMatch() {
        let renamed = VisionMode(
            id: VisionMode.general.id,
            name: "Renamed",
            icon: "star",
            color: "#000000",
            systemPrompt: "",
            quickActions: [],
            isBuiltIn: false
        )
        XCTAssertEqual(renamed, VisionMode.general)
        XCTAssertNotEqual(VisionMode.general, VisionMode.mechanic)
    }
}
