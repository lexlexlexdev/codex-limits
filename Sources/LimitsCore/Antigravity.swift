import Foundation
import Darwin

public struct AntigravitySnapshot: Sendable {
    public struct Group: Decodable, Sendable {
        public let name: String
        public let buckets: [Bucket]

        public var displayBuckets: [Bucket] {
            // The CLI can return weekly first. Keep any future windows in their reported order.
            buckets.sorted { $0.displayRank < $1.displayRank }
        }
    }
    public struct Bucket: Decodable, Sendable {
        public let window: String
        fileprivate var displayRank: Int {
            switch window {
            case "5h": return 0
            case "weekly": return 1
            default: return 2
            }
        }
        let remainingFraction: Double
        let resetTime: String?
        public var remaining: Int { Int((remainingFraction * 100).rounded()) }
        public var reset: Date? {
            guard let resetTime else { return nil }
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: resetTime) { return date }
            formatter.formatOptions.insert(.withFractionalSeconds)
            return formatter.date(from: resetTime)
        }
    }
    public let groups: [Group]
    public let fetchedAt: Date
    public var gemini: Group? {
        groups.first { $0.name.localizedCaseInsensitiveContains("Gemini") }
    }
}

public enum AntigravityClient {
    private struct Response: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable { let groups: [AntigravitySnapshot.Group] }
            let name: String
            let data: Payload
        }
        let status: String
        let command: Command
    }

    static func parse(_ data: Data) throws -> AntigravitySnapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let response = try? decoder.decode(Response.self, from: data),
              response.status == "SUCCESS", response.command.name == "usage",
              !response.command.data.groups.isEmpty,
              response.command.data.groups.allSatisfy({ group in
                  !group.name.isEmpty && !group.buckets.isEmpty && group.buckets.allSatisfy {
                      !$0.window.isEmpty && (0...1).contains($0.remainingFraction)
                  }
              }) else {
            throw ClientFailure.configuration("Unexpected agy output. Check agy usage --json in Terminal.")
        }
        return AntigravitySnapshot(groups: response.command.data.groups, fetchedAt: Date())
    }

    public static func read() throws -> AntigravitySnapshot {
        let paths = [NSHomeDirectory() + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ClientFailure.configuration("Install the Antigravity CLI in ~/.local/bin or Homebrew.")
        }
        return try run(executable: URL(fileURLWithPath: path))
    }

    static func run(executable: URL, timeout: TimeInterval = 30) throws -> AntigravitySnapshot {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["usage", "--json"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        try process.run()
        ChildProcesses.add(process)
        let watchdog = DispatchWorkItem {
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer {
            watchdog.cancel()
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            ChildProcesses.remove(process)
        }
        var data = Data()
        while let chunk = try output.fileHandleForReading.read(upToCount: 16384), !chunk.isEmpty {
            guard data.count + chunk.count <= 1_048_576 else {
                throw ClientFailure.configuration("agy returned too much data.")
            }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit else { throw ClientFailure.configuration("agy timed out or was interrupted.") }
        guard process.terminationStatus == 0 else {
            throw ClientFailure.configuration("agy usage failed. Check agy login in Terminal.")
        }
        return try parse(data)
    }

    public static func pollDelay(interval: TimeInterval, failures: Int) -> TimeInterval {
        // Back off on any CLI failure, including throttling, without parsing private error output.
        min(3600, interval * pow(2, Double(min(6, max(0, failures)))))
    }
}

