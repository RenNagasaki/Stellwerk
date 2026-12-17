import Darwin
import Foundation
import StellwerkCore

let stamp = Stamp(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
let arguments = Array(CommandLine.arguments.dropFirst())

guard let mode = arguments.first.flatMap(BridgeMessageKind.init(rawValue:)) else {
    FileHandle.standardError.write(Data(
        "usage: stellwerk-bridge (hook | statusline) --socket <path> --launch <token>\n".utf8
    ))
    exit(2)
}

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}

func forward(_ body: Data) {
    guard let socket = option("--socket"), let token = option("--launch"), !token.isEmpty,
          !body.isEmpty, body.count <= BridgeMessage.maxBodySize
    else { return }
    _ = BridgeClient.send(BridgeMessage(kind: mode, token: token, stamp: stamp, body: body), to: socket)
}

let input = FileHandle.standardInput.readDataToEndOfFile()

switch mode {
case .hook:
    if let envelope = HookEnvelope.make(from: input) {
        forward(envelope)
    }
    exit(0)

case .statusline:
    forward(input)
    let payload = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any]
    let workspace = payload?["workspace"] as? [String: Any]
    let projectDir = [workspace?["project_dir"] as? String, payload?["cwd"] as? String]
        .compactMap { $0 }
        .first { !$0.isEmpty } ?? FileManager.default.currentDirectoryPath
    let settings = EffectiveSettings.resolve(projectDir: projectDir, environment: ProcessInfo.processInfo.environment)
    guard let command = settings.statusLine?.command,
          let prepared = try? StatusLineExec.prepare(command: command, stdin: input)
    else { exit(0) }
    _ = StatusLineExec.exec(prepared)
    exit(127)
}
