import Foundation
import TermRemoteCore
import TermRemoteBridge

/// Passive `statusLine` command invoked by Claude Code or Antigravity.
///
/// Reads bounded JSON from stdin, extracts only sanitized quota percentages, reset timestamps and
/// plan tier into the owner-only quota spool, and optionally chains the user's prior statusLine
/// command so their terminal status bar remains intact.
struct QuotaHookCommand {
    private static let maxInputBytes = 262_144
    private static let maxChainSeconds: TimeInterval = 4

    func run(options: CLIOptions, state: BridgeState) throws {
        guard let agent = options.value("agent"), QuotaStatusLineInstaller.supportedAgents.contains(agent) else { return }
        let input = readBoundedStdin()
        if !input.isEmpty, let observation = QuotaStatusLineParser().parseStatusLineObservation(agent: agent, data: input) {
            let spool = QuotaSpool(directory: state.directory.appendingPathComponent("quota", isDirectory: true))
            try? spool.mergeWrite(observation.entry, sessionTag: observation.sessionTag)
        }
        if let encoded = options.value("chain"),
           let data = Data(base64Encoded: encoded),
           let chained = String(data: data, encoding: .utf8),
           !chained.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            runChained(command: chained, stdinData: input)
        }
    }

    private func readBoundedStdin() -> Data {
        let handle = FileHandle.standardInput
        var collected = Data()
        while collected.count < Self.maxInputBytes {
            let remaining = Self.maxInputBytes - collected.count
            guard let chunk = try? handle.read(upToCount: min(16_384, remaining)), !chunk.isEmpty else { break }
            collected.append(chunk)
        }
        return collected
    }

    private func runChained(command: String, stdinData: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return
        }
        if !stdinData.isEmpty {
            try? inputPipe.fileHandleForWriting.write(contentsOf: stdinData)
        }
        try? inputPipe.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(Self.maxChainSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
        }
        if let output = try? outputPipe.fileHandleForReading.readToEnd(), !output.isEmpty {
            try? FileHandle.standardOutput.write(contentsOf: output)
        }
    }
}
