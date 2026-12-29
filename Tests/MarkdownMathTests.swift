import Foundation
import XCTest
@testable import Mud

final class MarkdownMathTests: XCTestCase {
    func testBlockParsingHeadingsListsDividersAndFences() {
        let md = """
        # 一级标题
        ###### 六级标题

        ---

        - [ ] 未完成任务
        - [x] 已完成任务
          - [X] 缩进任务

        1. 第一项
        2. 第二项
        10) 第十项

        - 无序一
          * 无序二

        ~~~swift
        let x = 1
        ~~~

        ```python
        print("hi")
        ```
        """

        let blocks = MarkdownParser.parseBlocks(md)
        XCTAssertEqual(blocks.count, 13)

        guard case .heading(_, 1, "一级标题") = blocks[0],
              case .heading(_, 6, "六级标题") = blocks[1],
              case .divider = blocks[2],
              case .taskItem(_, 0, 0, false, "未完成任务") = blocks[3],
              case .taskItem(_, 1, 0, true, "已完成任务") = blocks[4],
              case .taskItem(_, 2, 1, true, "缩进任务") = blocks[5],
              case .orderedItem(_, 0, "1", "第一项") = blocks[6],
              case .orderedItem(_, 0, "2", "第二项") = blocks[7],
              case .orderedItem(_, 0, "10", "第十项") = blocks[8],
              case .unorderedItem(_, 0, "无序一") = blocks[9],
              case .unorderedItem(_, 1, "无序二") = blocks[10] else {
            XCTFail("块级解析结构不符合预期: \(blocks)")
            return
        }

        // 核对最后两个围栏代码块
        let codeBlocks = blocks.compactMap { block -> (String, String)? in
            if case let .codeBlock(_, lang, body) = block { return (lang, body) }
            return nil
        }
        XCTAssertEqual(codeBlocks.count, 2)
        XCTAssertEqual(codeBlocks[0].0, "swift")
        XCTAssertEqual(codeBlocks[0].1, "let x = 1")
        XCTAssertEqual(codeBlocks[1].0, "python")
        XCTAssertEqual(codeBlocks[1].1, "print(\"hi\")")
    }

    func testMathAndSvgBlockParsing() {
        let md = """
        $$E = mc^2$$

        $$
        \\frac{a}{b}
        $$

        \\[ \\alpha + \\beta \\]

        ```latex
        \\sum_{i=1}^{n} x_i
        ```

        ```svg
        <svg viewBox="0 0 200 100"><circle cx="50" cy="50" r="40"/></svg>
        ```

        ```xml
        <svg width="100" height="100"><rect width="100" height="100"/></svg>
        ```

        ```svg
        <svg viewBox="0 0 100 100"><rect
        """

        let blocks = MarkdownParser.parseBlocks(md)
        XCTAssertEqual(blocks.count, 7)

        guard case .mathBlock(_, let m0) = blocks[0],
              case .mathBlock(_, let m1) = blocks[1],
              case .mathBlock(_, let m2) = blocks[2],
              case .mathBlock(_, let m3) = blocks[3],
              case .svgBlock(_, _, true) = blocks[4],
              case .svgBlock(_, _, true) = blocks[5],
              case .svgBlock(_, _, false) = blocks[6] else {
            XCTFail("数学/SVG 块级解析不符合预期: \(blocks)")
            return
        }

        XCTAssertEqual(m0, "E = mc^2")
        XCTAssertEqual(m1, "\\frac{a}{b}")
        XCTAssertTrue(m2.contains("\\alpha"))
        XCTAssertEqual(m3, "\\sum_{i=1}^{n} x_i")
    }

    func testGFMTableParsingAndAlignment() {
        let md = """
        | 左对齐 | 居中 | 右对齐 |
        | :--- | :---: | ---: |
        | **粗体** | $x^2$ | 100 |
        | A \\| B | C | D |
        """

        let blocks = MarkdownParser.parseBlocks(md)
        XCTAssertEqual(blocks.count, 1)
        guard case let .table(_, headers, aligns, rows) = blocks[0] else {
            XCTFail("未解析为 GFM 表格")
            return
        }
        XCTAssertEqual(headers, ["左对齐", "居中", "右对齐"])
        XCTAssertEqual(aligns, [.left, .center, .right])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0], ["**粗体**", "$x^2$", "100"])
        XCTAssertEqual(rows[1], ["A | B", "C", "D"])
    }

    func testLaTeXMathASTAndInlineUnicode() {
        // 符号表至少覆盖 100+ 数学符号
        XCTAssertGreaterThanOrEqual(LaTeXMathParser.symbolTable.count, 100)

        // 分式
        let fracNode = LaTeXMathParser.parse(#"\frac{a+b}{c}"#)
        guard case .frac(_, _, true, nil) = fracNode else {
            XCTFail("分式 AST 解析失败: \(fracNode)")
            return
        }
        XCTAssertEqual(LaTeXMathRenderer.formatInline(#"\frac{a}{b}"#), "a/b")

        // 根号
        let sqrtNode = LaTeXMathParser.parse(#"\sqrt[3]{x}"#)
        guard case .sqrt(let deg, _) = sqrtNode, deg != nil else {
            XCTFail("带次数根号 AST 解析失败: \(sqrtNode)")
            return
        }
        XCTAssertEqual(LaTeXMathRenderer.formatInline(#"\sqrt[3]{x}"#), "³√x")

        // 上下标与符号
        XCTAssertEqual(LaTeXMathRenderer.formatInline(#"x_i^2 + \alpha \leq \infty"#), "xᵢ² + α ≤ ∞")

        // 矩阵与 cases 环境
        let matNode = LaTeXMathParser.parse(#"\begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}"#)
        guard case let .grid(grid) = matNode else {
            XCTFail("矩阵 AST 解析失败: \(matNode)")
            return
        }
        XCTAssertEqual(grid.left, "(")
        XCTAssertEqual(grid.right, ")")
        XCTAssertEqual(grid.rows.count, 2)
        XCTAssertEqual(grid.rows[0].count, 2)

        // 黑板粗体
        XCTAssertEqual(LaTeXMathRenderer.formatInline(#"x \in \mathbb{R}"#), "x ∈ ℝ")
    }

    func testSvgHelperSecurityAndHeight() {
        let complete = #"<svg viewBox="0 0 400 200" onclick="alert(1)"><script>evil()</script><rect width="400" height="200"/></svg>"#
        XCTAssertTrue(MarkdownSvgHelper.looksLikeCompleteSvg(complete))
        XCTAssertFalse(MarkdownSvgHelper.looksLikeCompleteSvg("<svg viewBox='0 0 100 100'><rect"))

        let html = MarkdownSvgHelper.sanitizeAndWrapSvg(complete)
        XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertFalse(html.contains("onclick="))
        XCTAssertEqual(MarkdownSvgHelper.estimatedHeight(for: complete), 180)
    }

    func testInlineTokensPageRefsImageAndLinks() {
        let tokens = MarkdownParser.parseInline("含 **粗体**、*斜体*、~~删除~~、`code`、$a^2$ 与 [链接](/mud-note/n1)")
        XCTAssertTrue(tokens.contains(.bold("粗体")))
        XCTAssertTrue(tokens.contains(.italic("斜体")))
        XCTAssertTrue(tokens.contains(.strike("删除")))
        XCTAssertTrue(tokens.contains(.code("code")))
        XCTAssertTrue(tokens.contains(.math("a^2")))
        XCTAssertTrue(tokens.contains(.link(label: "链接", url: "/mud-note/n1")))

        // 页码提取
        let pages = MarkdownParser.extractPageReferences("参见第 3 页、p.12、[p. 25] 与 pp. 40，重复第 3 页。")
        XCTAssertEqual(pages, [3, 12, 25, 40])

        // 笔记图片 URL 解析
        let ref1 = MarkdownParser.parseNoteImageURL("mud-note-img://abc-123#w=0.6&source=/mud-doc/sha1?p=5")
        XCTAssertEqual(ref1.imageID, "abc-123")
        XCTAssertEqual(ref1.sourceURL, "/mud-doc/sha1?p=5")
        XCTAssertEqual(ref1.widthRatio ?? 0, 0.6, accuracy: 0.001)

        let ref2 = MarkdownParser.parseNoteImageURL("/api/db/note-images/uuid-9.png#source=mud-chat://t1")
        XCTAssertEqual(ref2.imageID, "uuid-9")
        XCTAssertEqual(ref2.sourceURL, "mud-chat://t1")

        // 内部链接路由解析
        XCTAssertEqual(MarkdownParser.parseDocLinkPage("/mud-doc/abc?p=5"), 4)
        XCTAssertEqual(MarkdownParser.parseDocLinkPage("/mud-doc/abc?page=3"), 3)
        XCTAssertEqual(MarkdownParser.parseChatLinkTarget("mud-chat://thread-42?m=m1"), "thread-42?m=m1")
        XCTAssertEqual(MarkdownParser.parseChatLinkTarget("/mud-chat/thread-42"), "thread-42")
        XCTAssertEqual(MarkdownParser.parseNoteLinkID("/mud-note/note-99?x=1"), "note-99")
    }
}
