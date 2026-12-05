import Foundation

public enum BridgeMessageKind: String, Equatable, Sendable {
    case hook
    case statusline
}

public enum BridgeMessageError: Error, Equatable {
    case empty
    case missingHeaderEnd
    case malformedHeader
    case unknownKind(String)
    case emptyBody
    case bodyTooLarge(Int)
    case undecodableBody(HookEventError)
}

/// One message from the bridge helper to the app: header line `<kind> <token> <stamp>\n`, then the JSON body
/// until EOF. One connection carries exactly one message.
public struct BridgeMessage: Equatable, Sendable {
    public static let maxBodySize = 256 * 1024
    static let maxHeaderSize = 512

    public let kind: BridgeMessageKind
    public let token: String
    public let stamp: Stamp
    public let body: Data

    public init(kind: BridgeMessageKind, token: String, stamp: Stamp, body: Data) {
        self.kind = kind
        self.token = token
        self.stamp = stamp
        self.body = body
    }

    /// Readers stop after this many bytes; anything longer is not a valid message.
    public static var maxEncodedSize: Int { maxHeaderSize + maxBodySize }

    public func encoded() -> Data {
        var data = Data("\(kind.rawValue) \(token) \(stamp.nanoseconds)\n".utf8)
        data.append(body)
        return data
    }

    public static func decode(_ data: Data) throws -> BridgeMessage {
        guard !data.isEmpty else { throw BridgeMessageError.empty }
        let bytes = [UInt8](data)
        guard let newline = bytes.prefix(maxHeaderSize).firstIndex(of: UInt8(ascii: "\n")) else {
            throw bytes.count >= maxHeaderSize ? BridgeMessageError.malformedHeader : BridgeMessageError.missingHeaderEnd
        }
        guard let header = String(bytes: bytes[..<newline], encoding: .utf8) else {
            throw BridgeMessageError.malformedHeader
        }
        let parts = header.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[1].isEmpty, let nanoseconds = UInt64(parts[2]) else {
            throw BridgeMessageError.malformedHeader
        }
        guard let kind = BridgeMessageKind(rawValue: String(parts[0])) else {
            throw BridgeMessageError.unknownKind(String(parts[0]))
        }
        let body = Data(bytes[(newline + 1)...])
        guard !body.isEmpty else { throw BridgeMessageError.emptyBody }
        guard body.count <= maxBodySize else { throw BridgeMessageError.bodyTooLarge(body.count) }
        return BridgeMessage(kind: kind, token: String(parts[1]), stamp: Stamp(nanoseconds: nanoseconds), body: body)
    }

    public func routed() throws -> RoutedMessage {
        do {
            switch kind {
            case .hook:
                return RoutedMessage(token: token, input: .hook(try HookEvent.decode(body), stamp))
            case .statusline:
                return RoutedMessage(token: token, input: .statusLine(try StatusLineSnapshot.decode(body), stamp))
            }
        } catch let error as HookEventError {
            throw BridgeMessageError.undecodableBody(error)
        }
    }
}
