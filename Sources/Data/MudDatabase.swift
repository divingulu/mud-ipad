import Foundation

/// 原生 SQLite 数据库管理器：100% 兼容 mud 桌面端/服务端与 Android 原生版全部 33 张业务表。
public final class MudDatabase {
    public let conn: SQLiteConnection
    public var dbURL: URL { conn.url }

    public init(dbURL: URL) throws {
        self.conn = try SQLiteConnection(url: dbURL)
        try Self.ensureSchema(conn)
    }

    public func reopenAndEnsureSchema() throws {
        try conn.open()
        try Self.ensureSchema(conn)
    }

    public func close() {
        conn.close()
    }

    public func checkpointTruncate() {
        conn.checkpointTruncate()
    }

    public static let tableNames: [String] = [
        "last_file", "annots", "layouts", "settings", "annots_state",
        "session", "page_sizes", "annot_colors", "outline_images", "doc_thumbs",
        "doc_sources", "doc_open_ranges", "folds", "typeset_annots",
        "chat_threads", "chat_messages", "chat_anchors",
        "notes", "note_links", "note_images",
        "library_imports", "translation_layouts", "doc_tags", "board_cards", "outline_sets",
        "concept_definitions", "concept_relations", "concept_layouts", "concept_positions",
        "concept_aliases", "concept_chapter_offsets", "concept_collapsed_chapters",
        "concept_force_pins", "concept_importance",
    ]

    public static func ensureSchema(_ conn: SQLiteConnection) throws {
        let statements: [String] = [
            """
            CREATE TABLE IF NOT EXISTS last_file (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                name TEXT NOT NULL,
                data BLOB NOT NULL,
                updated_at INTEGER NOT NULL,
                sha256 TEXT
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS annots (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                sha256 TEXT NOT NULL,
                page_index INTEGER NOT NULL,
                type TEXT NOT NULL,
                quads TEXT NOT NULL,
                color TEXT,
                contents TEXT,
                created_at INTEGER NOT NULL,
                opacity REAL,
                color_id INTEGER,
                square_style TEXT
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS layouts (
                sha256 TEXT NOT NULL,
                page_index INTEGER NOT NULL,
                data TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (sha256, page_index)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS annots_state (
                sha256 TEXT PRIMARY KEY,
                extracted_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS session (
                sha256 TEXT PRIMARY KEY,
                data TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS page_sizes (
                sha256 TEXT PRIMARY KEY,
                data TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS annot_colors (
                id INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                rgb TEXT NOT NULL,
                opacity REAL NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS outline_images (
                id TEXT PRIMARY KEY,
                sha256 TEXT NOT NULL,
                page_index INTEGER NOT NULL,
                x REAL NOT NULL,
                y REAL NOT NULL,
                w REAL NOT NULL,
                h REAL NOT NULL,
                data BLOB NOT NULL,
                created_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS doc_thumbs (
                sha256 TEXT PRIMARY KEY,
                data BLOB NOT NULL,
                width INTEGER NOT NULL,
                height INTEGER NOT NULL,
                created_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS doc_sources (
                src TEXT PRIMARY KEY,
                sha256 TEXT NOT NULL,
                size INTEGER NOT NULL,
                mtime_ms INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS doc_open_ranges (
                sha256 TEXT NOT NULL,
                variant TEXT NOT NULL DEFAULT 'opt',
                data TEXT NOT NULL,
                size INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (sha256, variant)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS folds (
                sha256 TEXT PRIMARY KEY,
                data TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS typeset_annots (
                sha256 TEXT PRIMARY KEY,
                data TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS chat_threads (
                id TEXT PRIMARY KEY,
                sha256 TEXT NOT NULL,
                title TEXT NOT NULL DEFAULT '',
                anchor_json TEXT NOT NULL DEFAULT '{}',
                page_index INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS chat_messages (
                id TEXT PRIMARY KEY,
                thread_id TEXT NOT NULL,
                role TEXT NOT NULL,
                parts_json TEXT NOT NULL,
                seq INTEGER NOT NULL,
                created_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS chat_anchors (
                id TEXT PRIMARY KEY,
                thread_id TEXT NOT NULL,
                message_id TEXT,
                sha256 TEXT NOT NULL,
                page_index INTEGER NOT NULL,
                rects_json TEXT NOT NULL DEFAULT '[]',
                quote TEXT NOT NULL DEFAULT '',
                label TEXT NOT NULL DEFAULT '',
                kind TEXT NOT NULL DEFAULT 'text',
                seq INTEGER NOT NULL DEFAULT 1,
                created_at INTEGER NOT NULL,
                image_id TEXT
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS notes (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL DEFAULT '',
                content_md TEXT NOT NULL DEFAULT '',
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS note_links (
                id TEXT PRIMARY KEY,
                note_id TEXT NOT NULL,
                sha256 TEXT NOT NULL,
                page_index INTEGER NOT NULL DEFAULT 0,
                y REAL,
                text TEXT NOT NULL DEFAULT '',
                seq INTEGER NOT NULL DEFAULT 1,
                created_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS note_images (
                id TEXT PRIMARY KEY,
                sha256 TEXT,
                mime TEXT NOT NULL DEFAULT 'image/png',
                w INTEGER NOT NULL DEFAULT 0,
                h INTEGER NOT NULL DEFAULT 0,
                data BLOB NOT NULL,
                created_at INTEGER NOT NULL,
                src_url TEXT
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS library_imports (
                src TEXT PRIMARY KEY,
                imported_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS translation_layouts (
                sha256 TEXT PRIMARY KEY,
                data TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS doc_tags (
                sha256 TEXT NOT NULL,
                tag TEXT NOT NULL,
                PRIMARY KEY (sha256, tag)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS board_cards (
                thread_id TEXT PRIMARY KEY,
                x REAL NOT NULL,
                y REAL NOT NULL,
                created_at INTEGER NOT NULL,
                w REAL,
                h REAL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS outline_sets (
                sha256 TEXT NOT NULL,
                id TEXT NOT NULL,
                name TEXT NOT NULL,
                data TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY (sha256, id)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_definitions (
                sha256 TEXT NOT NULL,
                name TEXT NOT NULL,
                page INTEGER NOT NULL,
                rects TEXT NOT NULL,
                quote TEXT NOT NULL,
                mention INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (sha256, name, page, rects)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_relations (
                sha256 TEXT NOT NULL,
                source TEXT NOT NULL,
                target TEXT NOT NULL,
                label TEXT NOT NULL,
                reason TEXT NOT NULL,
                PRIMARY KEY (sha256, source, target, label)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_layouts (
                sha256 TEXT PRIMARY KEY NOT NULL,
                mode TEXT NOT NULL CHECK (mode IN ('chapters', 'network', 'free')),
                viewport TEXT,
                network_force INTEGER NOT NULL DEFAULT 0
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_positions (
                sha256 TEXT NOT NULL,
                name TEXT NOT NULL,
                x REAL NOT NULL,
                y REAL NOT NULL,
                PRIMARY KEY (sha256, name)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_aliases (
                sha256 TEXT NOT NULL,
                alias TEXT NOT NULL,
                name TEXT NOT NULL,
                PRIMARY KEY (sha256, alias),
                CHECK (alias <> name)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_chapter_offsets (
                sha256 TEXT NOT NULL,
                title TEXT NOT NULL,
                x REAL NOT NULL,
                y REAL NOT NULL,
                PRIMARY KEY (sha256, title)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_collapsed_chapters (
                sha256 TEXT NOT NULL,
                title TEXT NOT NULL,
                PRIMARY KEY (sha256, title)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_force_pins (
                sha256 TEXT NOT NULL,
                name TEXT NOT NULL,
                x REAL NOT NULL,
                y REAL NOT NULL,
                PRIMARY KEY (sha256, name)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS concept_importance (
                sha256 TEXT NOT NULL,
                name TEXT NOT NULL,
                level INTEGER NOT NULL CHECK (level IN (1, 2, 3)),
                PRIMARY KEY (sha256, name)
            )
            """,
            "CREATE INDEX IF NOT EXISTS idx_annots_sha ON annots(sha256)",
            "CREATE INDEX IF NOT EXISTS outline_images_sha ON outline_images(sha256)",
            "CREATE INDEX IF NOT EXISTS idx_chat_threads_doc ON chat_threads(sha256, deleted, updated_at DESC)",
            "CREATE INDEX IF NOT EXISTS idx_chat_messages_thread ON chat_messages(thread_id, seq)",
            "CREATE INDEX IF NOT EXISTS idx_chat_anchors_doc ON chat_anchors(sha256, page_index)",
            "CREATE INDEX IF NOT EXISTS idx_chat_anchors_thr ON chat_anchors(thread_id, seq)",
            "CREATE INDEX IF NOT EXISTS idx_notes_updated ON notes(deleted, updated_at DESC)",
            "CREATE INDEX IF NOT EXISTS idx_note_links_doc ON note_links(sha256, page_index)",
            "CREATE INDEX IF NOT EXISTS idx_note_links_note ON note_links(note_id, seq)",
            "CREATE INDEX IF NOT EXISTS idx_note_images_src ON note_images(src_url)",
            "CREATE INDEX IF NOT EXISTS outline_sets_sha ON outline_sets(sha256, created_at)",
            "CREATE INDEX IF NOT EXISTS idx_concept_aliases_name ON concept_aliases(sha256, name)",
        ]

        try conn.transaction {
            for sql in statements {
                try conn.execute(sql)
            }
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let defaults: [(Int64, String, String, Double)] = [
                (1, "黄", "[1,0.922,0.349]", 0.63),
                (2, "红", "[0.94,0.26,0.21]", 0.45),
                (3, "绿", "[0.3,0.69,0.31]", 0.40),
            ]
            for (id, name, rgb, opacity) in defaults {
                try conn.execute(
                    "INSERT OR IGNORE INTO annot_colors(id, name, rgb, opacity, updated_at) VALUES(?, ?, ?, ?, ?)",
                    params: [.int(id), .text(name), .text(rgb), .double(opacity), .int(now)]
                )
            }
        }
    }
}
