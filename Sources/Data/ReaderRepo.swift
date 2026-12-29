import Foundation

public final class ReaderRepo {
    public let db: MudDatabase

    public init(db: MudDatabase) {
        self.db = db
    }

    // MARK: - Session & Page Sizes

    public func loadSession(sha256: String, fallbackSrc: String, fallbackTitle: String) -> ReaderSession {
        guard let rows = try? db.conn.query(
            "SELECT data, updated_at FROM session WHERE sha256 = ?",
            params: [.text(sha256)]
        ), let row = rows.first else {
            return ReaderSession(sha256: sha256, src: fallbackSrc, title: fallbackTitle)
        }
        return Self.parseSession(
            raw: row.string(0),
            sha256: sha256,
            fallbackSrc: fallbackSrc,
            fallbackTitle: fallbackTitle,
            updatedAt: row.int64(1)
        )
    }

    public func saveSession(_ session: ReaderSession) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.transaction {
            let existing = try db.conn.query(
                "SELECT data FROM session WHERE sha256 = ?",
                params: [.text(session.sha256)]
            ).first?.string(0)
            let merged = Self.mergeSessionJson(existingRaw: existing, session: session)
            try db.conn.execute(
                """
                INSERT INTO session(sha256, data, updated_at) VALUES(?, ?, ?)
                ON CONFLICT(sha256) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at
                """,
                params: [.text(session.sha256), .text(merged), .int(now)]
            )
        }
    }

    public func savePageSizes(sha256: String, sizes: [PageSizePt]) {
        let arr: [[String: Double]] = sizes.map { ["width": $0.width, "height": $0.height] }
        let json = MudJSON.encodeArray(arr)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO page_sizes(sha256, data, updated_at) VALUES(?, ?, ?)",
            params: [.text(sha256), .text(json), .int(now)]
        )
    }

    // MARK: - Annot Colors & Annotations

    public func loadAnnotColors() -> [AnnotColorPreset] {
        var result: [AnnotColorPreset] = []
        if let rows = try? db.conn.query("SELECT id, name, rgb, opacity FROM annot_colors ORDER BY id") {
            for r in rows {
                let rgb = Self.parseRgb(r.string(2)) ?? [1.0, 0.922, 0.349]
                result.append(AnnotColorPreset(
                    id: r.int(0),
                    name: r.string(1),
                    rgb: rgb,
                    opacity: r.double(3, default: 0.5)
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

    public func saveAnnotColor(_ preset: AnnotColorPreset) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO annot_colors(id, name, rgb, opacity, updated_at) VALUES(?, ?, ?, ?, ?)",
            params: [
                .int(Int64(preset.id)),
                .text(preset.name),
                .text(Self.encodeRgb(preset.rgb)),
                .double(preset.opacity),
                .int(now),
            ]
        )
    }

    public func loadAnnotations(sha256: String) -> [StoredAnnot] {
        guard let rows = try? db.conn.query(
            """
            SELECT id, page_index, type, quads, color, contents, created_at, opacity, color_id, square_style
            FROM annots WHERE sha256 = ? ORDER BY page_index, id
            """,
            params: [.text(sha256)]
        ) else { return [] }

        return rows.map { r in
            StoredAnnot(
                id: r.int64(0),
                sha256: sha256,
                pageIndex: r.int(1),
                type: r.string(2),
                quads: Self.parseQuads(r.string(3)),
                colorRgb: r.optionalString(4).flatMap(Self.parseRgb),
                opacity: r.optionalDouble(7),
                colorId: r.optionalInt(8),
                squareStyle: r.optionalString(9),
                contents: r.string(5),
                createdAt: r.int64(6)
            )
        }
    }

    @discardableResult
    public func insertAnnotation(_ annot: StoredAnnot) -> StoredAnnot {
        let now = annot.createdAt > 0 ? annot.createdAt : Int64(Date().timeIntervalSince1970 * 1000)
        let rowId = (try? db.conn.execute(
            """
            INSERT INTO annots(sha256, page_index, type, quads, color, contents, created_at, opacity, color_id, square_style)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            params: [
                .text(annot.sha256),
                .int(Int64(annot.pageIndex)),
                .text(annot.type),
                .text(Self.encodeQuads(annot.quads)),
                annot.colorRgb.map { .text(Self.encodeRgb($0)) } ?? .null,
                .text(annot.contents),
                .int(now),
                annot.opacity.map { .double($0) } ?? .null,
                annot.colorId.map { .int(Int64($0)) } ?? .null,
                annot.squareStyle.map { .text($0) } ?? .null,
            ]
        )) ?? annot.id
        var copy = annot
        copy.id = rowId
        copy.createdAt = now
        return copy
    }

    func editContents(of original: StoredAnnot, to text: String) throws -> StoredAnnot? {
        var updated = original
        updated.contents = text
        guard original.canEditContents, updated.canEditContents else { return nil }
        let rows = try db.conn.query(
            """
            UPDATE annots SET contents = ?
            WHERE id = ? AND sha256 = ? AND page_index = ? AND type = ? AND COALESCE(contents, '') = ?
            RETURNING id
            """,
            params: [.text(text), .int(original.id), .text(original.sha256), .int(Int64(original.pageIndex)),
                     .text(original.type), .text(original.contents)]
        )
        return rows.isEmpty ? nil : updated
    }

    public func updateAnnotation(_ annot: StoredAnnot) {
        _ = try? db.conn.execute(
            """
            UPDATE annots
            SET type = ?, quads = ?, color = ?, contents = ?, opacity = ?, color_id = ?, square_style = ?
            WHERE id = ?
            """,
            params: [
                .text(annot.type),
                .text(Self.encodeQuads(annot.quads)),
                annot.colorRgb.map { .text(Self.encodeRgb($0)) } ?? .null,
                .text(annot.contents),
                annot.opacity.map { .double($0) } ?? .null,
                annot.colorId.map { .int(Int64($0)) } ?? .null,
                annot.squareStyle.map { .text($0) } ?? .null,
                .int(annot.id),
            ]
        )
    }

    public func deleteAnnotation(id: Int64) {
        _ = try? db.conn.execute("DELETE FROM annots WHERE id = ?", params: [.int(id)])
    }

    public func replaceDocumentAnnotations(sha256: String, items: [StoredAnnot]) -> [StoredAnnot] {
        var inserted: [StoredAnnot] = []
        _ = try? db.conn.transaction {
            try db.conn.execute("DELETE FROM annots WHERE sha256 = ?", params: [.text(sha256)])
            for item in items {
                let rowId = try db.conn.execute(
                    """
                    INSERT INTO annots(sha256, page_index, type, quads, color, contents, created_at, opacity, color_id, square_style)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    params: [
                        .text(sha256),
                        .int(Int64(item.pageIndex)),
                        .text(item.type),
                        .text(Self.encodeQuads(item.quads)),
                        item.colorRgb.map { .text(Self.encodeRgb($0)) } ?? .null,
                        .text(item.contents),
                        .int(item.createdAt),
                        item.opacity.map { .double($0) } ?? .null,
                        item.colorId.map { .int(Int64($0)) } ?? .null,
                        item.squareStyle.map { .text($0) } ?? .null,
                    ]
                )
                var copy = item
                copy.id = rowId
                inserted.append(copy)
            }
        }
        return inserted
    }

    // MARK: - Folds & Typeset Annots

    public func loadFolds(sha256: String) -> [FoldMark] {
        guard let rows = try? db.conn.query(
            "SELECT data FROM folds WHERE sha256 = ?",
            params: [.text(sha256)]
        ), let raw = rows.first?.string(0) else { return [] }
        return Self.parseFolds(raw)
    }

    public func saveFolds(sha256: String, folds: [FoldMark]) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO folds(sha256, data, updated_at) VALUES(?, ?, ?)",
            params: [.text(sha256), .text(Self.encodeFolds(folds)), .int(now)]
        )
    }

    public func loadTypesetAnnots(sha256: String) -> [TypesetAnnot] {
        guard let rows = try? db.conn.query(
            "SELECT data FROM typeset_annots WHERE sha256 = ?",
            params: [.text(sha256)]
        ), let arr = MudJSON.parseArray(rows.first?.string(0)) else { return [] }

        var result: [TypesetAnnot] = []
        for (idx, item) in arr.enumerated() {
            guard let o = item as? [String: Any] else { continue }
            let rgb = (o["color"] as? [NSNumber])?.map { $0.doubleValue } ?? [1.0, 0.922, 0.349]
            let quadsRaw = (o["quads"] as? [Any]).map(MudJSON.encodeArray)
            result.append(TypesetAnnot(
                id: (o["id"] as? String) ?? "ta-\(idx)",
                pageIndex: (o["pageIndex"] as? NSNumber)?.intValue ?? 0,
                foldIndex: (o["foldIndex"] as? NSNumber)?.intValue ?? 0,
                type: (o["type"] as? String) ?? "Highlight",
                quads: Self.parseQuads(quadsRaw),
                colorRgb: rgb.count >= 3 ? Array(rgb.prefix(3)) : [1.0, 0.922, 0.349],
                opacity: (o["opacity"] as? NSNumber)?.doubleValue ?? 0.55,
                text: (o["text"] as? String) ?? ""
            ))
        }
        return result
    }

    public func saveTypesetAnnots(sha256: String, items: [TypesetAnnot]) {
        let arr: [[String: Any]] = items.map { item in
            [
                "id": item.id,
                "pageIndex": item.pageIndex,
                "foldIndex": item.foldIndex,
                "type": item.type,
                "quads": item.quads.map { [$0.ulX, $0.ulY, $0.urX, $0.urY, $0.llX, $0.llY, $0.lrX, $0.lrY] },
                "color": item.colorRgb,
                "opacity": item.opacity,
                "text": item.text,
            ]
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO typeset_annots(sha256, data, updated_at) VALUES(?, ?, ?)",
            params: [.text(sha256), .text(MudJSON.encodeArray(arr)), .int(now)]
        )
    }

    // MARK: - Outlines & Outline Images

    public func loadOutlineSets(sha256: String) -> [OutlineSet] {
        guard let rows = try? db.conn.query(
            "SELECT id, name, data, created_at, updated_at FROM outline_sets WHERE sha256 = ? ORDER BY created_at",
            params: [.text(sha256)]
        ) else { return [] }
        return rows.map { r in
            OutlineSet(
                id: r.string(0),
                name: r.string(1),
                items: Self.parseOutlineNodes(r.string(2)),
                createdAt: r.int64(3),
                updatedAt: r.int64(4)
            )
        }
    }

    public func saveOutlineSet(sha256: String, set: OutlineSet) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let created = set.createdAt > 0 ? set.createdAt : now
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO outline_sets(sha256, id, name, data, created_at, updated_at) VALUES(?, ?, ?, ?, ?, ?)",
            params: [
                .text(sha256),
                .text(set.id),
                .text(set.name),
                .text(Self.encodeOutlineNodes(set.items)),
                .int(created),
                .int(now),
            ]
        )
    }

    public func deleteOutlineSet(sha256: String, id: String) {
        _ = try? db.conn.execute(
            "DELETE FROM outline_sets WHERE sha256 = ? AND id = ?",
            params: [.text(sha256), .text(id)]
        )
    }

    public func loadOutlineImageBlob(id: String) -> Data? {
        try? db.conn.query(
            "SELECT data FROM outline_images WHERE id = ?",
            params: [.text(id)]
        ).first?.data(0)
    }

    public func saveOutlineImageBlob(id: String, sha256: String, pageIndex: Int, rect: RectPt, data: Data) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO outline_images(id, sha256, page_index, x, y, w, h, data, created_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)",
            params: [
                .text(id), .text(sha256), .int(Int64(pageIndex)),
                .double(rect.x), .double(rect.y), .double(rect.w), .double(rect.h),
                .blob(data), .int(now),
            ]
        )
    }

    // MARK: - Layouts & OCR Cache

    func cacheLocalLayout(_ blocks: [LayoutBlock], sha256: String, page: Int) throws -> [LayoutBlock] {
        guard !blocks.isEmpty else { return [] }
        func box(_ r: RectPt) -> [Double] { [r.x, r.y, r.right, r.bottom] }
        let items = blocks.map { block -> [String: Any] in
            let lines = zip(block.lineBboxes, block.text.components(separatedBy: "\n")).map { rect, text -> [String: Any] in
                ["bbox": box(rect), "text": text]
            }
            return ["type": block.category, "bbox": box(block.bbox), "text": block.text, "lines": lines]
        }
        let data = MudJSON.encodeObject(["source": "ipad-local", "blocks": items])
        guard data != "{}" else { return [] }
        _ = try db.conn.execute(
            "INSERT INTO layouts(sha256, page_index, data, updated_at) VALUES(?, ?, ?, ?) ON CONFLICT(sha256, page_index) DO NOTHING",
            params: [.text(sha256), .int(Int64(page)), .text(data), .int(Int64(Date().timeIntervalSince1970 * 1000))]
        )
        return loadPageLayoutBlocks(sha256: sha256, pageIndex: page)
    }

    public func loadPageLayoutBlocks(sha256: String, pageIndex: Int) -> [LayoutBlock] {
        guard let raw = try? db.conn.query(
            "SELECT data FROM layouts WHERE sha256 = ? AND page_index = ?",
            params: [.text(sha256), .int(Int64(pageIndex))]
        ).first?.string(0) else { return [] }
        return Self.parseLayoutBlocks(raw)
    }

    public func loadOcrPageText(sha256: String, pageIndex: Int) -> PageTextModel? {
        guard let raw = try? db.conn.query(
            "SELECT data FROM layouts WHERE sha256 = ? AND page_index = ?",
            params: [.text(sha256), .int(Int64(pageIndex))]
        ).first?.string(0) else { return nil }
        return Self.parseOcrLayoutToPageText(pageIndex: pageIndex, rawJson: raw)
    }

    public func searchOcrLayouts(sha256: String, query: String) -> [(pageIndex: Int, snippet: String)] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty,
              let rows = try? db.conn.query(
                "SELECT page_index, data FROM layouts WHERE sha256 = ? ORDER BY page_index",
                params: [.text(sha256)]
              ) else { return [] }

        var hits: [(Int, String)] = []
        for r in rows {
            if let snippet = Self.extractOcrSearchSnippet(rawJson: r.string(1), query: needle) {
                hits.append((r.int(0), snippet))
            }
        }
        return hits
    }

    public func loadPageReferences(sha256: String) -> [PageReferenceItem] {
        var items: [PageReferenceItem] = []

        if let rows = try? db.conn.query(
            """
            SELECT a.thread_id, a.page_index, a.rects_json, a.quote, a.label
            FROM chat_anchors a
            JOIN chat_threads t ON t.id = a.thread_id
            WHERE a.sha256 = ? AND t.deleted = 0
            ORDER BY a.page_index, a.created_at
            """,
            params: [.text(sha256)]
        ) {
            for r in rows {
                let rects = WorkspaceRepo.parseRects(r.string(2))
                let y = rects.map { $0.y }.min()
                let endY = rects.map { $0.bottom }.max()
                items.append(PageReferenceItem(
                    kind: "chat",
                    targetId: r.string(0),
                    pageIndex: r.int(1),
                    yPt: y,
                    label: r.string(4).isEmpty ? "对话引用" : r.string(4),
                    snippet: r.string(3),
                    endYPt: endY,
                    rects: rects
                ))
            }
        }

        if let rows = try? db.conn.query(
            """
            SELECT l.note_id, l.page_index, l.y, l.text, n.title
            FROM note_links l
            JOIN notes n ON n.id = l.note_id
            WHERE l.sha256 = ? AND n.deleted = 0
            ORDER BY l.page_index, l.seq
            """,
            params: [.text(sha256)]
        ) {
            for r in rows {
                items.append(PageReferenceItem(
                    kind: "note",
                    targetId: r.string(0),
                    pageIndex: r.int(1),
                    yPt: r.optionalDouble(2),
                    label: r.string(4).isEmpty ? "笔记" : r.string(4),
                    snippet: r.string(3),
                    endYPt: nil,
                    rects: []
                ))
            }
        }

        return items
    }

    // MARK: - Static Parsing & Encoding Helpers

    public static func parseRgb(_ raw: String?) -> [Double]? {
        guard let arr = MudJSON.parseArray(raw), arr.count >= 3 else { return nil }
        let vals = arr.prefix(3).compactMap { ($0 as? NSNumber)?.doubleValue }
        return vals.count == 3 ? vals : nil
    }

    public static func encodeRgb(_ rgb: [Double]) -> String {
        let r = rgb.count > 0 ? rgb[0] : 1.0
        let g = rgb.count > 1 ? rgb[1] : 0.922
        let b = rgb.count > 2 ? rgb[2] : 0.349
        return MudJSON.encodeArray([r, g, b])
    }

    public static func parseQuads(_ raw: String?) -> [QuadPt] {
        guard let arr = MudJSON.parseArray(raw) else { return [] }
        var quads: [QuadPt] = []
        for elem in arr {
            guard let q = elem as? [NSNumber], q.count >= 8 else { continue }
            quads.append(QuadPt(
                ulX: q[0].doubleValue, ulY: q[1].doubleValue,
                urX: q[2].doubleValue, urY: q[3].doubleValue,
                llX: q[4].doubleValue, llY: q[5].doubleValue,
                lrX: q[6].doubleValue, lrY: q[7].doubleValue
            ))
        }
        return quads
    }

    public static func encodeQuads(_ quads: [QuadPt]) -> String {
        let arr: [[Double]] = quads.map {
            [$0.ulX, $0.ulY, $0.urX, $0.urY, $0.llX, $0.llY, $0.lrX, $0.lrY]
        }
        return MudJSON.encodeArray(arr)
    }

    public static func parseSession(
        raw: String?,
        sha256: String,
        fallbackSrc: String,
        fallbackTitle: String,
        updatedAt: Int64 = 0
    ) -> ReaderSession {
        guard let obj = MudJSON.parseDict(raw) else {
            return ReaderSession(sha256: sha256, src: fallbackSrc, title: fallbackTitle, updatedAt: updatedAt)
        }
        let srcObj = obj["source"] as? [String: Any]
        let cropObj = obj["crop"] as? [String: Any]
        let sidebarObj = obj["sidebar"] as? [String: Any]
        let src = (srcObj?["url"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackSrc
        let title = (srcObj?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle
        let page = max(0, (obj["page"] as? NSNumber)?.intValue ?? 0)
        let pageOffset = min(max((obj["pageOffset"] as? NSNumber)?.doubleValue ?? 0, -16.0), 16.0)
        let scrollX = min(max((obj["scrollX"] as? NSNumber)?.doubleValue ?? 0, 0), 1)
        let zoom = min(max((obj["zoom"] as? NSNumber)?.doubleValue ?? 1.0, 0.4), 6.0)
        let fit = (obj["fit"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "width"
        let zoomLocked = (obj["zoomLocked"] as? Bool) ?? false
        let crop = CropInsets(
            left: (cropObj?["left"] as? NSNumber)?.doubleValue ?? 0,
            top: (cropObj?["top"] as? NSNumber)?.doubleValue ?? 0,
            right: (cropObj?["right"] as? NSNumber)?.doubleValue ?? 0,
            bottom: (cropObj?["bottom"] as? NSNumber)?.doubleValue ?? 0
        )
        let outlineSetId = (obj["outlineSetId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReaderSession(
            sha256: sha256,
            src: src,
            title: title,
            page: page,
            pageOffset: pageOffset,
            scrollX: scrollX,
            zoom: zoom,
            fit: fit,
            zoomLocked: zoomLocked,
            crop: crop,
            sidebarOutlineScroll: max(0, (sidebarObj?["outline"] as? NSNumber)?.intValue ?? 0),
            sidebarThumbsScroll: max(0, (sidebarObj?["thumbs"] as? NSNumber)?.intValue ?? 0),
            sidebarAnnotsScroll: max(0, (sidebarObj?["annots"] as? NSNumber)?.intValue ?? 0),
            outlineSetId: (outlineSetId?.isEmpty == false) ? outlineSetId : nil,
            updatedAt: updatedAt
        )
    }

    public static func mergeSessionJson(existingRaw: String?, session: ReaderSession) -> String {
        var obj = MudJSON.parseDict(existingRaw) ?? [:]
        var srcObj = (obj["source"] as? [String: Any]) ?? [:]
        if srcObj["type"] == nil { srcObj["type"] = "url" }
        srcObj["url"] = session.src
        srcObj["title"] = session.title
        obj["source"] = srcObj
        obj["sha256"] = session.sha256
        obj["page"] = max(0, session.page)
        obj["pageOffset"] = min(max(session.pageOffset, -16.0), 16.0)
        obj["scrollX"] = min(max(session.scrollX, 0), 1)
        obj["zoom"] = session.zoom
        obj["fit"] = session.fit
        if session.zoomLocked {
            obj["zoomLocked"] = true
        } else {
            obj.removeValue(forKey: "zoomLocked")
        }
        if session.crop.isActive {
            obj["crop"] = [
                "left": session.crop.left,
                "top": session.crop.top,
                "right": session.crop.right,
                "bottom": session.crop.bottom,
            ]
        } else {
            obj.removeValue(forKey: "crop")
        }
        var sidebarObj = (obj["sidebar"] as? [String: Any]) ?? [:]
        sidebarObj["outline"] = max(0, session.sidebarOutlineScroll)
        sidebarObj["thumbs"] = max(0, session.sidebarThumbsScroll)
        sidebarObj["annots"] = max(0, session.sidebarAnnotsScroll)
        obj["sidebar"] = sidebarObj
        if let setId = session.outlineSetId?.trimmingCharacters(in: .whitespacesAndNewlines), !setId.isEmpty {
            obj["outlineSetId"] = setId
        } else {
            obj.removeValue(forKey: "outlineSetId")
        }
        return MudJSON.encodeObject(obj)
    }

    public static func parseFolds(_ raw: String?) -> [FoldMark] {
        guard let arr = MudJSON.parseArray(raw) else { return [] }
        var result: [FoldMark] = []
        for elem in arr {
            guard let o = elem as? [String: Any] else { continue }
            let startPage = (o["startPage"] as? NSNumber)?.intValue ?? 0
            let bbox = (o["blockBBox"] as? [NSNumber]).flatMap { $0.count == 4 ? $0.map { $0.doubleValue } : nil }
            let tBox = (o["typesetBox"] as? [NSNumber]).flatMap { $0.count == 4 ? $0.map { $0.doubleValue } : nil }

            var tText: [TypesetCharBox] = []
            if let ttArr = o["typesetText"] as? [[String: Any]] {
                for entry in ttArr {
                    if let charsArr = entry["chars"] as? [[String: Any]] {
                        for chObj in charsArr {
                            guard let cb = chObj["bbox"] as? [NSNumber], cb.count >= 4 else { continue }
                            let x0 = cb[0].doubleValue, y0 = cb[1].doubleValue
                            let x1 = cb[2].doubleValue, y1 = cb[3].doubleValue
                            let ch = (chObj["c"] as? String) ?? (chObj["ch"] as? String) ?? ""
                            tText.append(TypesetCharBox(ch: ch, x: x0, y: y0, w: max(0, x1 - x0), h: max(0, y1 - y0)))
                        }
                    } else {
                        let ch = (entry["c"] as? String) ?? (entry["ch"] as? String) ?? ""
                        tText.append(TypesetCharBox(
                            ch: ch,
                            x: (entry["x"] as? NSNumber)?.doubleValue ?? 0,
                            y: (entry["y"] as? NSNumber)?.doubleValue ?? 0,
                            w: (entry["w"] as? NSNumber)?.doubleValue ?? 0,
                            h: (entry["h"] as? NSNumber)?.doubleValue ?? 0
                        ))
                    }
                }
            }

            var tMath: [TypesetMathItem] = []
            if let tmArr = o["typesetMath"] as? [[String: Any]] {
                for mObj in tmArr {
                    guard let box = (mObj["box"] as? [NSNumber])?.map({ $0.doubleValue }), box.count >= 4 else { continue }
                    tMath.append(TypesetMathItem(box: Array(box.prefix(4)), tex: (mObj["tex"] as? String) ?? ""))
                }
            }

            let typesetPdf = (o["typesetPdf"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            result.append(FoldMark(
                startPage: startPage,
                startY: (o["startY"] as? NSNumber)?.doubleValue ?? 0,
                endPage: (o["endPage"] as? NSNumber)?.intValue ?? startPage,
                endY: (o["endY"] as? NSNumber)?.doubleValue ?? 0,
                collapsed: (o["collapsed"] as? Bool) ?? false,
                blank: (o["blank"] as? Bool) ?? false,
                gapHeight: (o["gapHeight"] as? NSNumber)?.doubleValue ?? 0,
                text: (o["text"] as? String) ?? "",
                boxX: (o["boxX"] as? NSNumber)?.doubleValue,
                boxW: (o["boxW"] as? NSNumber)?.doubleValue,
                fontSize: (o["fontSize"] as? NSNumber)?.doubleValue,
                blockBBox: bbox,
                typesetPdf: typesetPdf,
                typesetPage: (o["typesetPage"] as? NSNumber)?.intValue,
                typesetBox: tBox,
                typesetText: tText,
                typesetMath: tMath,
                rawJson: MudJSON.encodeObject(o)
            ))
        }
        return result
    }

    public static func encodeFolds(_ folds: [FoldMark]) -> String {
        var arr: [[String: Any]] = []
        for f in folds {
            var obj = MudJSON.parseDict(f.rawJson) ?? [:]
            obj["startPage"] = f.startPage
            obj["startY"] = f.startY
            obj["endPage"] = f.endPage
            obj["endY"] = f.endY
            obj["collapsed"] = f.collapsed
            if f.blank { obj["blank"] = true } else { obj.removeValue(forKey: "blank") }
            if f.gapHeight > 0 { obj["gapHeight"] = f.gapHeight } else { obj.removeValue(forKey: "gapHeight") }
            if !f.text.isEmpty { obj["text"] = f.text } else { obj.removeValue(forKey: "text") }
            if let bx = f.boxX { obj["boxX"] = bx }
            if let bw = f.boxW { obj["boxW"] = bw }
            if let fs = f.fontSize { obj["fontSize"] = fs }
            if let bbox = f.blockBBox, bbox.count == 4 { obj["blockBBox"] = bbox }
            if let tp = f.typesetPdf {
                obj["typesetPdf"] = tp
                if let tpage = f.typesetPage { obj["typesetPage"] = tpage }
                if let tb = f.typesetBox, tb.count == 4 { obj["typesetBox"] = tb }
            } else {
                obj.removeValue(forKey: "typesetPdf")
                obj.removeValue(forKey: "typesetPage")
                obj.removeValue(forKey: "typesetBox")
            }
            if obj["typesetText"] == nil && !f.typesetText.isEmpty {
                obj["typesetText"] = f.typesetText.map {
                    ["c": $0.ch, "x": $0.x, "y": $0.y, "w": $0.w, "h": $0.h] as [String: Any]
                }
            }
            if obj["typesetMath"] == nil && !f.typesetMath.isEmpty {
                obj["typesetMath"] = f.typesetMath.map {
                    ["box": $0.box, "tex": $0.tex] as [String: Any]
                }
            }
            arr.append(obj)
        }
        return MudJSON.encodeArray(arr)
    }

    public static func parseOutlineNodes(_ raw: String?) -> [OutlineNode] {
        guard let arr = MudJSON.parseArray(raw) else { return [] }
        return parseOutlineArray(arr)
    }

    private static func parseOutlineArray(_ arr: [Any]) -> [OutlineNode] {
        var list: [OutlineNode] = []
        for elem in arr {
            guard let o = elem as? [String: Any] else { continue }
            let childrenArr = (o["down"] as? [Any]) ?? (o["children"] as? [Any])
            let uri = (o["uri"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var node = OutlineNode(
                title: (o["title"] as? String) ?? "未命名",
                page: max(0, (o["page"] as? NSNumber)?.intValue ?? 0),
                y: (o["y"] as? NSNumber)?.doubleValue,
                uri: uri,
                open: (o["open"] as? Bool) ?? false,
                children: childrenArr.map(parseOutlineArray) ?? []
            )
            let extra = o.filter { !["title", "page", "y", "uri", "open", "down", "children"].contains($0.key) }
            if !extra.isEmpty { node.extraJSON = MudJSON.encodeObject(extra) }
            list.append(node)
        }
        return list
    }

    public static func encodeOutlineNodes(_ nodes: [OutlineNode]) -> String {
        MudJSON.encodeArray(encodeOutlineArray(nodes))
    }

    private static func encodeOutlineArray(_ nodes: [OutlineNode]) -> [[String: Any]] {
        nodes.map { n in
            var obj = MudJSON.parseDict(n.extraJSON) ?? [:]
            obj["title"] = n.title
            obj["page"] = n.page
            obj["open"] = n.open
            if let y = n.y { obj["y"] = y }
            if let uri = n.uri { obj["uri"] = uri }
            if !n.children.isEmpty {
                obj["down"] = encodeOutlineArray(n.children)
            }
            return obj
        }
    }

    public static func parseLayoutBlocks(_ rawJson: String?) -> [LayoutBlock] {
        guard let rawJson else { return [] }
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        let blocksArr: [Any]
        if trimmed.hasPrefix("[") {
            blocksArr = MudJSON.parseArray(trimmed) ?? []
        } else if trimmed.hasPrefix("{") {
            blocksArr = (MudJSON.parseDict(trimmed)?["blocks"] as? [Any]) ?? []
        } else {
            return []
        }

        func parseRect(_ raw: Any?) -> RectPt? {
            guard let a = raw as? [NSNumber], a.count >= 4 else { return nil }
            let x0 = a[0].doubleValue, y0 = a[1].doubleValue
            let x1 = a[2].doubleValue, y1 = a[3].doubleValue
            guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite else { return nil }
            let lx = min(x0, x1), ty = min(y0, y1)
            let rx = max(x0, x1), by = max(y0, y1)
            return RectPt(x: lx, y: ty, w: max(1, rx - lx), h: max(1, by - ty))
        }

        var result: [LayoutBlock] = []
        for (bi, elem) in blocksArr.enumerated() {
            guard let b = elem as? [String: Any] else { continue }
            let cat = [b["type"], b["category"], b["label"], b["kind"]]
                .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })?.lowercased() ?? "text"
            var lineRects: [RectPt] = []
            var lineTexts: [String] = []
            if let bLines = b["lines"] as? [[String: Any]] {
                for lo in bLines {
                    if let r = parseRect(lo["bbox"]) { lineRects.append(r) }
                    let st = (lo["selectionText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let tx = (lo["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let picked = st.isEmpty ? tx : st
                    if !picked.isEmpty { lineTexts.append(picked) }
                }
            }
            let blockRect: RectPt
            if let r = parseRect(b["bbox"]) {
                blockRect = r
            } else if !lineRects.isEmpty {
                let x0 = lineRects.map { $0.x }.min() ?? 0
                let y0 = lineRects.map { $0.y }.min() ?? 0
                let x1 = lineRects.map { $0.right }.max() ?? 1
                let y1 = lineRects.map { $0.bottom }.max() ?? 1
                blockRect = RectPt(x: x0, y: y0, w: max(1, x1 - x0), h: max(1, y1 - y0))
            } else {
                continue
            }
            let blockText = lineTexts.isEmpty
                ? ((b["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                : lineTexts.joined(separator: "\n")
            result.append(LayoutBlock(index: bi, category: cat, bbox: blockRect, text: blockText, lineBboxes: lineRects))
        }
        return result
    }

    public static func parseOcrLayoutToPageText(pageIndex: Int, rawJson: String?) -> PageTextModel? {
        let blocks = parseLayoutBlocks(rawJson)
        guard !blocks.isEmpty else { return nil }
        var chars: [PageCharBox] = []
        var lines: [PageTextLine] = []
        var lineIdx = 0

        for block in blocks {
            let splitLines = block.text.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard !splitLines.isEmpty else { continue }
            let lineH = max(4.0, block.bbox.h / Double(splitLines.count))
            for (li, lt) in splitLines.enumerated() {
                let r: RectPt = li < block.lineBboxes.count
                    ? block.lineBboxes[li]
                    : RectPt(x: block.bbox.x, y: block.bbox.y + Double(li) * lineH, w: block.bbox.w, h: lineH)
                let startChar = chars.count
                let charList = Array(lt)
                let weights: [Double] = charList.map { ch in
                    if ch.isWhitespace { return 0.45 }
                    if ch.isASCII { return 0.58 }
                    return 1.0
                }
                let sumW = max(0.01, weights.reduce(0, +))
                var curX = r.x
                for (ci, ch) in charList.enumerated() {
                    let cw = r.w * (weights[ci] / sumW)
                    let nx = min(r.right, curX + cw)
                    chars.append(PageCharBox(
                        char: ch,
                        quad: QuadPt.fromRect(x0: curX, y0: r.y, x1: max(nx, curX + 0.5), y1: max(r.bottom, r.y + 1)),
                        lineIndex: lineIdx,
                        charIndexInPage: chars.count
                    ))
                    curX = nx
                }
                lines.append(PageTextLine(
                    lineIndex: lineIdx,
                    text: lt,
                    bbox: r,
                    startCharIndex: startChar,
                    endCharIndex: chars.count
                ))
                lineIdx += 1
            }
        }
        return chars.isEmpty ? nil : PageTextModel(pageIndex: pageIndex, chars: chars, lines: lines)
    }

    public static func extractOcrSearchSnippet(rawJson: String?, query: String) -> String? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawJson, !needle.isEmpty else { return nil }
        let blocks = parseLayoutBlocks(rawJson)
        let plain: String
        if !blocks.isEmpty {
            plain = blocks.map { $0.text }.filter { !$0.isEmpty }.joined(separator: "\n")
        } else {
            plain = (MudJSON.parseDict(rawJson)?["text"] as? String) ?? ""
        }
        guard !plain.isEmpty,
              let range = plain.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return nil
        }
        let start = plain.index(range.lowerBound, offsetBy: -24, limitedBy: plain.startIndex) ?? plain.startIndex
        let end = plain.index(range.upperBound, offsetBy: 40, limitedBy: plain.endIndex) ?? plain.endIndex
        let rawSlice = String(plain[start..<end])
        return rawSlice.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
