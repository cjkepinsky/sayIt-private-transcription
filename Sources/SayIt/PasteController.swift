import AppKit
import ApplicationServices

enum PasteResult {
    case attempted(PasteDiagnostics)
    case noExternalTarget(PasteDiagnostics)
    case failed(PasteDiagnostics)

    var diagnostics: PasteDiagnostics {
        switch self {
        case .attempted(let diagnostics),
             .noExternalTarget(let diagnostics),
             .failed(let diagnostics):
            return diagnostics
        }
    }
}

struct PasteDiagnostics {
    var attemptedAt = Date()
    var accessibilityTrusted = false
    var usedFallbackTarget = false
    var targetApplication: ApplicationSnapshot?
    var frontmostBeforeActivation: ApplicationSnapshot?
    var frontmostBeforePaste: ApplicationSnapshot?
    var activationAttempted = false
    var activationSucceeded: Bool?
    var clipboardTextLength = 0
    var eventSourceCreated = false
    var keyDownEventCreated = false
    var keyUpEventCreated = false
    var pasteShortcutPosted = false
    var note = "Paste has not been attempted yet."

    var displayText: String {
        [
            "Last attempt: \(attemptedAt.formatted(date: .omitted, time: .standard))",
            "Accessibility trusted: \(yesNo(accessibilityTrusted))",
            "Paste target app: \(targetApplication?.displayText ?? "none")",
            "Paste target source: \(usedFallbackTarget ? "frontmost fallback" : "captured at recording start")",
            "Frontmost app before paste activation: \(frontmostBeforeActivation?.displayText ?? "none")",
            "Paste target activation attempted: \(yesNo(activationAttempted))",
            "Paste target activation accepted: \(activationSucceeded.map(yesNo) ?? "not needed")",
            "Frontmost app at paste time: \(frontmostBeforePaste?.displayText ?? "none")",
            "Clipboard text length: \(clipboardTextLength)",
            "Event source created: \(yesNo(eventSourceCreated))",
            "Key events created: down \(yesNo(keyDownEventCreated)), up \(yesNo(keyUpEventCreated))",
            "Cmd+V posted: \(yesNo(pasteShortcutPosted))",
            "Note: \(note)"
        ].joined(separator: "\n")
            + "\nPrivacy: the app above is only the Cmd+V paste destination. SayIt does not send audio or transcript text to that app."
    }

    private func yesNo(_ value: Bool) -> String {
        value ? "yes" : "no"
    }
}

struct ApplicationSnapshot {
    let name: String
    let bundleIdentifier: String
    let processIdentifier: pid_t
    let isActive: Bool

    static func make(_ application: NSRunningApplication?) -> ApplicationSnapshot? {
        guard let application else { return nil }

        return ApplicationSnapshot(
            name: application.localizedName ?? "Unknown",
            bundleIdentifier: application.bundleIdentifier ?? "unknown.bundle",
            processIdentifier: application.processIdentifier,
            isActive: application.isActive
        )
    }

    var displayText: String {
        "\(name) [\(bundleIdentifier), pid \(processIdentifier), active \(isActive ? "yes" : "no")]"
    }
}

@MainActor
final class PasteController {
    func tryPaste(targetApplication: NSRunningApplication?) async -> PasteResult {
        var diagnostics = PasteDiagnostics()
        diagnostics.accessibilityTrusted = HotKeyMonitor.isAccessibilityTrusted(prompt: false)
        diagnostics.clipboardTextLength = NSPasteboard.general.string(forType: .string)?.count ?? 0
        diagnostics.frontmostBeforeActivation = ApplicationSnapshot.make(NSWorkspace.shared.frontmostApplication)
        diagnostics.usedFallbackTarget = targetApplication == nil

        let application = targetApplication ?? NSWorkspace.shared.frontmostApplication
        diagnostics.targetApplication = ApplicationSnapshot.make(application)

        guard let application, isExternalApplication(application) else {
            diagnostics.note = "No external paste target app was available. Click a text field in the app where text should be pasted before starting dictation."
            return .noExternalTarget(diagnostics)
        }

        guard !application.isTerminated else {
            diagnostics.note = "The captured paste target app has already terminated."
            return .failed(diagnostics)
        }

        guard diagnostics.accessibilityTrusted else {
            diagnostics.note = "SayIt is not trusted in Accessibility, so macOS is likely blocking synthetic Cmd+V paste events."
            return .failed(diagnostics)
        }

        if !application.isActive {
            diagnostics.activationAttempted = true
            NSApplication.shared.yieldActivation(to: application)
            let activationSucceeded = application.activate(from: .current, options: [])
            diagnostics.activationSucceeded = activationSucceeded

            guard activationSucceeded else {
                diagnostics.note = "The target app did not accept activation."
                return .failed(diagnostics)
            }

            try? await Task.sleep(nanoseconds: Timing.afterActivationDelay)
        }

        try? await Task.sleep(nanoseconds: Timing.beforePasteDelay)
        diagnostics.frontmostBeforePaste = ApplicationSnapshot.make(NSWorkspace.shared.frontmostApplication)

        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier else {
            diagnostics.note = "The paste target app was not frontmost when SayIt was ready to send Cmd+V."
            return .failed(diagnostics)
        }

        let posted = postCommandV(diagnostics: &diagnostics)
        diagnostics.note = posted ? "Cmd+V paste shortcut was posted to the current frontmost app. This is paste automation only, not a transcription backend call." : "SayIt could not create the keyboard events for Cmd+V."
        return posted ? .attempted(diagnostics) : .failed(diagnostics)
    }

    private func postCommandV(diagnostics: inout PasteDiagnostics) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        diagnostics.eventSourceCreated = source != nil

        guard let source else {
            return false
        }

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: KeyCode.v, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: KeyCode.v, keyDown: false)
        diagnostics.keyDownEventCreated = keyDown != nil
        diagnostics.keyUpEventCreated = keyUp != nil

        guard let keyDown, let keyUp else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        diagnostics.pasteShortcutPosted = true
        return true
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
}

private enum KeyCode {
    static let v: CGKeyCode = 9
}

private enum Timing {
    static let afterActivationDelay: UInt64 = 300_000_000
    static let beforePasteDelay: UInt64 = 250_000_000
}
