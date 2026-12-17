import Foundation
import Testing
@testable import StellwerkCore

private let token = "00000000-0000-4000-8000-0000000000aa"
private let stopPayload = #"{"session_id":"00000001-0000-4000-8000-000000000001","hook_event_name":"Stop","last_assistant_message":"done"}"#
private let statusPayload = """
{"session_id":"00000001-0000-4000-8000-000000000001","model":{"id":"claude-haiku-5-5","display_name":"Haiku"},\
"cost":{"total_cost_usd":0.42}}
"""

private func decode(_ text: String) throws -> BridgeMessage {
    try BridgeMessage.decode(Data(text.utf8))
}

@Suite struct BridgeMessageTests {
    @Test func hookRoundTripKeepsTokenStampAndEvent() throws {
        let message = BridgeMessage(kind: .hook, token: token, stamp: Stamp(nanoseconds: 123_456_789_012), body: Data(stopPayload.utf8))
        let encoded = message.encoded()
        #expect(String(decoding: encoded, as: UTF8.self) == "hook \(token) 123456789012\n\(stopPayload)")

        let decoded = try BridgeMessage.decode(encoded)
        #expect(decoded == message)
        let routed = try decoded.routed()
        let event = HookEvent(sessionID: "00000001-0000-4000-8000-000000000001", cwd: nil, permissionMode: nil,
                              kind: .stop(lastAssistantMessage: "done"))
        #expect(routed == RoutedMessage(token: token, input: .hook(event, Stamp(nanoseconds: 123_456_789_012))))
    }

    @Test func statusLineRoundTripDecodesSnapshot() throws {
        let message = BridgeMessage(kind: .statusline, token: token, stamp: Stamp(nanoseconds: 7), body: Data(statusPayload.utf8))
        let routed = try BridgeMessage.decode(message.encoded()).routed()
        let snapshot = try StatusLineSnapshot.decode(Data(statusPayload.utf8))
        #expect(routed == RoutedMessage(token: token, input: .statusLine(snapshot, Stamp(nanoseconds: 7))))
        #expect(snapshot.totalCostUSD == 0.42)
    }

    @Test func emptyInputIsRejected() {
        #expect(throws: BridgeMessageError.empty) { try BridgeMessage.decode(Data()) }
    }

    @Test func missingNewlineIsRejected() {
        #expect(throws: BridgeMessageError.missingHeaderEnd) { try decode("hook \(token) 12") }
    }

    @Test func headerWithoutStampIsMalformed() {
        #expect(throws: BridgeMessageError.malformedHeader) { try decode("hook \(token)\n\(stopPayload)") }
    }

    @Test func nonNumericStampIsMalformed() {
        #expect(throws: BridgeMessageError.malformedHeader) { try decode("hook \(token) soon\n\(stopPayload)") }
    }

    @Test func emptyTokenIsMalformed() {
        #expect(throws: BridgeMessageError.malformedHeader) { try decode("hook  12\n\(stopPayload)") }
    }

    @Test func overlongHeaderIsMalformed() {
        let header = "hook " + String(repeating: "t", count: 600) + " 1"
        #expect(throws: BridgeMessageError.malformedHeader) { try decode("\(header)\n\(stopPayload)") }
    }

    @Test func unknownKindIsRejected() {
        #expect(throws: BridgeMessageError.unknownKind("ping")) { try decode("ping \(token) 12\n\(stopPayload)") }
    }

    @Test func emptyBodyIsRejected() {
        #expect(throws: BridgeMessageError.emptyBody) { try decode("hook \(token) 12\n") }
    }

    @Test func bodyOverLimitIsRejectedAndLimitItselfAccepted() throws {
        let header = Data("statusline \(token) 12\n".utf8)
        let atLimit = header + Data(repeating: 0x20, count: 256 * 1024)
        #expect(try BridgeMessage.decode(atLimit).body.count == 262_144)

        let overLimit = header + Data(repeating: 0x20, count: 256 * 1024 + 1)
        #expect(throws: BridgeMessageError.bodyTooLarge(262_145)) { try BridgeMessage.decode(overLimit) }
    }

    @Test func undecodableBodyIsReportedOnRouting() throws {
        let message = try decode("hook \(token) 12\n{\"hook_event_name\":\"Stop\"}")
        #expect(throws: BridgeMessageError.undecodableBody(.missingField("session_id"))) { try message.routed() }
    }
}
