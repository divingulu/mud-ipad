import SwiftUI

// 位值用于本机持久化，与按钮排列顺序无关。
enum ReaderShortcut: Int, CaseIterable, Identifiable {
    case dictionary = 1, translation = 2, layout = 4, chat = 8, concepts = 16, notes = 32, board = 64

    static let storageKey = "reader.hiddenShortcuts"
    static let defaultHidden = ReaderShortcut.board.rawValue
    var id: Int { rawValue }

    var panel: ReaderRightPanel? {
        switch self {
        case .translation: return .translation
        case .chat: return .chat
        case .concepts: return .concepts
        case .notes: return .notes
        case .dictionary, .layout, .board: return nil
        }
    }

    var label: String {
        switch self {
        case .dictionary: return "查词"
        case .layout: return "版面框"
        case .board: return "白板"
        default: return panel!.label
        }
    }

    var icon: String {
        switch self {
        case .dictionary: return "character.book.closed"
        case .layout: return "rectangle.3.group"
        case .board: return "square.grid.2x2"
        default: return panel!.systemImage
        }
    }
}

struct ReaderToolbarSettings: View {
    @AppStorage(ReaderShortcut.storageKey) private var hidden = ReaderShortcut.defaultHidden

    var body: some View {
        Section("阅读工具栏") {
            DisclosureGroup("右侧快捷按钮") {
                ForEach(ReaderShortcut.allCases) { item in
                    Toggle(isOn: Binding(
                        get: { hidden & item.rawValue == 0 },
                        set: { visible in
                            hidden = visible ? hidden & ~item.rawValue : hidden | item.rawValue
                        }
                    )) {
                        Label(item.label, systemImage: item.icon)
                    }
                }
                Button("恢复默认按钮") { hidden = ReaderShortcut.defaultHidden }
                    .disabled(hidden == ReaderShortcut.defaultHidden)
            }
        }
    }
}
