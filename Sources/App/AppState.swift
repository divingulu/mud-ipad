import Foundation
import SwiftUI
import UIKit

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
    @Published public var documents: [LibraryDoc] = []
    @Published public var allTags: [String] = []
    @Published public var activeDoc: LibraryDoc?
    @Published public var secondaryDoc: LibraryDoc?
    @Published public var pendingJumpPage: Int?
    @Published public var showWhiteboard: Bool = false
    @Published public var showDictionary: Bool = false
    @Published public var dictionaryQuery: String = ""
    @Published public var showSettings: Bool = false
    @Published public var toastMessage: String?

    private var toastTask: Task<Void, Never>?

    public var theme: MudTheme {
        MudTheme.resolve(settings.colorMode)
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
            showToast("当前书库中未找到对应 PDF（SHA: \(sha256.prefix(8))）")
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
                showToast("已导入并打开《\(doc.title)》")
            } catch {
                showToast("导入 PDF 失败：\(error.localizedDescription)")
            }
        } else if ext == "db" || ext == "sqlite" || ext == "sqlite3" {
            do {
                _ = try libraryRepo.importDatabase(from: url)
                settings = workspaceRepo.loadSettings()
                refreshLibrary()
                showToast("已导入 data.db")
            } catch {
                showToast("导入数据库失败：\(error.localizedDescription)")
            }
        } else if ext == "mdx" || ext == "mdd" {
            do {
                _ = try dictController.importDictFile(from: url)
                showToast("已导入词典文件：\(url.lastPathComponent)")
            } catch {
                showToast("导入词典失败：\(error.localizedDescription)")
            }
        }
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
