import XCTest
@testable import Plyph

final class ChatGptProtocolTests: XCTestCase {
    func testBase64URLRoundTripAndStrictValidation() throws {
        let data = Data([0x00, 0xFF, 0x10, 0x20, 0xAB, 0xCD])
        let encoded = ChatGptProtocol.base64URL(data)
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertFalse(encoded.contains("/"))
        XCTAssertFalse(encoded.contains("="))
        let decoded = try ChatGptProtocol.decodeBase64URL(encoded)
        XCTAssertEqual(decoded, data)

        XCTAssertThrowsError(try ChatGptProtocol.decodeBase64URL("invalid+base64"))
        XCTAssertThrowsError(try ChatGptProtocol.decodeBase64URL(""))
    }

    func testCallbackResultValidatesStateAndClientID() throws {
        let res = try ChatGptProtocol.callbackResult(
            query: [
                "state": "abc",
                "client_id": "agent_client_123",
                "code": "auth_code_xyz",
            ],
            state: "abc",
            clientID: nil)
        XCTAssertEqual(res.clientID, "agent_client_123")
        XCTAssertEqual(res.code, "auth_code_xyz")

        XCTAssertThrowsError(try ChatGptProtocol.callbackResult(
            query: ["state": "wrong", "client_id": "c", "code": "x"],
            state: "abc"))

        XCTAssertThrowsError(try ChatGptProtocol.callbackResult(
            query: ["state": "abc", "error": "access_denied"],
            state: "abc"))
    }

    func testResponsesStreamParsesCompletedMessage() throws {
        let stream = ResponsesStream()
        try stream.feed("""
        data: {"type":"response.output_item.done","output_index":0,"item":{"type":"message","content":[{"type":"output_text","text":"Hello from ChatGPT"}]}}

        data: {"type":"response.completed","response":{"status":"completed","output":[]}}

        """)
        XCTAssertEqual(try stream.finish(), "Hello from ChatGPT")
    }

    func testResponsesStreamErrorsOnIncompleteOrFailure() throws {
        let stream = ResponsesStream()
        XCTAssertThrowsError(try stream.feed("""
        data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}

        """))
    }
}
