import SwiftUI
import UIKit

public struct WhiteboardView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public let onOpenChatThread: ((String, String) -> Void)?

    @State private var cards: [BoardCard] = []
    @State private var threads: [ChatThread] = []
    @State private var messagesByThread: [String: [ChatMessage]] = [:]

    @State private var pan: CGSize = CGSize(width: 40, height: 40)
    @State private var panDragDelta: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var pinchBaseZoom: CGFloat?
    @State private var canvasSize: CGSize = CGSize(width: 1024, height: 700)
    @State private var hasLoadedViewport: Bool = false

    private enum ActiveSheet: Identifiable {
        case addThread
        case inspectThread(ChatThread)

        var id: String {
            switch self {
            case .addThread: return "add-thread"
            case .inspectThread(let t): return "inspect-\(t.id)"
            }
        }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var focusedCardId: String?
    @State private var lightboxImage: UIImage?

    private let minZoom: CGFloat = 0.35
    private let maxZoom: CGFloat = 2.0
    private static let viewportKey = "mud.board.viewport"

    public init(onOpenChatThread: ((String, String) -> Void)? = nil) {
        self.onOpenChatThread = onOpenChatThread
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbarView
            Divider()
            boardCanvas
        }
        .background(appState.theme.canvasBackground)
        .onAppear {
            reloadData()
            if !hasLoadedViewport {
                loadPersistedViewport()
                hasLoadedViewport = true
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .addThread:
                AddBoardThreadSheet(
                    threads: availableThreads,
                    docTitleMap: docTitleBySha,
                    onPick: { thread in
                        addThreadToBoard(thread)
                        activeSheet = nil
                    }
                )
                .environmentObject(appState)
            case .inspectThread(let thread):
                BoardThreadDetailSheet(
                    thread: thread,
                    docTitle: docTitleBySha[thread.sha256],
                    messages: messagesByThread[thread.id] ?? appState.workspaceRepo.listChatMessages(threadId: thread.id),
                    imageInverted: appState.settings.imageInverted,
                    onJumpToBook: { page in
                        activeSheet = nil
                        jumpToBook(sha256: thread.sha256, page: page)
                    },
                    onTapImage: { img in
                        lightboxImage = img
                    }
                )
                .environmentObject(appState)
            }
        }
        .sheet(isPresented: Binding(
            get: { lightboxImage != nil },
            set: { if !$0 { lightboxImage = nil } }
        )) {
            if let img = lightboxImage {
                BoardImageLightboxSheet(image: img, inverted: appState.settings.imageInverted) {
                    lightboxImage = nil
                }
            }
        }
    }

    // MARK: - Toolbar

    private var toolbarView: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.3.group")
                    .font(.title3)
                    .foregroundStyle(appState.theme.accent)
                Text("独立白板")
                    .font(.headline)
                    .foregroundStyle(appState.theme.primaryText)
                Text("\(cards.count)")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(appState.theme.accentBg, in: Capsule())
                    .foregroundStyle(appState.theme.accentText)
            }

            Spacer()

            Button {
                activeSheet = .addThread
            } label: {
                Label("添加对话", systemImage: "plus.rectangle.on.rectangle")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            HStack(spacing: 4) {
                Button {
                    zoom = max(minZoom, zoom - 0.15)
                    persistViewport()
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    fitAllCardsInViewport()
                } label: {
                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(minWidth: 42)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("适应视图（居中显示全部卡片）")

                Button {
                    zoom = min(maxZoom, zoom + 0.15)
                    persistViewport()
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    fitAllCardsInViewport()
                } label: {
                    Label("适应视图", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button("关闭") {
                persistViewport()
                appState.showWhiteboard = false
                dismiss()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(appState.theme.surfaceBackground)
    }

    // MARK: - Infinite Canvas

    private var boardCanvas: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                dotGridBackground(size: geo.size)
                    .contentShape(Rectangle())
                    .gesture(backgroundPanGesture)

                if cards.isEmpty {
                    emptyBoardHint
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                } else {
                    ForEach(cards) { card in
                        let thread = threadMap[card.threadId]
                        let msgs = messagesByThread[card.threadId] ?? []
                        WhiteboardCardView(
                            card: card,
                            thread: thread,
                            docTitle: thread.flatMap { docTitleBySha[$0.sha256] },
                            messages: msgs,
                            zoom: zoom,
                            pan: CGSize(
                                width: pan.width + panDragDelta.width,
                                height: pan.height + panDragDelta.height
                            ),
                            theme: appState.theme,
                            imageInverted: appState.settings.imageInverted,
                            onFocus: {
                                focusedCardId = card.threadId
                            },
                            onCommitCard: { updated in
                                focusedCardId = updated.threadId
                                updateCard(updated)
                            },
                            onOpenCard: {
                                if let t = thread {
                                    openCardThread(t)
                                }
                            },
                            onInspect: {
                                if let t = thread {
                                    messagesByThread[t.id] = appState.workspaceRepo.listChatMessages(threadId: t.id)
                                    activeSheet = .inspectThread(t)
                                }
                            },
                            onJumpToPage: { page in
                                if let t = thread {
                                    jumpToBook(sha256: t.sha256, page: page)
                                }
                            },
                            onTapImage: { img in
                                lightboxImage = img
                            },
                            onRemove: {
                                removeCard(threadId: card.threadId)
                            }
                        )
                        .zIndex(focusedCardId == card.threadId ? 10 : 1)
                    }
                }
            }
            .simultaneousGesture(backgroundPinchGesture)
            .coordinateSpace(name: "boardCanvas")
            .clipped()
            .onAppear {
                canvasSize = geo.size
            }
            .onChange(of: geo.size) { _, newSize in
                canvasSize = newSize
            }
        }
    }

    private func dotGridBackground(size: CGSize) -> some View {
        Canvas { ctx, _ in
            let step = max(18, 28 * zoom)
            let ox = (pan.width + panDragDelta.width).truncatingRemainder(dividingBy: step)
            let oy = (pan.height + panDragDelta.height).truncatingRemainder(dividingBy: step)
            var x = ox < 0 ? ox + step : ox
            while x < size.width {
                var y = oy < 0 ? oy + step : oy
                while y < size.height {
                    let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(appState.theme.borderColor))
                    y += step
                }
                x += step
            }
        }
        .background(appState.theme.canvasBackground)
    }

    private var emptyBoardHint: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.on.rectangle.angled")
                .font(.system(size: 44))
                .foregroundStyle(appState.theme.secondaryText)
            Text("白板为空")
                .font(.headline)
                .foregroundStyle(appState.theme.primaryText)
            Text("点击右上角「添加对话」，将已有阅读对话整理到白板中进行自由排布与对照。")
                .font(.callout)
                .foregroundStyle(appState.theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
    }

    // MARK: - Gestures

    private var backgroundPanGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                panDragDelta = value.translation
            }
            .onEnded { value in
                pan = CGSize(
                    width: pan.width + value.translation.width,
                    height: pan.height + value.translation.height
                )
                panDragDelta = .zero
                persistViewport()
            }
    }

    private var backgroundPinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                let base = pinchBaseZoom ?? zoom
                if pinchBaseZoom == nil { pinchBaseZoom = zoom }
                zoom = min(max(base * scale, minZoom), maxZoom)
            }
            .onEnded { _ in
                pinchBaseZoom = nil
                persistViewport()
            }
    }

    // MARK: - Data & Viewport Helpers

    private var threadMap: [String: ChatThread] {
        Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
    }

    private var docTitleBySha: [String: String] {
        var map: [String: String] = [:]
        for doc in appState.documents {
            map[doc.sha256] = doc.title
        }
        return map
    }

    private var availableThreads: [ChatThread] {
        let onBoard = Set(cards.map(\.threadId))
        return threads.filter { !onBoard.contains($0.id) }
    }

    private func reloadData() {
        cards = appState.workspaceRepo.listBoardCards()
        threads = appState.workspaceRepo.listChatThreads()
        var msgMap: [String: [ChatMessage]] = [:]
        for card in cards {
            msgMap[card.threadId] = appState.workspaceRepo.listChatMessages(threadId: card.threadId)
        }
        messagesByThread = msgMap
    }

    private func loadPersistedViewport() {
        guard let raw = appState.workspaceRepo.getSettingRaw(Self.viewportKey),
              let dict = MudJSON.parseDict(raw) ?? MudJSON.parseDict(MudJSON.decodeSettingString(raw)) else {
            return
        }
        if let x = (dict["x"] as? NSNumber)?.doubleValue,
           let y = (dict["y"] as? NSNumber)?.doubleValue,
           x.isFinite, y.isFinite {
            pan = CGSize(width: CGFloat(x), height: CGFloat(y))
        }
        if let z = (dict["zoom"] as? NSNumber)?.doubleValue, z.isFinite, z > 0 {
            zoom = min(max(CGFloat(z), minZoom), maxZoom)
        }
    }

    private func persistViewport() {
        let payload: [String: Any] = [
            "x": Double(pan.width),
            "y": Double(pan.height),
            "zoom": Double(zoom),
        ]
        appState.workspaceRepo.setSettingRaw(Self.viewportKey, value: MudJSON.encodeObject(payload))
    }

    /// 按所有卡片包围盒自动居中缩放，适配当前画布尺寸。
    private func fitAllCardsInViewport() {
        guard !cards.isEmpty else {
            zoom = 1.0
            pan = CGSize(width: 40, height: 40)
            panDragDelta = .zero
            persistViewport()
            return
        }

        let minX = cards.map(\.x).min() ?? 0
        let minY = cards.map(\.y).min() ?? 0
        let maxX = cards.map { $0.x + $0.w }.max() ?? 340
        let maxY = cards.map { $0.y + $0.h }.max() ?? 260

        let contentW = max(120.0, maxX - minX)
        let contentH = max(120.0, maxY - minY)
        let padding: CGFloat = 48
        let availW = max(200, canvasSize.width - padding * 2)
        let availH = max(200, canvasSize.height - padding * 2)

        let scaleX = availW / CGFloat(contentW)
        let scaleY = availH / CGFloat(contentH)
        let fittedZoom = min(max(min(scaleX, scaleY), minZoom), 1.25)

        let centerWorldX = (minX + maxX) * 0.5
        let centerWorldY = (minY + maxY) * 0.5
        let targetPanX = canvasSize.width * 0.5 - CGFloat(centerWorldX) * fittedZoom
        let targetPanY = canvasSize.height * 0.5 - CGFloat(centerWorldY) * fittedZoom

        withAnimation(.easeInOut(duration: 0.22)) {
            zoom = fittedZoom
            pan = CGSize(width: targetPanX, height: targetPanY)
            panDragDelta = .zero
        }
        persistViewport()
    }

    private func addThreadToBoard(_ thread: ChatThread) {
        let offsetIndex = Double(cards.count % 6)
        let worldX = Double((-pan.width) / zoom) + 60 + offsetIndex * 36
        let worldY = Double((-pan.height) / zoom) + 50 + offsetIndex * 32
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let newCard = BoardCard(
            threadId: thread.id,
            x: max(-4000, min(worldX, 4000)),
            y: max(-4000, min(worldY, 4000)),
            w: 360,
            h: 280,
            createdAt: now
        )
        appState.workspaceRepo.upsertBoardCard(newCard)
        cards.append(newCard)
        messagesByThread[thread.id] = appState.workspaceRepo.listChatMessages(threadId: thread.id)
    }

    private func updateCard(_ updated: BoardCard) {
        appState.workspaceRepo.upsertBoardCard(updated)
        if let idx = cards.firstIndex(where: { $0.threadId == updated.threadId }) {
            cards[idx] = updated
        }
    }

    private func removeCard(threadId: String) {
        appState.workspaceRepo.removeBoardCard(threadId: threadId)
        cards.removeAll { $0.threadId == threadId }
        appState.showToast("已移出白板（原对话已保留）", kind: "chat")
    }

    private func openCardThread(_ thread: ChatThread) {
        if let onOpenChatThread {
            persistViewport()
            appState.showWhiteboard = false
            onOpenChatThread(thread.sha256, thread.id)
            dismiss()
        } else {
            messagesByThread[thread.id] = appState.workspaceRepo.listChatMessages(threadId: thread.id)
            activeSheet = .inspectThread(thread)
        }
    }

    private func jumpToBook(sha256: String, page: Int) {
        persistViewport()
        appState.showWhiteboard = false
        appState.openDocumentBySha(sha256, page: page)
        dismiss()
    }
}

// MARK: - Board Card View

private struct WhiteboardCardView: View {
    let card: BoardCard
    let thread: ChatThread?
    let docTitle: String?
    let messages: [ChatMessage]
    let zoom: CGFloat
    let pan: CGSize
    let theme: MudTheme
    let imageInverted: Bool
    let onFocus: () -> Void
    let onCommitCard: (BoardCard) -> Void
    let onOpenCard: () -> Void
    let onInspect: () -> Void
    let onJumpToPage: (Int) -> Void
    let onTapImage: (UIImage) -> Void
    let onRemove: () -> Void

    @State private var moveTranslation: CGSize = .zero
    @State private var resizeTranslation: CGSize = .zero

    private let minWidth: Double = 240
    private let maxWidth: Double = 960
    private let minHeight: Double = 180
    private let maxHeight: Double = 900

    var body: some View {
        let liveX = card.x + Double(moveTranslation.width / zoom)
        let liveY = card.y + Double(moveTranslation.height / zoom)
        let liveW = min(max(card.w + Double(resizeTranslation.width / zoom), minWidth), maxWidth)
        let liveH = min(max(card.h + Double(resizeTranslation.height / zoom), minHeight), maxHeight)

        VStack(spacing: 0) {
            cardHeader
            Divider()
            cardBody
            Divider()
            cardFooter
        }
        .frame(width: CGFloat(liveW), height: CGFloat(liveH))
        .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.borderColor, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
        .scaleEffect(zoom, anchor: .topLeading)
        .offset(
            x: pan.width + CGFloat(liveX) * zoom,
            y: pan.height + CGFloat(liveY) * zoom
        )
    }

    private var cardHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)

            VStack(alignment: .leading, spacing: 2) {
                Text(threadTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)
                if let thread {
                    let book = docTitle ?? "SHA:\(thread.sha256.prefix(8))"
                    Text("\(book) · 第 \(thread.pageIndex + 1) 页")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if thread != nil {
                Button("打开") {
                    onOpenCard()
                }
                .font(.caption2.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Menu {
                if let t = thread {
                    Button {
                        onOpenCard()
                    } label: {
                        Label("打开对话", systemImage: "arrow.up.right.square")
                    }
                    Button {
                        onInspect()
                    } label: {
                        Label("详情预览", systemImage: "bubble.left.and.bubble.right")
                    }
                    Button {
                        onJumpToPage(t.pageIndex)
                    } label: {
                        Label("跳回原书", systemImage: "book.pages")
                    }
                    Divider()
                }
                Button(role: .destructive) {
                    onRemove()
                } label: {
                    Label("移出白板", systemImage: "xmark.rectangle")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .foregroundStyle(theme.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.elevatedBackground)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
        .contentShape(Rectangle())
        .gesture(moveCardGesture)
    }

    private var cardBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if messages.isEmpty {
                    if let quote = thread?.anchorQuote, !quote.isEmpty {
                        Text(quote)
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    } else if thread == nil {
                        Text("关联对话已被移除")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    } else {
                        Text("暂无消息内容")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    }
                } else {
                    ForEach(messages) { msg in
                        let isUser = msg.role == "user"
                        let bodyText = msg.parts
                            .filter { $0.type == "text" }
                            .map(\.text)
                            .joined(separator: "\n")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let imgs = msg.parts.compactMap { part -> UIImage? in
                            guard let raw = part.imageBase64 else { return nil }
                            return BoardImageCodec.decode(raw)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(isUser ? "问" : "答")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    (isUser ? theme.accent : Color.green).opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 4)
                                )
                                .foregroundStyle(isUser ? theme.accentText : Color.green)

                            if !imgs.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                                            Group {
                                                if imageInverted {
                                                    Image(uiImage: img)
                                                        .resizable()
                                                        .scaledToFill()
                                                        .colorInvert()
                                                } else {
                                                    Image(uiImage: img)
                                                        .resizable()
                                                        .scaledToFill()
                                                }
                                            }
                                            .frame(width: 96, height: 68)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.borderColor))
                                            .onTapGesture { onTapImage(img) }
                                        }
                                    }
                                }
                            }

                            if !bodyText.isEmpty {
                                MarkdownView(
                                    text: bodyText,
                                    fontSize: 12.5,
                                    onPageTap: onJumpToPage,
                                    imageInverted: imageInverted,
                                    onImageTap: { img, _ in onTapImage(img) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cardFooter: some View {
        HStack(spacing: 8) {
            if let t = thread {
                Button("详情") {
                    onInspect()
                }
                .font(.caption2.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("原书") {
                    onJumpToPage(t.pageIndex)
                }
                .font(.caption2.weight(.medium))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            Button("移出") {
                onRemove()
            }
            .font(.caption2)
            .foregroundStyle(theme.secondaryText)
            .buttonStyle(.plain)

            Spacer()

            Text("\(messages.count) 条")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(theme.secondaryText)

            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.caption2)
                .foregroundStyle(theme.secondaryText)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .gesture(resizeCardGesture)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.elevatedBackground.opacity(0.7))
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
    }

    private var moveCardGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("boardCanvas"))
            .onChanged { value in
                onFocus()
                moveTranslation = value.translation
            }
            .onEnded { value in
                var updated = card
                updated.x = card.x + Double(value.translation.width / zoom)
                updated.y = card.y + Double(value.translation.height / zoom)
                moveTranslation = .zero
                onCommitCard(updated)
            }
    }

    private var resizeCardGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("boardCanvas"))
            .onChanged { value in
                resizeTranslation = value.translation
            }
            .onEnded { value in
                var updated = card
                updated.w = min(max(card.w + Double(value.translation.width / zoom), minWidth), maxWidth)
                updated.h = min(max(card.h + Double(value.translation.height / zoom), minHeight), maxHeight)
                resizeTranslation = .zero
                onCommitCard(updated)
            }
    }

    private var threadTitle: String {
        let raw = (thread?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? (thread == nil ? "已移除对话" : "未命名对话") : raw
    }
}

// MARK: - Add Thread Sheet

private struct AddBoardThreadSheet: View {
    @Environment(\.dismiss) private var dismiss

    let threads: [ChatThread]
    let docTitleMap: [String: String]
    let onPick: (ChatThread) -> Void

    @State private var searchText: String = ""

    private var filteredThreads: [ChatThread] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return threads }
        return threads.filter { t in
            if t.title.lowercased().contains(q) { return true }
            if t.anchorQuote.lowercased().contains(q) { return true }
            if (docTitleMap[t.sha256] ?? "").lowercased().contains(q) { return true }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if threads.isEmpty {
                    ContentUnavailableView(
                        "没有可添加的对话",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("所有已有对话均已放在白板上，或尚未在阅读器中创建对话。")
                    )
                } else if filteredThreads.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    List(filteredThreads) { thread in
                        Button {
                            onPick(thread)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(thread.title.isEmpty ? "未命名对话" : thread.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                HStack(spacing: 8) {
                                    Text(docTitleMap[thread.sha256] ?? "SHA:\(thread.sha256.prefix(8))")
                                    Text("第 \(thread.pageIndex + 1) 页")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                if !thread.anchorQuote.isEmpty {
                                    Text(thread.anchorQuote)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索对话标题、书名或摘录")
            .navigationTitle("添加已有对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Full Thread Detail Sheet

private struct BoardThreadDetailSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let thread: ChatThread
    let docTitle: String?
    let messages: [ChatMessage]
    let imageInverted: Bool
    let onJumpToBook: (Int) -> Void
    let onTapImage: (UIImage) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !thread.anchorQuote.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("原文引用 · 第 \(thread.pageIndex + 1) 页")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(appState.theme.accentText)
                            Text(thread.anchorQuote)
                                .font(.callout)
                                .foregroundStyle(appState.theme.secondaryText)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
                    }

                    if messages.isEmpty {
                        Text("该对话尚无消息记录。")
                            .font(.callout)
                            .foregroundStyle(appState.theme.secondaryText)
                            .padding(.top, 20)
                    } else {
                        ForEach(messages) { msg in
                            BoardMessageRow(
                                message: msg,
                                theme: appState.theme,
                                imageInverted: imageInverted,
                                onPageTap: onJumpToBook,
                                onTapImage: onTapImage
                            )
                        }
                    }
                }
                .padding(16)
            }
            .background(appState.theme.canvasBackground)
            .navigationTitle(thread.title.isEmpty ? "对话详情" : thread.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onJumpToBook(thread.pageIndex)
                    } label: {
                        Label("跳回原书", systemImage: "book.pages")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

private struct BoardMessageRow: View {
    let message: ChatMessage
    let theme: MudTheme
    let imageInverted: Bool
    let onPageTap: (Int) -> Void
    let onTapImage: (UIImage) -> Void

    @State private var showReasoning: Bool = false

    var body: some View {
        let isUser = message.role == "user"
        let reasoningText = message.parts
            .filter { $0.type == "reasoning" }
            .map(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyText = message.parts
            .filter { $0.type == "text" }
            .map(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let images = message.parts.compactMap { part -> UIImage? in
            guard let b64 = part.imageBase64 else { return nil }
            return BoardImageCodec.decode(b64)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isUser ? "提问" : "回复")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isUser ? theme.accentText : Color.green)
                Spacer()
            }

            if !reasoningText.isEmpty {
                DisclosureGroup("思考过程", isExpanded: $showReasoning) {
                    MarkdownView(
                        text: reasoningText,
                        fontSize: 12.5,
                        onPageTap: onPageTap,
                        imageInverted: imageInverted
                    )
                    .padding(.top, 4)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(theme.secondaryText)
            }

            ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                Group {
                    if imageInverted {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .colorInvert()
                    } else {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                    }
                }
                .frame(maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onTapGesture { onTapImage(img) }
            }

            if !bodyText.isEmpty {
                MarkdownView(
                    text: bodyText,
                    fontSize: 14,
                    onPageTap: onPageTap,
                    imageInverted: imageInverted,
                    onImageTap: { img, _ in onTapImage(img) }
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isUser ? theme.accentBg : theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isUser ? theme.accent.opacity(0.28) : theme.borderColor)
        )
    }
}

private struct BoardImageLightboxSheet: View {
    let image: UIImage
    let inverted: Bool
    let onClose: () -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Group {
                        if inverted {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .colorInvert()
                        } else {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                        }
                    }
                    .frame(
                        width: max(geo.size.width, geo.size.width * scale),
                        height: max(geo.size.height, geo.size.height * scale)
                    )
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value, 1.0), 5.0)
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            scale = scale > 1.2 ? 1.0 : 2.5
                            lastScale = scale
                        }
                    }
                }
            }
            .background(Color.black.opacity(0.92))
            .navigationTitle("图片预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("重置") {
                        withAnimation {
                            scale = 1.0
                            lastScale = 1.0
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭", action: onClose)
                }
            }
        }
    }
}

private enum BoardImageCodec {
    static func decode(_ raw: String) -> UIImage? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: String
        if let range = trimmed.range(of: ";base64,") {
            payload = String(trimmed[range.upperBound...])
        } else {
            payload = trimmed
        }
        let clean = payload
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard !clean.isEmpty,
              let data = Data(base64Encoded: clean, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: data)
    }
}
