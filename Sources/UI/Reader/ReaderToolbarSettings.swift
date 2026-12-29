import SwiftUI

// MARK: - 兼容旧版 ReaderScreen 快捷按钮枚举

// 位值用于本机持久化，与按钮排列顺序无关。
enum ReaderShortcut: Int, CaseIterable, Identifiable {
    case dictionary = 1, translation = 2, layout = 4, chat = 8, concepts = 16, notes = 32, board = 64

    static let storageKey = "reader.hiddenShortcuts"
    static let defaultHidden = ReaderShortcut.board.rawValue
    var id: Int { rawValue }

    var toolbarKey: String {
        switch self {
        case .dictionary: return "dictionary"
        case .translation: return "translate"
        case .layout: return "layout"
        case .chat: return "chat"
        case .concepts: return "concepts"
        case .notes: return "notes"
        case .board: return "board"
        }
    }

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

// MARK: - 4 组工具栏自定义模型（对齐 GPUI toolbar/config.rs）

public enum ToolbarGroup: String, CaseIterable, Identifiable {
    case main
    case selection
    case marquee
    case chatSelection

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .main: return "主栏"
        case .selection: return "文本"
        case .marquee: return "框选"
        case .chatSelection: return "对话"
        }
    }

    public var defaultItems: [ToolbarItemDef] {
        switch self {
        case .main:
            return [
                ToolbarItemDef(id: "search", label: "搜索", systemImage: "magnifyingglass"),
                ToolbarItemDef(id: "dictionary", label: "查词", systemImage: "character.book.closed"),
                ToolbarItemDef(id: "zoomLock", label: "锁定缩放", systemImage: "lock"),
                ToolbarItemDef(id: "fitWidth", label: "适应页宽", systemImage: "arrow.left.and.right"),
                ToolbarItemDef(id: "split", label: "分屏", systemImage: "rectangle.split.2x1"),
                ToolbarItemDef(id: "translate", label: "译文", systemImage: "globe"),
                ToolbarItemDef(id: "layout", label: "版面框", systemImage: "rectangle.3.group"),
                ToolbarItemDef(id: "folds", label: "折叠线", systemImage: "line.3.horizontal.decrease"),
                ToolbarItemDef(id: "pan", label: "横向平移", systemImage: "hand.draw"),
                ToolbarItemDef(id: "chat", label: "对话面板", systemImage: "bubble.left.and.bubble.right"),
                ToolbarItemDef(id: "board", label: "白板", systemImage: "square.grid.2x2"),
                ToolbarItemDef(id: "concepts", label: "名词地图", systemImage: "point.3.connected.trianglepath.dotted"),
                ToolbarItemDef(id: "notes", label: "笔记", systemImage: "note.text"),
                ToolbarItemDef(id: "inkPen", label: "手写", systemImage: "pencil.tip"),
                ToolbarItemDef(id: "inkEraser", label: "橡皮擦", systemImage: "eraser"),
            ]
        case .selection:
            return [
                ToolbarItemDef(id: "copy", label: "复制", systemImage: "doc.on.doc"),
                ToolbarItemDef(id: "dictionary", label: "查词", systemImage: "character.book.closed"),
                ToolbarItemDef(id: "link", label: "创建原文链接", systemImage: "link"),
                ToolbarItemDef(id: "annotStyle", label: "切换高亮与下划线", systemImage: "highlighter"),
                ToolbarItemDef(id: "color1", label: "注释颜色·黄", systemImage: "circle.fill"),
                ToolbarItemDef(id: "color2", label: "注释颜色·红", systemImage: "circle.fill"),
                ToolbarItemDef(id: "color3", label: "注释颜色·绿", systemImage: "circle.fill"),
                ToolbarItemDef(id: "concepts", label: "标为名词定义", systemImage: "point.3.connected.trianglepath.dotted"),
                ToolbarItemDef(id: "outline", label: "插入目录", systemImage: "list.bullet.indent"),
                ToolbarItemDef(id: "chat", label: "对话", systemImage: "bubble.left"),
                ToolbarItemDef(id: "chatNew", label: "新建对话", systemImage: "plus.bubble"),
                ToolbarItemDef(id: "note", label: "添加到笔记", systemImage: "note.text.badge.plus"),
            ]
        case .marquee:
            return [
                ToolbarItemDef(id: "copy", label: "复制为图片", systemImage: "photo.on.rectangle"),
                ToolbarItemDef(id: "link", label: "创建原文链接", systemImage: "link"),
                ToolbarItemDef(id: "annotStyle", label: "切换填充与空心方框", systemImage: "square.dashed"),
                ToolbarItemDef(id: "color1", label: "注释颜色·黄", systemImage: "circle.fill"),
                ToolbarItemDef(id: "color2", label: "注释颜色·红", systemImage: "circle.fill"),
                ToolbarItemDef(id: "color3", label: "注释颜色·绿", systemImage: "circle.fill"),
                ToolbarItemDef(id: "fold", label: "折叠这一段", systemImage: "rectangle.compress.vertical"),
                ToolbarItemDef(id: "blank", label: "插入空白", systemImage: "rectangle.expand.vertical"),
                ToolbarItemDef(id: "translate", label: "翻译", systemImage: "globe"),
                ToolbarItemDef(id: "outline", label: "添加截图目录", systemImage: "list.bullet.below.rectangle"),
                ToolbarItemDef(id: "outlineText", label: "识别为文字目录", systemImage: "text.viewfinder"),
                ToolbarItemDef(id: "chat", label: "对话", systemImage: "bubble.left"),
                ToolbarItemDef(id: "chatNew", label: "新建对话", systemImage: "plus.bubble"),
                ToolbarItemDef(id: "note", label: "添加到笔记", systemImage: "note.text.badge.plus"),
            ]
        case .chatSelection:
            return [
                ToolbarItemDef(id: "copy", label: "复制", systemImage: "doc.on.doc"),
                ToolbarItemDef(id: "explain", label: "让模型解释", systemImage: "text.bubble"),
                ToolbarItemDef(id: "quote", label: "仅作为图片引用", systemImage: "quote.opening"),
                ToolbarItemDef(id: "note", label: "添加到笔记", systemImage: "note.text.badge.plus"),
            ]
        }
    }

    public var defaultHidden: Set<String> {
        switch self {
        case .main: return ["board"]
        case .selection, .marquee, .chatSelection: return []
        }
    }
}

public struct ToolbarItemDef: Identifiable, Hashable {
    public let id: String
    public let label: String
    public let systemImage: String

    public init(id: String, label: String, systemImage: String) {
        self.id = id
        self.label = label
        self.systemImage = systemImage
    }
}

public struct ToolbarGroupLayout: Equatable {
    public var order: [String]
    public var hidden: Set<String>

    public init(order: [String], hidden: Set<String>) {
        self.order = order
        self.hidden = hidden
    }
}

public struct ToolbarLayoutConfig: Equatable {
    public static let settingsKey = "mud.toolbarLayout"
    public static let defaultsKey = "mud.toolbarLayout"

    public var groups: [ToolbarGroup: ToolbarGroupLayout]

    public init(groups: [ToolbarGroup: ToolbarGroupLayout] = [:]) {
        self.groups = groups
    }

    public func items(for group: ToolbarGroup) -> [ToolbarItemDef] {
        let defs = group.defaultItems
        let byId = Dictionary(uniqueKeysWithValues: defs.map { ($0.id, $0) })
        var ordered: [ToolbarItemDef] = []
        var seen = Set<String>()
        if let saved = groups[group] {
            for key in saved.order {
                if let def = byId[key], !seen.contains(key) {
                    ordered.append(def)
                    seen.insert(key)
                }
            }
        }
        for (idx, def) in defs.enumerated() where !seen.contains(def.id) {
            ordered.insert(def, at: min(idx, ordered.count))
            seen.insert(def.id)
        }
        return ordered
    }

    public func isHidden(_ key: String, in group: ToolbarGroup) -> Bool {
        if let saved = groups[group] {
            return saved.hidden.contains(key)
        }
        return group.defaultHidden.contains(key)
    }

    public func visibleItems(for group: ToolbarGroup) -> [ToolbarItemDef] {
        items(for: group).filter { !isHidden($0.id, in: group) }
    }

    private mutating func ensureGroup(_ group: ToolbarGroup) {
        if groups[group] == nil {
            groups[group] = ToolbarGroupLayout(
                order: group.defaultItems.map(\.id),
                hidden: group.defaultHidden
            )
        } else {
            let normalizedOrder = items(for: group).map(\.id)
            groups[group]?.order = normalizedOrder
        }
    }

    public mutating func moveUp(key: String, in group: ToolbarGroup) {
        ensureGroup(group)
        guard var layout = groups[group],
              let idx = layout.order.firstIndex(of: key),
              idx > 0 else { return }
        layout.order.swapAt(idx, idx - 1)
        groups[group] = layout
    }

    public mutating func moveDown(key: String, in group: ToolbarGroup) {
        ensureGroup(group)
        guard var layout = groups[group],
              let idx = layout.order.firstIndex(of: key),
              idx + 1 < layout.order.count else { return }
        layout.order.swapAt(idx, idx + 1)
        groups[group] = layout
    }

    public mutating func toggleHidden(key: String, in group: ToolbarGroup) {
        ensureGroup(group)
        guard var layout = groups[group] else { return }
        if layout.hidden.contains(key) {
            layout.hidden.remove(key)
        } else {
            layout.hidden.insert(key)
        }
        groups[group] = layout
    }

    public mutating func setVisible(_ visible: Bool, key: String, in group: ToolbarGroup) {
        ensureGroup(group)
        guard var layout = groups[group] else { return }
        if visible {
            layout.hidden.remove(key)
        } else {
            layout.hidden.insert(key)
        }
        groups[group] = layout
    }

    public mutating func reset(group: ToolbarGroup) {
        groups.removeValue(forKey: group)
    }

    public func isCustomized(group: ToolbarGroup) -> Bool {
        guard let saved = groups[group] else { return false }
        let defaultOrder = group.defaultItems.map(\.id)
        return saved.order != defaultOrder || saved.hidden != group.defaultHidden
    }

    public func encodeJSON() -> String {
        var root: [String: Any] = [:]
        for group in ToolbarGroup.allCases {
            guard let layout = groups[group] else { continue }
            root[group.rawValue] = [
                "order": layout.order,
                "hidden": Array(layout.hidden).sorted(),
            ]
        }
        return MudJSON.encodeObject(root)
    }

    public static func decodeJSON(_ raw: String?) -> ToolbarLayoutConfig {
        guard let raw, !raw.isEmpty else { return ToolbarLayoutConfig() }
        let dict = MudJSON.parseDict(raw) ?? MudJSON.parseDict(MudJSON.decodeSettingString(raw))
        guard let dict else { return ToolbarLayoutConfig() }
        var result: [ToolbarGroup: ToolbarGroupLayout] = [:]
        for group in ToolbarGroup.allCases {
            guard let gObj = dict[group.rawValue] as? [String: Any] else { continue }
            let order = (gObj["order"] as? [Any])?.compactMap { $0 as? String } ?? group.defaultItems.map(\.id)
            let hiddenArr = (gObj["hidden"] as? [Any])?.compactMap { $0 as? String }
            let hidden = hiddenArr.map { Set($0) } ?? group.defaultHidden
            result[group] = ToolbarGroupLayout(order: order, hidden: hidden)
        }
        return ToolbarLayoutConfig(groups: result)
    }
}

// MARK: - 4 组工具栏自定义视图

struct ReaderToolbarSettings: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage(ReaderShortcut.storageKey) private var legacyHidden = ReaderShortcut.defaultHidden

    @State private var selectedGroup: ToolbarGroup = .main
    @State private var config: ToolbarLayoutConfig = ToolbarLayoutConfig()
    @State private var isExpanded: Bool = false

    var body: some View {
        Section("工具栏自定义") {
            DisclosureGroup("4 组工具栏按钮与顺序", isExpanded: $isExpanded) {
                Picker("工具栏分组", selection: $selectedGroup) {
                    ForEach(ToolbarGroup.allCases) { group in
                        Text(group.label).tag(group)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 4)

                let items = config.items(for: selectedGroup)
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 10) {
                        Label(item.label, systemImage: item.systemImage)
                            .lineLimit(1)
                            .foregroundStyle(
                                config.isHidden(item.id, in: selectedGroup)
                                    ? appState.theme.secondaryText
                                    : appState.theme.primaryText
                            )
                        Spacer(minLength: 4)
                        Button {
                            mutateConfig { $0.moveUp(key: item.id, in: selectedGroup) }
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption.weight(.semibold))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)

                        Button {
                            mutateConfig { $0.moveDown(key: item.id, in: selectedGroup) }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == items.count - 1)

                        Toggle("", isOn: Binding(
                            get: { !config.isHidden(item.id, in: selectedGroup) },
                            set: { visible in
                                mutateConfig { $0.setVisible(visible, key: item.id, in: selectedGroup) }
                            }
                        ))
                        .labelsHidden()
                    }
                }

                Button("重置「\(selectedGroup.label)」为默认") {
                    mutateConfig { $0.reset(group: selectedGroup) }
                }
                .disabled(!config.isCustomized(group: selectedGroup))
            }
        }
        .onAppear {
            loadConfig()
        }
    }

    private func loadConfig() {
        let dbRaw = appState.workspaceRepo.getSettingRaw(ToolbarLayoutConfig.settingsKey)
        let udRaw = UserDefaults.standard.string(forKey: ToolbarLayoutConfig.defaultsKey)
        var loaded = ToolbarLayoutConfig.decodeJSON(dbRaw ?? udRaw)

        // 若尚未保存过 main 组配置，则从旧版位掩码同步初始隐藏项
        if loaded.groups[.main] == nil {
            var hidden = Set<String>()
            for shortcut in ReaderShortcut.allCases where (legacyHidden & shortcut.rawValue) != 0 {
                hidden.insert(shortcut.toolbarKey)
            }
            if hidden != ToolbarGroup.main.defaultHidden {
                loaded.groups[.main] = ToolbarGroupLayout(
                    order: ToolbarGroup.main.defaultItems.map(\.id),
                    hidden: hidden
                )
            }
        }
        config = loaded
    }

    private func mutateConfig(_ transform: (inout ToolbarLayoutConfig) -> Void) {
        var next = config
        transform(&next)
        config = next

        let encoded = next.encodeJSON()
        UserDefaults.standard.set(encoded, forKey: ToolbarLayoutConfig.defaultsKey)
        appState.workspaceRepo.setSettingRaw(ToolbarLayoutConfig.settingsKey, value: encoded)

        // 同步回旧版 ReaderShortcut 位掩码，确保 ReaderScreen.swift 实时生效
        var mask = 0
        for shortcut in ReaderShortcut.allCases {
            if next.isHidden(shortcut.toolbarKey, in: .main) {
                mask |= shortcut.rawValue
            }
        }
        legacyHidden = mask
    }
}
