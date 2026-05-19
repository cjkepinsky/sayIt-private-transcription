import AppKit
import ApplicationServices

final class HotKeyMonitor {
    var onHotKeyChanged: ((Bool) -> Void)?
    var onDiagnosticChanged: ((String) -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pollingTimer: DispatchSourceTimer?
    private var isHotKeyActive = false
    private var isReadyForNextPress = true
    private var lastPolledStateDescription = ""
    private var rearmWorkItem: DispatchWorkItem?

    static func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func start() {
        stop()

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
            return event
        }

        startPollingKeyState()
        publishDiagnostic("Hotkey monitor active. Waiting for Control + Command.")
    }

    func stop() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }

        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }

        pollingTimer?.cancel()
        rearmWorkItem?.cancel()
        pollingTimer = nil
        rearmWorkItem = nil
        globalMonitor = nil
        localMonitor = nil
        isReadyForNextPress = true
        setHotKeyActive(false)
    }

    func syncActiveStateFromApp(_ isActive: Bool) {
        isHotKeyActive = isActive
    }

    private func handle(_ event: NSEvent) {
        publishDiagnostic("Last modifier event: keyCode \(event.keyCode).")
        pollKeyState()
    }

    private func startPollingKeyState() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(35), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            self?.pollKeyState()
        }
        pollingTimer = timer
        timer.resume()
    }

    private func pollKeyState() {
        let leftControlDown = CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftControl)
        let rightControlDown = CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightControl)
        let leftCommandDown = CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftCommand)
        let rightCommandDown = CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightCommand)
        let controlDown = leftControlDown || rightControlDown
        let commandDown = leftCommandDown || rightCommandDown
        let comboDown = controlDown && commandDown
        let description = "Polled keys: control \(controlDown ? "down" : "up"), command \(commandDown ? "down" : "up")."

        if description != lastPolledStateDescription {
            lastPolledStateDescription = description
            publishDiagnostic(description)
        }

        updateRawHotKeyState(comboDown)
    }

    private func updateRawHotKeyState(_ isPressed: Bool) {
        if isPressed {
            rearmWorkItem?.cancel()
            rearmWorkItem = nil
            triggerToggleIfReady()
            return
        }

        scheduleRearmAfterStableRelease()
    }

    private func scheduleRearmAfterStableRelease() {
        guard !isReadyForNextPress, rearmWorkItem == nil else { return }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.rearmWorkItem = nil
            self.isReadyForNextPress = true
            self.publishDiagnostic("Control + Command ready for next toggle.")
        }

        rearmWorkItem = workItem
        publishDiagnostic("Control + Command released; waiting briefly before re-arming.")
        DispatchQueue.main.asyncAfter(deadline: .now() + Timing.rearmAfterRelease, execute: workItem)
    }

    private func triggerToggleIfReady() {
        guard isReadyForNextPress else { return }

        isReadyForNextPress = false
        setHotKeyActive(!isHotKeyActive)
    }

    private func setHotKeyActive(_ isActive: Bool) {
        guard isActive != isHotKeyActive else { return }

        isHotKeyActive = isActive
        publishDiagnostic(isActive ? "Control + Command toggled recording on." : "Control + Command toggled recording off.")
        DispatchQueue.main.async { [onHotKeyChanged] in
            onHotKeyChanged?(isActive)
        }
    }

    private func publishDiagnostic(_ message: String) {
        DispatchQueue.main.async { [onDiagnosticChanged] in
            onDiagnosticChanged?(message)
        }
    }
}

private enum KeyCode {
    static let leftCommand: CGKeyCode = 55
    static let rightCommand: CGKeyCode = 54
    static let leftControl: CGKeyCode = 59
    static let rightControl: CGKeyCode = 62
}

private enum Timing {
    static let rearmAfterRelease: TimeInterval = 0.75
}
