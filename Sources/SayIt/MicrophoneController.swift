import CoreAudio
import Dispatch
import Foundation

struct MicrophoneDevice: Identifiable, Hashable {
    let id: String
    let name: String
    let isDefault: Bool

    var displayName: String {
        isDefault ? "\(name) (current)" : name
    }
}

final class MicrophoneController {
    static let systemDefaultID = "system-default"

    private let listenerQueue = DispatchQueue(label: "com.krzysztof.sayit.microphone-listener")
    private var listenerAddresses: [AudioObjectPropertyAddress] = []
    private var listenerBlocks: [AudioObjectPropertyListenerBlock] = []

    func availableInputDevices() throws -> [MicrophoneDevice] {
        try inputDeviceRecords()
            .map { record in
                MicrophoneDevice(id: record.uid, name: record.name, isDefault: record.isDefault)
            }
    }

    func setDefaultInputDevice(uid: String) throws -> MicrophoneDevice {
        let records = try inputDeviceRecords()
        guard let record = records.first(where: { $0.uid == uid }) else {
            throw MicrophoneError.deviceNotFound
        }

        var deviceID = record.deviceID
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        try checkStatus(
            AudioObjectSetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                UInt32(MemoryLayout<AudioDeviceID>.size),
                &deviceID
            ),
            operation: "set default input device"
        )

        return MicrophoneDevice(id: record.uid, name: record.name, isDefault: true)
    }

    func startMonitoringInputChanges(_ onChange: @escaping () -> Void) throws {
        stopMonitoringInputChanges()

        try addListener(
            selector: kAudioHardwarePropertyDefaultInputDevice,
            operation: "start monitoring default input changes",
            onChange: onChange
        )
        try addListener(
            selector: kAudioHardwarePropertyDevices,
            operation: "start monitoring audio device list changes",
            onChange: onChange
        )
    }

    func stopMonitoringInputChanges() {
        for (address, block) in zip(listenerAddresses, listenerBlocks) {
            var mutableAddress = address
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &mutableAddress,
                listenerQueue,
                block
            )
        }

        listenerAddresses.removeAll()
        listenerBlocks.removeAll()
    }

    deinit {
        stopMonitoringInputChanges()
    }

    private func addListener(
        selector: AudioObjectPropertySelector,
        operation: String,
        onChange: @escaping () -> Void
    ) throws {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            onChange()
        }

        try checkStatus(
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                listenerQueue,
                block
            ),
            operation: operation
        )

        listenerAddresses.append(address)
        listenerBlocks.append(block)
    }

    private func inputDeviceRecords() throws -> [InputDeviceRecord] {
        let deviceIDs = try allDeviceIDs()
        let defaultInputDeviceID = try? defaultInputDeviceID()

        return deviceIDs.compactMap { deviceID in
            guard (try? inputChannelCount(for: deviceID)) ?? 0 > 0,
                  let uid = try? stringProperty(
                    deviceID: deviceID,
                    selector: kAudioDevicePropertyDeviceUID,
                    operation: "read input device UID"
                  ),
                  let name = try? stringProperty(
                    deviceID: deviceID,
                    selector: kAudioObjectPropertyName,
                    operation: "read input device name"
                  ) else {
                return nil
            }

            return InputDeviceRecord(
                deviceID: deviceID,
                uid: uid,
                name: name,
                isDefault: deviceID == defaultInputDeviceID
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func allDeviceIDs() throws -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(0)
        try checkStatus(
            AudioObjectGetPropertyDataSize(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &dataSize
            ),
            operation: "read audio device list size"
        )

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return [] }

        var deviceIDs = Array(repeating: AudioDeviceID(0), count: count)
        try deviceIDs.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            var mutableDataSize = UInt32(buffer.count)
            try checkStatus(
                AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject),
                    &address,
                    0,
                    nil,
                    &mutableDataSize,
                    baseAddress
                ),
                operation: "read audio device list"
            )
        }

        return deviceIDs
    }

    private func defaultInputDeviceID() throws -> AudioDeviceID {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        try checkStatus(
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &size,
                &deviceID
            ),
            operation: "read default input device"
        )

        return deviceID
    }

    private func inputChannelCount(for deviceID: AudioDeviceID) throws -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(0)
        try checkStatus(
            AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize),
            operation: "read input stream configuration size"
        )

        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }

        let bufferList = rawPointer.bindMemory(to: AudioBufferList.self, capacity: 1)
        try checkStatus(
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, bufferList),
            operation: "read input stream configuration"
        )

        return UnsafeMutableAudioBufferListPointer(bufferList)
            .reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector, operation: String) throws -> String {
        var unmanagedValue: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        try checkStatus(
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &unmanagedValue),
            operation: operation
        )

        guard let value = unmanagedValue?.takeRetainedValue() else {
            throw MicrophoneError.missingStringProperty(operation: operation)
        }

        return value as String
    }

    private func checkStatus(_ status: OSStatus, operation: String) throws {
        guard status == noErr else {
            throw MicrophoneError.coreAudio(operation: operation, status: status)
        }
    }
}

private struct InputDeviceRecord {
    let deviceID: AudioDeviceID
    let uid: String
    let name: String
    let isDefault: Bool
}

private enum MicrophoneError: LocalizedError {
    case deviceNotFound
    case coreAudio(operation: String, status: OSStatus)
    case missingStringProperty(operation: String)

    var errorDescription: String? {
        switch self {
        case .deviceNotFound:
            return "selected microphone is not available"
        case .coreAudio(let operation, let status):
            return "\(operation) returned OSStatus \(status)"
        case .missingStringProperty(let operation):
            return "\(operation) returned no value"
        }
    }
}
