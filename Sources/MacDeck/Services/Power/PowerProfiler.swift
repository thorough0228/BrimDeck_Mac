import Foundation
import Darwin

/// Off the main actor. A request owns one child and reaps it before leaving this actor.
actor PowerProfiler {
    static let byteLimit = 2 * 1024 * 1024

    func read() throws -> PowerReport {
        let output = try run(executable: URL(fileURLWithPath: "/usr/sbin/system_profiler"),
                             arguments: ["SPBluetoothDataType", "-json", "-timeout", "6"], timeout: .seconds(8))
        try Task.checkCancellation()
        return try PowerReport.parse(output)
    }

    // Tests drive the same lifecycle with an isolated synthetic executable.
    func run(executable: URL, arguments: [String], timeout: Duration) throws -> Data {
        try Task.checkCancellation()
        let child = Process()
        child.executableURL = executable
        child.arguments = arguments
        child.qualityOfService = .utility
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        child.standardOutput = pipe
        let reader = pipe.fileHandleForReading
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw PowerReadError.unavailable }
        let deadline = ContinuousClock.now + timeout
        do { try child.run() } catch { throw PowerReadError.unavailable }
        defer {
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            try? reader.close()
            child.waitUntilExit()
        }

        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var eof = false
        while !eof || child.isRunning {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw PowerReadError.timeout }
            // Closing stdout early must not turn waitUntilExit into an unbounded wait.
            if eof { usleep(10_000); continue }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 50)
            if ready == 0 || (ready == -1 && errno == EINTR) { continue }
            guard ready > 0 else { throw PowerReadError.unavailable }
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count == 0 { eof = true; continue }
            if count == -1 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count > 0 else { throw PowerReadError.unavailable }
            guard output.count + count <= Self.byteLimit else { throw PowerReadError.oversized }
            output.append(contentsOf: buffer.prefix(count))
        }
        try Task.checkCancellation()
        guard child.terminationReason == .exit, child.terminationStatus == 0 else { throw PowerReadError.unavailable }
        return output
    }
}
