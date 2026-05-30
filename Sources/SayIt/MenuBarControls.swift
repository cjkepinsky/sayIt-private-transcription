import SwiftUI

struct MenuBarControls: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.isTranscribing {
            Label("Transcribing...", systemImage: "arrow.triangle.2.circlepath")
            Divider()
        }

        Button(primaryActionTitle) {
            Task { await model.toggleRecording() }
        }
        .disabled(model.isTranscribing)

        Divider()

        Menu("Microphone") {
            Button {
                model.selectMicrophone(MicrophoneController.systemDefaultID)
            } label: {
                Label("System Default", systemImage: model.selectedMicrophoneID == MicrophoneController.systemDefaultID ? "checkmark" : "circle")
            }

            Divider()

            ForEach(model.microphoneDevices) { device in
                Button {
                    model.selectMicrophone(device.id)
                } label: {
                    Label(device.displayName, systemImage: model.selectedMicrophoneID == device.id ? "checkmark" : "circle")
                }
            }

            Divider()

            Button("Refresh Microphones") {
                model.refreshMicrophones()
            }
        }

        Button("Show Window") {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }

        Button("Copy Transcript") {
            model.copyTranscriptToPasteboard()
        }
        .disabled(model.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        Toggle("Try Paste After Copying", isOn: $model.tryPasteAfterCopy)

        Toggle("Reduce Speaker Volume", isOn: $model.reduceSpeakerVolumeWhileRecording)

        Toggle("Launch at Login", isOn: Binding(
            get: { model.launchAtLoginEnabled },
            set: { model.setLaunchAtLoginEnabled($0) }
        ))

        Divider()

        Button("Quit SayIt") {
            NSApplication.shared.terminate(nil)
        }
    }

    private var primaryActionTitle: String {
        if model.isRecording {
            return "Stop Dictation"
        }

        if model.isTranscribing {
            return "Transcribing..."
        }

        return "Start Dictation"
    }
}
