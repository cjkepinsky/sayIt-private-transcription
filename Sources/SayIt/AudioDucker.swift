import CoreAudio
import Foundation

final class AudioDucker {
    private var snapshot: AudioVolumeSnapshot?

    func duck(by amount: Float32) -> AudioDuckingReport {
        guard snapshot == nil else {
            return AudioDuckingReport(
                status: .skipped,
                message: "Speaker volume is already reduced for the current recording."
            )
        }

        do {
            let deviceID = try defaultOutputDeviceID()
            let controls = try writableVolumeControls(for: deviceID)

            guard !controls.isEmpty else {
                return AudioDuckingReport(
                    status: .failed,
                    message: "Default output device does not expose writable volume controls."
                )
            }

            let currentVolumes = try controls.map { control in
                ChannelVolume(element: control.element, volume: try readVolume(deviceID: deviceID, element: control.element))
            }

            let factor = max(0, min(1, 1 - amount))
            snapshot = AudioVolumeSnapshot(deviceID: deviceID, volumes: currentVolumes)

            for channelVolume in currentVolumes {
                let duckedVolume = max(0, min(1, channelVolume.volume * factor))
                try setVolume(deviceID: deviceID, element: channelVolume.element, volume: duckedVolume)
            }

            return AudioDuckingReport(
                status: .ducked,
                message: "Speaker volume reduced by \(Int(amount * 100))% on \(currentVolumes.count) channel(s)."
            )
        } catch {
            let restoreReport = restore()
            let restoreMessage = restoreReport.status == .skipped ? "" : " \(restoreReport.message)"
            return AudioDuckingReport(
                status: .failed,
                message: "Speaker volume reduction failed: \(error.localizedDescription).\(restoreMessage)"
            )
        }
    }

    func restore() -> AudioDuckingReport {
        guard let snapshot else {
            return AudioDuckingReport(status: .skipped, message: "No speaker volume snapshot to restore.")
        }

        var restoredCount = 0
        var failureMessages: [String] = []

        for channelVolume in snapshot.volumes {
            do {
                try setVolume(
                    deviceID: snapshot.deviceID,
                    element: channelVolume.element,
                    volume: channelVolume.volume
                )
                restoredCount += 1
            } catch {
                failureMessages.append("channel \(channelVolume.element): \(error.localizedDescription)")
            }
        }

        self.snapshot = nil

        if failureMessages.isEmpty {
            return AudioDuckingReport(
                status: .restored,
                message: "Speaker volume restored on \(restoredCount) channel(s)."
            )
        }

        return AudioDuckingReport(
            status: .failed,
            message: "Speaker volume restore partially failed: \(failureMessages.joined(separator: "; "))"
        )
    }

    private func defaultOutputDeviceID() throws -> AudioDeviceID {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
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
            operation: "read default output device"
        )

        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            throw AudioDuckingError.noDefaultOutputDevice
        }

        return deviceID
    }

    private func writableVolumeControls(for deviceID: AudioDeviceID) throws -> [VolumeControl] {
        if isVolumeWritable(deviceID: deviceID, element: kAudioObjectPropertyElementMain) {
            return [VolumeControl(element: kAudioObjectPropertyElementMain)]
        }

        let channelCount = max(try outputChannelCount(for: deviceID), 2)
        return (1...channelCount)
            .map { UInt32($0) }
            .filter { isVolumeWritable(deviceID: deviceID, element: $0) }
            .map { VolumeControl(element: $0) }
    }

    private func outputChannelCount(for deviceID: AudioDeviceID) throws -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(0)
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize > 0 else {
            return 2
        }

        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }

        let bufferList = rawPointer.bindMemory(to: AudioBufferList.self, capacity: 1)
        try checkStatus(
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, bufferList),
            operation: "read output stream configuration"
        )

        return UnsafeMutableAudioBufferListPointer(bufferList)
            .reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func isVolumeWritable(deviceID: AudioDeviceID, element: UInt32) -> Bool {
        var address = volumeAddress(element: element)
        guard AudioObjectHasProperty(deviceID, &address) else {
            return false
        }

        var isSettable = DarwinBoolean(false)
        let status = AudioObjectIsPropertySettable(deviceID, &address, &isSettable)
        return status == noErr && isSettable.boolValue
    }

    private func readVolume(deviceID: AudioDeviceID, element: UInt32) throws -> Float32 {
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = volumeAddress(element: element)
        try checkStatus(
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume),
            operation: "read output volume"
        )
        return volume
    }

    private func setVolume(deviceID: AudioDeviceID, element: UInt32, volume: Float32) throws {
        var mutableVolume = volume
        var address = volumeAddress(element: element)
        try checkStatus(
            AudioObjectSetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<Float32>.size),
                &mutableVolume
            ),
            operation: "set output volume"
        )
    }

    private func volumeAddress(element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private func checkStatus(_ status: OSStatus, operation: String) throws {
        guard status == noErr else {
            throw AudioDuckingError.coreAudio(operation: operation, status: status)
        }
    }
}

struct AudioDuckingReport {
    let status: AudioDuckingStatus
    let message: String

    var displayText: String {
        "Audio ducking: \(status.displayName)\n\(message)"
    }
}

enum AudioDuckingStatus: Equatable {
    case ducked
    case restored
    case skipped
    case failed

    var displayName: String {
        switch self {
        case .ducked:
            return "ducked"
        case .restored:
            return "restored"
        case .skipped:
            return "skipped"
        case .failed:
            return "failed"
        }
    }
}

private struct AudioVolumeSnapshot {
    let deviceID: AudioDeviceID
    let volumes: [ChannelVolume]
}

private struct ChannelVolume {
    let element: UInt32
    let volume: Float32
}

private struct VolumeControl {
    let element: UInt32
}

private enum AudioDuckingError: LocalizedError {
    case noDefaultOutputDevice
    case coreAudio(operation: String, status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .noDefaultOutputDevice:
            return "no default output device is available"
        case .coreAudio(let operation, let status):
            return "\(operation) returned OSStatus \(status)"
        }
    }
}
