import SwiftUI

struct MenuBarControls: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(model.isRecording ? "Stop Dictation" : "Start Dictation") {
            Task { await model.toggleRecording() }
        }

        Divider()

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
}
