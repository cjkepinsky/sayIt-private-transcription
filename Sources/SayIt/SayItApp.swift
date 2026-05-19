import SwiftUI

@main
struct SayItApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("SayIt", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 620)
                .onAppear {
                    appDelegate.model = model
                }
        }
        .commands {
            CommandMenu("Dictation") {
                Button(model.isRecording ? "Stop Dictation" : "Start Dictation") {
                    Task { await model.toggleRecording() }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Clear Transcript") {
                    model.clearTranscript()
                }
                .keyboardShortcut(.delete, modifiers: [.command])
            }
        }

        MenuBarExtra {
            MenuBarControls()
                .environmentObject(model)
        } label: {
            Label("SayIt", systemImage: model.isRecording ? "waveform.circle.fill" : "mic.circle")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.restoreSpeakerVolumeIfNeeded()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
