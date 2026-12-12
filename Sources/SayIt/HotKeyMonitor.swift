import AppKit
import ApplicationServices
import OSLog

private let hotKeyLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.krzysztof.sayit",
    category: "HotKey"
)

final class HotKeyMonitor {
    var onHotKeyChanged: ((Bool) -> Void)?
    var onDiagnosticChanged: ((String) -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pollingTimer: DispatchSourceTimer?
    private var isHotKeyActive = false
    private var isReadyForNextPress = true
    private var lastPolledStateDescription = ""
    private var eventKeyState = KeyState.empty
    private var rearmWorkItem: DispatchWorkItem?
    private var stablePressEvaluator = StableHotKeyPressEvaluator()
    private var hotKey: GlobalHotKey = .controlCommand

    static func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func isInputMonitoringTrusted(prompt: Bool) -> Bool {
        if prompt {
            return CGRequestListenEventAccess()
        }

        return CGPreflightListenEventAccess()
    }

    func start(hotKey: GlobalHotKey) {
        stop()
        self.hotKey = hotKey

        lastPolledStateDescription = ""
        eventKeyState = .empty
        let monitoredEvents: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: monitoredEvents) { [weak self] event in
            self?.handle(event)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: monitoredEvents) { [weak self] event in
            self?.handle(event)
            return event
        }

        let accessibilityStatus = Self.permissionStatus(Self.isAccessibilityTrusted(prompt: false))
        let inputMonitoringStatus = Self.permissionStatus(Self.isInputMonitoringTrusted(prompt: false))
        let diagnostic = "Hotkey monitor active. Waiting for \(hotKey.displayName). Accessibility: \(accessibilityStatus). Input Monitoring: \(inputMonitoringStatus)."

        startPollingKeyState()
        publishDiagnostic(diagnostic)
        hotKeyLogger.info("Hotkey monitor started for \(hotKey.displayName, privacy: .public). Accessibility: \(accessibilityStatus, privacy: .public). Input Monitoring: \(inputMonitoringStatus, privacy: .public).")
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
        lastPolledStateDescription = ""
        eventKeyState = .empty
        isReadyForNextPress = true
        stablePressEvaluator.reset()
        setHotKeyActive(false)
    }

    func syncActiveStateFromApp(_ isActive: Bool) {
        isHotKeyActive = isActive
    }

    private func handle(_ event: NSEvent) {
        if let modifierChange = eventKeyState.apply(event) {
            let state = eventKeyState.isPressed(hotKey) ? "down" : "up"
            publishDiagnostic("Last keyboard event: \(modifierChange) (keyCode \(event.keyCode)). \(hotKey.displayName): \(state).")
        } else {
            publishDiagnostic("Last keyboard event: keyCode \(event.keyCode).")
        }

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
        let polledState = KeyState.current()
        let polledHotKeyDown = polledState.isPressed(hotKey)
        let eventHotKeyDown = eventKeyState.isPressed(hotKey)
        let hotKeyDown = HotKeyEvaluator.isPressed(
            hotKey: hotKey,
            polledState: polledState,
            eventState: eventKeyState
        )
        let description = "Hotkey \(hotKey.displayName): \(hotKeyDown ? "down" : "up") (poll: \(polledHotKeyDown ? "down" : "up"), events: \(eventHotKeyDown ? "down" : "up"))."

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
            guard stablePressEvaluator.update(isPressed: true) else { return }
            triggerToggleIfReady()
            return
        }

        _ = stablePressEvaluator.update(isPressed: false)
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
        hotKeyLogger.info("Hotkey toggled recording \(action, privacy: .public).")
        DispatchQueue.main.async { [onHotKeyChanged] in
            onHotKeyChanged?(isActive)
        }
    }

    private func publishDiagnostic(_ message: String) {
        DispatchQueue.main.async { [onDiagnosticChanged] in
            onDiagnosticChanged?(message)
        }
    }

    private static func permissionStatus(_ isTrusted: Bool) -> String {
        isTrusted ? "enabled" : "missing"
    }
}

struct HotKeyEvaluator {
    static func isPressed(hotKey: GlobalHotKey, polledState: KeyState, eventState: KeyState) -> Bool {
        if polledState.isPressed(hotKey) {
            return true
        }

        guard !polledState.hasAnyKeyDown(for: hotKey) else { return false }
        return eventState.isPressed(hotKey)
    }
}

struct StableHotKeyPressEvaluator {
    private let requiredSamples: Int
    private(set) var consecutivePressedSamples = 0

    init(requiredSamples: Int = 2) {
        precondition(requiredSamples > 0)
        self.requiredSamples = requiredSamples
    }

    mutating func update(isPressed: Bool) -> Bool {
        guard isPressed else {
            reset()
            return false
        }

        consecutivePressedSamples = min(consecutivePressedSamples + 1, requiredSamples)
        return consecutivePressedSamples >= requiredSamples
    }

    mutating func reset() {
        consecutivePressedSamples = 0
    }
}

struct KeyState {
    var leftCommandDown: Bool
    var rightCommandDown: Bool
    var leftControlDown: Bool
    var rightControlDown: Bool
    var leftOptionDown: Bool
    var rightOptionDown: Bool
    var leftShiftDown: Bool
    var rightShiftDown: Bool
    var escapeDown: Bool

    static let empty = KeyState()

    static func current() -> KeyState {
        KeyState(
            leftCommandDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftCommand),
            rightCommandDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightCommand),
            leftControlDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftControl),
            rightControlDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightControl),
            leftOptionDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftOption),
            rightOptionDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightOption),
            leftShiftDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.leftShift),
            rightShiftDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.rightShift),
            escapeDown: CGEventSource.keyState(.combinedSessionState, key: KeyCode.escape)
        )
    }

    init(
        leftCommandDown: Bool = false,
        rightCommandDown: Bool = false,
        leftControlDown: Bool = false,
        rightControlDown: Bool = false,
        leftOptionDown: Bool = false,
        rightOptionDown: Bool = false,
        leftShiftDown: Bool = false,
        rightShiftDown: Bool = false,
        escapeDown: Bool = false
    ) {
        self.leftCommandDown = leftCommandDown
        self.rightCommandDown = rightCommandDown
        self.leftControlDown = leftControlDown
        self.rightControlDown = rightControlDown
        self.leftOptionDown = leftOptionDown
        self.rightOptionDown = rightOptionDown
        self.leftShiftDown = leftShiftDown
        self.rightShiftDown = rightShiftDown
        self.escapeDown = escapeDown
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
        case .leftControlEscape:
            leftControlDown && escapeDown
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

    func hasAnyKeyDown(for hotKey: GlobalHotKey) -> Bool {
        switch hotKey {
        case .controlCommand:
            controlDown || commandDown
        case .rightShift:
            rightShiftDown
        case .leftControlEscape:
            leftControlDown || escapeDown
        case .controlLeftShift:
            leftControlDown || leftShiftDown
        case .rightOption:
            rightOptionDown
        case .controlOption:
            controlDown || optionDown
        case .commandOption:
            commandDown || optionDown
        case .controlCommandOption:
            controlDown || commandDown || optionDown
        }
    }

    mutating func apply(_ event: NSEvent) -> String? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == KeyCode.escape, event.type == .keyDown || event.type == .keyUp {
            escapeDown = event.type == .keyDown
            return label("Escape", isDown: escapeDown)
        }

        switch event.keyCode {
        case KeyCode.leftCommand:
            leftCommandDown = flags.contains(.command)
            return label("Left Command", isDown: leftCommandDown)
        case KeyCode.rightCommand:
            rightCommandDown = flags.contains(.command)
            return label("Right Command", isDown: rightCommandDown)
        case KeyCode.leftControl:
            leftControlDown = flags.contains(.control)
            return label("Left Control", isDown: leftControlDown)
        case KeyCode.rightControl:
            rightControlDown = flags.contains(.control)
            return label("Right Control", isDown: rightControlDown)
        case KeyCode.leftOption:
            leftOptionDown = flags.contains(.option)
            return label("Left Option", isDown: leftOptionDown)
        case KeyCode.rightOption:
            rightOptionDown = flags.contains(.option)
            return label("Right Option", isDown: rightOptionDown)
        case KeyCode.leftShift:
            leftShiftDown = flags.contains(.shift)
            return label("Left Shift", isDown: leftShiftDown)
        case KeyCode.rightShift:
            rightShiftDown = flags.contains(.shift)
            return label("Right Shift", isDown: rightShiftDown)
        default:
            return nil
        }
    }

    private func label(_ name: String, isDown: Bool) -> String {
        "\(name) \(isDown ? "down" : "up")"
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
    static let escape: CGKeyCode = 53
}

private enum Timing {
    static let rearmAfterRelease: TimeInterval = 0.75
}
