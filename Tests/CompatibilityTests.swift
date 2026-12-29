import Foundation
import XCTest
@testable import Mud

final class CompatibilityTests: XCTestCase {
    func testNoteAndImageIDsMatchDesktopRoutesAndStoredKeys() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try MudDatabase(dbURL: directory.appendingPathComponent("test.db"))
        defer { db.close() }
        let repo = WorkspaceRepo(db: db)
        let bytes = Data([1, 2, 3])
        let imageID = repo.saveNoteImage(sha256: nil, width: 1, height: 1, data: bytes)
        let body = "![](/api/db/note-images/\(imageID).png)"
        let note = repo.createNote(contentMd: body)

        // 桌面端先按小写 UUID 匹配路由，再以原字符串精确查库。
        for id in [note.id, imageID] {
            XCTAssertNotNil(UUID(uuidString: id))
            XCTAssertEqual(id, id.lowercased())
        }
        XCTAssertEqual(repo.listNotes().first { $0.id == note.id }?.contentMd, body)
        XCTAssertEqual(repo.loadNoteImage(id: imageID)?.data, bytes)
    }

    func testThreeAxisThemeWCAGContrastAndPalettes() {
        let paperLight = MudTheme.resolve(colorMode: "light", uiPalette: "paper", themeColor: "geekblue", systemIsDark: false)
        XCTAssertFalse(paperLight.isDark)
        XCTAssertTrue(paperLight.isPaper)
        XCTAssertEqual(paperLight.bgRGB, MudThemeRGB(hex: 0xF5F0E6))
        XCTAssertEqual(paperLight.surfaceRGB, MudThemeRGB(hex: 0xFFFCF5))

        let paperDark = MudTheme.resolve(colorMode: "auto", uiPalette: "paper", themeColor: "geekblue", systemIsDark: true)
        XCTAssertTrue(paperDark.isDark)
        XCTAssertTrue(paperDark.isPaper)
        XCTAssertNil(paperDark.colorScheme)
        XCTAssertEqual(paperDark.bgRGB, MudThemeRGB(hex: 0x1C1B19))
        XCTAssertEqual(paperDark.surfaceRGB, MudThemeRGB(hex: 0x262522))

        // 亮黄/青柠/金色在亮色及纸质模式下 accentText 对比度须满足 WCAG AA (>= 4.5:1)
        for palette in ["default", "paper"] {
            for bright in ["yellow", "lime", "gold"] {
                let t = MudTheme.resolve(colorMode: "light", uiPalette: palette, themeColor: bright, systemIsDark: false)
                let crSurface = MudTheme.contrastRatio(t.accentTextRGB, t.surfaceRGB)
                let crBg = MudTheme.contrastRatio(t.accentTextRGB, t.bgRGB)
                XCTAssertGreaterThanOrEqual(crSurface, 4.5, "\(palette)/\(bright) surface contrast \(crSurface)")
                XCTAssertGreaterThanOrEqual(crBg, 4.5, "\(palette)/\(bright) bg contrast \(crBg)")
                XCTAssertEqual(t.onAccentRGB, MudThemeRGB(hex: 0x111827))
            }
            for vivid in ["geekblue", "blue", "purple", "red"] {
                let t = MudTheme.resolve(colorMode: "light", uiPalette: palette, themeColor: vivid, systemIsDark: false)
                XCTAssertEqual(t.accentTextRGB, t.accentRGB)
                XCTAssertEqual(t.onAccentRGB, MudThemeRGB(hex: 0xFFFFFF))
            }
        }
    }

    func testSettingsCrossPlatformKeysAndCompatMigrations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try MudDatabase(dbURL: directory.appendingPathComponent("settings.db"))
        defer { db.close() }
        let workspace = WorkspaceRepo(db: db)

        // 1. 旧 colorMode="paper" 自动映射为 light + paper；旧 layoutBoxesVisible 回退读取
        let legacy = WorkspaceRepo.parseAppSettings([
            "mud.colorMode": "paper",
            "mud.layoutBoxesVisible": "1",
            "mud.marqueeOpacity": "0.25",
            "mud.pageGap": "140",
            "mud.appBrightness": "65",
        ])
        XCTAssertEqual(legacy.colorMode, "light")
        XCTAssertEqual(legacy.uiPalette, "paper")
        XCTAssertTrue(legacy.layoutBoxesVisible)
        XCTAssertEqual(legacy.marqueeAlpha, 25)
        XCTAssertEqual(legacy.pageGapPt, 140)
        XCTAssertEqual(legacy.pdfBrightness, 0.65, accuracy: 0.001)
        XCTAssertTrue(legacy.foldLinesVisible)

        // 2. 完整写入再读回验证
        var s = AppSettings()
        s.colorMode = "auto"
        s.uiPalette = "paper"
        s.themeColor = "cyan"
        s.pdfBrightness = 0.72
        s.pageGapPt = 120
        s.layoutBoxesVisible = true
        s.mineruLines = false
        s.charBoxes = true
        s.craftBoxes = true
        s.selLayoutColor = true
        s.marqueeLayoutColor = true
        s.outlineButton = false
        s.marqueeAlpha = 35
        s.referenceJumpMarginX = 12
        s.referenceJumpMarginY = 34
        s.toastKinds["fold"] = true
        s.toastKinds["general"] = false
        s.translateMode = "text"
        s.translateBlockTypes = ["text", "title", "abstract"]
        s.recognizePrompt = "custom ocr"
        s.outlineModel = "gpt-4o-mini"
        s.titleModel = "deepseek-chat"
        s.conceptsModel = "claude-sonnet"
        s.recognizeModel = "gpt-4o"
        s.settingsTab = "translate"

        workspace.saveSettings(s)
        let rawMap = workspace.loadSettingsMap()
        XCTAssertEqual(rawMap["mud.mineru.boxes"], "1")
        XCTAssertEqual(rawMap["mud.appBrightness"], "72")
        XCTAssertEqual(rawMap["mud.pageGap"], "120")

        let reloaded = workspace.loadSettings()
        XCTAssertEqual(reloaded, s)
        XCTAssertTrue(reloaded.isToastEnabled("fold"))
        XCTAssertFalse(reloaded.isToastEnabled("general"))
        XCTAssertEqual(reloaded.effectiveModel(for: reloaded.outlineModel), "gpt-4o-mini")
        XCTAssertEqual(reloaded.effectiveModel(for: ""), reloaded.chatModel)
    }

    func testSessionPageOffsetDefaultAnnotColorsAndDictState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try MudDatabase(dbURL: directory.appendingPathComponent("compat.db"))
        defer { db.close() }
        let reader = ReaderRepo(db: db)
        let workspace = WorkspaceRepo(db: db)

        // 默认 annot_colors 透明度为 0.45 / 0.40 / 0.40
        let colors = reader.loadAnnotColors()
        XCTAssertEqual(colors.count, 3)
        XCTAssertEqual(colors[0].opacity, 0.45, accuracy: 0.001)
        XCTAssertEqual(colors[1].opacity, 0.40, accuracy: 0.001)
        XCTAssertEqual(colors[2].opacity, 0.40, accuracy: 0.001)

        // session.pageOffset 放宽至 -16...16
        let session = ReaderSession(sha256: "abc", src: "test.pdf", title: "Test", page: 2, pageOffset: -3.5)
        reader.saveSession(session)
        let loadedSession = reader.loadSession(sha256: "abc", fallbackSrc: "test.pdf", fallbackTitle: "Test")
        XCTAssertEqual(loadedSession.pageOffset, -3.5, accuracy: 0.001)

        // mud.dictState 读写对齐 GPUI schema
        let dictState = DictState(
            fontDelta: 1.5,
            mode: "fulltext",
            scope: "mdx",
            current: "tensor",
            history: ["vector", "tensor"],
            position: 1
        )
        workspace.saveDictState(dictState)
        let loadedDict = workspace.loadDictState()
        XCTAssertEqual(loadedDict, dictState)
    }

    func testToolbarLayoutFourGroupsPersistence() {
        var config = ToolbarLayoutConfig()
        XCTAssertFalse(config.isCustomized(group: .main))
        config.moveUp(key: "dictionary", in: .main)
        config.toggleHidden(key: "board", in: .main)
        config.toggleHidden(key: "explain", in: .chatSelection)

        let json = config.encodeJSON()
        let decoded = ToolbarLayoutConfig.decodeJSON(json)
        XCTAssertEqual(decoded.items(for: .main).first?.id, "dictionary")
        XCTAssertFalse(decoded.isHidden("board", in: .main))
        XCTAssertTrue(decoded.isHidden("explain", in: .chatSelection))

        var resetCopy = decoded
        resetCopy.reset(group: .main)
        XCTAssertFalse(resetCopy.isCustomized(group: .main))
        XCTAssertTrue(resetCopy.isHidden("board", in: .main))
    }
}
