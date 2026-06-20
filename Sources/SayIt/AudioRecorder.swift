import AVFoundation
import Foundation

final class AudioRecorder {
    private var recorder: AVAudioRecorder?
    private var currentURL: URL?

    func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { isGranted in
                continuation.resume(returning: isGranted)
            }
        }
    }

    func start() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SayIt", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        for configuration in RecordingAudioConfiguration.allCases {
            let url = directory.appendingPathComponent("dictation-\(UUID().uuidString).\(configuration.fileExtension)")

            do {
                let recorder = try AVAudioRecorder(url: url, settings: configuration.settings)
                recorder.isMeteringEnabled = true
                recorder.prepareToRecord()

                guard recorder.record() else { continue }

                self.recorder = recorder
                currentURL = url
                return
            } catch {
                try? FileManager.default.removeItem(at: url)
                continue
            }
        }

        throw SayItError.recordingFailed
    }

    func stop() -> URL? {
        recorder?.stop()
        recorder = nil
        defer { currentURL = nil }
        return currentURL
    }
}

private enum RecordingAudioConfiguration: CaseIterable {
    case compressedSpeech
    case uncompressedFallback

    var fileExtension: String {
        switch self {
        case .compressedSpeech:
            return "m4a"
        case .uncompressedFallback:
            return "wav"
        }
    }

    var settings: [String: Any] {
        switch self {
        case .compressedSpeech:
            return [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 24_000,
                AVEncoderAudioQualityKey: AVAudioQuality.low.rawValue
            ]
        case .uncompressedFallback:
            return [
                AVFormatIDKey: Int(kAudioFormatLinearPCM),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ]
        }
    }
}
