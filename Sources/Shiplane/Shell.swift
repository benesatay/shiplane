import Foundation

enum Shell {
    static let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/gh"

    /// Returns standard output, or nil when the tool fails to start or exits non-zero.
    static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        // An app started from Finder or at login gets a bare PATH; git calls gh as its credential helper.
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func git(_ arguments: [String], in directory: URL) -> String? {
        run("/usr/bin/git", arguments, in: directory)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var hasGitHubCLI: Bool { FileManager.default.isExecutableFile(atPath: gh) }
}
