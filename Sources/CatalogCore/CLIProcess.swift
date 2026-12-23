import Foundation

public struct ProcessResult: Sendable {
    public var ok: Bool
    public var stdout: String
    public var stderr: String
}

/// One command-line program run by the app. Its output arrives as a stream that ends with `.exit`;
/// abandoning the stream (or cancelling the task that reads it) stops the program.
public final class CLIProcess: @unchecked Sendable {
    public enum Output: Sendable {
        case stdout(Data)
        case stderr(Data)
        case exit(Int32)
    }

    private let process = Process()
    private let input = Pipe()
    private let queue = DispatchQueue(label: "catalog.cli-process")

    // Programs still running, so quitting the app stops them too
    private static let lock = NSLock()
    private static var running: [ObjectIdentifier: CLIProcess] = [:]

    public init(_ executable: String, _ arguments: [String], environment: [String: String], directory: URL? = nil) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory ?? FileManager.default.homeDirectoryForCurrentUser
    }

    public static func stopAll() {
        lock.withLock { Array(running.values) }.forEach { $0.signal(SIGTERM) }
    }

    /// Starts the program. `input` is written to its stdin, which then closes unless `keepInputOpen`.
    public func start(input text: String? = nil, keepInputOpen: Bool = false) throws -> AsyncStream<Output> {
        let out = Pipe(), err = Pipe()
        process.standardInput = input
        process.standardOutput = out
        process.standardError = err
        // A program that quits early must not take the app down with SIGPIPE
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let (stream, continuation) = AsyncStream<Output>.makeStream()
        let finished = DispatchGroup()
        func read(_ pipe: Pipe, _ wrap: @escaping @Sendable (Data) -> Output) {
            finished.enter()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    finished.leave()
                } else {
                    continuation.yield(wrap(data))
                }
            }
        }
        let id = ObjectIdentifier(self)
        process.terminationHandler = { process in
            let status = process.terminationStatus
            Self.lock.withLock { _ = Self.running.removeValue(forKey: id) }
            // The rest of the output first; a background child holding the pipe open can't stall this
            DispatchQueue.global().async {
                _ = finished.wait(timeout: .now() + 2)
                continuation.yield(.exit(status))
                continuation.finish()
            }
        }
        Self.lock.withLock { Self.running[id] = self }
        do {
            try process.run()
        } catch {
            Self.lock.withLock { _ = Self.running.removeValue(forKey: id) }
            throw error
        }
        read(out) { .stdout($0) }
        read(err) { .stderr($0) }
        continuation.onTermination = { [weak self] _ in self?.stop() }

        queue.async { [input] in
            if let text { try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8)) }
            if !keepInputOpen { try? input.fileHandleForWriting.close() }
        }
        return stream
    }

    public func send(_ text: String) {
        queue.async { [input] in try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8)) }
    }

    /// Asks the program to quit, and makes it after three seconds
    public func stop() {
        guard process.isRunning else { return }
        signal(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [self] in
            if process.isRunning { signal(SIGKILL) }
        }
    }

    /// Signals the program and, when it leads its own process group, the programs it started
    private func signal(_ number: Int32) {
        let id = process.processIdentifier
        kill(getpgid(id) == id ? -id : id, number)
    }

    /// Runs a short command to the end. Never throws: a missing program is `ok == false`.
    public static func run(_ executable: String, _ arguments: [String], environment: [String: String],
                           timeout: TimeInterval = 15) async -> ProcessResult {
        let process = CLIProcess(executable, arguments, environment: environment)
        guard let stream = try? process.start() else { return ProcessResult(ok: false, stdout: "", stderr: "") }
        let timer = Task {
            try await Task.sleep(for: .seconds(timeout))
            process.stop()
        }
        defer { timer.cancel() }
        var out = Data(), err = Data(), status: Int32 = -1
        for await event in stream {
            switch event {
            case .stdout(let data): out.append(data)
            case .stderr(let data): err.append(data)
            case .exit(let code): status = code
            }
        }
        return ProcessResult(ok: status == 0, stdout: String(decoding: out, as: UTF8.self), stderr: String(decoding: err, as: UTF8.self))
    }
}

/// Splits a byte stream into lines
struct LineBuffer {
    private var data = Data()

    mutating func append(_ chunk: Data) -> [Data] {
        data.append(chunk)
        var lines: [Data] = []
        while let newline = data.firstIndex(of: 0x0A) {
            lines.append(Data(data[data.startIndex..<newline]))
            data = Data(data[data.index(after: newline)...])
        }
        return lines
    }
}
