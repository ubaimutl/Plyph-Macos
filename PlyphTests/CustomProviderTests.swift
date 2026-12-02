import XCTest
@testable import Plyph

final class CustomProviderTests: XCTestCase {
    func testCustomProviderStoreRoundTrip() {
        let profile = CustomProviderProfile(
            id: "custom:lmstudio",
            name: "LM Studio (local)",
            url: "http://127.0.0.1:1234/v1",
            model: "qwen2.5-7b",
            advanced: ProviderAdvancedOptions(
                temperature: 0.3,
                reasoningEffort: "low",
                extraParametersJSON: "{\"top_p\":0.9}"),
            hasCustomHeaders: true)
        let encoded = CustomProviderStore.encode([profile])
        let decoded = CustomProviderStore.decode(encoded)
        XCTAssertEqual(decoded, [profile])
    }

    func testValidateURLRejectsInvalidSchemesAndQueries() throws {
        XCTAssertEqual(
            try CustomProviderProfile.validateURL("http://127.0.0.1:1234/v1/"),
            "http://127.0.0.1:1234/v1")
        XCTAssertThrowsError(try CustomProviderProfile.validateURL("ftp://example.com/v1"))
        XCTAssertThrowsError(try CustomProviderProfile.validateURL("https://example.com/v1?key=1"))
        XCTAssertThrowsError(try CustomProviderProfile.validateURL("not a url"))
    }

    func testAdvancedOptionsRejectsReservedParametersAndInvalidTemperature() {
        let reserved = ProviderAdvancedOptions(
            temperature: 0.7,
            reasoningEffort: nil,
            extraParametersJSON: "{\"model\":\"override\"}")
        XCTAssertThrowsError(try reserved.validate())

        let badTemp = ProviderAdvancedOptions(temperature: 3.5, reasoningEffort: nil, extraParametersJSON: nil)
        XCTAssertThrowsError(try badTemp.validate())
    }

    func testHeadersValidationRejectsForbiddenAndDuplicateHeaders() throws {
        let ok = try CustomProviderProfile.validateHeadersJSON("{\"X-Custom-Header\":\"abc\"}")
        XCTAssertEqual(ok, ["X-Custom-Header": "abc"])
        XCTAssertThrowsError(try CustomProviderProfile.validateHeadersJSON("{\"Host\":\"evil\"}"))
        XCTAssertThrowsError(try CustomProviderProfile.validateHeadersJSON("{\"X-A\":\"1\",\"x-a\":\"2\"}"))
    }

    @MainActor
    func testResultSessionRevisionsAndAutoEnlarge() {
        let session = ResultSession(
            initialResult: "First version",
            actionTitle: "Rewrite",
            actionIconName: "square.and.pencil",
            providerBadge: "Groq · gpt-oss-20b",
            originalText: "Original text",
            showChanges: false,
            canReplace: true,
            replaceDisabledReason: nil,
            anchorPoint: .zero,
            selectionRect: nil,
            onRefine: nil,
            onDiscuss: nil,
            onReplace: { _ in },
            onCopy: { _ in },
            onCancel: {})

        XCTAssertTrue(session.hasOriginalDiff)
        session.revisions.append("Second version")
        session.revisionIndex = 1
        XCTAssertEqual(session.currentText, "Second version")
        session.switchRevision(by: -1)
        XCTAssertEqual(session.currentText, "First version")

        XCTAssertFalse(ResultSession.shouldAutoEnlarge("Short result", modePreference: "auto"))
        XCTAssertTrue(ResultSession.shouldAutoEnlarge(String(repeating: "a", count: 800), modePreference: "auto"))
        XCTAssertFalse(ResultSession.shouldAutoEnlarge(String(repeating: "a", count: 800), modePreference: "compact"))
    }
}
