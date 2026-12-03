import Foundation

/// Execute AppleScript in its own process, keeping its main-thread-only runtime out
/// of the host's UI/BLE thread. Source goes through stdin, never a shell command.
enum MusicScriptRunner {
    struct Result {
        let output: String?
        let error: String?
    }

    static func run(_ source: String, timeout: TimeInterval = 12) -> Result {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() }
        catch { return Result(output: nil, error: error.localizedDescription) }

        let deadline = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        // Internal scripts return short text or an artwork file path. Limit Apple Events
        // themselves as well as the process lifetime, including an unresponsive player.
        let bounded = "with timeout of 8 seconds\n" + source + "\nend timeout\n"
        input.fileHandleForWriting.write(Data(bounded.utf8))
        input.fileHandleForWriting.closeFile()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            return Result(output: nil, error: String(data: errorData, encoding: .utf8))
        }
        return Result(output: String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines), error: nil)
    }
}
