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
    private var hotKey: GlobalHotKey = .controlCommand

    static func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    func start(hotKey: GlobalHotKey) {
        stop()
        self.hotKey = hotKey

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
            return event
        }

        startPollingKeyState()
        publishDiagnostic("Hotkey monitor active. Waiting for \(hotKey.displayName).")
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
        let keyState = KeyState.current()
        let hotKeyDown = keyState.isPressed(hotKey)
        let description = "Polled hotkey \(hotKey.displayName): \(hotKeyDown ? "down" : "up")."

        if description != lastPolledStateDescription {
            lastPolledStateDescription = description
            publishDiagnostic(description)
        }

        updateRawHotKeyState(hotKeyDown)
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
            self.publishDiagnostic("\(self.hotKey.displayName) ready for next toggle.")
        }

        rearmWorkItem = workItem
        publishDiagnostic("\(hotKey.displayName) released; waiting briefly before re-arming.")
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
        let action = isActive ? "on" : "off"
        publishDiagnostic("\(hotKey.displayName) toggled recording \(action).")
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

private struct KeyState {
    let leftCommandDown: Bool
    let rightCommandDown: Bool
    let leftControlDown: Bool
    let rightControlDown: Bool
    let leftOptionDown: Bool
    let rightOptionDown: Bool
    let leftShiftDown: Bool
    let rightShiftDown: Bool

    static func current() -> KeyState {
        KeyState(
            leftCommandDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftCommand),
            rightCommandDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightCommand),
            leftControlDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftControl),
            rightControlDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightControl),
            leftOptionDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftOption),
            rightOptionDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightOption),
            leftShiftDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftShift),
            rightShiftDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightShift)
        )
    }

    var commandDown: Bool {
        leftCommandDown || rightCommandDown
    }

    var controlDown: Bool {
        leftControlDown || rightControlDown
    }

    var optionDown: Bool {
        leftOptionDown || rightOptionDown
    }

    func isPressed(_ hotKey: GlobalHotKey) -> Bool {
        switch hotKey {
        case .controlCommand:
            controlDown && commandDown
        case .rightShift:
            rightShiftDown
        case .controlLeftShift:
            leftControlDown && leftShiftDown
        case .rightOption:
            rightOptionDown
        case .controlOption:
            controlDown && optionDown
        case .commandOption:
            commandDown && optionDown
        case .controlCommandOption:
            controlDown && commandDown && optionDown
        }
    }
}

private enum KeyCode {
    static let leftCommand: CGKeyCode = 55
    static let rightCommand: CGKeyCode = 54
    static let leftControl: CGKeyCode = 59
    static let rightControl: CGKeyCode = 62
    static let leftOption: CGKeyCode = 58
    static let rightOption: CGKeyCode = 61
    static let leftShift: CGKeyCode = 56
    static let rightShift: CGKeyCode = 60
}

private enum Timing {
    static let rearmAfterRelease: TimeInterval = 0.75
}
