import Darwin
import Foundation

public struct CommandResult: Equatable, Sendable {
    public let exitStatus: Int32
    public let stdout: Data

    public init(exitStatus: Int32, stdout: Data) {
        self.exitStatus = exitStatus
        self.stdout = stdout
    }
}

public protocol CommandRunning: Sendable {
    /// Runs `executable` with stdin from /dev/null and stderr discarded. Nil when it cannot start, ends by a
    /// signal or does not finish within `timeout` (then its whole process group is killed).
    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult?
}

/// A run that also kept stderr; output beyond the caps was read and discarded.
public struct CapturedResult: Equatable, Sendable {
    public static let defaultMaxStdout = 2 * 1024 * 1024
    public static let defaultMaxStderr = 64 * 1024

    public let result: CommandResult
    public let stderr: Data
    public let stdoutTruncated: Bool

    public init(result: CommandResult, stderr: Data, stdoutTruncated: Bool) {
        self.result = result
        self.stderr = stderr
        self.stdoutTruncated = stdoutTruncated
    }
}

public protocol ErrorReportingCommandRunning: CommandRunning {
    /// Like `run`, but stderr is captured. Both streams are read until EOF; bytes beyond `maxStdout` and
    /// `maxStderr` are discarded, so a flood on either stream never stalls the command.
    func runCapturingStderr(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration,
        maxStdout: Int,
        maxStderr: Int
    ) -> CapturedResult?
}

extension ErrorReportingCommandRunning {
    public func runCapturingStderr(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration
    ) -> CapturedResult? {
        runCapturingStderr(
            executable: executable, arguments: arguments, environment: environment, timeout: timeout,
            maxStdout: CapturedResult.defaultMaxStdout, maxStderr: CapturedResult.defaultMaxStderr
        )
    }
}

/// Spawns the command in its own session, so a timeout can kill everything a login shell started.
public struct SpawnCommandRunner: ErrorReportingCommandRunning {
    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration
    ) -> CommandResult? {
        execute(executable, arguments, environment, timeout: timeout, maxStdout: Int.max, maxStderr: nil)?.result
    }

    public func runCapturingStderr(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration,
        maxStdout: Int,
        maxStderr: Int
    ) -> CapturedResult? {
        execute(executable, arguments, environment, timeout: timeout, maxStdout: maxStdout, maxStderr: maxStderr)
    }

    /// Without `maxStderr` stderr goes to /dev/null.
    private func execute(
        _ executable: String,
        _ arguments: [String],
        _ environment: [String: String],
        timeout: Duration,
        maxStdout: Int,
        maxStderr: Int?
    ) -> CapturedResult? {
        let deadline = SocketSupport.deadline(after: timeout)
        guard let stdoutPipe = makePipe() else { return nil }
        var stderrPipe: (read: Int32, write: Int32)?
        if maxStderr != nil {
            guard let created = makePipe() else {
                close(stdoutPipe.read)
                close(stdoutPipe.write)
                return nil
            }
            stderrPipe = created
        }
        defer {
            close(stdoutPipe.read)
            if let stderrPipe { close(stderrPipe.read) }
        }

        let pid = spawn(executable, arguments, environment, stdoutFD: stdoutPipe.write, stderrFD: stderrPipe?.write)
        close(stdoutPipe.write)
        if let stderrPipe { close(stderrPipe.write) }
        guard let pid else { return nil }

        var streams = [OutputStream(fd: stdoutPipe.read, cap: maxStdout)]
        if let stderrPipe, let maxStderr { streams.append(OutputStream(fd: stderrPipe.read, cap: maxStderr)) }
        for stream in streams {
            _ = fcntl(stream.fd, F_SETFL, fcntl(stream.fd, F_GETFL) | O_NONBLOCK)
        }

        guard collect(pid: pid, streams: &streams, deadline: deadline) else {
            killpg(pid, SIGKILL)
            kill(pid, SIGKILL)
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            return nil
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        let terminationSignal = status & 0x7f
        guard terminationSignal == 0 else { return nil }
        return CapturedResult(
            result: CommandResult(exitStatus: (status >> 8) & 0xff, stdout: streams[0].data),
            stderr: streams.count > 1 ? streams[1].data : Data(),
            stdoutTruncated: streams[0].truncated
        )
    }

    private func makePipe() -> (read: Int32, write: Int32)? {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return nil }
        return (fds[0], fds[1])
    }

    private func spawn(
        _ executable: String,
        _ arguments: [String],
        _ environment: [String: String],
        stdoutFD: Int32,
        stderrFD: Int32?
    ) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, stdoutFD, STDOUT_FILENO)
        if let stderrFD {
            posix_spawn_file_actions_adddup2(&actions, stderrFD, STDERR_FILENO)
        } else {
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        guard posix_spawn(&pid, executable, &actions, &attributes, argv, envp) == 0 else { return nil }
        return pid
    }

    private struct OutputStream {
        let fd: Int32
        let cap: Int
        var data = Data()
        var truncated = false
        var reachedEOF = false

        init(fd: Int32, cap: Int) {
            self.fd = fd
            self.cap = cap
        }
    }

    /// Reads every stream until EOF and waits for the exit, both within the deadline; false on timeout.
    private func collect(pid: pid_t, streams: inout [OutputStream], deadline: UInt64) -> Bool {
        let queue = kqueue()
        guard queue >= 0 else { return false }
        defer { close(queue) }

        for stream in streams {
            var change = kevent(ident: UInt(stream.fd), filter: Int16(EVFILT_READ), flags: UInt16(EV_ADD), fflags: 0,
                                data: 0, udata: nil)
            if kevent(queue, &change, 1, nil, 0, nil) < 0 { return false }
        }
        var exited = false
        var processChange = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                                   fflags: NOTE_EXIT, data: 0, udata: nil)
        if kevent(queue, &processChange, 1, nil, 0, nil) < 0 {
            if errno == ESRCH { exited = true } else { return false }
        }

        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            for index in streams.indices where !streams[index].reachedEOF {
                drain(&streams[index], buffer: &buffer)
                if streams[index].reachedEOF {
                    var remove = kevent(ident: UInt(streams[index].fd), filter: Int16(EVFILT_READ),
                                        flags: UInt16(EV_DELETE), fflags: 0, data: 0, udata: nil)
                    _ = kevent(queue, &remove, 1, nil, 0, nil)
                }
            }
            if exited && streams.allSatisfy(\.reachedEOF) { return true }
            let current = SocketSupport.now()
            guard current < deadline else { return false }
            let remaining = deadline - current
            var timeout = timespec(tv_sec: Int(remaining / 1_000_000_000), tv_nsec: Int(remaining % 1_000_000_000))
            var event = kevent()
            let count = kevent(queue, nil, 0, &event, 1, &timeout)
            if count < 0 && errno != EINTR { return false }
            if count > 0 && event.filter == Int16(EVFILT_PROC) { exited = true }
        }
    }

    private func drain(_ stream: inout OutputStream, buffer: inout [UInt8]) {
        while true {
            let count = buffer.withUnsafeMutableBytes { read(stream.fd, $0.baseAddress, $0.count) }
            if count > 0 {
                let room = max(0, stream.cap - stream.data.count)
                if count > room { stream.truncated = true }
                if room > 0 { stream.data.append(contentsOf: buffer[0..<min(count, room)]) }
            } else if count == 0 {
                stream.reachedEOF = true
                return
            } else if errno == EINTR {
                continue
            } else {
                if errno != EAGAIN { stream.reachedEOF = true }
                return
            }
        }
    }
}
