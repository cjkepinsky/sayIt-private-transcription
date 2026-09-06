import Foundation

enum GlobalHotKey: String, CaseIterable, Identifiable {
    case controlCommand
    case rightShift
    case leftControlEscape
    case controlLeftShift
    case rightOption
    case controlOption
    case commandOption
    case controlCommandOption

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .controlCommand:
            "Control + Command"
        case .rightShift:
            "Right Shift"
        case .leftControlEscape:
            "Left Control + Escape"
        case .controlLeftShift:
            "Left Control + Left Shift"
        case .rightOption:
            "Right Option"
        case .controlOption:
            "Control + Option"
        case .commandOption:
            "Command + Option"
        case .controlCommandOption:
            "Control + Command + Option"
        }
    }
}
