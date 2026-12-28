import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

public struct DictionarySheetView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public let initialQuery: String

    @State private var queryText: String = ""
    @State private var activeWord: String = ""
    @State private var suggestions: [String] = []
    @State private var sections: [DictArticleSection] = []
    @State private var historyStack: [String] = []
    @State private var catalogRevision: Int = 0
    @State private var showImporter: Bool = false
    @State private var showDictListPopover: Bool = false

    public init(initialQuery: String = "") {
        self.initialQuery = initialQuery
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchHeader
                if !suggestions.isEmpty {
                    suggestionStrip
                }
                Divider()
                contentBody
            }
            .background(appState.theme.canvasBackground)
            .navigationTitle("离线词典")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        showDictListPopover = true
                    } label: {
                        Label("已加载 \(sourceEntries.count) 本", systemImage: "books.vertical")
                            .font(.caption.weight(.medium))
                    }
                    .popover(isPresented: $showDictListPopover) {
                        loadedDictsPopover
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入词典", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        reloadCatalogAndRefresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("重新扫描词典目录")

                    Button("关闭") {
                        appState.showDictionary = false
                        dismiss()
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: true
        ) { result in
            handleImportResult(result)
        }
        .onAppear {
            catalogRevision += 1
            let trimmed = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                queryText = trimmed
                performLookup(trimmed, pushHistory: false)
            }
        }
        .onChange(of: initialQuery) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != activeWord {
                queryText = trimmed
                performLookup(trimmed, pushHistory: true)
            }
        }
    }

    // MARK: - Subviews

    private var searchHeader: some View {
        HStack(spacing: 8) {
            if !historyStack.isEmpty {
                Button {
                    goBackInHistory()
                } label: {
                    Image(systemName: "chevron.backward")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("返回上一词条")
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(appState.theme.secondaryText)
                TextField("输入要查询的词条...", text: $queryText)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        performLookup(queryText, pushHistory: true)
                    }
                    .onChange(of: queryText) { _, newValue in
                        updateSuggestions(for: newValue)
                    }

                if !queryText.isEmpty {
                    Button {
                        queryText = ""
                        suggestions = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(appState.theme.borderColor))

            Button("查询") {
                performLookup(queryText, pushHistory: true)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sourceEntries.isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(appState.theme.surfaceBackground)
    }

    private var suggestionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(suggestions, id: \.self) { word in
                    let isCurrent = word.lowercased() == activeWord.lowercased()
                    Button {
                        queryText = word
                        performLookup(word, pushHistory: true)
                    } label: {
                        Text(word)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isCurrent ? appState.theme.accent : appState.theme.elevatedBackground,
                                in: Capsule()
                            )
                            .foregroundStyle(isCurrent ? Color.white : appState.theme.primaryText)
                            .overlay(
                                Capsule().stroke(isCurrent ? appState.theme.accent : appState.theme.borderColor)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
        .background(appState.theme.surfaceBackground)
    }

    @ViewBuilder
    private var contentBody: some View {
        if sourceEntries.isEmpty {
            emptyCatalogGuide
        } else if activeWord.isEmpty {
            idleSearchGuide
        } else if sections.isEmpty {
            notFoundGuide
        } else {
            let docHTML = DictHTMLBuilder.buildDocument(
                query: activeWord,
                sections: sections,
                sources: sourceEntries,
                colorMode: appState.settings.colorMode
            )
            let renderKey = "\(catalogRevision)|\(appState.settings.colorMode)|\(activeWord)|\(sections.map(\.id).joined(separator: ","))"
            DictArticleWebView(
                html: docHTML,
                renderKey: renderKey,
                dictController: appState.dictController,
                colorMode: appState.settings.colorMode,
                onLookupEntry: { targetWord in
                    queryText = targetWord
                    performLookup(targetWord, pushHistory: true)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyCatalogGuide: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "character.book.closed")
                    .font(.system(size: 48))
                    .foregroundStyle(appState.theme.accent)

                Text("尚未安装离线词典")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)

                VStack(alignment: .leading, spacing: 10) {
                    Text("可通过以下任一方式添加 MDict（.mdx / .mdd）离线词典：")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(appState.theme.primaryText)

                    Label(
                        "点击右上角「导入词典」，直接从「文件」中选择 .mdx 及同名配套 .mdd 文件。",
                        systemImage: "1.circle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(appState.theme.secondaryText)

                    Label(
                        "或在系统「文件」App → 我的 iPad → Mud → dict/ 目录放入 .mdx 与 .mdd 文件，再点击右上角刷新按钮。",
                        systemImage: "2.circle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(appState.theme.secondaryText)
                }
                .padding(16)
                .frame(maxWidth: 480, alignment: .leading)
                .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.borderColor))

                HStack(spacing: 12) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入 .mdx / .mdd", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        reloadCatalogAndRefresh()
                    } label: {
                        Label("重新扫描目录", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 56)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private var idleSearchGuide: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.book.closed")
                .font(.system(size: 40))
                .foregroundStyle(appState.theme.secondaryText)
            Text("输入词头开始查询")
                .font(.headline)
                .foregroundStyle(appState.theme.primaryText)
            Text("已就绪 \(sourceEntries.count) 本离线词典，所有查询均在本地离线完成。")
                .font(.callout)
                .foregroundStyle(appState.theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var notFoundGuide: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(appState.theme.secondaryText)
            Text("未在已加载词典中查到「\(activeWord)」")
                .font(.headline)
                .foregroundStyle(appState.theme.primaryText)
            Text("可尝试输入词根或从上方联想候选条中选择相近词头。")
                .font(.callout)
                .foregroundStyle(appState.theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadedDictsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已加载离线词典 (\(sourceEntries.count))")
                .font(.headline)
            if sourceEntries.isEmpty {
                Text("目录 Documents/dict/ 下暂无 .mdx 文件。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(sourceEntries) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title)
                                    .font(.subheadline.weight(.semibold))
                                HStack(spacing: 8) {
                                    Text(entry.id)
                                    Text("\(entry.reader.numEntries) 词条")
                                    if !entry.mddReaders.isEmpty {
                                        Text("\(entry.mddReaders.count) 个资源包")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(16)
        .frame(minWidth: 300, maxWidth: 380)
    }

    // MARK: - Logic

    private var sourceEntries: [DictSourceEntry] {
        _ = catalogRevision
        return appState.dictController.sources
    }

    private func updateSuggestions(for prefix: String) {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sourceEntries.isEmpty else {
            suggestions = []
            return
        }
        suggestions = appState.dictController.suggest(prefix: trimmed, limit: 24)
    }

    private func performLookup(_ word: String, pushHistory: Bool) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if pushHistory && !activeWord.isEmpty && activeWord.lowercased() != clean.lowercased() {
            historyStack.append(activeWord)
            if historyStack.count > 30 {
                historyStack.removeFirst()
            }
        }
        activeWord = clean
        sections = appState.dictController.lookup(word: clean)
        suggestions = appState.dictController.suggest(prefix: clean, limit: 24)
    }

    private func goBackInHistory() {
        guard let prev = historyStack.popLast() else { return }
        queryText = prev
        performLookup(prev, pushHistory: false)
    }

    private func reloadCatalogAndRefresh() {
        appState.dictController.reloadCatalog()
        catalogRevision += 1
        if !activeWord.isEmpty {
            sections = appState.dictController.lookup(word: activeWord)
        }
        if !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateSuggestions(for: queryText)
        }
        appState.showToast("已重新扫描词典，共加载 \(appState.dictController.sources.count) 本")
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var imported = 0
            var skipped = 0
            for url in urls {
                let ext = url.pathExtension.lowercased()
                guard ext == "mdx" || ext == "mdd" else {
                    skipped += 1
                    continue
                }
                if (try? appState.dictController.importDictFile(from: url)) != nil {
                    imported += 1
                }
            }
            catalogRevision += 1
            if !activeWord.isEmpty {
                sections = appState.dictController.lookup(word: activeWord)
            } else if !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                performLookup(queryText, pushHistory: false)
            }
            if imported > 0 {
                let suffix = skipped > 0 ? "（已忽略 \(skipped) 个非 .mdx/.mdd 文件）" : ""
                appState.showToast("已导入 \(imported) 个词典文件\(suffix)")
            } else if skipped > 0 {
                appState.showToast("仅支持导入 .mdx 或 .mdd 离线词典文件")
            }
        case .failure(let err):
            appState.showToast("导入词典失败：\(err.localizedDescription)")
        }
    }
}

// MARK: - Offline Sandboxed WKWebView

private struct DictArticleWebView: UIViewRepresentable {
    let html: String
    let renderKey: String
    let dictController: DictController
    let colorMode: String
    let onLookupEntry: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(dictController: dictController, onLookupEntry: onLookupEntry)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: DictScheme.name)
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onLookupEntry = onLookupEntry
        webView.backgroundColor = Self.uiBackgroundColor(for: colorMode)
        if context.coordinator.lastRenderKey != renderKey {
            context.coordinator.lastRenderKey = renderKey
            webView.loadHTMLString(html, baseURL: DictScheme.baseURL)
        }
    }

    private static func uiBackgroundColor(for colorMode: String) -> UIColor {
        switch colorMode {
        case "dark":
            return UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1.0)
        case "paper":
            return UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 1.0)
        default:
            return UIColor.white
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let schemeHandler: DictURLSchemeHandler
        var onLookupEntry: (String) -> Void
        var lastRenderKey: String = ""

        init(dictController: DictController, onLookupEntry: @escaping (String) -> Void) {
            self.schemeHandler = DictURLSchemeHandler(dictController: dictController)
            self.onLookupEntry = onLookupEntry
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            let scheme = (url.scheme ?? "").lowercased()

            // 允许初始离线 HTML 加载与文档内部锚点
            if scheme == "about" {
                decisionHandler(.allow)
                return
            }
            if scheme == DictScheme.name {
                if navigationAction.navigationType == .other && url.host == DictScheme.localHost {
                    decisionHandler(.allow)
                    return
                }
                if url.host == DictScheme.localHost && url.fragment != nil {
                    decisionHandler(.allow)
                    return
                }
                decisionHandler(.cancel)
                return
            }

            // 词典内部词条跳转 entry://word
            if scheme == "entry" {
                if let targetWord = DictScheme.extractEntryWord(from: url) {
                    DispatchQueue.main.async { [weak self] in
                        self?.onLookupEntry(targetWord)
                    }
                }
                decisionHandler(.cancel)
                return
            }

            // 拦截一切外链与未知协议（禁止外网访问）
            decisionHandler(.cancel)
        }
    }
}

// MARK: - Custom URL Scheme Handler (muddict://<dictId>/<path>)

private enum DictScheme {
    static let name = "muddict"
    static let localHost = "local"
    static let baseURL = URL(string: "muddict://local/")!

    private static let hostAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._")
        return set
    }()

    static func hostToken(for dictId: String, index: Int) -> String {
        let encoded = dictId.addingPercentEncoding(withAllowedCharacters: hostAllowed) ?? ""
        if !encoded.isEmpty, URL(string: "\(name)://\(encoded)/probe") != nil {
            return encoded
        }
        return "dict-\(index)"
    }

    static func encodeResourcePath(_ rawPath: String) -> String {
        var cleaned = rawPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        if cleaned.lowercased().hasPrefix("file://") {
            cleaned = String(cleaned.dropFirst(7))
        }
        while cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        while cleaned.hasPrefix("/") {
            cleaned = String(cleaned.dropFirst(1))
        }
        let segments = cleaned.split(separator: "/", omittingEmptySubsequences: false).map { seg -> String in
            let s = String(seg)
            let decoded = s.removingPercentEncoding ?? s
            return decoded.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? decoded
        }
        return segments.joined(separator: "/")
    }

    static func extractEntryWord(from url: URL) -> String? {
        let raw = url.absoluteString
        guard raw.lowercased().hasPrefix("entry://") else { return nil }
        var rest = String(raw.dropFirst("entry://".count))
        if let hashIdx = rest.firstIndex(of: "#") {
            rest = String(rest[..<hashIdx])
        }
        if let qIdx = rest.firstIndex(of: "?") {
            rest = String(rest[..<qIdx])
        }
        while rest.hasPrefix("/") {
            rest = String(rest.dropFirst())
        }
        let decoded = (rest.removingPercentEncoding ?? rest)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }
}

private final class DictURLSchemeHandler: NSObject, WKURLSchemeHandler {
    private let dictController: DictController

    init(dictController: DictController) {
        self.dictController = dictController
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let parsed = parseRequest(url: url),
              let dictId = resolveDictId(hostToken: parsed.hostToken) else {
            failNotFound(urlSchemeTask)
            return
        }

        let candidates = buildPathCandidates(parsed.resourcePath)
        for path in candidates {
            if let resource = dictController.lookupResource(dictId: dictId, path: path) {
                let textEnc: String? = (resource.mime.hasPrefix("text/") || resource.mime.contains("javascript")) ? "utf-8" : nil
                let response = URLResponse(
                    url: url,
                    mimeType: resource.mime,
                    expectedContentLength: resource.data.count,
                    textEncodingName: textEnc
                )
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(resource.data)
                urlSchemeTask.didFinish()
                return
            }
        }
        failNotFound(urlSchemeTask)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // 本地同步完成，无需异步取消状态。
    }

    private func parseRequest(url: URL) -> (hostToken: String, resourcePath: String)? {
        let abs = url.absoluteString
        let prefix = "\(DictScheme.name)://"
        guard abs.lowercased().hasPrefix(prefix) else { return nil }
        let remainder = String(abs.dropFirst(prefix.count))
        guard let slashIdx = remainder.firstIndex(of: "/") else { return nil }
        let hostToken = String(remainder[..<slashIdx])
        var pathPart = String(remainder[remainder.index(after: slashIdx)...])
        if let hashIdx = pathPart.firstIndex(of: "#") {
            pathPart = String(pathPart[..<hashIdx])
        }
        if let qIdx = pathPart.firstIndex(of: "?") {
            pathPart = String(pathPart[..<qIdx])
        }
        let decodedPath = pathPart.removingPercentEncoding ?? pathPart
        guard !hostToken.isEmpty, !decodedPath.isEmpty else { return nil }
        return (hostToken, decodedPath)
    }

    private func resolveDictId(hostToken: String) -> String? {
        let sources = dictController.sources
        let decoded = hostToken.removingPercentEncoding ?? hostToken
        if let exact = sources.first(where: { $0.id == decoded }) {
            return exact.id
        }
        if let ci = sources.first(where: { $0.id.lowercased() == decoded.lowercased() }) {
            return ci.id
        }
        if decoded.hasPrefix("dict-"),
           let idx = Int(decoded.dropFirst(5)),
           idx >= 0 && idx < sources.count {
            return sources[idx].id
        }
        return nil
    }

    private func buildPathCandidates(_ rawPath: String) -> [String] {
        var list: [String] = [rawPath]
        let trimmed = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        if trimmed != rawPath { list.append(trimmed) }
        if let last = trimmed.split(separator: "/").last.map(String.init), last != trimmed {
            list.append(last)
        }
        return list
    }

    private func failNotFound(_ task: WKURLSchemeTask) {
        task.didFailWithError(NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorFileDoesNotExist,
            userInfo: [NSLocalizedDescriptionKey: "未找到词典离线资源"]
        ))
    }
}

// MARK: - HTML Builder & Relative Resource Rewriter

private enum DictHTMLBuilder {
    private static let srcRegex = try? NSRegularExpression(
        pattern: #"(?i)(\bsrc\s*=\s*)(["'])([^"']+)(\2)"#
    )
    private static let linkHrefRegex = try? NSRegularExpression(
        pattern: #"(?i)(<link\b[^>]*\bhref\s*=\s*)(["'])([^"']+)(\2)"#
    )
    private static let cssUrlRegex = try? NSRegularExpression(
        pattern: #"(?i)url\(\s*(["']?)([^)"']+)\1\s*\)"#
    )

    static func buildDocument(
        query: String,
        sections: [DictArticleSection],
        sources: [DictSourceEntry],
        colorMode: String
    ) -> String {
        let palette = paletteColors(for: colorMode)
        var blocks: [String] = []
        blocks.reserveCapacity(sections.count)

        for section in sections {
            let idx = sources.firstIndex(where: { $0.id == section.dictId }) ?? 0
            let hostToken = DictScheme.hostToken(for: section.dictId, index: idx)
            let rewritten = rewriteResources(in: section.html, hostToken: hostToken)
            let header = """
            <div class="mud-dict-header">
              <span class="mud-dict-badge">\(escapeHTML(section.dictTitle))</span>
              <span class="mud-dict-headword">\(escapeHTML(section.headword))</span>
            </div>
            """
            blocks.append("""
            <section class="mud-dict-section">
              \(header)
              <div class="mud-dict-body">\(rewritten)</div>
            </section>
            """)
        }

        let csp = "default-src 'none'; style-src 'unsafe-inline' muddict:; img-src data: muddict:; font-src data: muddict:; script-src 'unsafe-inline' muddict:; media-src data: muddict:;"
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=2.5">
          <meta http-equiv="Content-Security-Policy" content="\(csp)">
          <title>\(escapeHTML(query))</title>
          <style>
            :root {
              color-scheme: \(palette.scheme);
              --mud-bg: \(palette.bg);
              --mud-card: \(palette.card);
              --mud-fg: \(palette.fg);
              --mud-muted: \(palette.muted);
              --mud-border: \(palette.border);
              --mud-accent: \(palette.accent);
            }
            * { box-sizing: border-box; }
            html, body {
              margin: 0;
              padding: 0;
              background: var(--mud-bg);
              color: var(--mud-fg);
              font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
              font-size: 16px;
              line-height: 1.6;
              -webkit-text-size-adjust: 100%;
              word-break: break-word;
            }
            main {
              padding: 14px 16px 36px;
              max-width: 860px;
              margin: 0 auto;
            }
            .mud-dict-section {
              background: var(--mud-card);
              border: 1px solid var(--mud-border);
              border-radius: 12px;
              margin-bottom: 16px;
              overflow: hidden;
            }
            .mud-dict-header {
              display: flex;
              align-items: center;
              gap: 10px;
              padding: 10px 14px;
              border-bottom: 1px solid var(--mud-border);
              background: rgba(128, 128, 128, 0.06);
            }
            .mud-dict-badge {
              display: inline-block;
              font-size: 12px;
              font-weight: 600;
              padding: 2px 8px;
              border-radius: 999px;
              color: var(--mud-accent);
              background: rgba(56, 114, 184, 0.14);
              white-space: nowrap;
            }
            .mud-dict-headword {
              font-size: 15px;
              font-weight: 600;
              color: var(--mud-fg);
            }
            .mud-dict-body {
              padding: 14px 16px;
              overflow-x: auto;
            }
            .mud-dict-body img {
              max-width: 100%;
              height: auto;
            }
            .mud-dict-body a {
              color: var(--mud-accent);
              text-decoration: none;
            }
            .mud-dict-body hr {
              border: none;
              border-top: 1px solid var(--mud-border);
              margin: 12px 0;
            }
          </style>
        </head>
        <body>
          <main>
            \(blocks.joined(separator: "\n"))
          </main>
        </body>
        </html>
        """
    }

    private static func rewriteResources(in html: String, hostToken: String) -> String {
        var output = html
        output = replaceAttribute(regex: srcRegex, in: output, hostToken: hostToken)
        output = replaceAttribute(regex: linkHrefRegex, in: output, hostToken: hostToken)
        output = replaceCssUrls(in: output, hostToken: hostToken)
        return output
    }

    private static func replaceAttribute(regex: NSRegularExpression?, in text: String, hostToken: String) -> String {
        guard let regex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let rawVal = ns.substring(with: match.range(at: 3))
            guard let rewritten = rewriteResourceURL(rawVal, hostToken: hostToken) else { continue }
            let prefix = ns.substring(with: match.range(at: 1))
            let quote = ns.substring(with: match.range(at: 2))
            mutable.replaceCharacters(in: match.range, with: "\(prefix)\(quote)\(rewritten)\(quote)")
        }
        return mutable as String
    }

    private static func replaceCssUrls(in text: String, hostToken: String) -> String {
        guard let regex = cssUrlRegex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let quote = ns.substring(with: match.range(at: 1))
            let rawVal = ns.substring(with: match.range(at: 2))
            guard let rewritten = rewriteResourceURL(rawVal, hostToken: hostToken) else { continue }
            mutable.replaceCharacters(in: match.range, with: "url(\(quote)\(rewritten)\(quote))")
        }
        return mutable as String
    }

    private static func rewriteResourceURL(_ rawValue: String, hostToken: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        let passthroughPrefixes = [
            "http://", "https://", "data:", "javascript:", "entry://",
            "sound://", "mailto:", "tel:", "muddict://", "#",
        ]
        if passthroughPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return nil
        }
        let encodedPath = DictScheme.encodeResourcePath(trimmed)
        guard !encodedPath.isEmpty else { return nil }
        return "\(DictScheme.name)://\(hostToken)/\(encodedPath)"
    }

    private static func paletteColors(for mode: String) -> (
        scheme: String, bg: String, card: String, fg: String, muted: String, border: String, accent: String
    ) {
        switch mode {
        case "dark":
            return ("dark", "#1a1c21", "#24272e", "#edf0f5", "#a6adbd", "rgba(255,255,255,0.12)", "#619ef5")
        case "paper":
            return ("light", "#ede8d9", "#f7f2e6", "#332b21", "#706352", "rgba(115,97,71,0.18)", "#3870a3")
        default:
            return ("light", "#edf0f5", "#ffffff", "#1c2129", "#6b7380", "rgba(0,0,0,0.10)", "#2e639e")
        }
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
