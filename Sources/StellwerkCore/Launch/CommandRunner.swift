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

/// Spawns the command in its own session, so a timeout can kill everything a login shell started.
public struct SpawnCommandRunner: CommandRunning {
    public init() {}

    public func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration
    ) -> CommandResult? {
        let deadline = SocketSupport.deadline(after: timeout)
        var pipeFDs: [Int32] = [0, 0]
        guard pipe(&pipeFDs) == 0 else { return nil }
        let readFD = pipeFDs[0]
        let writeFD = pipeFDs[1]
        defer { close(readFD) }

        guard let pid = spawn(executable, arguments, environment, stdoutFD: writeFD) else {
            close(writeFD)
            return nil
        }
        close(writeFD)
        _ = fcntl(readFD, F_SETFL, fcntl(readFD, F_GETFL) | O_NONBLOCK)

        guard let output = collect(pid: pid, readFD: readFD, deadline: deadline) else {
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
        return CommandResult(exitStatus: (status >> 8) & 0xff, stdout: output)
    }

    private func spawn(
        _ executable: String,
        _ arguments: [String],
        _ environment: [String: String],
        stdoutFD: Int32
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
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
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

    /// Reads stdout until EOF and waits for the exit, both within the deadline.
    private func collect(pid: pid_t, readFD: Int32, deadline: UInt64) -> Data? {
        let queue = kqueue()
        guard queue >= 0 else { return nil }
        defer { close(queue) }

        var changes = [
            kevent(ident: UInt(readFD), filter: Int16(EVFILT_READ), flags: UInt16(EV_ADD), fflags: 0, data: 0, udata: nil),
            kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                   fflags: NOTE_EXIT, data: 0, udata: nil),
        ]
        var exited = false
        var reachedEOF = false
        for index in changes.indices {
            var change = changes[index]
            if kevent(queue, &change, 1, nil, 0, nil) < 0 {
                if index == 1 && errno == ESRCH { exited = true } else { return nil }
            }
        }
        changes.removeAll()

        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while !(exited && reachedEOF) {
            if !reachedEOF {
                while true {
                    let count = buffer.withUnsafeMutableBytes { read(readFD, $0.baseAddress, $0.count) }
                    if count > 0 {
                        output.append(contentsOf: buffer[0..<count])
                    } else if count == 0 {
                        reachedEOF = true
                        break
                    } else if errno == EINTR {
                        continue
                    } else {
                        if errno != EAGAIN { reachedEOF = true }
                        break
                    }
                }
                if reachedEOF {
                    var remove = kevent(ident: UInt(readFD), filter: Int16(EVFILT_READ), flags: UInt16(EV_DELETE),
                                        fflags: 0, data: 0, udata: nil)
                    _ = kevent(queue, &remove, 1, nil, 0, nil)
                }
                if exited && reachedEOF { break }
            }
            let current = SocketSupport.now()
            guard current < deadline else { return nil }
            let remaining = deadline - current
            var timeout = timespec(tv_sec: Int(remaining / 1_000_000_000), tv_nsec: Int(remaining % 1_000_000_000))
            var event = kevent()
            let count = kevent(queue, nil, 0, &event, 1, &timeout)
            if count < 0 && errno != EINTR { return nil }
            if count > 0 && event.filter == Int16(EVFILT_PROC) { exited = true }
        }
        return output
    }
}
