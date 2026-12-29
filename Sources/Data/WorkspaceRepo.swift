import Foundation

public final class WorkspaceRepo {
    public let db: MudDatabase

    public init(db: MudDatabase) {
        self.db = db
    }

    // MARK: - Settings

    public func loadSettingsMap() -> [String: String] {
        var map: [String: String] = [:]
        if let rows = try? db.conn.query("SELECT key, value FROM settings") {
            for r in rows { map[r.string(0)] = r.string(1) }
        }
        return map
    }

    public func getSettingRaw(_ key: String) -> String? {
        try? db.conn.query("SELECT value FROM settings WHERE key = ?", params: [.text(key)]).first?.string(0)
    }

    public func setSettingRaw(_ key: String, value: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO settings(key, value, updated_at) VALUES(?, ?, ?)",
            params: [.text(key), .text(value), .int(now)]
        )
    }

    public func deleteSetting(_ key: String) {
        _ = try? db.conn.execute("DELETE FROM settings WHERE key = ?", params: [.text(key)])
    }

    public func setSettingsRaw(_ pairs: [String: String]) {
        guard !pairs.isEmpty else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.transaction {
            for (k, v) in pairs {
                try db.conn.execute(
                    "INSERT OR REPLACE INTO settings(key, value, updated_at) VALUES(?, ?, ?)",
                    params: [.text(k), .text(v), .int(now)]
                )
            }
        }
    }

    public func loadSettings() -> AppSettings {
        Self.parseAppSettings(loadSettingsMap())
    }

    public func saveSettings(_ settings: AppSettings) {
        setSettingsRaw(Self.encodeAppSettings(settings))
    }

    // MARK: - Dict State & Annot Colors

    public func loadDictState() -> DictState {
        Self.parseDictState(getSettingRaw("mud.dictState"))
    }

    public func saveDictState(_ state: DictState) {
        setSettingRaw("mud.dictState", value: Self.encodeDictState(state))
    }

    public func loadAnnotColors() -> [AnnotColorPreset] {
        var result: [AnnotColorPreset] = []
        if let rows = try? db.conn.query("SELECT id, name, rgb, opacity FROM annot_colors ORDER BY id") {
            for r in rows {
                let rgb = ReaderRepo.parseRgb(r.string(2)) ?? [1.0, 0.922, 0.349]
                result.append(AnnotColorPreset(
                    id: r.int(0),
                    name: r.string(1),
                    rgb: rgb,
                    opacity: r.double(3, default: 0.45)
                ))
            }
        }
        if result.isEmpty {
            return [
                AnnotColorPreset(id: 1, name: "黄", rgb: [1.0, 0.922, 0.349], opacity: 0.45),
                AnnotColorPreset(id: 2, name: "红", rgb: [0.94, 0.26, 0.21], opacity: 0.40),
                AnnotColorPreset(id: 3, name: "绿", rgb: [0.3, 0.69, 0.31], opacity: 0.40),
            ]
        }
        return result
    }

    public func updateAnnotColor(_ preset: AnnotColorPreset) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let clampedOpacity = min(max(preset.opacity, 0.05), 1.0)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO annot_colors(id, name, rgb, opacity, updated_at) VALUES(?, ?, ?, ?, ?)",
            params: [
                .int(Int64(preset.id)),
                .text(preset.name),
                .text(ReaderRepo.encodeRgb(preset.rgb)),
                .double(clampedOpacity),
                .int(now),
            ]
        )
    }

    public func getDatabaseStats() -> [(label: String, count: Int)] {
        let tables: [(table: String, label: String, whereClause: String?)] = [
            ("doc_sources", "文档", nil),
            ("annots", "批注与笔迹", nil),
            ("folds", "含译文/折叠文档", nil),
            ("notes", "笔记", "deleted = 0"),
            ("chat_threads", "对话", "deleted = 0"),
            ("board_cards", "白板卡片", nil),
            ("concept_definitions", "名词定义", nil),
        ]
        return tables.map { item in
            let sql = item.whereClause.map { "SELECT count(*) FROM \(item.table) WHERE \($0)" }
                ?? "SELECT count(*) FROM \(item.table)"
            let count = (try? db.conn.query(sql).first?.int(0)) ?? 0
            return (item.label, count)
        }
    }

    // MARK: - Notes, Links & Images

    public func listNotes(sortByCreated: Bool = false) -> [NoteItem] {
        let order = sortByCreated ? "created_at DESC" : "updated_at DESC"
        guard let rows = try? db.conn.query(
            "SELECT id, title, content_md, created_at, updated_at FROM notes WHERE deleted = 0 ORDER BY \(order)"
        ) else { return [] }
        return rows.map { r in
            NoteItem(
                id: r.string(0),
                title: r.string(1),
                contentMd: r.string(2),
                createdAt: r.int64(3),
                updatedAt: r.int64(4),
                deleted: false
            )
        }
    }

    @discardableResult
    public func createNote(title: String = "未命名笔记", contentMd: String = "") -> NoteItem {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let id = UUID().uuidString.lowercased()
        _ = try? db.conn.execute(
            "INSERT INTO notes(id, title, content_md, created_at, updated_at, deleted) VALUES(?, ?, ?, ?, ?, 0)",
            params: [.text(id), .text(title), .text(contentMd), .int(now), .int(now)]
        )
        return NoteItem(id: id, title: title, contentMd: contentMd, createdAt: now, updatedAt: now, deleted: false)
    }

    public func updateNote(id: String, title: String, contentMd: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "UPDATE notes SET title = ?, content_md = ?, updated_at = ? WHERE id = ?",
            params: [.text(title), .text(contentMd), .int(now), .text(id)]
        )
    }

    public func softDeleteNote(id: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "UPDATE notes SET deleted = 1, updated_at = ? WHERE id = ?",
            params: [.int(now), .text(id)]
        )
    }

    public func listNoteLinks(noteId: String) -> [NoteLink] {
        guard let rows = try? db.conn.query(
            "SELECT id, note_id, sha256, page_index, y, text, seq FROM note_links WHERE note_id = ? ORDER BY seq",
            params: [.text(noteId)]
        ) else { return [] }
        return rows.map { r in
            NoteLink(
                id: r.string(0),
                noteId: r.string(1),
                sha256: r.string(2),
                pageIndex: r.int(3),
                y: r.optionalDouble(4),
                text: r.string(5),
                seq: r.int(6)
            )
        }
    }

    @discardableResult
    public func addNoteLink(noteId: String, sha256: String, pageIndex: Int, y: Double?, text: String) -> NoteLink {
        let id = UUID().uuidString
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let seq = ((try? db.conn.query(
            "SELECT COALESCE(MAX(seq), 0) + 1 FROM note_links WHERE note_id = ?",
            params: [.text(noteId)]
        ).first?.int(0)) ?? 1)
        _ = try? db.conn.execute(
            "INSERT INTO note_links(id, note_id, sha256, page_index, y, text, seq, created_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?)",
            params: [
                .text(id), .text(noteId), .text(sha256), .int(Int64(pageIndex)),
                y.map { .double($0) } ?? .null, .text(text), .int(Int64(seq)), .int(now),
            ]
        )
        return NoteLink(id: id, noteId: noteId, sha256: sha256, pageIndex: pageIndex, y: y, text: text, seq: seq)
    }

    public func saveNoteImage(sha256: String?, mime: String = "image/png", width: Int, height: Int, data: Data) -> String {
        let id = UUID().uuidString.lowercased()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT INTO note_images(id, sha256, mime, w, h, data, created_at) VALUES(?, ?, ?, ?, ?, ?, ?)",
            params: [
                .text(id), sha256.map { .text($0) } ?? .null, .text(mime),
                .int(Int64(width)), .int(Int64(height)), .blob(data), .int(now),
            ]
        )
        return id
    }

    public func loadNoteImage(id: String) -> NoteImageAsset? {
        guard let r = try? db.conn.query(
            "SELECT id, sha256, mime, w, h, data, created_at FROM note_images WHERE id = ?",
            params: [.text(id)]
        ).first, let blob = r.data(5) else { return nil }
        return NoteImageAsset(
            id: r.string(0),
            sha256: r.optionalString(1),
            mime: r.string(2, default: "image/png"),
            width: r.int(3),
            height: r.int(4),
            data: blob,
            createdAt: r.int64(6)
        )
    }

    // MARK: - Chat Threads, Messages & Anchors

    public func listChatThreads(sha256: String? = nil) -> [ChatThread] {
        let rows: [SQLiteRow]
        if let sha256, !sha256.isEmpty {
            rows = (try? db.conn.query(
                """
                SELECT id, sha256, title, anchor_json, page_index, created_at, updated_at
                FROM chat_threads WHERE deleted = 0 AND sha256 = ? ORDER BY updated_at DESC
                """,
                params: [.text(sha256)]
            )) ?? []
        } else {
            rows = (try? db.conn.query(
                """
                SELECT id, sha256, title, anchor_json, page_index, created_at, updated_at
                FROM chat_threads WHERE deleted = 0 ORDER BY updated_at DESC
                """
            )) ?? []
        }
        return rows.map { r in
            let anchorQuote = (MudJSON.parseDict(r.string(3))?["quote"] as? String) ?? ""
            return ChatThread(
                id: r.string(0),
                sha256: r.string(1),
                title: r.string(2),
                pageIndex: r.int(4),
                anchorQuote: anchorQuote,
                createdAt: r.int64(5),
                updatedAt: r.int64(6)
            )
        }
    }

    @discardableResult
    public func createChatThread(sha256: String, title: String, pageIndex: Int, quote: String = "") -> ChatThread {
        let id = UUID().uuidString
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let anchorJson = quote.isEmpty ? "{}" : MudJSON.encodeObject(["quote": quote])
        _ = try? db.conn.execute(
            """
            INSERT INTO chat_threads(id, sha256, title, anchor_json, page_index, created_at, updated_at, deleted)
            VALUES(?, ?, ?, ?, ?, ?, ?, 0)
            """,
            params: [.text(id), .text(sha256), .text(title), .text(anchorJson), .int(Int64(pageIndex)), .int(now), .int(now)]
        )
        return ChatThread(id: id, sha256: sha256, title: title, pageIndex: pageIndex, anchorQuote: quote, createdAt: now, updatedAt: now)
    }

    public func renameChatThread(id: String, title: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "UPDATE chat_threads SET title = ?, updated_at = ? WHERE id = ?",
            params: [.text(title), .int(now), .text(id)]
        )
    }

    public func softDeleteChatThread(id: String) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "UPDATE chat_threads SET deleted = 1, updated_at = ? WHERE id = ?",
            params: [.int(now), .text(id)]
        )
    }

    public func listChatMessages(threadId: String) -> [ChatMessage] {
        guard let rows = try? db.conn.query(
            "SELECT id, thread_id, role, parts_json, seq, created_at FROM chat_messages WHERE thread_id = ? ORDER BY seq, created_at",
            params: [.text(threadId)]
        ) else { return [] }
        return rows.map { r in
            ChatMessage(
                id: r.string(0),
                threadId: r.string(1),
                role: r.string(2),
                parts: Self.parseChatParts(r.string(3)),
                seq: r.int(4),
                createdAt: r.int64(5)
            )
        }
    }

    @discardableResult
    public func appendChatMessage(threadId: String, role: String, parts: [ChatPart]) -> ChatMessage {
        let id = UUID().uuidString
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var seq = 1
        _ = try? db.conn.transaction {
            seq = (try db.conn.query(
                "SELECT COALESCE(MAX(seq), 0) + 1 FROM chat_messages WHERE thread_id = ?",
                params: [.text(threadId)]
            ).first?.int(0)) ?? 1
            try db.conn.execute(
                "INSERT INTO chat_messages(id, thread_id, role, parts_json, seq, created_at) VALUES(?, ?, ?, ?, ?, ?)",
                params: [
                    .text(id), .text(threadId), .text(role),
                    .text(Self.encodeChatParts(parts)), .int(Int64(seq)), .int(now),
                ]
            )
            try db.conn.execute(
                "UPDATE chat_threads SET updated_at = ? WHERE id = ?",
                params: [.int(now), .text(threadId)]
            )
        }
        return ChatMessage(id: id, threadId: threadId, role: role, parts: parts, seq: seq, createdAt: now)
    }

    public func addChatAnchor(
        threadId: String,
        messageId: String?,
        sha256: String,
        pageIndex: Int,
        rects: [RectPt],
        quote: String,
        label: String,
        kind: String = "text"
    ) {
        let id = UUID().uuidString
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let seq = (try? db.conn.query(
            "SELECT COALESCE(MAX(seq), 0) + 1 FROM chat_anchors WHERE thread_id = ?",
            params: [.text(threadId)]
        ).first?.int(0)) ?? 1
        _ = try? db.conn.execute(
            """
            INSERT INTO chat_anchors(id, thread_id, message_id, sha256, page_index, rects_json, quote, label, kind, seq, created_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            params: [
                .text(id), .text(threadId), messageId.map { .text($0) } ?? .null,
                .text(sha256), .int(Int64(pageIndex)), .text(Self.encodeRects(rects)),
                .text(quote), .text(label), .text(kind), .int(Int64(seq)), .int(now),
            ]
        )
    }

    // MARK: - Whiteboard Cards

    public func listBoardCards() -> [BoardCard] {
        guard let rows = try? db.conn.query(
            "SELECT thread_id, x, y, created_at, w, h FROM board_cards ORDER BY created_at"
        ) else { return [] }
        return rows.map { r in
            BoardCard(
                threadId: r.string(0),
                x: r.double(1),
                y: r.double(2),
                w: r.optionalDouble(4) ?? 320,
                h: r.optionalDouble(5) ?? 240,
                createdAt: r.int64(3)
            )
        }
    }

    public func upsertBoardCard(_ card: BoardCard) {
        let created = card.createdAt > 0 ? card.createdAt : Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO board_cards(thread_id, x, y, created_at, w, h) VALUES(?, ?, ?, ?, ?, ?)",
            params: [
                .text(card.threadId), .double(card.x), .double(card.y),
                .int(created), .double(card.w), .double(card.h),
            ]
        )
    }

    public func removeBoardCard(threadId: String) {
        _ = try? db.conn.execute("DELETE FROM board_cards WHERE thread_id = ?", params: [.text(threadId)])
    }

    // MARK: - Concept Graph

    public func loadConceptGraph(sha256: String) -> ConceptGraph {
        var mode = "network"
        var networkForce = false
        var viewport: ConceptViewport?
        if let row = try? db.conn.query(
            "SELECT mode, viewport, network_force FROM concept_layouts WHERE sha256 = ?",
            params: [.text(sha256)]
        ).first {
            mode = row.string(0, default: "network")
            viewport = Self.parseConceptViewport(row.optionalString(1))
            networkForce = row.int(2) != 0
        }

        let defs: [ConceptDefinition] = ((try? db.conn.query(
            "SELECT name, page, rects, quote, mention FROM concept_definitions WHERE sha256 = ? ORDER BY page, name",
            params: [.text(sha256)]
        )) ?? []).map { r in
            ConceptDefinition(
                name: r.string(0),
                page: r.int(1),
                rects: Self.parseRects(r.string(2)),
                quote: r.string(3),
                mention: r.int(4) != 0
            )
        }

        let rels: [ConceptRelation] = ((try? db.conn.query(
            "SELECT source, target, label, reason FROM concept_relations WHERE sha256 = ?",
            params: [.text(sha256)]
        )) ?? []).map { r in
            ConceptRelation(source: r.string(0), target: r.string(1), label: r.string(2), reason: r.string(3))
        }

        var aliases: [String: String] = [:]
        for r in (try? db.conn.query("SELECT alias, name FROM concept_aliases WHERE sha256 = ?", params: [.text(sha256)])) ?? [] {
            aliases[r.string(0)] = r.string(1)
        }

        var positions: [String: Point2D] = [:]
        for r in (try? db.conn.query("SELECT name, x, y FROM concept_positions WHERE sha256 = ?", params: [.text(sha256)])) ?? [] {
            positions[r.string(0)] = Point2D(x: r.double(1), y: r.double(2))
        }

        var importance: [String: Int] = [:]
        for r in (try? db.conn.query("SELECT name, level FROM concept_importance WHERE sha256 = ?", params: [.text(sha256)])) ?? [] {
            importance[r.string(0)] = r.int(1)
        }

        var chapterOffsets: [String: Point2D] = [:]
        for r in (try? db.conn.query("SELECT title, x, y FROM concept_chapter_offsets WHERE sha256 = ?", params: [.text(sha256)])) ?? [] {
            chapterOffsets[r.string(0)] = Point2D(x: r.double(1), y: r.double(2))
        }

        var collapsedChapters = Set<String>()
        for r in (try? db.conn.query("SELECT title FROM concept_collapsed_chapters WHERE sha256 = ?", params: [.text(sha256)])) ?? [] {
            collapsedChapters.insert(r.string(0))
        }

        var forcePins: [String: Point2D] = [:]
        for r in (try? db.conn.query("SELECT name, x, y FROM concept_force_pins WHERE sha256 = ?", params: [.text(sha256)])) ?? [] {
            forcePins[r.string(0)] = Point2D(x: r.double(1), y: r.double(2))
        }

        return ConceptGraph(
            mode: mode,
            networkForce: networkForce,
            viewport: viewport,
            definitions: defs,
            relations: rels,
            aliases: aliases,
            positions: positions,
            importance: importance,
            chapterOffsets: chapterOffsets,
            collapsedChapters: collapsedChapters,
            forcePins: forcePins
        )
    }

    public func upsertConceptDefinition(sha256: String, def: ConceptDefinition) {
        let name = def.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_definitions(sha256, name, page, rects, quote, mention) VALUES(?, ?, ?, ?, ?, ?)",
            params: [.text(sha256), .text(name), .int(Int64(def.page)), .text(Self.encodeRects(def.rects)), .text(def.quote), .int(def.mention ? 1 : 0)]
        )
    }

    public func upsertConceptRelation(sha256: String, rel: ConceptRelation) {
        let s = rel.source.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = rel.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = rel.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !t.isEmpty, s != t else { return }
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_relations(sha256, source, target, label, reason) VALUES(?, ?, ?, ?, ?)",
            params: [.text(sha256), .text(s), .text(t), .text(l.isEmpty ? "相关" : l), .text(rel.reason)]
        )
    }

    public func setConceptImportance(sha256: String, name: String, level: Int) {
        let clamped = min(max(level, 1), 3)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_importance(sha256, name, level) VALUES(?, ?, ?)",
            params: [.text(sha256), .text(name), .int(Int64(clamped))]
        )
    }

    public func mergeConcept(sha256: String, source: String, target: String) {
        guard !source.isEmpty, !target.isEmpty, source != target else { return }
        _ = try? db.conn.transaction {
            try db.conn.execute(
                "UPDATE OR IGNORE concept_definitions SET name = ? WHERE sha256 = ? AND name = ?",
                params: [.text(target), .text(sha256), .text(source)]
            )
            try db.conn.execute("DELETE FROM concept_definitions WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(source)])
            try db.conn.execute(
                "UPDATE OR IGNORE concept_relations SET source = ? WHERE sha256 = ? AND source = ? AND target <> ?",
                params: [.text(target), .text(sha256), .text(source), .text(target)]
            )
            try db.conn.execute(
                "UPDATE OR IGNORE concept_relations SET target = ? WHERE sha256 = ? AND target = ? AND source <> ?",
                params: [.text(target), .text(sha256), .text(source), .text(target)]
            )
            try db.conn.execute(
                "DELETE FROM concept_relations WHERE sha256 = ? AND (source = ? OR target = ?)",
                params: [.text(sha256), .text(source), .text(source)]
            )
            try db.conn.execute(
                "INSERT OR REPLACE INTO concept_aliases(sha256, alias, name) VALUES(?, ?, ?)",
                params: [.text(sha256), .text(source), .text(target)]
            )
        }
    }

    public func deleteConcept(sha256: String, name: String) {
        _ = try? db.conn.transaction {
            try db.conn.execute("DELETE FROM concept_definitions WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(name)])
            try db.conn.execute("DELETE FROM concept_relations WHERE sha256 = ? AND (source = ? OR target = ?)", params: [.text(sha256), .text(name), .text(name)])
            try db.conn.execute("DELETE FROM concept_positions WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(name)])
            try db.conn.execute("DELETE FROM concept_force_pins WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(name)])
            try db.conn.execute("DELETE FROM concept_importance WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(name)])
            try db.conn.execute("DELETE FROM concept_aliases WHERE sha256 = ? AND (name = ? OR alias = ?)", params: [.text(sha256), .text(name), .text(name)])
        }
    }

    public func saveConceptPosition(sha256: String, name: String, x: Double, y: Double) {
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_positions(sha256, name, x, y) VALUES(?, ?, ?, ?)",
            params: [.text(sha256), .text(name), .double(x), .double(y)]
        )
    }

    public func saveConceptLayout(sha256: String, mode: String? = nil, networkForce: Bool? = nil, viewport: ConceptViewport? = nil) {
        guard !sha256.isEmpty else { return }
        _ = try? db.conn.transaction {
            let cur = try db.conn.query(
                "SELECT mode, viewport, network_force FROM concept_layouts WHERE sha256 = ?",
                params: [.text(sha256)]
            ).first
            let nextMode: String
            if let mode, ["chapters", "network", "free"].contains(mode) {
                nextMode = mode
            } else {
                nextMode = cur?.string(0, default: "network") ?? "network"
            }
            let nextForce = networkForce ?? ((cur?.int(2) ?? 0) != 0)
            let nextVp: String? = viewport.map(Self.encodeConceptViewport) ?? cur?.optionalString(1)
            try db.conn.execute(
                "INSERT OR REPLACE INTO concept_layouts(sha256, mode, viewport, network_force) VALUES(?, ?, ?, ?)",
                params: [.text(sha256), .text(nextMode), nextVp.map { .text($0) } ?? .null, .int(nextForce ? 1 : 0)]
            )
        }
    }

    // MARK: - Static Codec Helpers

    public static func parseRects(_ raw: String) -> [RectPt] {
        guard let arr = MudJSON.parseArray(raw) else { return [] }
        return arr.compactMap { elem in
            guard let o = elem as? [String: Any] else { return nil }
            return RectPt(
                x: (o["x"] as? NSNumber)?.doubleValue ?? 0,
                y: (o["y"] as? NSNumber)?.doubleValue ?? 0,
                w: (o["w"] as? NSNumber)?.doubleValue ?? 0,
                h: (o["h"] as? NSNumber)?.doubleValue ?? 0
            )
        }
    }

    public static func encodeRects(_ rects: [RectPt]) -> String {
        MudJSON.encodeArray(rects.map { ["x": $0.x, "y": $0.y, "w": $0.w, "h": $0.h] })
    }

    public static func parseChatParts(_ raw: String) -> [ChatPart] {
        guard let arr = MudJSON.parseArray(raw) else { return [] }
        return arr.compactMap { elem in
            guard let o = elem as? [String: Any] else { return nil }
            let type = (o["type"] as? String) ?? "text"
            let img = (o["imageBase64"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return ChatPart(
                type: type,
                text: (o["text"] as? String) ?? "",
                imageBase64: img,
                rawJson: MudJSON.encodeObject(o)
            )
        }
    }

    public static func encodeChatParts(_ parts: [ChatPart]) -> String {
        var arr: [[String: Any]] = []
        for p in parts {
            let isKnown = p.type == "text" || p.type == "reasoning" || p.type == "image"
            if !isKnown, let rawObj = MudJSON.parseDict(p.rawJson) {
                arr.append(rawObj)
                continue
            }
            var obj = MudJSON.parseDict(p.rawJson) ?? [:]
            obj["type"] = p.type
            if !p.text.isEmpty { obj["text"] = p.text }
            if let img = p.imageBase64 { obj["imageBase64"] = img }
            arr.append(obj)
        }
        return MudJSON.encodeArray(arr)
    }

    public static func parseConceptViewport(_ raw: String?) -> ConceptViewport? {
        guard let o = MudJSON.parseDict(raw),
              let x = (o["x"] as? NSNumber)?.doubleValue,
              let y = (o["y"] as? NSNumber)?.doubleValue,
              let z = (o["zoom"] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite, z.isFinite, z > 0 else { return nil }
        return ConceptViewport(x: x, y: y, zoom: min(max(z, 0.02), 3.0))
    }

    public static func encodeConceptViewport(_ vp: ConceptViewport) -> String {
        MudJSON.encodeObject(["x": vp.x, "y": vp.y, "zoom": min(max(vp.zoom, 0.02), 3.0)])
    }

    public static func parseDictState(_ raw: String?) -> DictState {
        guard let raw else { return DictState() }
        let decoded = MudJSON.decodeSettingString(raw)
        guard let o = MudJSON.parseDict(decoded) ?? MudJSON.parseDict(raw) else {
            return DictState()
        }
        let fontDeltaRaw = (o["fontDelta"] as? NSNumber)?.doubleValue ?? 0
        let fontDelta = fontDeltaRaw.isFinite ? min(max(fontDeltaRaw, -6.0), 12.0) : 0
        let modeRaw = (o["mode"] as? String) ?? "title"
        let mode = modeRaw == "fulltext" ? "fulltext" : "title"
        let scopeRaw = (o["scope"] as? String) ?? "all"
        let scope = ["all", "mdx", "zim"].contains(scopeRaw) ? scopeRaw : "all"
        let current = ((o["current"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var history: [String] = []
        if let arr = o["history"] as? [Any] {
            for item in arr {
                if let s = item as? String {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        history.append(trimmed)
                        if history.count >= 50 { break }
                    }
                }
            }
        }
        var position: Int? = nil
        if let p = (o["position"] as? NSNumber)?.intValue, p >= 0, p < history.count {
            position = p
        } else if !history.isEmpty {
            position = history.count - 1
        }
        return DictState(
            fontDelta: fontDelta,
            mode: mode,
            scope: scope,
            current: current,
            history: history,
            position: position
        )
    }

    public static func encodeDictState(_ state: DictState) -> String {
        let clampedDelta = ((min(max(state.fontDelta, -6.0), 12.0) * 10.0).rounded()) / 10.0
        let mode = state.mode == "fulltext" ? "fulltext" : "title"
        let scope = ["all", "mdx", "zim"].contains(state.scope) ? state.scope : "all"
        let trimmedHistory = Array(state.history.suffix(50))
        var obj: [String: Any] = [
            "fontDelta": clampedDelta,
            "mode": mode,
            "scope": scope,
            "current": state.current.trimmingCharacters(in: .whitespacesAndNewlines),
            "history": trimmedHistory,
        ]
        if let pos = state.position, pos >= 0, pos < trimmedHistory.count {
            obj["position"] = pos
        } else {
            obj["position"] = NSNull()
        }
        return MudJSON.encodeObject(obj)
    }

    public static func parseAppSettings(_ map: [String: String]) -> AppSettings {
        func str(_ key: String, _ fallback: String) -> String {
            guard let raw = map[key] else { return fallback }
            let decoded = MudJSON.decodeSettingString(raw)
            return decoded.isEmpty ? fallback : decoded
        }
        func rawStr(_ key: String, _ fallback: String) -> String {
            guard let raw = map[key] else { return fallback }
            return MudJSON.decodeSettingString(raw)
        }
        func boolVal(_ key: String, _ fallback: Bool) -> Bool {
            guard let raw = map[key] else { return fallback }
            switch MudJSON.decodeSettingString(raw) {
            case "1", "true": return true
            case "0", "false": return false
            default: return fallback
            }
        }
        func doubleVal(_ key: String, _ fallback: Double) -> Double {
            guard let raw = map[key] else { return fallback }
            return Double(MudJSON.decodeSettingString(raw)) ?? fallback
        }
        func intVal(_ key: String, _ fallback: Int) -> Int {
            guard let raw = map[key] else { return fallback }
            return Int(MudJSON.decodeSettingString(raw)) ?? fallback
        }

        let brightness: Double
        if map["mud.appBrightness"] != nil {
            let v = doubleVal("mud.appBrightness", 100)
            brightness = min(max(v > 3 ? v / 100.0 : v, 0.5), 1.0)
        } else if map["mud.pdfBrightness"] != nil {
            let v = doubleVal("mud.pdfBrightness", 1.0)
            brightness = min(max(v > 3 ? v / 100.0 : v, 0.5), 1.0)
        } else {
            brightness = 1.0
        }

        let inkWidth: Double
        if map["mud.inkWidth"] != nil {
            inkWidth = min(max(doubleVal("mud.inkWidth", 2.0), 0.8), 10.0)
        } else if map["mud.inkWidthPt"] != nil {
            inkWidth = min(max(doubleVal("mud.inkWidthPt", 2.0), 0.8), 10.0)
        } else {
            inkWidth = 2.0
        }

        var s = AppSettings()

        // 主题三轴（兼容旧 colorMode == "paper" 自动映射为 light + paper）
        let rawColorMode = str("mud.colorMode", "light")
        if rawColorMode == "paper" {
            s.colorMode = "light"
            s.uiPalette = map["mud.uiPalette"] != nil ? (str("mud.uiPalette", "paper") == "paper" ? "paper" : "default") : "paper"
        } else {
            s.colorMode = ["auto", "light", "dark"].contains(rawColorMode) ? rawColorMode : "light"
            s.uiPalette = str("mud.uiPalette", "default") == "paper" ? "paper" : "default"
        }
        s.themeColor = str("mud.themeColor", "geekblue")

        s.pdfInverted = boolVal("mud.pdfInverted", false)
        s.pdfPaperTint = map["mud.pdfPaper"] != nil ? boolVal("mud.pdfPaper", false) : boolVal("mud.pdfPaperTint", false)
        s.imageInverted = boolVal("mud.imageInverted", false)
        s.pdfBrightness = brightness
        s.pageGapPt = min(max(intVal("mud.pageGap", 12), 0), 160)
        s.referenceBarLeft = boolVal("mud.referenceBarLeft", true)
        s.referenceBarRight = boolVal("mud.referenceBarRight", true)
        s.notesReadonly = boolVal("mud.notesReadonly", false)
        s.notesRefsVisible = boolVal("mud.notesRefsVisible", true)
        s.chatRefsVisible = boolVal("mud.chatRefsVisible", true)
        s.referenceJumpMarginX = min(max(intVal("mud.referenceJumpMarginX", 5), 0), 100)
        s.referenceJumpMarginY = min(max(intVal("mud.referenceJumpMarginY", 20), 0), 100)

        // 版面框（主键 mud.mineru.boxes，兼容回退旧 mud.layoutBoxesVisible）
        if map["mud.mineru.boxes"] != nil {
            s.layoutBoxesVisible = boolVal("mud.mineru.boxes", false)
        } else {
            s.layoutBoxesVisible = boolVal("mud.layoutBoxesVisible", false)
        }
        s.mineruLines = boolVal("mud.mineru.lines", true)
        s.charBoxes = boolVal("mud.charBoxes", false)
        s.craftBoxes = boolVal("mud.craftBoxes", false)
        s.selLayoutColor = boolVal("mud.selLayoutColor", false)
        s.marqueeLayoutColor = boolVal("mud.marqueeLayoutColor", false)
        s.outlineButton = boolVal("mud.outlineButton", true)
        if map["mud.marqueeAlpha"] != nil {
            s.marqueeAlpha = min(max(intVal("mud.marqueeAlpha", 10), 1), 60)
        } else if map["mud.marqueeOpacity"] != nil {
            let v = doubleVal("mud.marqueeOpacity", 10)
            let pct = v <= 1.0 ? Int((v * 100.0).rounded()) : Int(v.rounded())
            s.marqueeAlpha = min(max(pct, 1), 60)
        } else {
            s.marqueeAlpha = 10
        }

        s.translateVisible = boolVal("mud.translate.visible", true)
        s.foldLinesVisible = boolVal("mud.fold.lines", true)
        s.translateFoldLinesVisible = boolVal("mud.translate.foldLines", false)
        let ts = str("mud.textSource", "auto")
        s.textSource = ["auto", "native", "mineru"].contains(ts) ? ts : "auto"
        s.protectFormulas = boolVal("translate.protectFormulas", true)
        let tm = str("translate.mode", "image")
        s.translateMode = tm == "text" ? "text" : "image"

        // 翻译版面块类型（JSON 数组）
        if let rawBlocks = map["translate.blockTypes"] {
            let parsed = MudJSON.parseArray(rawBlocks) ?? MudJSON.parseArray(MudJSON.decodeSettingString(rawBlocks))
            let list = (parsed?.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) } ?? [])
                .filter { !$0.isEmpty }
            s.translateBlockTypes = list.isEmpty ? ["text"] : list
        } else {
            s.translateBlockTypes = ["text"]
        }

        // 8 类通知开关（JSON 对象）
        var kinds = AppSettings.defaultToastKinds
        if let rawKinds = map["mud.toastKinds"] {
            let dict = MudJSON.parseDict(rawKinds) ?? MudJSON.parseDict(MudJSON.decodeSettingString(rawKinds))
            if let dict {
                for (k, v) in dict {
                    if let b = v as? Bool {
                        kinds[k] = b
                    } else if let n = v as? NSNumber {
                        kinds[k] = n.boolValue
                    }
                }
            }
        }
        s.toastKinds = kinds

        s.apiBaseUrl = str("deepseek.baseUrl", "https://api.deepseek.com/v1")
        s.apiKey = rawStr("deepseek.apiKey", "")
        s.chatModel = str("chat.model", "deepseek-chat")
        s.chatReasoning = str("chat.reasoning", "off")
        s.translateModel = str("translate.model", "deepseek-chat")
        s.outlineModel = rawStr("mud.pi.model.outline", "")
        s.titleModel = rawStr("mud.pi.model.title", "")
        s.conceptsModel = rawStr("mud.pi.model.concepts", "")
        s.recognizeModel = rawStr("mud.pi.model.recognize", "")
        s.translateTargetLang = str("translate.targetLang", "中文")
        s.translatePrompt = rawStr("translate.prompt", "")
        s.chatSystemPrompt = rawStr("chat.system", "")
        s.chatExplainPrompt = str("chat.explainPrompt", AppSettings.defaultExplainPrompt)
        s.recognizePrompt = rawStr("chat.recognizePrompt", "")
        s.notesTitlePrompt = str("notes.titlePrompt", AppSettings.defaultNotesTitlePrompt)
        s.defaultAnnotColorId = intVal("mud.annotColorId", 1)
        s.stylusOnlyInk = boolVal("mud.stylusOnlyInk", true)
        s.inkWidthPt = inkWidth
        let autoScroll = str("mud.chat.autoScroll", "top")
        s.chatAutoScroll = ["off", "top", "follow"].contains(autoScroll) ? autoScroll : "top"
        let tab = str("mud.settingsTab", "reading")
        s.settingsTab = ["reading", "annot", "analyze", "translate", "chat", "data"].contains(tab) ? tab : "reading"
        return s
    }

    public static func encodeAppSettings(_ s: AppSettings) -> [String: String] {
        let colorMode = ["auto", "light", "dark"].contains(s.colorMode) ? s.colorMode : "light"
        let uiPalette = s.uiPalette == "paper" ? "paper" : "default"
        let themeColor = s.themeColor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "geekblue" : s.themeColor
        let brightnessPct = Int((min(max(s.pdfBrightness, 0.5), 1.0) * 100.0).rounded())
        let pageGap = min(max(s.pageGapPt, 0), 160)
        let blockTypes = s.translateBlockTypes.isEmpty ? ["text"] : s.translateBlockTypes
        var toastObj: [String: Any] = [:]
        for item in AppSettings.allToastKinds {
            toastObj[item.key] = s.isToastEnabled(item.key)
        }
        let tab = ["reading", "annot", "analyze", "translate", "chat", "data"].contains(s.settingsTab) ? s.settingsTab : "reading"

        return [
            "mud.colorMode": colorMode,
            "mud.uiPalette": uiPalette,
            "mud.themeColor": themeColor,
            "mud.pdfInverted": s.pdfInverted ? "1" : "0",
            "mud.pdfPaper": s.pdfPaperTint ? "1" : "0",
            "mud.imageInverted": s.imageInverted ? "1" : "0",
            "mud.appBrightness": String(brightnessPct),
            "mud.pageGap": String(pageGap),
            "mud.referenceBarLeft": s.referenceBarLeft ? "1" : "0",
            "mud.referenceBarRight": s.referenceBarRight ? "1" : "0",
            "mud.referenceJumpMarginX": String(min(max(s.referenceJumpMarginX, 0), 100)),
            "mud.referenceJumpMarginY": String(min(max(s.referenceJumpMarginY, 0), 100)),
            "mud.notesReadonly": s.notesReadonly ? "1" : "0",
            "mud.notesRefsVisible": s.notesRefsVisible ? "1" : "0",
            "mud.chatRefsVisible": s.chatRefsVisible ? "1" : "0",
            "mud.mineru.boxes": s.layoutBoxesVisible ? "1" : "0",
            "mud.mineru.lines": s.mineruLines ? "1" : "0",
            "mud.charBoxes": s.charBoxes ? "1" : "0",
            "mud.craftBoxes": s.craftBoxes ? "1" : "0",
            "mud.selLayoutColor": s.selLayoutColor ? "1" : "0",
            "mud.marqueeLayoutColor": s.marqueeLayoutColor ? "1" : "0",
            "mud.outlineButton": s.outlineButton ? "1" : "0",
            "mud.marqueeAlpha": String(min(max(s.marqueeAlpha, 1), 60)),
            "mud.translate.visible": s.translateVisible ? "1" : "0",
            "mud.fold.lines": s.foldLinesVisible ? "1" : "0",
            "mud.translate.foldLines": s.translateFoldLinesVisible ? "1" : "0",
            "mud.textSource": ["auto", "native", "mineru"].contains(s.textSource) ? s.textSource : "auto",
            "mud.toastKinds": MudJSON.encodeObject(toastObj),
            "translate.protectFormulas": s.protectFormulas ? "1" : "0",
            "translate.mode": MudJSON.quoteString(s.translateMode == "text" ? "text" : "image"),
            "translate.blockTypes": MudJSON.encodeArray(blockTypes),
            "deepseek.baseUrl": MudJSON.quoteString(s.apiBaseUrl),
            "deepseek.apiKey": MudJSON.quoteString(s.apiKey),
            "chat.model": MudJSON.quoteString(s.chatModel),
            "chat.reasoning": MudJSON.quoteString(s.chatReasoning),
            "translate.model": MudJSON.quoteString(s.translateModel),
            "mud.pi.model.outline": s.outlineModel,
            "mud.pi.model.title": s.titleModel,
            "mud.pi.model.concepts": s.conceptsModel,
            "mud.pi.model.recognize": s.recognizeModel,
            "translate.targetLang": MudJSON.quoteString(s.translateTargetLang),
            "translate.prompt": MudJSON.quoteString(s.translatePrompt),
            "chat.system": MudJSON.quoteString(s.chatSystemPrompt),
            "chat.explainPrompt": MudJSON.quoteString(s.chatExplainPrompt),
            "chat.recognizePrompt": MudJSON.quoteString(s.recognizePrompt),
            "notes.titlePrompt": MudJSON.quoteString(s.notesTitlePrompt),
            "mud.annotColorId": String(s.defaultAnnotColorId),
            "mud.stylusOnlyInk": s.stylusOnlyInk ? "1" : "0",
            "mud.inkWidth": String(format: "%.2f", min(max(s.inkWidthPt, 0.8), 10.0)),
            "mud.chat.autoScroll": ["off", "top", "follow"].contains(s.chatAutoScroll) ? s.chatAutoScroll : "top",
            "mud.settingsTab": tab,
        ]
    }
}
