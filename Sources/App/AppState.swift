import Foundation
import SwiftUI
import UIKit

public struct MudToastItem: Identifiable, Equatable {
    public let id: UUID
    public let message: String
    public let kind: String
    public let isError: Bool

    public init(id: UUID = UUID(), message: String, kind: String = "general", isError: Bool = false) {
        self.id = id
        self.message = message
        self.kind = kind
        self.isError = isError
    }
}

@MainActor
public final class AppState: ObservableObject {
    public let dataDir: URL
    public let samplesDir: URL
    public let dictDir: URL
    public let db: MudDatabase
    public let libraryRepo: LibraryRepo
    public let readerRepo: ReaderRepo
    public let workspaceRepo: WorkspaceRepo
    public let dictController: DictController

    @Published public var settings: AppSettings
    @Published public var systemIsDark: Bool = false
    @Published public var documents: [LibraryDoc] = []
    @Published public var allTags: [String] = []
    @Published public var activeDoc: LibraryDoc?
    @Published public var secondaryDoc: LibraryDoc?
    @Published public var pendingJumpPage: Int?
    @Published public var showWhiteboard: Bool = false
    @Published public var showDictionary: Bool = false
    @Published public var dictionaryQuery: String = ""
    @Published public var showSettings: Bool = false
    @Published public var toastStack: [MudToastItem] = []

    /// 兼容旧版单条访问接口。
    public var toastMessage: String? {
        get { toastStack.last?.message }
        set {
            if let msg = newValue {
                showToast(msg)
            } else {
                clearAllToasts()
            }
        }
    }

    private var toastTasks: [UUID: Task<Void, Never>] = [:]
    private let maxToastCount = 4

    public var theme: MudTheme {
        MudTheme.resolve(
            colorMode: settings.colorMode,
            uiPalette: settings.uiPalette,
            themeColor: settings.themeColor,
            systemIsDark: systemIsDark
        )
    }

    public init() {
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.dataDir = docsURL
        self.samplesDir = docsURL.appendingPathComponent("samples", isDirectory: true)
        self.dictDir = docsURL.appendingPathComponent("dict", isDirectory: true)
        let dbURL = docsURL.appendingPathComponent("data.db")

        do {
            self.db = try MudDatabase(dbURL: dbURL)
        } catch {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("mud-fallback.db")
            self.db = try! MudDatabase(dbURL: fallback)
        }

        self.libraryRepo = LibraryRepo(db: db, samplesDir: samplesDir)
        self.readerRepo = ReaderRepo(db: db)
        self.workspaceRepo = WorkspaceRepo(db: db)
        self.dictController = DictController(dictDir: dictDir)
        self.settings = workspaceRepo.loadSettings()

        libraryRepo.ensureSampleDocument()
        dictController.reloadCatalog()
        refreshLibrary()
    }

    public func refreshLibrary() {
        documents = libraryRepo.listDocuments()
        allTags = libraryRepo.getAllTags()
    }

    public func updateSettings(_ transform: (inout AppSettings) -> Void) {
        var next = settings
        transform(&next)
        settings = next
        workspaceRepo.saveSettings(next)
    }

    public func openDocument(_ doc: LibraryDoc, page: Int? = nil) {
        pendingJumpPage = page
        activeDoc = doc
    }

    public func openDocumentBySha(_ sha256: String, page: Int? = nil) {
        if let doc = documents.first(where: { $0.sha256 == sha256 }) {
            openDocument(doc, page: page)
        } else {
            showToast("当前书库中未找到对应 PDF（SHA: \(sha256.prefix(8))）", kind: "general", isError: true)
        }
    }

    public func closeReader() {
        activeDoc = nil
        secondaryDoc = nil
        pendingJumpPage = nil
        refreshLibrary()
    }

    public func openDictionary(query: String = "") {
        dictionaryQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        showDictionary = true
    }

    public func handleIncomingURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            do {
                let doc = try libraryRepo.importPDF(from: url)
                refreshLibrary()
                openDocument(doc)
                showToast("已导入并打开《\(doc.title)》", kind: "general")
            } catch {
                showToast("导入 PDF 失败：\(error.localizedDescription)", kind: "general", isError: true)
            }
        } else if ext == "db" || ext == "sqlite" || ext == "sqlite3" {
            do {
                _ = try libraryRepo.importDatabase(from: url)
                settings = workspaceRepo.loadSettings()
                refreshLibrary()
                showToast("已导入 data.db", kind: "general")
            } catch {
                showToast("导入数据库失败：\(error.localizedDescription)", kind: "general", isError: true)
            }
        } else if ext == "mdx" || ext == "mdd" {
            do {
                _ = try dictController.importDictFile(from: url)
                showToast("已导入词典文件：\(url.lastPathComponent)", kind: "general")
            } catch {
                showToast("导入词典失败：\(error.localizedDescription)", kind: "general", isError: true)
            }
        }
    }

    public func showToast(_ message: String, kind: String = "general", isError: Bool = false) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !isError && !settings.isToastEnabled(kind) {
            return
        }

        // 与栈顶同类型同文本时仅续期，不重复堆叠
        if let last = toastStack.last, last.kind == kind, last.message == trimmed, last.isError == isError {
            scheduleToastDismiss(id: last.id)
            return
        }

        if toastStack.count >= maxToastCount, let oldest = toastStack.first {
            dismissToast(id: oldest.id, copyToClipboard: false)
        }

        let item = MudToastItem(message: trimmed, kind: kind, isError: isError)
        toastStack.append(item)
        scheduleToastDismiss(id: item.id)
    }

    public func dismissToast(id: UUID, copyToClipboard: Bool = false) {
        toastTasks[id]?.cancel()
        toastTasks.removeValue(forKey: id)
        guard let idx = toastStack.firstIndex(where: { $0.id == id }) else { return }
        let removed = toastStack.remove(at: idx)
        if copyToClipboard {
            UIPasteboard.general.string = removed.message
        }
    }

    public func clearAllToasts() {
        for task in toastTasks.values {
            task.cancel()
        }
        toastTasks.removeAll()
        toastStack.removeAll()
    }

    private func scheduleToastDismiss(id: UUID) {
        toastTasks[id]?.cancel()
        toastTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.dismissToast(id: id, copyToClipboard: false)
        }
    }
}
