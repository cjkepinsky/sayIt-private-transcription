import Darwin
import Foundation

struct LocalWhisperServerReport {
    let didStartServer: Bool
    let displayText: String
}

@MainActor
final class LocalWhisperServerController {
    private var managedProcess: Process?
    private let fileManager = FileManager.default
    private var didCheckLegacyLaunchAgent = false

    func ensureRunning(endpointURL: URL, model: String) async throws -> LocalWhisperServerReport {
        guard isLocalEndpoint(endpointURL) else {
            return LocalWhisperServerReport(
                didStartServer: false,
                displayText: "Local Whisper auto-start skipped for non-local endpoint: \(endpointURL.host ?? "unknown host")."
            )
        }

        let legacyMigrationMessage = disableLegacyLaunchAgentIfNeeded()
        let healthURL = try healthCheckURL(for: endpointURL)
        if await isServerReachable(healthURL) {
            return LocalWhisperServerReport(
                didStartServer: false,
                displayText: joinedStatus(
                    legacyMigrationMessage,
                    "Local Whisper server is running at \(displayEndpoint(endpointURL))."
                )
            )
        }

        if let managedProcess, managedProcess.isRunning {
            if await waitUntilReachable(healthURL, timeout: LocalWhisperServerDefaults.readinessTimeout) {
                return LocalWhisperServerReport(
                    didStartServer: false,
                    displayText: joinedStatus(
                        legacyMigrationMessage,
                        "Local Whisper server is ready at \(displayEndpoint(endpointURL))."
                    )
                )
            }

            throw SayItError.localWhisperServerUnavailable(
                "SayIt started whisperkit-cli, but the local server did not become ready at \(displayEndpoint(endpointURL)). Check \(displayLogPath)."
            )
        }

        guard let executableURL = findExecutableURL() else {
            throw SayItError.localWhisperServerUnavailable(
                "Local Whisper is not running at \(displayEndpoint(endpointURL)), and SayIt could not find whisperkit-cli. Install it with Homebrew: brew install whisperkit-cli"
            )
        }

        try startServer(executableURL: executableURL, endpointURL: endpointURL, model: normalizedModel(model))

        guard await waitUntilReachable(healthURL, timeout: LocalWhisperServerDefaults.readinessTimeout) else {
            throw SayItError.localWhisperServerUnavailable(
                "SayIt started whisperkit-cli from \(executableURL.path), but the server did not become ready at \(displayEndpoint(endpointURL)). Check \(displayLogPath)."
            )
        }

        return LocalWhisperServerReport(
            didStartServer: true,
            displayText: joinedStatus(
                legacyMigrationMessage,
                "Local Whisper server started at \(displayEndpoint(endpointURL)) using \(executableURL.path)."
            )
        )
    }

    func stopManagedServer() {
        guard let managedProcess, managedProcess.isRunning else { return }
        managedProcess.terminate()
        self.managedProcess = nil
    }

    private func disableLegacyLaunchAgentIfNeeded() -> String? {
        guard !didCheckLegacyLaunchAgent else { return nil }
        didCheckLegacyLaunchAgent = true

        let label = LocalWhisperServerDefaults.legacyLaunchAgentLabel
        let domainTarget = "gui/\(getuid())/\(label)"
        let plistURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
        let plistExists = fileManager.fileExists(atPath: plistURL.path)
        let isLoaded = runLaunchctl(["print", domainTarget])?.terminationStatus == 0

        guard plistExists || isLoaded else { return nil }

        guard let bootoutResult = runLaunchctl(["bootout", domainTarget]) else {
            return "SayIt found a legacy WhisperKit launcher but could not run launchctl to disable it."
        }

        let serviceWasAlreadyAbsent = bootoutResult.output.localizedCaseInsensitiveContains("could not find service")
            || bootoutResult.output.localizedCaseInsensitiveContains("could not find specified service")

        guard bootoutResult.terminationStatus == 0 || serviceWasAlreadyAbsent else {
            let detail = bootoutResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "SayIt found a legacy WhisperKit launcher but launchctl could not disable it."
                : "SayIt found a legacy WhisperKit launcher but launchctl could not disable it: \(detail)"
        }

        guard plistExists else {
            return "SayIt disabled the legacy WhisperKit LaunchAgent to prevent duplicate server starts."
        }

        do {
            let archiveURL = try legacyLaunchAgentArchiveURL(label: label)
            try fileManager.moveItem(at: plistURL, to: archiveURL)
            return "SayIt disabled and archived the legacy WhisperKit LaunchAgent to prevent duplicate server starts."
        } catch {
            return "SayIt disabled the legacy WhisperKit LaunchAgent, but its plist could not be archived: \(error.localizedDescription)"
        }
    }

    private func runLaunchctl(_ arguments: [String]) -> LaunchctlResult? {
        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = outputPipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
            return LaunchctlResult(
                terminationStatus: process.terminationStatus,
                output: String(data: data, encoding: .utf8) ?? ""
            )
        } catch {
            return nil
        }
    }

    private func legacyLaunchAgentArchiveURL(label: String) throws -> URL {
        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let archiveDirectory = supportDirectory
            .appendingPathComponent("SayIt", isDirectory: true)
            .appendingPathComponent("LegacyLaunchAgents", isDirectory: true)
        try fileManager.createDirectory(at: archiveDirectory, withIntermediateDirectories: true)

        let defaultURL = archiveDirectory.appendingPathComponent("\(label).plist.disabled")
        guard fileManager.fileExists(atPath: defaultURL.path) else { return defaultURL }

        let timestamp = Int(Date().timeIntervalSince1970)
        return archiveDirectory.appendingPathComponent("\(label).\(timestamp).plist.disabled")
    }

    private func joinedStatus(_ first: String?, _ second: String) -> String {
        [first, second]
            .compactMap { $0 }
            .joined(separator: " ")
    }

    private func startServer(executableURL: URL, endpointURL: URL, model: String) throws {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "serve",
            "--model", model,
            "--host", endpointURL.host ?? LocalWhisperServerDefaults.host,
            "--port", "\(endpointURL.port ?? defaultPort(for: endpointURL.scheme))",
            "--without-timestamps",
            "--verbose"
        ]
        process.environment = processEnvironment(executableURL: executableURL)

        let logHandle = makeLogFileHandle()
        process.standardOutput = logHandle
        process.standardError = logHandle
        writeStartupHeader(to: logHandle, executableURL: executableURL, endpointURL: endpointURL, model: model)

        do {
            try process.run()
            managedProcess = process
        } catch {
            throw SayItError.localWhisperServerUnavailable(
                "SayIt could not start whisperkit-cli from \(executableURL.path): \(error.localizedDescription)"
            )
        }
    }

    private func processEnvironment(executableURL: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let inheritedPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = [
            executableURL.deletingLastPathComponent().path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            inheritedPath
        ].joined(separator: ":")
        return environment
    }

    private func findExecutableURL() -> URL? {
        let pathCandidates = ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":")
            .map { String($0) }
            .map { URL(fileURLWithPath: $0).appendingPathComponent("whisperkit-cli").path } ?? []

        let candidates = [
            "/opt/homebrew/bin/whisperkit-cli",
            "/usr/local/bin/whisperkit-cli"
        ] + pathCandidates

        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate).inserted {
            guard fileManager.isExecutableFile(atPath: candidate) else { continue }
            return URL(fileURLWithPath: candidate)
        }

        return nil
    }

    private func isServerReachable(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = LocalWhisperServerDefaults.healthCheckTimeout

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = LocalWhisperServerDefaults.healthCheckTimeout
        configuration.timeoutIntervalForResource = LocalWhisperServerDefaults.healthCheckTimeout
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil

        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        do {
            let (_, response) = try await session.data(for: request)
            return response is HTTPURLResponse
        } catch {
            return false
        }
    }

    private func waitUntilReachable(_ url: URL, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            if await isServerReachable(url) {
                return true
            }

            try? await Task.sleep(nanoseconds: LocalWhisperServerDefaults.pollIntervalNanoseconds)
        }

        return false
    }

    private func healthCheckURL(for endpointURL: URL) throws -> URL {
        guard let scheme = endpointURL.scheme,
              let host = endpointURL.host else {
            throw SayItError.invalidEndpointURL
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = endpointURL.port
        components.path = "/"

        guard let url = components.url else {
            throw SayItError.invalidEndpointURL
        }

        return url
    }

    private func isLocalEndpoint(_ endpointURL: URL) -> Bool {
        guard let host = endpointURL.host?.lowercased() else { return false }
        return LocalWhisperServerDefaults.localHosts.contains(host)
    }

    private func defaultPort(for scheme: String?) -> Int {
        scheme?.lowercased() == "https" ? 443 : 80
    }

    private func normalizedModel(_ model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? LocalWhisperServerDefaults.model : trimmed
    }

    private func displayEndpoint(_ endpointURL: URL) -> String {
        "\(endpointURL.host ?? LocalWhisperServerDefaults.host):\(endpointURL.port ?? defaultPort(for: endpointURL.scheme))"
    }

    private var displayLogPath: String {
        logFileURL()?.path ?? "~/Library/Application Support/SayIt/Logs/whisperkit-server.log"
    }

    private func makeLogFileHandle() -> FileHandle {
        guard let logFileURL = logFileURL() else {
            return FileHandle(forWritingAtPath: "/dev/null") ?? .standardError
        }

        if !fileManager.fileExists(atPath: logFileURL.path) {
            fileManager.createFile(atPath: logFileURL.path, contents: nil)
        }

        guard let handle = try? FileHandle(forWritingTo: logFileURL) else {
            return FileHandle(forWritingAtPath: "/dev/null") ?? .standardError
        }

        _ = try? handle.seekToEnd()
        return handle
    }

    private func writeStartupHeader(to handle: FileHandle, executableURL: URL, endpointURL: URL, model: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let host = endpointURL.host ?? LocalWhisperServerDefaults.host
        let port = endpointURL.port ?? defaultPort(for: endpointURL.scheme)
        let line = """

        [\(timestamp)] SayIt launching Local Whisper:
        executable: \(executableURL.path)
        model: \(model)
        host: \(host)
        port: \(port)
        log: \(displayLogPath)

        """

        guard let data = line.data(using: .utf8) else {
            return
        }

        handle.write(data)
    }

    private func logFileURL() -> URL? {
        guard let supportDirectory = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return nil
        }

        let logsDirectory = supportDirectory
            .appendingPathComponent("SayIt", isDirectory: true)
            .appendingPathComponent("Logs", isDirectory: true)
        try? fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        return logsDirectory.appendingPathComponent("whisperkit-server.log")
    }
}

private struct LaunchctlResult {
    let terminationStatus: Int32
    let output: String
}

private enum LocalWhisperServerDefaults {
    static let host = "127.0.0.1"
    static let model = "large-v3-v20240930_626MB"
    static let healthCheckTimeout: TimeInterval = 1.0
    static let readinessTimeout: TimeInterval = 180.0
    static let pollIntervalNanoseconds: UInt64 = 500_000_000
    static let localHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]
    static let legacyLaunchAgentLabel = "com.krzysztof.sayit.whisperkit"
}
