import CoreGraphics
import Foundation
import PDFKit
import UIKit

/// 原生 PDFKit + CoreGraphics 渲染与文本引擎：
/// 对外一律输出并接收 mud 标准的 **页内 pt、自顶向下** 坐标，在内部与 PDFKit 左下原点互转。
public final class PdfEngine {
    public let url: URL
    public let document: PDFDocument
    public let pageCount: Int
    public let pageSizes: [PageSizePt]

    private let renderCache = NSCache<NSString, UIImage>()
    private let textCacheLock = NSLock()
    private var textModelCache: [Int: PageTextModel] = [:]

    public init?(url: URL) {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else { return nil }
        self.url = url
        self.document = doc
        self.pageCount = doc.pageCount
        var sizes: [PageSizePt] = []
        sizes.reserveCapacity(doc.pageCount)
        for i in 0..<doc.pageCount {
            if let page = doc.page(at: i) {
                let bounds = page.bounds(for: .cropBox)
                sizes.append(PageSizePt(width: max(1, Double(bounds.width)), height: max(1, Double(bounds.height))))
            } else {
                sizes.append(PageSizePt(width: 595, height: 842))
            }
        }
        self.pageSizes = sizes
        renderCache.countLimit = 24
        renderCache.totalCostLimit = 96 * 1024 * 1024
    }

    public func pageSize(at index: Int) -> PageSizePt {
        guard index >= 0 && index < pageSizes.count else { return PageSizePt(width: 595, height: 842) }
        return pageSizes[index]
    }

    /// 渲染指定页（带内存缓存，支持反色/纸色/亮度）。
    public func renderPage(
        at index: Int,
        scale: CGFloat,
        inverted: Bool = false,
        paperTint: Bool = false,
        brightness: Double = 1.0
    ) -> UIImage? {
        guard index >= 0 && index < pageCount, let page = document.page(at: index) else { return nil }
        let clampedScale = min(max(scale, 0.5), 3.5)
        let bucket = Int((clampedScale * 10).rounded())
        let key = "\(index)_\(bucket)_\(inverted ? 1 : 0)_\(paperTint ? 1 : 0)_\(Int((brightness * 100).rounded()))" as NSString
        if let cached = renderCache.object(forKey: key) {
            return cached
        }

        let bounds = page.bounds(for: .cropBox)
        let pixelW = max(1, Int((bounds.width * clampedScale).rounded()))
        let pixelH = max(1, Int((bounds.height * clampedScale).rounded()))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: pixelW, height: pixelH), format: format)
        let rawImage = renderer.image { ctx in
            let cg = ctx.cgContext
            if paperTint {
                UIColor(red: 0.969, green: 0.953, blue: 0.910, alpha: 1.0).setFill()
            } else {
                UIColor.white.setFill()
            }
            cg.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
            cg.saveGState()
            cg.translateBy(x: 0, y: CGFloat(pixelH))
            cg.scaleBy(x: clampedScale, y: -clampedScale)
            cg.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
            page.draw(with: .cropBox, to: cg)
            cg.restoreGState()
        }

        let finalImage = applyDisplayFilters(rawImage, inverted: inverted, brightness: brightness) ?? rawImage
        renderCache.setObject(finalImage, forKey: key, cost: pixelW * pixelH * 4)
        return finalImage
    }

    public func renderThumbnail(at index: Int = 0, maxWidth: CGFloat = 280) -> UIImage? {
        guard index >= 0 && index < pageCount else { return nil }
        let sz = pageSize(at: index)
        let scale = max(0.3, min(1.5, maxWidth / CGFloat(max(1, sz.width))))
        return renderPage(at: index, scale: scale)
    }

    /// 截取页面指定 pt 矩形（自顶向下）为 PNG 数据。
    public func cropPageImage(at index: Int, rectPt: RectPt, scale: CGFloat = 2.0) -> UIImage? {
        guard let full = renderPage(at: index, scale: scale),
              let cg = full.cgImage else { return nil }
        let cropRect = CGRect(
            x: max(0, CGFloat(rectPt.x) * scale),
            y: max(0, CGFloat(rectPt.y) * scale),
            width: max(2, CGFloat(rectPt.w) * scale),
            height: max(2, CGFloat(rectPt.h) * scale)
        ).intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !cropRect.isEmpty, let cropped = cg.cropping(to: cropRect) else { return nil }
        return UIImage(cgImage: cropped)
    }

    /// 提取 PDF 内置目录树。
    public func extractOutline() -> [OutlineNode] {
        guard let root = document.outlineRoot else { return [] }
        return extractOutlineChildren(root)
    }

    private func extractOutlineChildren(_ parent: PDFOutline) -> [OutlineNode] {
        var nodes: [OutlineNode] = []
        for i in 0..<parent.numberOfChildren {
            guard let child = parent.child(at: i) else { continue }
            let title = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var pageIdx = 0
            var topY: Double?
            if let dest = child.destination, let page = dest.page {
                pageIdx = max(0, document.index(for: page))
                let bounds = page.bounds(for: .cropBox)
                let pt = dest.point
                if pt.y.isFinite && pt.y != CGFloat.greatestFiniteMagnitude {
                    topY = max(0, Double(bounds.maxY - pt.y))
                }
            }
            nodes.append(OutlineNode(
                title: title.isEmpty ? "第 \(pageIdx + 1) 页" : title,
                page: pageIdx,
                y: topY,
                open: child.isOpen,
                children: extractOutlineChildren(child)
            ))
        }
        return nodes
    }

    public func extractPagePlainText(at index: Int) -> String {
        guard index >= 0 && index < pageCount, let page = document.page(at: index) else { return "" }
        return page.string ?? ""
    }

    /// 提取页面逐字盒与行模型（页内 pt、自顶向下坐标）。
    public func extractPageTextModel(at index: Int) -> PageTextModel {
        textCacheLock.lock()
        if let cached = textModelCache[index] {
            textCacheLock.unlock()
            return cached
        }
        textCacheLock.unlock()

        guard index >= 0 && index < pageCount,
              let page = document.page(at: index),
              let text = page.string, !text.isEmpty else {
            return PageTextModel(pageIndex: index, chars: [], lines: [])
        }

        let bounds = page.bounds(for: .cropBox)
        let nsText = text as NSString
        var chars: [PageCharBox] = []
        var lines: [PageTextLine] = []
        var curLineChars: [PageCharBox] = []
        var curLineText = ""
        var lastLineY: Double?
        var lineIdx = 0

        func flushLine() {
            guard !curLineChars.isEmpty else { return }
            let x0 = curLineChars.map { $0.quad.minX }.min() ?? 0
            let y0 = curLineChars.map { $0.quad.minY }.min() ?? 0
            let x1 = curLineChars.map { $0.quad.maxX }.max() ?? 1
            let y1 = curLineChars.map { $0.quad.maxY }.max() ?? 1
            let startIdx = curLineChars.first!.charIndexInPage
            let endIdx = curLineChars.last!.charIndexInPage + 1
            lines.append(PageTextLine(
                lineIndex: lineIdx,
                text: curLineText,
                bbox: RectPt(x: x0, y: y0, w: max(1, x1 - x0), h: max(1, y1 - y0)),
                startCharIndex: startIdx,
                endCharIndex: endIdx
            ))
            curLineChars.removeAll(keepingCapacity: true)
            curLineText = ""
            lineIdx += 1
        }

        var utf16Index = 0
        for ch in text {
            let charLen = ch.utf16.count
            defer { utf16Index += charLen }
            if ch == "\n" || ch == "\r" {
                flushLine()
                lastLineY = nil
                continue
            }
            let rawRect = page.characterBounds(at: utf16Index)
            guard !rawRect.isEmpty && rawRect.width.isFinite && rawRect.height.isFinite else { continue }
            let x0 = Double(rawRect.minX - bounds.origin.x)
            let x1 = Double(rawRect.maxX - bounds.origin.x)
            // PDFKit 左下原点 → mud 左上原点
            let y0 = Double(bounds.maxY - rawRect.maxY)
            let y1 = Double(bounds.maxY - rawRect.minY)
            if let prevY = lastLineY, abs(y0 - prevY) > max(6.0, (y1 - y0) * 0.75) {
                flushLine()
            }
            lastLineY = y0
            let quad = QuadPt.fromRect(x0: x0, y0: y0, x1: max(x1, x0 + 0.5), y1: max(y1, y0 + 1))
            let box = PageCharBox(char: ch, quad: quad, lineIndex: lineIdx, charIndexInPage: chars.count)
            chars.append(box)
            curLineChars.append(box)
            curLineText.append(ch)
        }
        flushLine()

        let model = PageTextModel(pageIndex: index, chars: chars, lines: lines)
        textCacheLock.lock()
        textModelCache[index] = model
        textCacheLock.unlock()
        return model
    }

    public func searchText(_ query: String, maxHits: Int = 200) -> [(pageIndex: Int, snippet: String, quads: [QuadPt])] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let matches = document.findString(needle, withOptions: [.caseInsensitive, .diacriticInsensitive])
        var results: [(Int, String, [QuadPt])] = []
        results.reserveCapacity(min(matches.count, maxHits))

        for sel in matches.prefix(maxHits) {
            guard let page = sel.pages.first else { continue }
            let pageIdx = document.index(for: page)
            let bounds = page.bounds(for: .cropBox)
            let selBounds = sel.bounds(for: page)
            let quad = QuadPt.fromRect(
                x0: Double(selBounds.minX - bounds.origin.x),
                y0: Double(bounds.maxY - selBounds.maxY),
                x1: Double(selBounds.maxX - bounds.origin.x),
                y1: Double(bounds.maxY - selBounds.minY)
            )
            let pageStr = page.string ?? ""
            let snippet: String
            if let range = pageStr.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
                let s = pageStr.index(range.lowerBound, offsetBy: -20, limitedBy: pageStr.startIndex) ?? pageStr.startIndex
                let e = pageStr.index(range.upperBound, offsetBy: 36, limitedBy: pageStr.endIndex) ?? pageStr.endIndex
                snippet = String(pageStr[s..<e]).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            } else {
                snippet = sel.string ?? needle
            }
            results.append((pageIdx, snippet, [quad]))
        }
        return results
    }

    /// 将当前文档与译文插空合并导出为新的可读 PDF。
    public func exportTranslatedPDF(folds: [FoldMark], to outputURL: URL) throws {
        let foldsByPage = Dictionary(grouping: folds.filter { $0.blank && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { $0.endPage }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: outputURL) { ctx in
            for i in 0..<pageCount {
                guard let page = document.page(at: i) else { continue }
                let bounds = page.bounds(for: .cropBox)
                let pageFolds = (foldsByPage[i] ?? []).sorted { $0.endY < $1.endY }
                let extraHeight = pageFolds.reduce(0.0) { acc, f in
                    acc + FoldFlowLayout.estimateGapHeight(fold: f, pdfWidth: Double(bounds.width)) + 8
                }
                let pageRect = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height + CGFloat(extraHeight))
                ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                let cg = ctx.cgContext
                UIColor.white.setFill()
                cg.fill(pageRect)

                // 绘制原 PDF 页
                cg.saveGState()
                cg.translateBy(x: 0, y: bounds.height)
                cg.scaleBy(x: 1, y: -1)
                cg.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
                page.draw(with: .cropBox, to: cg)
                cg.restoreGState()

                // 底部附加该页译文块（清晰可读、不遮挡原文）
                if !pageFolds.isEmpty {
                    var cursorY = bounds.height + 8
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 10.5),
                        .foregroundColor: UIColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 1.0),
                    ]
                    for f in pageFolds {
                        let h = CGFloat(FoldFlowLayout.estimateGapHeight(fold: f, pdfWidth: Double(bounds.width)))
                        let boxRect = CGRect(x: 24, y: cursorY, width: max(120, bounds.width - 48), height: h)
                        UIColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0).setFill()
                        UIBezierPath(roundedRect: boxRect, cornerRadius: 4).fill()
                        (f.text as NSString).draw(in: boxRect.insetBy(dx: 8, dy: 6), withAttributes: attrs)
                        cursorY += h + 8
                    }
                }
            }
        }
    }

    private func applyDisplayFilters(_ image: UIImage, inverted: Bool, brightness: Double) -> UIImage? {
        if !inverted && abs(brightness - 1.0) < 0.02 { return image }
        guard let ciInput = CIImage(image: image) else { return image }
        var current = ciInput
        if inverted, let invert = CIFilter(name: "CIColorInvert") {
            invert.setValue(current, forKey: kCIInputImageKey)
            if let out = invert.outputImage { current = out }
        }
        if abs(brightness - 1.0) >= 0.02, let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(current, forKey: kCIInputImageKey)
            controls.setValue(brightness - 1.0, forKey: kCIInputBrightnessKey)
            if let out = controls.outputImage { current = out }
        }
        let context = CIContext(options: nil)
        guard let cg = context.createCGImage(current, from: current.extent) else { return image }
        return UIImage(cgImage: cg)
    }
}
