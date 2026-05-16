import Foundation

struct TranscriptionHistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    let text: String

    init(id: UUID = UUID(), createdAt: Date = Date(), text: String) {
        self.id = id
        self.createdAt = createdAt
        self.text = text
    }
}

enum HistoryRetention: String, CaseIterable, Identifiable {
    case oneDay
    case threeDays
    case oneWeek
    case oneMonth
    case sixMonths
    case forever

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .oneDay:
            "1 day"
        case .threeDays:
            "3 days"
        case .oneWeek:
            "1 week"
        case .oneMonth:
            "1 month"
        case .sixMonths:
            "6 months"
        case .forever:
            "Forever"
        }
    }

    func cutoffDate(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .oneDay:
            calendar.date(byAdding: .day, value: -1, to: now)
        case .threeDays:
            calendar.date(byAdding: .day, value: -3, to: now)
        case .oneWeek:
            calendar.date(byAdding: .day, value: -7, to: now)
        case .oneMonth:
            calendar.date(byAdding: .month, value: -1, to: now)
        case .sixMonths:
            calendar.date(byAdding: .month, value: -6, to: now)
        case .forever:
            nil
        }
    }
}

final class HistoryStore {
    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default) {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = appSupport.appendingPathComponent("SayIt", isDirectory: true)
        fileURL = directory.appendingPathComponent("transcription-history.json")

        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func load(retention: HistoryRetention) -> [TranscriptionHistoryEntry] {
        do {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return []
            }

            let data = try Data(contentsOf: fileURL)
            let entries = try decoder.decode([TranscriptionHistoryEntry].self, from: data)
            return prune(entries, retention: retention)
        } catch {
            return []
        }
    }

    func save(_ entries: [TranscriptionHistoryEntry], retention: HistoryRetention) {
        let pruned = prune(entries, retention: retention)

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(pruned)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // History is useful but should never interrupt dictation.
        }
    }

    func prune(_ entries: [TranscriptionHistoryEntry], retention: HistoryRetention) -> [TranscriptionHistoryEntry] {
        let cutoff = retention.cutoffDate()
        let kept = entries.filter { entry in
            guard let cutoff else { return true }
            return entry.createdAt >= cutoff
        }

        return kept.sorted { $0.createdAt > $1.createdAt }
    }
}
