// An iPhone app cannot start a process.
#if os(macOS)
import Foundation
import Synchronization

/// What a command line tool left behind.
public struct ShellOutput: Equatable, Sendable {
    public let status: Int32
    public let output: String
    public let errors: String

    public init(status: Int32 = 0, output: String = "", errors: String = "") {
        self.status = status
        self.output = output
        self.errors = errors
    }
}

/// Runs a command line tool and waits for it. The one place that starts a process and reads what it says.
public enum Shell {
    public static func run(_ tool: String, _ arguments: [String], environment: [String: String] = [:]) async throws -> ShellOutput {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
            // Nothing can answer a question, so a tool that asks one fails instead of waiting forever.
            process.standardInput = FileHandle.nullDevice
            let output = Pipe(), errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            // Read while it runs: a full pipe would stop the tool before it ends.
            let said = Mutex(Data()), complained = Mutex(Data())
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                said.withLock { $0.append(data) }
            }
            errors.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                complained.withLock { $0.append(data) }
            }
            process.terminationHandler = { process in
                output.fileHandleForReading.readabilityHandler = nil
                errors.fileHandleForReading.readabilityHandler = nil
                // Whatever arrived after the last callback.
                let rest = output.fileHandleForReading.readDataToEndOfFile()
                let restOfErrors = errors.fileHandleForReading.readDataToEndOfFile()
                let text = said.withLock { String(decoding: $0 + rest, as: UTF8.self) }
                let errorText = complained.withLock { String(decoding: $0 + restOfErrors, as: UTF8.self) }
                continuation.resume(returning: ShellOutput(status: process.terminationStatus, output: text, errors: errorText))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                output.fileHandleForReading.readabilityHandler = nil
                errors.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
#endif
