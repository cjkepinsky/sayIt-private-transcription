import AppKit
import AVFoundation
import Combine
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published var backend: TranscriptionBackend {
        didSet {
            defaults.set(backend.rawValue, forKey: DefaultsKey.backend)

            if backend == .local {
                Task { @MainActor in
                    await checkLocalWhisperServer(showAlertOnFailure: false)
                }
            } else {
                localWhisperStatusMessage = "Local Whisper is inactive while OpenAI backend is selected."
            }
        }
    }

    @Published var language: TranscriptionLanguage {
        didSet { defaults.set(language.rawValue, forKey: DefaultsKey.language) }
    }

    @Published var openAIAPIKey: String {
        didSet { defaults.set(openAIAPIKey, forKey: DefaultsKey.openAIAPIKey) }
    }

    @Published var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: DefaultsKey.openAIModel) }
    }

    @Published var localEndpoint: String {
        didSet { defaults.set(localEndpoint, forKey: DefaultsKey.localEndpoint) }
    }

    @Published var localModel: String {
        didSet { defaults.set(localModel, forKey: DefaultsKey.localModel) }
    }

    @Published var technicalTerms: String {
        didSet { defaults.set(technicalTerms, forKey: DefaultsKey.technicalTerms) }
    }

    @Published var enableFormattingPrompt: Bool {
        didSet { defaults.set(enableFormattingPrompt, forKey: DefaultsKey.enableFormattingPrompt) }
    }

    @Published var globalHotKeyEnabled: Bool {
        didSet { defaults.set(globalHotKeyEnabled, forKey: DefaultsKey.globalHotKeyEnabled) }
    }

    @Published var globalHotKey: GlobalHotKey {
        didSet {
            defaults.set(globalHotKey.rawValue, forKey: DefaultsKey.globalHotKey)
            guard globalHotKeyEnabled else { return }
            refreshKeyboardPermissionStatus()
            hotKeyMonitor.start(hotKey: globalHotKey)
        }
    }

    @Published var tryPasteAfterCopy: Bool {
        didSet { defaults.set(tryPasteAfterCopy, forKey: DefaultsKey.tryPasteAfterCopy) }
    }

    @Published var reduceSpeakerVolumeWhileRecording: Bool {
        didSet { defaults.set(reduceSpeakerVolumeWhileRecording, forKey: DefaultsKey.reduceSpeakerVolumeWhileRecording) }
    }

    @Published var selectedMicrophoneID = MicrophoneController.systemDefaultID {
        didSet {
            defaults.set(selectedMicrophoneID, forKey: DefaultsKey.selectedMicrophoneID)
            applySelectedMicrophoneChoice()
        }
    }

    @Published var historyRetention: HistoryRetention {
        didSet {
            defaults.set(historyRetention.rawValue, forKey: DefaultsKey.historyRetention)
            pruneAndSaveHistory()
        }
    }

    @Published private(set) var isRecording = false
    @Published private(set) var isTranscribing = false
    @Published private(set) var statusMessage = "Ready"
    @Published private(set) var transcribingIndicatorFrame = 0
    @Published private(set) var elapsedTimeText = "00:00"
    @Published private(set) var accessibilityTrusted = HotKeyMonitor.isAccessibilityTrusted(prompt: false)
    @Published private(set) var inputMonitoringTrusted = HotKeyMonitor.isInputMonitoringTrusted(prompt: false)
    @Published private(set) var hotKeyDiagnostic = "Hotkey monitor not started."
    @Published private(set) var pasteDiagnostic = "Paste diagnostic has not run yet."
    @Published private(set) var audioDuckingDiagnostic = "Speaker volume reduction has not run yet."
    @Published private(set) var transcriptionDiagnostic = "Transcription timing has not run yet."
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var localWhisperStatusMessage = "Local Whisper server has not been checked yet."
    @Published private(set) var launchAtLoginStatusMessage = "Launch at login status has not been checked yet."
    @Published private(set) var microphoneDevices: [MicrophoneDevice] = []
    @Published private(set) var microphoneStatusMessage = "Microphone list has not been loaded yet."
    @Published private(set) var history: [TranscriptionHistoryEntry] = []
    @Published var transcript = ""
    @Published var lastError: String?

    private let defaults = UserDefaults.standard
    private let recorder = AudioRecorder()
    private let transcriptionClient = TranscriptionClient()
    private let hotKeyMonitor = HotKeyMonitor()
    private let historyStore = HistoryStore()
    private let pasteController = PasteController()
    private let audioDucker = AudioDucker()
    private let launchAtLoginController = LaunchAtLoginController()
    private let localWhisperServerController = LocalWhisperServerController()
    private let microphoneController = MicrophoneController()
    private var recordingStartedAt: Date?
    private var elapsedTimer: Timer?
    private var transcribingIndicatorTimer: Timer?
    private var microphoneChangeTask: Task<Void, Never>?
    private var dictationTargetApplication: NSRunningApplication?

    init() {
        backend = TranscriptionBackend(rawValue: defaults.string(forKey: DefaultsKey.backend) ?? "") ?? .openAI
        language = TranscriptionLanguage(rawValue: defaults.string(forKey: DefaultsKey.language) ?? "") ?? .polish
        openAIAPIKey = defaults.string(forKey: DefaultsKey.openAIAPIKey) ?? ""
        openAIModel = defaults.string(forKey: DefaultsKey.openAIModel) ?? "gpt-4o-mini-transcribe"
        localEndpoint = defaults.string(forKey: DefaultsKey.localEndpoint) ?? "http://127.0.0.1:50060/v1/audio/transcriptions"
        localModel = defaults.string(forKey: DefaultsKey.localModel) ?? "large-v3-v20240930_626MB"
        technicalTerms = defaults.string(forKey: DefaultsKey.technicalTerms) ?? "MVP, API, OpenAI, Swift, macOS, backend, frontend, GitHub, pull request, Whisper, Wispr Flow"
        enableFormattingPrompt = defaults.object(forKey: DefaultsKey.enableFormattingPrompt) as? Bool ?? true
        globalHotKeyEnabled = defaults.object(forKey: DefaultsKey.globalHotKeyEnabled) as? Bool ?? true
        globalHotKey = GlobalHotKey(rawValue: defaults.string(forKey: DefaultsKey.globalHotKey) ?? "") ?? .controlCommand
        tryPasteAfterCopy = defaults.object(forKey: DefaultsKey.tryPasteAfterCopy) as? Bool ?? true
        reduceSpeakerVolumeWhileRecording = defaults.object(forKey: DefaultsKey.reduceSpeakerVolumeWhileRecording) as? Bool ?? true
        selectedMicrophoneID = defaults.string(forKey: DefaultsKey.selectedMicrophoneID) ?? MicrophoneController.systemDefaultID
        historyRetention = HistoryRetention(rawValue: defaults.string(forKey: DefaultsKey.historyRetention) ?? "") ?? .oneWeek
        history = historyStore.load(retention: historyRetention)
        refreshLaunchAtLoginStatus()
        refreshMicrophones()
        startMicrophoneChangeMonitor()
        startHotKeyMonitor()

        if backend == .local {
            Task { @MainActor in
                await checkLocalWhisperServer(showAlertOnFailure: false)
            }
        }
    }

    func startHotKeyMonitor() {
        hotKeyMonitor.onHotKeyChanged = { [weak self] isPressed in
            Task { @MainActor in
                guard let self, self.globalHotKeyEnabled else { return }

                if isPressed {
                    await self.startRecording()
                    if !self.isRecording {
                        self.hotKeyMonitor.syncActiveStateFromApp(false)
                    }
                } else {
                    await self.stopRecordingAndTranscribe()
                    self.hotKeyMonitor.syncActiveStateFromApp(false)
                }
            }
        }

        hotKeyMonitor.onDiagnosticChanged = { [weak self] diagnostic in
            Task { @MainActor in
                self?.hotKeyDiagnostic = diagnostic
            }
        }

        setHotKeyEnabled(globalHotKeyEnabled)
    }

    func setHotKeyEnabled(_ isEnabled: Bool) {
        globalHotKeyEnabled = isEnabled

        if isEnabled {
            refreshKeyboardPermissionStatus()
            hotKeyMonitor.start(hotKey: globalHotKey)
        } else {
            hotKeyMonitor.stop()
            hotKeyDiagnostic = "Hotkey monitor disabled."
        }
    }

    func requestAccessibilityPermission() {
        accessibilityTrusted = HotKeyMonitor.isAccessibilityTrusted(prompt: true)
        inputMonitoringTrusted = HotKeyMonitor.isInputMonitoringTrusted(prompt: false)
        statusMessage = accessibilityTrusted ? "Accessibility permission is enabled." : "Accessibility permission requested."
        if globalHotKeyEnabled {
            hotKeyMonitor.start(hotKey: globalHotKey)
        }
    }

    func requestInputMonitoringPermission() {
        inputMonitoringTrusted = HotKeyMonitor.isInputMonitoringTrusted(prompt: true)
        accessibilityTrusted = HotKeyMonitor.isAccessibilityTrusted(prompt: false)
        statusMessage = inputMonitoringTrusted ? "Input Monitoring permission is enabled." : "Input Monitoring permission requested."
        if globalHotKeyEnabled {
            hotKeyMonitor.start(hotKey: globalHotKey)
        }
    }

    func refreshMicrophones() {
        do {
            let devices = try microphoneController.availableInputDevices()
            updateMicrophoneList(devices)
        } catch {
            microphoneDevices = []
            microphoneStatusMessage = "Microphone list could not be loaded: \(error.localizedDescription)"
        }
    }

    func selectMicrophone(_ id: String) {
        guard selectedMicrophoneID != id else {
            applySelectedMicrophoneChoice()
            return
        }

        selectedMicrophoneID = id
    }

    private func updateMicrophoneList(_ devices: [MicrophoneDevice]) {
        microphoneDevices = devices
        microphoneStatusMessage = microphoneStatus(for: devices)
    }

    private func microphoneStatus(for devices: [MicrophoneDevice]) -> String {
        let currentDefault = devices.first { $0.isDefault }?.name ?? "unknown"

        if selectedMicrophoneID == MicrophoneController.systemDefaultID {
            return "Using macOS system default microphone: \(currentDefault)."
        }

        if let selected = devices.first(where: { $0.id == selectedMicrophoneID }) {
            return "Selected microphone: \(selected.name). Current macOS default: \(currentDefault)."
        }

        return "Selected microphone is not connected. SayIt will use the current system default: \(currentDefault)."
    }

    func toggleRecording() async {
        if isRecording {
            await stopRecordingAndTranscribe()
            hotKeyMonitor.syncActiveStateFromApp(false)
        } else {
            await startRecording()
            hotKeyMonitor.syncActiveStateFromApp(isRecording)
        }
    }

    func startRecording() async {
        guard !isRecording, !isTranscribing else { return }

        do {
            dictationTargetApplication = captureDictationTargetApplication()
            pasteDiagnostic = "Paste target app captured for later Cmd+V: \(describe(application: dictationTargetApplication)). No audio or transcript is sent to this app."
            let hasPermission = await recorder.requestMicrophonePermission()
            guard hasPermission else {
                dictationTargetApplication = nil
                statusMessage = "Microphone permission is required."
                lastError = "Please allow microphone access for SayIt in System Settings."
                return
            }

            prepareSelectedMicrophoneForRecording()
            duckSpeakerVolumeForRecording()
            try recorder.start()
            isRecording = true
            recordingStartedAt = Date()
            statusMessage = "Recording. Press \(globalHotKey.displayName) again or Stop to transcribe."
            startElapsedTimer()
        } catch {
            restoreSpeakerVolumeAfterRecording()
            dictationTargetApplication = nil
            statusMessage = "Recording failed."
            lastError = error.localizedDescription
        }
    }

    func stopRecordingAndTranscribe() async {
        guard isRecording else { return }

        elapsedTimer?.invalidate()
        elapsedTimer = nil
        elapsedTimeText = "00:00"
        isRecording = false
        let recordedDuration = recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        recordingStartedAt = nil

        guard let audioURL = recorder.stop() else {
            restoreSpeakerVolumeAfterRecording()
            dictationTargetApplication = nil
            statusMessage = "No recording was captured."
            return
        }
        restoreSpeakerVolumeAfterRecording()

        guard recordedDuration >= RecordingRules.minimumDuration else {
            dictationTargetApplication = nil
            try? FileManager.default.removeItem(at: audioURL)
            statusMessage = "Recording ignored because it was too short."
            return
        }

        await transcribe(audioURL: audioURL)
        dictationTargetApplication = nil
        hotKeyMonitor.syncActiveStateFromApp(false)
    }

    func clearTranscript() {
        transcript = ""
        statusMessage = "Transcript cleared."
    }

    func clearHistory() {
        history = []
        historyStore.save(history, retention: historyRetention)
        statusMessage = "History cleared."
    }

    func copyTranscriptToPasteboard() {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        copyTextToPasteboard(trimmed)
        statusMessage = "Transcript copied to clipboard."
    }

    func copyHistoryEntryToPasteboard(_ entry: TranscriptionHistoryEntry) {
        copyTextToPasteboard(entry.text)
        statusMessage = "History item copied to clipboard."
    }

    func restoreHistoryEntry(_ entry: TranscriptionHistoryEntry) {
        if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcript = entry.text
        } else {
            transcript += "\n\n" + entry.text
        }
        copyTextToPasteboard(entry.text)
        statusMessage = "History item restored and copied to clipboard."
    }

    func checkLocalWhisperServer() async {
        await checkLocalWhisperServer(showAlertOnFailure: true)
    }

    func restoreSpeakerVolumeIfNeeded() {
        let report = audioDucker.restore()
        if report.status != .skipped {
            audioDuckingDiagnostic = report.displayText
        }
    }

    func stopManagedLocalWhisperServer() {
        localWhisperServerController.stopManagedServer()
    }

    func refreshLaunchAtLoginStatus() {
        let report = launchAtLoginController.report()
        launchAtLoginEnabled = report.isEnabled
        launchAtLoginStatusMessage = report.message
    }

    func setLaunchAtLoginEnabled(_ isEnabled: Bool) {
        do {
            try launchAtLoginController.setEnabled(isEnabled)
            refreshLaunchAtLoginStatus()
        } catch {
            refreshLaunchAtLoginStatus()
            launchAtLoginStatusMessage = "Launch at login could not be updated: \(error.localizedDescription)"
            lastError = launchAtLoginStatusMessage
        }
    }

    private func transcribe(audioURL: URL) async {
        startTranscriptionProgressIndicator()
        statusMessage = "Transcribing..."
        var shouldRemoveAudio = true

        defer {
            stopTranscriptionProgressIndicator()
            if shouldRemoveAudio {
                try? FileManager.default.removeItem(at: audioURL)
            }
        }

        let audioDescription = audioUploadDescription(for: audioURL)
        let transcriptionStartedAt = Date()

        do {
            let prompt = PromptBuilder.makePrompt(
                language: language,
                technicalTerms: technicalTerms,
                includeFormattingHints: enableFormattingPrompt
            )

            let endpointURL = try selectedEndpointURL()

            if backend == .local {
                _ = try await ensureLocalWhisperServer(endpointURL: endpointURL, updateMainStatus: true)
                statusMessage = "Transcribing..."
            }

            let request = TranscriptionRequest(
                audioURL: audioURL,
                backend: backend,
                language: language,
                model: selectedModel,
                endpointURL: endpointURL,
                apiKey: backend == .openAI ? openAIAPIKey : nil,
                prompt: prompt
            )

            let result = try await transcriptionClient.transcribe(request)
            let transcriptionElapsed = Date().timeIntervalSince(transcriptionStartedAt)
            let insertedText = appendTranscript(result.text)
            let languageDiagnostic = languageDiagnostic(for: request, result: result)
            transcriptionDiagnostic = "Transcribed \(audioDescription) in \(formatDuration(transcriptionElapsed)). \(languageDiagnostic)"

            if insertedText.isEmpty {
                shouldRemoveAudio = false
                let diagnosticPath = preserveDiagnosticAudio(audioURL: audioURL, reason: "empty-transcription")
                transcriptionDiagnostic = "Empty transcription for \(audioDescription) after \(formatDuration(transcriptionElapsed)). \(languageDiagnostic) Diagnostic audio: \(diagnosticPath)"
                statusMessage = "Transcription returned no text. Diagnostic audio saved."
            } else {
                addHistoryEntry(insertedText)
                copyTextToPasteboard(insertedText)
                if tryPasteAfterCopy {
                    let pasteResult = await pasteController.tryPaste(targetApplication: dictationTargetApplication)
                    refreshKeyboardPermissionStatus()
                    pasteDiagnostic = pasteResult.diagnostics.displayText
                    statusMessage = statusMessage(for: pasteResult)
                } else {
                    pasteDiagnostic = "Paste skipped because Try to paste after copying is off."
                    statusMessage = "Transcription copied to clipboard."
                }
            }
        } catch {
            let transcriptionElapsed = Date().timeIntervalSince(transcriptionStartedAt)
            transcriptionDiagnostic = "Transcription failed for \(audioDescription) after \(formatDuration(transcriptionElapsed))."
            statusMessage = "Transcription failed."
            lastError = "[\(formatTimestamp(Date()))] \(error.localizedDescription)"
        }
    }

    private func checkLocalWhisperServer(showAlertOnFailure: Bool) async {
        guard backend == .local else {
            localWhisperStatusMessage = "Local Whisper is inactive while OpenAI backend is selected."
            return
        }

        do {
            let endpointURL = try selectedEndpointURL()
            _ = try await ensureLocalWhisperServer(endpointURL: endpointURL, updateMainStatus: false)
        } catch {
            localWhisperStatusMessage = error.localizedDescription
            if showAlertOnFailure {
                lastError = error.localizedDescription
            }
        }
    }

    @discardableResult
    private func ensureLocalWhisperServer(endpointURL: URL, updateMainStatus: Bool) async throws -> LocalWhisperServerReport {
        localWhisperStatusMessage = "Checking Local Whisper server..."
        if updateMainStatus {
            statusMessage = "Checking Local Whisper server..."
        }

        let report = try await localWhisperServerController.ensureRunning(endpointURL: endpointURL, model: selectedModel)
        localWhisperStatusMessage = report.displayText
        if updateMainStatus, report.didStartServer {
            statusMessage = "Local Whisper server started."
        }
        return report
    }

    private func startTranscriptionProgressIndicator() {
        transcribingIndicatorTimer?.invalidate()
        transcribingIndicatorFrame = 0
        isTranscribing = true

        transcribingIndicatorTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.transcribingIndicatorFrame = (self.transcribingIndicatorFrame + 1) % 4
            }
        }
    }

    private func stopTranscriptionProgressIndicator() {
        transcribingIndicatorTimer?.invalidate()
        transcribingIndicatorTimer = nil
        transcribingIndicatorFrame = 0
        isTranscribing = false
    }

    private func audioUploadDescription(for url: URL) -> String {
        let sizeText = audioFileSizeText(for: url)
        let format = url.pathExtension.isEmpty ? "audio" : url.pathExtension.uppercased()
        return [format, sizeText, audioTechnicalDetails(for: url)].compactMap(\.self).joined(separator: ", ")
    }

    private func audioFileSizeText(for url: URL) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return "unknown size"
        }

        return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
    }

    private func audioTechnicalDetails(for url: URL) -> String? {
        guard let audioFile = try? AVAudioFile(forReading: url) else {
            return nil
        }

        let format = audioFile.processingFormat
        let sampleRate = Int(format.sampleRate.rounded())
        let channels = Int(format.channelCount)
        let duration: TimeInterval = if format.sampleRate > 0 {
            Double(audioFile.length) / format.sampleRate
        } else {
            0
        }
        return "\(formatDuration(duration)), \(sampleRate) Hz, \(channels) ch"
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        if duration < 10 {
            return String(format: "%.1fs", duration)
        }

        return "\(Int(duration.rounded()))s"
    }

    private func formatTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        formatter.locale = .current
        return formatter.string(from: date)
    }

    private func languageDiagnostic(for request: TranscriptionRequest, result: TranscriptionResult) -> String {
        [
            "Requested language: \(languageLabel(for: request.language.apiCode)).",
            "Detected language: \(languageLabel(for: result.detectedLanguageCode)).",
            "Response format: \(result.responseFormat)."
        ].joined(separator: " ")
    }

    private func languageLabel(for code: String?) -> String {
        let trimmed = code?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return "not returned" }

        switch trimmed.lowercased() {
        case "pl":
            return "pl (Polish)"
        case "en":
            return "en (English)"
        default:
            return trimmed
        }
    }

    private func preserveDiagnosticAudio(audioURL: URL, reason: String) -> String {
        do {
            let supportDirectory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let diagnosticsDirectory = supportDirectory
                .appendingPathComponent("SayIt", isDirectory: true)
                .appendingPathComponent("Diagnostics", isDirectory: true)
            try FileManager.default.createDirectory(at: diagnosticsDirectory, withIntermediateDirectories: true)

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            formatter.locale = Locale(identifier: "en_US_POSIX")
            let fileExtension = audioURL.pathExtension.isEmpty ? "audio" : audioURL.pathExtension
            let destination = diagnosticsDirectory
                .appendingPathComponent("\(reason)-\(formatter.string(from: Date())).\(fileExtension)")

            try FileManager.default.copyItem(at: audioURL, to: destination)
            return destination.path
        } catch {
            return "could not save diagnostic audio: \(error.localizedDescription)"
        }
    }

    private func appendTranscript(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcript = trimmed
        } else {
            transcript += "\n\n" + trimmed
        }

        return trimmed
    }

    private func copyTextToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func startMicrophoneChangeMonitor() {
        do {
            try microphoneController.startMonitoringInputChanges { [weak self] in
                Task { @MainActor in
                    self?.scheduleSelectedMicrophoneRestore()
                }
            }
        } catch {
            microphoneStatusMessage = "Microphone auto-restore could not start: \(error.localizedDescription)"
        }
    }

    private func scheduleSelectedMicrophoneRestore() {
        microphoneChangeTask?.cancel()
        microphoneChangeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.restoreSelectedMicrophoneAfterSystemChange()
        }
    }

    private func restoreSelectedMicrophoneAfterSystemChange() {
        guard selectedMicrophoneID != MicrophoneController.systemDefaultID else {
            refreshMicrophones()
            return
        }

        do {
            let devices = try microphoneController.availableInputDevices()
            updateMicrophoneList(devices)

            guard devices.contains(where: { $0.id == selectedMicrophoneID }) else {
                return
            }

            let currentDefaultID = devices.first { $0.isDefault }?.id
            guard currentDefaultID != selectedMicrophoneID else { return }

            let selected = try microphoneController.setDefaultInputDevice(uid: selectedMicrophoneID)
            refreshMicrophones()
            microphoneStatusMessage = "Restored selected microphone: \(selected.name)."
        } catch {
            microphoneStatusMessage = "Selected microphone could not be restored: \(error.localizedDescription)"
        }
    }

    private func applySelectedMicrophoneChoice() {
        guard selectedMicrophoneID != MicrophoneController.systemDefaultID else {
            refreshMicrophones()
            return
        }

        do {
            let selected = try microphoneController.setDefaultInputDevice(uid: selectedMicrophoneID)
            refreshMicrophones()
            microphoneStatusMessage = "Selected microphone: \(selected.name)."
        } catch {
            refreshMicrophones()
            microphoneStatusMessage = "Could not select microphone: \(error.localizedDescription)"
            lastError = microphoneStatusMessage
        }
    }

    private func prepareSelectedMicrophoneForRecording() {
        guard selectedMicrophoneID != MicrophoneController.systemDefaultID else {
            refreshMicrophones()
            return
        }

        do {
            let selected = try microphoneController.setDefaultInputDevice(uid: selectedMicrophoneID)
            microphoneStatusMessage = "Recording microphone: \(selected.name)."
        } catch {
            microphoneStatusMessage = "Selected microphone could not be used: \(error.localizedDescription). Recording with the current system default."
        }
    }

    private func duckSpeakerVolumeForRecording() {
        guard reduceSpeakerVolumeWhileRecording else {
            audioDuckingDiagnostic = "Speaker volume reduction skipped because the setting is off."
            return
        }

        audioDuckingDiagnostic = audioDucker.duck(by: AudioDucking.duckingAmount).displayText
    }

    private func restoreSpeakerVolumeAfterRecording() {
        let report = audioDucker.restore()
        if report.status != .skipped {
            audioDuckingDiagnostic = report.displayText
        }
    }

    private func captureDictationTargetApplication() -> NSRunningApplication? {
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
              isExternalApplication(frontmostApplication) else {
            return nil
        }

        return frontmostApplication
    }

    private func isExternalApplication(_ application: NSRunningApplication) -> Bool {
        if application.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return false
        }

        if let ownBundleIdentifier = Bundle.main.bundleIdentifier,
           application.bundleIdentifier == ownBundleIdentifier {
            return false
        }

        return true
    }

    private func statusMessage(for pasteResult: PasteResult) -> String {
        switch pasteResult {
        case .attempted:
            return "Transcription copied and paste attempted."
        case .noExternalTarget:
            return "Transcription copied to clipboard."
        case .failed:
            return "Transcription copied, but paste shortcut could not be sent."
        }
    }

    private func describe(application: NSRunningApplication?) -> String {
        guard let application else {
            return "none"
        }

        let name = application.localizedName ?? "Unknown"
        let bundleIdentifier = application.bundleIdentifier ?? "unknown.bundle"
        return "\(name) [\(bundleIdentifier), pid \(application.processIdentifier)]"
    }

    private func addHistoryEntry(_ text: String) {
        let entry = TranscriptionHistoryEntry(text: text)
        history.insert(entry, at: 0)
        pruneAndSaveHistory()
    }

    private func pruneAndSaveHistory() {
        history = historyStore.prune(history, retention: historyRetention)
        historyStore.save(history, retention: historyRetention)
    }

    private var selectedModel: String {
        switch backend {
        case .openAI:
            openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
        case .local:
            localModel.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func selectedEndpointURL() throws -> URL {
        switch backend {
        case .openAI:
            return URL(string: "https://api.openai.com/v1/audio/transcriptions")!
        case .local:
            let trimmed = localEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), !trimmed.isEmpty else {
                throw SayItError.invalidEndpointURL
            }

            return url
        }
    }

    private func refreshKeyboardPermissionStatus() {
        accessibilityTrusted = HotKeyMonitor.isAccessibilityTrusted(prompt: false)
        inputMonitoringTrusted = HotKeyMonitor.isInputMonitoringTrusted(prompt: false)
    }

    private func startElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let startedAt = self.recordingStartedAt else { return }
                let elapsed = Int(Date().timeIntervalSince(startedAt))
                self.elapsedTimeText = String(format: "%02d:%02d", elapsed / 60, elapsed % 60)
            }
        }
    }

}

private enum DefaultsKey {
    static let backend = "backend"
    static let language = "language"
    static let openAIAPIKey = "openAIAPIKey"
    static let openAIModel = "openAIModel"
    static let localEndpoint = "localEndpoint"
    static let localModel = "localModel"
    static let technicalTerms = "technicalTerms"
    static let enableFormattingPrompt = "enableFormattingPrompt"
    static let globalHotKeyEnabled = "globalHotKeyEnabled"
    static let globalHotKey = "globalHotKey"
    static let tryPasteAfterCopy = "tryPasteAfterCopy"
    static let reduceSpeakerVolumeWhileRecording = "reduceSpeakerVolumeWhileRecording"
    static let selectedMicrophoneID = "selectedMicrophoneID"
    static let historyRetention = "historyRetention"
}

private enum RecordingRules {
    static let minimumDuration: TimeInterval = 0.45
}

private enum AudioDucking {
    static let duckingAmount: Float32 = 0.9
}
