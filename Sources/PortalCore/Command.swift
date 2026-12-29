import Foundation

public struct CommandResult: Sendable {
    public let status: Int32
    public let output: Data
}

/// Runs a program and returns what it printed. Nil when it could not start; a program that hangs is stopped after `timeout`.
/// `withErrors` adds its complaints to the output, for showing to the user.
public func runCommand(_ path: String, _ arguments: [String], environment: [String: String] = [:], timeout: TimeInterval = 8, withErrors: Bool = false) async -> CommandResult? {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            process.standardOutput = pipe
            process.standardError = withErrors ? pipe : FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return continuation.resume(returning: nil) }
            let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            stop.cancel()
            continuation.resume(returning: CommandResult(status: process.terminationStatus, output: output))
        }
    }
}
