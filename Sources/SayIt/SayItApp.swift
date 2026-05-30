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
            MenuBarStatusIcon(isRecording: model.isRecording)
        }
    }
}

private struct MenuBarStatusIcon: View {
    let isRecording: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(backgroundGradient)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(.white.opacity(0.28), lineWidth: 0.7)
                }

            Image(systemName: isRecording ? "waveform" : "mic.fill")
                .font(.system(size: isRecording ? 10 : 11, weight: .bold))
                .foregroundStyle(.white)
                .symbolRenderingMode(.monochrome)
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(isRecording ? "SayIt recording" : "SayIt")
    }

    private var backgroundGradient: LinearGradient {
        if isRecording {
            LinearGradient(
                colors: [
                    Color(red: 0.98, green: 0.20, blue: 0.24),
                    Color(red: 0.65, green: 0.04, blue: 0.10)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.46, blue: 1.00),
                    Color(red: 0.00, green: 0.23, blue: 0.78)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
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
