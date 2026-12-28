import Foundation

/// Runs a command. `done` gets nil on success, or a message with the end of its error output.
func runShell(_ command: String, done: @escaping @Sendable (String?) -> Void) {
    let p = Process()
    let pipe = Pipe()
    let errors = OutputTail(pipe)
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-c", command]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    p.standardError = pipe
    p.terminationHandler = { p in
        let status = p.terminationStatus
        errors.read { tail in
            done(status == 0 ? nil : "명령 실패 (코드 \(status)): \(tail.isEmpty ? "" : tail + " ")[\(command)]")
        }
    }
    do { try p.run() } catch {
        try? pipe.fileHandleForWriting.close()      // lets OutputTail finish
        done("명령을 실행할 수 없음: \(error.localizedDescription)")
    }
}

/// Keeps only the end of a pipe's output. Reads until the pipe closes, so neither a chatty command
/// nor a background process it leaves behind ever blocks or gets SIGPIPE while the app runs.
private final class OutputTail: @unchecked Sendable {
    private static let limit = 200
    private let queue = DispatchQueue(label: "paddeck.shell")
    private let fd: Int32
    private let source: DispatchSourceRead
    private var tail = Data()

    init(_ pipe: Pipe) {
        let handle = pipe.fileHandleForReading
        fd = handle.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [self] in drain() }
        source.setCancelHandler { try? handle.close() }
        source.resume()
    }

    func read(_ done: @escaping @Sendable (String) -> Void) {
        queue.async { [self] in
            drain()
            done(String(decoding: tail, as: UTF8.self).split(whereSeparator: \.isWhitespace).joined(separator: " "))
        }
    }

    /// Bounded, so a process that never stops writing cannot hold the queue.
    private func drain() {
        guard !source.isCancelled else { return }
        var buffer = [UInt8](repeating: 0, count: 16384)
        for _ in 0..<16 {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n > 0 {
                tail = Data((tail + buffer[..<n]).suffix(Self.limit))
            } else {
                if n == 0 || (errno != EAGAIN && errno != EINTR) { source.cancel() }
                return
            }
        }
    }
}
