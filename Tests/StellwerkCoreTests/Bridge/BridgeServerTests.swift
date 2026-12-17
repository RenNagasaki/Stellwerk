import Darwin
import Foundation
import Testing
@testable import StellwerkCore

private func stopMessage(token: String, stamp: UInt64 = 1) -> BridgeMessage {
    let body = #"{"session_id":"00000001-0000-4000-8000-000000000001","hook_event_name":"Stop"}"#
    return BridgeMessage(kind: .hook, token: token, stamp: Stamp(nanoseconds: stamp), body: Data(body.utf8))
}

private func stopRouted(token: String, stamp: UInt64 = 1) -> RoutedMessage {
    let event = HookEvent(sessionID: "00000001-0000-4000-8000-000000000001", cwd: nil, permissionMode: nil,
                          kind: .stop(lastAssistantMessage: nil))
    return RoutedMessage(token: token, input: .hook(event, Stamp(nanoseconds: stamp)))
}

@Suite struct BridgeServerTests {
    @Test func messageRoundTripsThroughTheSocket() async throws {
        let folder = TempFolder()
        let server = try BridgeServer(socketPath: folder.url("1.sock"))
        defer { server.stop() }

        #expect(BridgeClient.send(stopMessage(token: "tok-a", stamp: 42), to: server.socketPath) == .sent)
        #expect(await collect(server.messages, count: 1) == [stopRouted(token: "tok-a", stamp: 42)])
    }

    @Test func socketFileHasMode0600() throws {
        let folder = TempFolder()
        let server = try BridgeServer(socketPath: folder.url("1.sock"))
        defer { server.stop() }
        let attributes = try FileManager.default.attributesOfItem(atPath: server.socketPath)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func twoConcurrentClientsAreBothDelivered() async throws {
        let folder = TempFolder()
        let server = try BridgeServer(socketPath: folder.url("1.sock"))
        defer { server.stop() }

        let path = server.socketPath
        async let first = Task.detached { BridgeClient.send(stopMessage(token: "one"), to: path) }.value
        async let second = Task.detached { BridgeClient.send(stopMessage(token: "two"), to: path) }.value
        #expect(await [first, second] == [.sent, .sent])

        let tokens = await collect(server.messages, count: 2).map(\.token)
        #expect(Set(tokens) == ["one", "two"])
    }

    @Test func sendToMissingSocketFailsWithinTheBudget() {
        let folder = TempFolder()
        let started = ContinuousClock.now
        let result = BridgeClient.send(stopMessage(token: "x"), to: folder.url("missing.sock"))
        #expect(result == .failed(.system(call: "connect", errno: ENOENT)))
        #expect(ContinuousClock.now - started < BridgeClient.defaultBudget)
    }

    @Test func garbageIsDroppedAndTheServerKeepsServing() async throws {
        let folder = TempFolder()
        let server = try BridgeServer(socketPath: folder.url("1.sock"))
        defer { server.stop() }

        #expect(BridgeClient.sendRaw(Data("garbage without header".utf8), to: server.socketPath, budget: .seconds(1)) == .sent)
        #expect(BridgeClient.sendRaw(Data("hook t 1\nnot json".utf8), to: server.socketPath, budget: .seconds(1)) == .sent)
        #expect(BridgeClient.send(stopMessage(token: "valid"), to: server.socketPath) == .sent)

        #expect(await collect(server.messages, count: 1) == [stopRouted(token: "valid")])
    }

    @Test func clientDisconnectingMidMessageIsDropped() async throws {
        let folder = TempFolder()
        let server = try BridgeServer(socketPath: folder.url("1.sock"))
        defer { server.stop() }

        let partial = Data(#"hook cut 1\#n{"session_id":"00000001-0000-4000-8000-0000"#.utf8)
        #expect(BridgeClient.sendRaw(partial, to: server.socketPath, budget: .seconds(1)) == .sent)
        #expect(BridgeClient.send(stopMessage(token: "after"), to: server.socketPath) == .sent)

        #expect(await collect(server.messages, count: 1) == [stopRouted(token: "after")])
    }

    @Test func staleSocketFileIsReplaced() async throws {
        let folder = TempFolder()
        let path = folder.write("1.sock", "left over by a crashed app")
        let server = try BridgeServer(socketPath: path)
        defer { server.stop() }

        #expect(BridgeClient.send(stopMessage(token: "fresh"), to: path) == .sent)
        #expect(await collect(server.messages, count: 1) == [stopRouted(token: "fresh")])
    }

    @Test func tooLongPathIsRejected() {
        let path = "/tmp/" + String(repeating: "p", count: 100) + ".sock"
        #expect(throws: BridgeSocketError.pathTooLong(path: path, bytes: 110, limit: 103)) {
            try BridgeServer(socketPath: path)
        }
        #expect(BridgeClient.send(stopMessage(token: "x"), to: path) == .failed(.pathTooLong(path: path, bytes: 110, limit: 103)))
    }

    @Test func stopRemovesTheSocketAndFinishesTheStream() async throws {
        let folder = TempFolder()
        let server = try BridgeServer(socketPath: folder.url("1.sock"))
        server.stop()
        server.stop()

        #expect(!folder.exists("1.sock"))
        var iterator = server.messages.makeAsyncIterator()
        #expect(await iterator.next() == nil)
        #expect(BridgeClient.send(stopMessage(token: "late"), to: server.socketPath) == .failed(.system(call: "connect", errno: ENOENT)))
    }
}
