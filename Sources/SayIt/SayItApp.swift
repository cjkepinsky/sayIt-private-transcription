import SwiftUI

@main
struct SayItApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("SayIt", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 860, minHeight: 620)
                .onAppear {
                    appDelegate.model = model
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) { }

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
            MenuBarStatusIcon(
                isRecording: model.isRecording,
                isTranscribing: model.isTranscribing,
                transcribingIndicatorFrame: model.transcribingIndicatorFrame
            )
        }
    }
}

private struct MenuBarStatusIcon: View {
    let isRecording: Bool
    let isTranscribing: Bool
    let transcribingIndicatorFrame: Int

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(backgroundGradient)
                .overlay(border)

            statusGlyph
        }
        .frame(width: 18, height: 18)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var statusGlyph: some View {
        if isTranscribing {
            Image(systemName: "arrow.triangle.2.circlepath")
                .menuBarGlyphStyle(size: 10)
                .rotationEffect(.degrees(Double(transcribingIndicatorFrame) * 90))
                .animation(.linear(duration: 0.18), value: transcribingIndicatorFrame)
        } else {
            Image(systemName: isRecording ? "waveform" : "mic.fill")
                .menuBarGlyphStyle(size: isRecording ? 10 : 11)
        }
    }

    private var border: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .stroke(.white.opacity(0.28), lineWidth: 0.7)
    }

    private var accessibilityLabel: String {
        if isRecording {
            return "SayIt recording"
        }

        if isTranscribing {
            return "SayIt transcribing"
        }

        return "SayIt"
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
        } else if isTranscribing {
            LinearGradient(
                colors: [
                    Color(red: 0.93, green: 0.52, blue: 0.08),
                    Color(red: 0.72, green: 0.26, blue: 0.02)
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

private extension View {
    func menuBarGlyphStyle(size: CGFloat) -> some View {
        self
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.white)
            .symbolRenderingMode(.monochrome)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.restoreSpeakerVolumeIfNeeded()
        model?.stopManagedLocalWhisperServer()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
