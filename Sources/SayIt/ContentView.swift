import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            HSplitView {
                settingsPanel
                    .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)

                transcriptPanel
                    .frame(minWidth: 460)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("SayIt needs attention", isPresented: errorBinding) {
            Button("OK", role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "Unknown error")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding {
            model.lastError != nil
        } set: { isPresented in
            if !isPresented {
                model.lastError = nil
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: model.isRecording ? "waveform.circle.fill" : "mic.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(model.isRecording ? .red : .accentColor)

            VStack(alignment: .leading, spacing: 3) {
                Text("SayIt")
                    .font(.title2.weight(.semibold))
                Text(model.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if model.isRecording {
                Text(model.elapsedTimeText)
                    .font(.system(.body, design: .monospaced).weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.red.opacity(0.12), in: Capsule())
            }

            Button {
                Task { await model.toggleRecording() }
            } label: {
                Label(model.isRecording ? "Stop" : "Record", systemImage: model.isRecording ? "stop.fill" : "record.circle")
                    .frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(model.isRecording ? .red : .accentColor)
        }
        .padding(20)
    }

    private var settingsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SectionHeader(title: "Transcription")

                Picker("Backend", selection: $model.backend) {
                    ForEach(TranscriptionBackend.allCases) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }

                Picker("Language", selection: $model.language) {
                    ForEach(TranscriptionLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }

                Picker("Microphone", selection: Binding(
                    get: { model.selectedMicrophoneID },
                    set: { model.selectMicrophone($0) }
                )) {
                    Text("System Default").tag(MicrophoneController.systemDefaultID)
                    ForEach(model.microphoneDevices) { device in
                        Text(device.displayName).tag(device.id)
                    }
                }

                Text(model.microphoneStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Toggle("Add punctuation and capitalization hints", isOn: $model.enableFormattingPrompt)

                Picker("Keep history", selection: $model.historyRetention) {
                    ForEach(HistoryRetention.allCases) { retention in
                        Text(retention.displayName).tag(retention)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Technical vocabulary")
                        .font(.callout.weight(.medium))
                    TextEditor(text: $model.technicalTerms)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 74)
                        .scrollContentBackground(.hidden)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    Text("Comma-separated words that should survive transcription, for example MVP, API, Swift.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                backendConfiguration

                Divider()

                SectionHeader(title: "Controls")

                Toggle("Global hotkey", isOn: $model.globalHotKeyEnabled)
                    .onChange(of: model.globalHotKeyEnabled) { _, newValue in
                        model.setHotKeyEnabled(newValue)
                    }

                Picker("Shortcut", selection: $model.globalHotKey) {
                    ForEach(GlobalHotKey.allCases) { hotKey in
                        Text(hotKey.displayName).tag(hotKey)
                    }
                }
                .disabled(!model.globalHotKeyEnabled)

                Toggle("Try to paste after copying", isOn: $model.tryPasteAfterCopy)

                Toggle("Reduce speaker volume by 90% while recording", isOn: $model.reduceSpeakerVolumeWhileRecording)

                Toggle("Launch SayIt at login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLoginEnabled($0) }
                ))

                Text(model.launchAtLoginStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack {
                    Image(systemName: model.accessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.accessibilityTrusted ? .green : .orange)
                    Text(model.accessibilityTrusted ? "Accessibility permission is enabled." : "Accessibility permission may be needed for the global hotkey.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    model.requestAccessibilityPermission()
                } label: {
                    Label("Request Accessibility Permission", systemImage: "keyboard")
                }

                HStack {
                    Image(systemName: model.inputMonitoringTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.inputMonitoringTrusted ? .green : .orange)
                    Text(model.inputMonitoringTrusted ? "Input Monitoring permission is enabled." : "Input Monitoring permission may be needed for the global hotkey.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    model.requestInputMonitoringPermission()
                } label: {
                    Label("Request Input Monitoring Permission", systemImage: "keyboard")
                }

                Text(model.hotKeyDiagnostic)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Text(model.audioDuckingDiagnostic)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Text(model.transcriptionDiagnostic)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Paste diagnostics")

                    Text(model.pasteDiagnostic)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }

                Spacer(minLength: 12)
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private var backendConfiguration: some View {
        switch model.backend {
        case .openAI:
            SectionHeader(title: "OpenAI")

            VStack(alignment: .leading, spacing: 8) {
                SecureField("OpenAI API key", text: $model.openAIAPIKey)
                    .textFieldStyle(.roundedBorder)

                TextField("Model", text: $model.openAIModel)
                    .textFieldStyle(.roundedBorder)

                Text("Default: gpt-4o-mini-transcribe. Use gpt-4o-transcribe when quality matters more than cost.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        case .local:
            SectionHeader(title: "Local Whisper")

            VStack(alignment: .leading, spacing: 8) {
                TextField("Endpoint URL", text: $model.localEndpoint)
                    .textFieldStyle(.roundedBorder)

                TextField("Model name", text: $model.localModel)
                    .textFieldStyle(.roundedBorder)

                Text("Use an OpenAI-compatible local endpoint, for example WhisperKit on this Mac or whisper.cpp on your LAN.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(model.localWhisperStatusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Button {
                    Task { await model.checkLocalWhisperServer() }
                } label: {
                    Label("Check Local Whisper Server", systemImage: "bolt.horizontal.circle")
                }
            }
        }
    }

    private var transcriptPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 18) {
                transcriptEditor
                historyList
            }
            .padding(20)
        }
    }

    private var transcriptEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Transcript")

                Button {
                    model.copyTranscriptToPasteboard()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(model.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    model.clearTranscript()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .disabled(model.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            TextEditor(text: $model.transcript)
                .font(.system(size: 16, design: .default))
                .frame(minHeight: 260)
                .scrollContentBackground(.hidden)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    if model.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 38))
                                .foregroundStyle(.tertiary)
                            Text("Your dictated text will appear here.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
        }
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "History")

                Text("\(model.history.count)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .quaternaryLabelColor), in: Capsule())

                Spacer()

                Button {
                    model.clearHistory()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
                .disabled(model.history.isEmpty)
            }

            if model.history.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("Completed transcriptions will appear here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.history) { entry in
                            HistoryRow(entry: entry) {
                                model.copyHistoryEntryToPasteboard(entry)
                            } onRestore: {
                                model.restoreHistoryEntry(entry)
                            }
                        }
                    }
                    .padding(1)
                }
                .frame(minHeight: 160, maxHeight: 250)
            }
        }
    }
}

private struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline)
    }
}

private struct HistoryRow: View {
    let entry: TranscriptionHistoryEntry
    let onCopy: () -> Void
    let onRestore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Button(action: onCopy) {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .labelStyle(.iconOnly)
                .help("Copy")

                Button(action: onRestore) {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
                .labelStyle(.iconOnly)
                .help("Restore to transcript")
            }

            Text(entry.text)
                .font(.callout)
                .lineLimit(4)
                .textSelection(.enabled)
        }
        .padding(10)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        }
    }
}
