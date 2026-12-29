import Foundation
import XCTest
@testable import Mud

final class MudCoreTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mud-core-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func hexString(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func assertRgbEqual(
        _ actual: [Double],
        _ expected: [Double],
        accuracy: Double = 1e-6,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: accuracy, file: file, line: line)
        }
    }

    // MARK: - 1. Database Schema & Default Annot Colors

    func testDatabaseCreatesAll33TablesAndDefaultColors() throws {
        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("data.db")
        let db = try MudDatabase(dbURL: dbURL)
        defer { db.close() }

        let tableRows = try db.conn.query(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"
        )
        let existingTables = Set(tableRows.map { $0.string(0) })

        XCTAssertGreaterThanOrEqual(MudDatabase.tableNames.count, 33)
        for tableName in MudDatabase.tableNames {
            XCTAssertTrue(existingTables.contains(tableName), "缺少预期数据表: \(tableName)")
        }

        let colorRows = try db.conn.query(
            "SELECT id, name, rgb, opacity FROM annot_colors ORDER BY id"
        )
        XCTAssertEqual(colorRows.count, 3)
        XCTAssertEqual(colorRows.map { $0.int(0) }, [1, 2, 3])
        XCTAssertEqual(colorRows.map { $0.string(1) }, ["黄", "红", "绿"])

        let repo = ReaderRepo(db: db)
        let presets = repo.loadAnnotColors()
        XCTAssertEqual(presets.count, 3)
        XCTAssertEqual(presets[0].name, "黄")
        assertRgbEqual(presets[0].rgb, [1.0, 0.922, 0.349])
        XCTAssertEqual(presets[0].opacity, 0.45, accuracy: 1e-6)

        XCTAssertEqual(presets[1].name, "红")
        assertRgbEqual(presets[1].rgb, [0.94, 0.26, 0.21])
        XCTAssertEqual(presets[1].opacity, 0.40, accuracy: 1e-6)

        XCTAssertEqual(presets[2].name, "绿")
        assertRgbEqual(presets[2].rgb, [0.3, 0.69, 0.31])
        XCTAssertEqual(presets[2].opacity, 0.40, accuracy: 1e-6)
    }

    // MARK: - 2. Session Lossless Merge

    func testSessionLosslessMergePreservesUnknownDesktopFields() throws {
        let existingRaw = #"""
        {
          "sha256": "abc123",
          "page": 2,
          "zoom": 1.0,
          "fit": "width",
          "desktopOnly": 42,
          "desktopNested": {"splitRatio": 0.62, "pinned": true},
          "source": {
            "type": "local",
            "url": "/samples/old.pdf",
            "title": "Old Title",
            "extra": "keep"
          },
          "sidebar": {
            "outline": 10,
            "thumbs": 20,
            "annots": 30,
            "desktopTab": "concepts"
          }
        }
        """#

        let updatedSession = ReaderSession(
            sha256: "abc123",
            src: "/samples/book.pdf",
            title: "New Title",
            page: 15,
            pageOffset: 0.35,
            scrollX: 0.12,
            zoom: 1.75,
            fit: "custom",
            zoomLocked: true,
            crop: CropInsets(left: 12, top: 18, right: 12, bottom: 20),
            sidebarOutlineScroll: 120,
            sidebarThumbsScroll: 240,
            sidebarAnnotsScroll: 360,
            outlineSetId: "custom-outline-1"
        )

        let merged = ReaderRepo.mergeSessionJson(existingRaw: existingRaw, session: updatedSession)
        let obj = try XCTUnwrap(MudJSON.parseDict(merged))

        XCTAssertEqual((obj["page"] as? NSNumber)?.intValue, 15)
        XCTAssertEqual(try XCTUnwrap((obj["zoom"] as? NSNumber)?.doubleValue), 1.75, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap((obj["pageOffset"] as? NSNumber)?.doubleValue), 0.35, accuracy: 1e-6)
        XCTAssertEqual(obj["fit"] as? String, "custom")
        XCTAssertEqual((obj["zoomLocked"] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(obj["outlineSetId"] as? String, "custom-outline-1")

        // 验证桌面端未知顶层与嵌套字段完整保留
        XCTAssertEqual((obj["desktopOnly"] as? NSNumber)?.intValue, 42)
        let nested = try XCTUnwrap(obj["desktopNested"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap((nested["splitRatio"] as? NSNumber)?.doubleValue), 0.62, accuracy: 1e-6)
        XCTAssertEqual((nested["pinned"] as? NSNumber)?.boolValue, true)

        let sourceObj = try XCTUnwrap(obj["source"] as? [String: Any])
        XCTAssertEqual(sourceObj["type"] as? String, "local")
        XCTAssertEqual(sourceObj["url"] as? String, "/samples/book.pdf")
        XCTAssertEqual(sourceObj["title"] as? String, "New Title")
        XCTAssertEqual(sourceObj["extra"] as? String, "keep")

        let sidebarObj = try XCTUnwrap(obj["sidebar"] as? [String: Any])
        XCTAssertEqual((sidebarObj["outline"] as? NSNumber)?.intValue, 120)
        XCTAssertEqual((sidebarObj["thumbs"] as? NSNumber)?.intValue, 240)
        XCTAssertEqual((sidebarObj["annots"] as? NSNumber)?.intValue, 360)
        XCTAssertEqual(sidebarObj["desktopTab"] as? String, "concepts")

        // 验证回读为 ReaderSession 一致
        let reparsed = ReaderRepo.parseSession(
            raw: merged,
            sha256: "abc123",
            fallbackSrc: "",
            fallbackTitle: ""
        )
        XCTAssertEqual(reparsed.page, 15)
        XCTAssertEqual(reparsed.zoom, 1.75, accuracy: 1e-6)
        XCTAssertEqual(reparsed.crop, CropInsets(left: 12, top: 18, right: 12, bottom: 20))
        XCTAssertEqual(reparsed.outlineSetId, "custom-outline-1")
    }

    // MARK: - 3. Folds Lossless Round-Trip

    func testFoldsLosslessRoundTripPreservesUnknownFields() throws {
        let rawFolds = #"""
        [
          {
            "startPage": 0,
            "startY": 120.5,
            "endPage": 0,
            "endY": 120.5,
            "collapsed": false,
            "blank": true,
            "gapHeight": 72.0,
            "text": "译文段落示例",
            "boxX": 48.0,
            "boxW": 460.0,
            "fontSize": 10.5,
            "blockBBox": [48.0, 80.0, 508.0, 120.5],
            "blockKey": "p0-block-03",
            "desktopEngine": "typst-v2",
            "typesetPdf": "typeset-asset-001.pdf",
            "typesetPage": 0,
            "typesetBox": [0.0, 0.0, 460.0, 64.0],
            "typesetText": [
              {
                "lineIndex": 0,
                "bbox": [10.0, 12.0, 34.0, 26.0],
                "chars": [
                  {"c": "译", "bbox": [10.0, 12.0, 22.0, 26.0]},
                  {"c": "文", "bbox": [22.0, 12.0, 34.0, 26.0]}
                ]
              }
            ],
            "typesetMath": [
              {"box": [40.0, 12.0, 88.0, 26.0], "tex": "E=mc^2"}
            ]
          }
        ]
        """#

        var folds = ReaderRepo.parseFolds(rawFolds)
        XCTAssertEqual(folds.count, 1)

        let fold = folds[0]
        XCTAssertEqual(fold.startPage, 0)
        XCTAssertEqual(fold.startY, 120.5, accuracy: 1e-6)
        XCTAssertTrue(fold.blank)
        XCTAssertFalse(fold.collapsed)
        XCTAssertEqual(fold.gapHeight, 72.0, accuracy: 1e-6)
        XCTAssertEqual(fold.text, "译文段落示例")
        XCTAssertEqual(fold.typesetPdf, "typeset-asset-001.pdf")
        XCTAssertEqual(fold.typesetText.count, 2)
        XCTAssertEqual(fold.typesetText[0].ch, "译")
        XCTAssertEqual(fold.typesetText[0].w, 12.0, accuracy: 1e-6)
        XCTAssertEqual(fold.typesetText[0].h, 14.0, accuracy: 1e-6)
        XCTAssertEqual(fold.typesetMath.count, 1)
        XCTAssertEqual(fold.typesetMath[0].tex, "E=mc^2")

        // 修改局部字段后再编码，验证桌面端未知字段与 typesetText 行数组无损保留
        folds[0].gapHeight = 84.0
        let encoded = ReaderRepo.encodeFolds(folds)
        let encodedArr = try XCTUnwrap(MudJSON.parseArray(encoded))
        XCTAssertEqual(encodedArr.count, 1)

        let obj = try XCTUnwrap(encodedArr[0] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap((obj["gapHeight"] as? NSNumber)?.doubleValue), 84.0, accuracy: 1e-6)
        XCTAssertEqual(obj["blockKey"] as? String, "p0-block-03")
        XCTAssertEqual(obj["desktopEngine"] as? String, "typst-v2")
        XCTAssertEqual(obj["typesetPdf"] as? String, "typeset-asset-001.pdf")

        let lines = try XCTUnwrap(obj["typesetText"] as? [[String: Any]])
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual((lines[0]["lineIndex"] as? NSNumber)?.intValue, 0)
        let chars = try XCTUnwrap(lines[0]["chars"] as? [[String: Any]])
        XCTAssertEqual(chars.count, 2)
        XCTAssertEqual(chars[0]["c"] as? String, "译")
        XCTAssertEqual(chars[1]["c"] as? String, "文")

        let mathItems = try XCTUnwrap(obj["typesetMath"] as? [[String: Any]])
        XCTAssertEqual(mathItems.count, 1)
        XCTAssertEqual(mathItems[0]["tex"] as? String, "E=mc^2")
    }

    // MARK: - 4. Chat Parts Lossless Round-Trip

    func testChatPartsLosslessRoundTripPreservesUnknownToolPart() throws {
        let rawParts = #"""
        [
          {"type": "reasoning", "text": "先检索上下文", "meta": {"step": 1}},
          {
            "type": "tool_call",
            "id": "call_42",
            "name": "read_page_blocks",
            "arguments": {"page": 5, "query": "entropy"}
          },
          {
            "type": "tool_result",
            "tool_call_id": "call_42",
            "ok": true,
            "items": ["block-1", "block-2"]
          },
          {"type": "text", "text": "根据第 6 页定义，结果成立。"}
        ]
        """#

        let parsed = WorkspaceRepo.parseChatParts(rawParts)
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(parsed[0].type, "reasoning")
        XCTAssertEqual(parsed[0].text, "先检索上下文")
        XCTAssertEqual(parsed[1].type, "tool_call")
        XCTAssertEqual(parsed[2].type, "tool_result")
        XCTAssertEqual(parsed[3].type, "text")
        XCTAssertEqual(parsed[3].text, "根据第 6 页定义，结果成立。")

        let encoded = WorkspaceRepo.encodeChatParts(parsed)
        let arr = try XCTUnwrap(MudJSON.parseArray(encoded))
        XCTAssertEqual(arr.count, 4)

        let reasoningObj = try XCTUnwrap(arr[0] as? [String: Any])
        let reasoningMeta = try XCTUnwrap(reasoningObj["meta"] as? [String: Any])
        XCTAssertEqual((reasoningMeta["step"] as? NSNumber)?.intValue, 1)

        let toolCallObj = try XCTUnwrap(arr[1] as? [String: Any])
        XCTAssertEqual(toolCallObj["type"] as? String, "tool_call")
        XCTAssertEqual(toolCallObj["id"] as? String, "call_42")
        XCTAssertEqual(toolCallObj["name"] as? String, "read_page_blocks")
        let toolArgs = try XCTUnwrap(toolCallObj["arguments"] as? [String: Any])
        XCTAssertEqual((toolArgs["page"] as? NSNumber)?.intValue, 5)
        XCTAssertEqual(toolArgs["query"] as? String, "entropy")

        let toolResultObj = try XCTUnwrap(arr[2] as? [String: Any])
        XCTAssertEqual(toolResultObj["type"] as? String, "tool_result")
        XCTAssertEqual(toolResultObj["tool_call_id"] as? String, "call_42")
        XCTAssertEqual((toolResultObj["ok"] as? NSNumber)?.boolValue, true)
        XCTAssertEqual(toolResultObj["items"] as? [String], ["block-1", "block-2"])

        let textObj = try XCTUnwrap(arr[3] as? [String: Any])
        XCTAssertEqual(textObj["type"] as? String, "text")
        XCTAssertEqual(textObj["text"] as? String, "根据第 6 页定义，结果成立。")
    }

    // MARK: - 5. App Settings Codec Alignment

    func testAppSettingsCodecAlignment() {
        var original = AppSettings()
        original.colorMode = "light"
        original.uiPalette = "paper"
        original.pdfInverted = true
        original.pdfPaperTint = true
        original.imageInverted = true
        original.pdfBrightness = 0.85
        original.pageGapPt = 20
        original.referenceBarLeft = false
        original.referenceBarRight = true
        original.notesReadonly = true
        original.notesRefsVisible = false
        original.chatRefsVisible = false
        original.layoutBoxesVisible = true
        original.translateVisible = false
        original.foldLinesVisible = true
        original.translateFoldLinesVisible = true
        original.textSource = "mineru"
        original.protectFormulas = false
        original.apiBaseUrl = "https://api.example.com/v1"
        original.apiKey = "sk-test-\"quoted\"\\key"
        original.chatModel = "deepseek-reasoner"
        original.chatReasoning = "high"
        original.translateModel = "deepseek-chat"
        original.translateTargetLang = "English"
        original.translatePrompt = "Translate accurately.\nKeep formulas."
        original.chatSystemPrompt = "Be concise."
        original.chatExplainPrompt = "解释要点"
        original.notesTitlePrompt = "生成标题"
        original.defaultAnnotColorId = 2
        original.stylusOnlyInk = false
        original.inkWidthPt = 3.5
        original.chatAutoScroll = "follow"

        let encoded = WorkspaceRepo.encodeAppSettings(original)

        // 核对跨端关键键名与编码格式对齐
        XCTAssertEqual(encoded["mud.appBrightness"], "85")
        XCTAssertEqual(encoded["mud.pdfPaper"], "1")
        XCTAssertEqual(encoded["mud.inkWidth"], "3.50")
        XCTAssertEqual(encoded["translate.protectFormulas"], "0")
        XCTAssertTrue(encoded["deepseek.apiKey"]?.hasPrefix("\"") == true)
        XCTAssertTrue(encoded["deepseek.apiKey"]?.hasSuffix("\"") == true)

        let decoded = WorkspaceRepo.parseAppSettings(encoded)
        XCTAssertEqual(decoded, original)

        // 验证亮度百分比范围夹紧（50..100）与小数兼容
        let lowBrightness = WorkspaceRepo.parseAppSettings(["mud.appBrightness": "30"])
        XCTAssertEqual(lowBrightness.pdfBrightness, 0.5, accuracy: 1e-6)

        let highBrightness = WorkspaceRepo.parseAppSettings(["mud.appBrightness": "160"])
        XCTAssertEqual(highBrightness.pdfBrightness, 1.0, accuracy: 1e-6)

        let decimalBrightness = WorkspaceRepo.parseAppSettings(["mud.appBrightness": "0.85"])
        XCTAssertEqual(decimalBrightness.pdfBrightness, 0.85, accuracy: 1e-6)

        let encodedHigh = WorkspaceRepo.encodeAppSettings(highBrightness)
        XCTAssertEqual(encodedHigh["mud.appBrightness"], "100")
    }

    // MARK: - 6. InkGeometry Codec & Hit Test

    func testInkGeometryStrokeCodecAndHitTest() throws {
        let points = [
            InkPointPt(x: 10, y: 20, pressure: 0.4),
            InkPointPt(x: 60, y: 20, pressure: 0.8),
            InkPointPt(x: 110, y: 20, pressure: 0.6),
            InkPointPt(x: 110, y: 120, pressure: 0.9),
        ]
        let stroke = InkGeometry.buildStroke(points: points, size: 4.0)
        XCTAssertEqual(stroke.outline.count, points.count * 2)

        let encoded = InkGeometry.encodeContents(stroke)
        XCTAssertTrue(encoded.hasPrefix(InkGeometry.inkPrefix))

        let decoded = try XCTUnwrap(InkGeometry.decodeContents(encoded))
        XCTAssertEqual(decoded.id, stroke.id)
        XCTAssertEqual(decoded.size, stroke.size, accuracy: 1e-6)
        XCTAssertEqual(decoded.points.count, stroke.points.count)
        XCTAssertEqual(decoded.outline.count, stroke.outline.count)

        for (lhs, rhs) in zip(decoded.points, stroke.points) {
            XCTAssertEqual(lhs.x, rhs.x, accuracy: 1e-6)
            XCTAssertEqual(lhs.y, rhs.y, accuracy: 1e-6)
            XCTAssertEqual(lhs.pressure, rhs.pressure, accuracy: 1e-6)
        }
        for (lhs, rhs) in zip(decoded.outline, stroke.outline) {
            XCTAssertEqual(lhs.x, rhs.x, accuracy: 1e-6)
            XCTAssertEqual(lhs.y, rhs.y, accuracy: 1e-6)
        }

        XCTAssertNil(InkGeometry.decodeContents("plain-text-note"))

        // 命中测试：size = 4.0 -> halfSize = 2.0，radiusPt = 8.0 -> 有效阈值 10.0pt
        XCTAssertTrue(InkGeometry.hitsPoint(decoded, x: 55, y: 20, radiusPt: 8.0))
        XCTAssertTrue(InkGeometry.hitsPoint(decoded, x: 55, y: 29, radiusPt: 8.0))
        XCTAssertTrue(InkGeometry.hitsPoint(decoded, x: 116, y: 70, radiusPt: 8.0))
        XCTAssertTrue(InkGeometry.hitsPoint(decoded, x: 110, y: 129, radiusPt: 8.0))

        // 未命中测试：超过 10.0pt 阈值
        XCTAssertFalse(InkGeometry.hitsPoint(decoded, x: 55, y: 35, radiusPt: 8.0))
        XCTAssertFalse(InkGeometry.hitsPoint(decoded, x: -5, y: 20, radiusPt: 8.0))
        XCTAssertFalse(InkGeometry.hitsPoint(decoded, x: 50, y: 80, radiusPt: 8.0))

        // 单点笔迹同样支持编解码与碰撞检测
        let dot = InkGeometry.buildStroke(points: [InkPointPt(x: 200, y: 200, pressure: 0.7)], size: 3.0)
        XCTAssertEqual(dot.outline.count, 8)
        XCTAssertTrue(InkGeometry.hitsPoint(dot, x: 205, y: 200, radiusPt: 8.0))
        XCTAssertFalse(InkGeometry.hitsPoint(dot, x: 220, y: 200, radiusPt: 8.0))
    }

    // MARK: - 7. FoldFlowLayout Collapsed & Blank Gaps

    func testFoldFlowLayoutCollapsedAndBlankGaps() throws {
        let collapsedFold = FoldMark(
            startPage: 0,
            startY: 100,
            endPage: 0,
            endY: 300,
            collapsed: true
        )
        let blankTranslationFold = FoldMark(
            startPage: 0,
            startY: 500,
            endPage: 0,
            endY: 500,
            collapsed: false,
            blank: true,
            gapHeight: 60,
            text: "这是一段插空译文。"
        )

        let layout = FoldFlowLayout.buildPageFlow(
            pageIndex: 0,
            pdfWidth: 600,
            pdfHeight: 800,
            folds: [collapsedFold, blankTranslationFold],
            showTranslations: true
        )

        // [0..100](100) + collapsedBar(22) + [300..500](200) + blankGap(60) + [500..800](300) = 682
        let expectedHeight = 100.0 + FoldFlowLayout.collapsedBarPt + 200.0 + 60.0 + 300.0
        XCTAssertEqual(layout.flowHeight, expectedHeight, accuracy: 1e-6)
        XCTAssertEqual(layout.segments.count, 5)

        // pdfY -> flowY
        XCTAssertEqual(try XCTUnwrap(layout.pdfYToFlowY(50)), 50.0, accuracy: 1e-6)
        XCTAssertNil(layout.pdfYToFlowY(200), "折叠隐藏区间内的 pdfY 不应映射到流式坐标")
        XCTAssertEqual(try XCTUnwrap(layout.pdfYToFlowY(400)), 100.0 + FoldFlowLayout.collapsedBarPt + 100.0, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(layout.pdfYToFlowY(600)), 100.0 + FoldFlowLayout.collapsedBarPt + 200.0 + 60.0 + 100.0, accuracy: 1e-6)

        // flowY -> pdfY
        XCTAssertEqual(layout.flowYToPdfY(50), 50.0, accuracy: 1e-6)
        XCTAssertEqual(layout.flowYToPdfY(110), 300.0, accuracy: 1e-6)
        XCTAssertEqual(layout.flowYToPdfY(222), 400.0, accuracy: 1e-6)
        XCTAssertEqual(layout.flowYToPdfY(350), 500.0, accuracy: 1e-6)
        XCTAssertEqual(layout.flowYToPdfY(482), 600.0, accuracy: 1e-6)

        // 关闭译文显示时，插空译文段不占流式高度，仅保留收起折叠段
        let hiddenTransLayout = FoldFlowLayout.buildPageFlow(
            pageIndex: 0,
            pdfWidth: 600,
            pdfHeight: 800,
            folds: [collapsedFold, blankTranslationFold],
            showTranslations: false
        )
        XCTAssertEqual(hiddenTransLayout.flowHeight, 800.0 - 200.0 + FoldFlowLayout.collapsedBarPt, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(hiddenTransLayout.pdfYToFlowY(600)), 100.0 + FoldFlowLayout.collapsedBarPt + 300.0, accuracy: 1e-6)
    }

    // MARK: - 8. FormulaProtector Round-Trip

    func testFormulaProtectorRoundTrip() {
        let source = #"Let $a+b$ be real. Energy is $$E=mc^2$$ and \[\int_0^1 x\,dx\] with \(\alpha + \beta\)."#
        let protected = FormulaProtector.protect(source)

        XCTAssertEqual(protected.tokens, [
            #"$a+b$"#,
            #"$$E=mc^2$$"#,
            #"\[\int_0^1 x\,dx\]"#,
            #"\(\alpha + \beta\)"#,
        ])
        XCTAssertEqual(
            protected.masked,
            "Let {{M0}} be real. Energy is {{M1}} and {{M2}} with {{M3}}."
        )

        // 模拟翻译模型改写语序并在占位符内部插入多余空白
        let simulatedTranslated = "设 {{M0}} 为实数。质能方程为 {{ M1 }}，积分 {{M2}} 满足 {{ M3 }}。"
        let restored = FormulaProtector.restore(simulatedTranslated, tokens: protected.tokens)
        XCTAssertEqual(
            restored,
            #"设 $a+b$ 为实数。质能方程为 $$E=mc^2$$，积分 \[\int_0^1 x\,dx\] 满足 \(\alpha + \beta\)。"#
        )

        // 校验普通文本与带空格金额不被误识别为行内公式
        let plain = "Total price is $ 100 and $ 200."
        let plainProtected = FormulaProtector.protect(plain)
        XCTAssertTrue(plainProtected.tokens.isEmpty)
        XCTAssertEqual(plainProtected.masked, plain)
    }

    // MARK: - 9. LlmClient SSE Parsing

    func testLlmClientSseParsing() {
        let contentLine = #"data: {"choices":[{"delta":{"content":"你好，世界"}}]}"#
        XCTAssertEqual(
            LlmClient.parseSseLine(contentLine),
            StreamChunk(textDelta: "你好，世界", reasoningDelta: "")
        )

        let reasoningLine = #"data: {"choices":[{"delta":{"reasoning_content":"先推导前提"}}]}"#
        XCTAssertEqual(
            LlmClient.parseSseLine(reasoningLine),
            StreamChunk(textDelta: "", reasoningDelta: "先推导前提")
        )

        let combinedLine = #"data:{"choices":[{"delta":{"content":"结论","reasoning_content":"步骤"}}]}"#
        XCTAssertEqual(
            LlmClient.parseSseLine(combinedLine),
            StreamChunk(textDelta: "结论", reasoningDelta: "步骤")
        )

        // 忽略 [DONE]、空行、心跳注释、空 delta 与损坏 JSON
        XCTAssertNil(LlmClient.parseSseLine("data: [DONE]"))
        XCTAssertNil(LlmClient.parseSseLine(""))
        XCTAssertNil(LlmClient.parseSseLine("   \n"))
        XCTAssertNil(LlmClient.parseSseLine(": keep-alive"))
        XCTAssertNil(LlmClient.parseSseLine("event: ping"))
        XCTAssertNil(LlmClient.parseSseLine(#"data: {"choices":[{"delta":{}}]}"#))
        XCTAssertNil(LlmClient.parseSseLine("data: {invalid-json"))
    }

    // MARK: - 10. RIPEMD-128 & MdxReader Style Expansion / Sort Key

    func testRipemd128StandardVectorAndMdxStyleExpansion() {
        // 标准 RIPEMD-128 测试向量
        XCTAssertEqual(
            hexString(Ripemd128.digest([])),
            "cdf26213a150dc3ecb610f18f6b38b46"
        )
        XCTAssertEqual(
            hexString(Ripemd128.digest(Array("abc".utf8))),
            "c14a12199c66e4ba84636b0f69144c77"
        )

        // MdxReader.expandStyles：样式开闭标签自动衔接与未知标签保留
        let styles = "1\r\n<b>\r\n</b>\r\n2\r\n<i>\r\n</i>"
        let expanded = MdxReader.expandStyles("`1`Hello `2`world`99`!", stylesRaw: styles)
        XCTAssertEqual(expanded, "<b>Hello </b><i>world`99`!</i>")

        // MdxReader.sortKey：strip=false 仅小写，strip=true 去除空白与 ASCII 标点
        XCTAssertEqual(MdxReader.sortKey("Hello, World!", strip: false), "hello, world!")
        XCTAssertEqual(MdxReader.sortKey("Hello, World! (2nd-ed.)", strip: true), "helloworld2nded")
        XCTAssertEqual(MdxReader.sortKey("C++ / 中文-词条", strip: true), "c中文词条")
    }
}
