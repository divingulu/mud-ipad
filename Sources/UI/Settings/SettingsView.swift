import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var annotColors: [AnnotColorPreset] = []
    @State private var showApiKey: Bool = false
    @State private var isFetchingModels: Bool = false
    @State private var fetchedModels: [String] = []
    @State private var modelStatusText: String?
    @State private var showPromptsGroup: Bool = false

    @State private var dictRevision: Int = 0
    @State private var dbStats: [(label: String, count: Int)] = []

    @State private var exportDocument: DatabaseExportDocument?
    @State private var exportTempURL: URL?
    @State private var showDbExporter: Bool = false

    @State private var showDbImporter: Bool = false
    @State private var stagedImportURL: URL?
    @State private var stagedImportName: String = ""
    @State private var showImportConfirm: Bool = false

    private let targetLangPresets = ["中文", "English", "日本語", "Deutsch", "Français"]

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                appearanceAndReaderSection
                ReaderToolbarSettings()
                annotationAndPencilSection
                modelAndTranslationSection
                offlineDictionarySection
                databaseInterchangeSection
            }
            .fileExporter(
                isPresented: $showDbExporter,
                document: exportDocument,
                contentType: .data,
                defaultFilename: "data.db"
            ) { result in
                cleanupExportTemp()
                switch result {
                case .success:
                    appState.showToast("已导出 data.db")
                case .failure(let err):
                    appState.showToast("导出失败：\(err.localizedDescription)")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        appState.showSettings = false
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            refreshLocalMetadata()
        }
        .fileImporter(
            isPresented: $showDbImporter,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: false
        ) { result in
            handleDbFileSelection(result)
        }
        .alert("确认覆盖本地数据库", isPresented: $showImportConfirm) {
            Button("取消", role: .cancel) {
                cleanupStagedImport()
            }
            Button("确认导入并覆盖", role: .destructive) {
                commitDatabaseImport()
            }
        } message: {
            Text("将使用「\(stagedImportName)」覆盖本机 data.db 中的批注、笔记、对话、概念图谱与设置记录。此操作不可撤销，建议导入前先导出备份。")
        }
    }

    // MARK: - Section 1: Appearance & Reader

    private var appearanceAndReaderSection: some View {
        Section("阅读与外观") {
            Picker("界面主题", selection: settingBinding(\.colorMode)) {
                Text("浅色").tag("light")
                Text("深色").tag("dark")
                Text("纸色").tag("paper")
            }
            .pickerStyle(.segmented)

            Toggle("PDF 纸色滤镜", isOn: settingBinding(\.pdfPaperTint))
            Toggle("PDF 反色", isOn: settingBinding(\.pdfInverted))
            Toggle("全界面图片反色", isOn: settingBinding(\.imageInverted))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("阅读亮度")
                    Spacer()
                    Text("\(Int((appState.settings.pdfBrightness * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if abs(appState.settings.pdfBrightness - 1.0) > 0.01 {
                        Button("重置") {
                            appState.updateSettings { $0.pdfBrightness = 1.0 }
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    }
                }
                Slider(value: settingBinding(\.pdfBrightness), in: 0.50...1.30, step: 0.05)
            }

            Stepper(value: settingBinding(\.pageGapPt), in: 4...48, step: 2) {
                HStack {
                    Text("页间距")
                    Spacer()
                    Text("\(appState.settings.pageGapPt) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Picker("文本层来源", selection: settingBinding(\.textSource)) {
                Text("自动").tag("auto")
                Text("原生").tag("native")
                Text("MinerU").tag("mineru")
            }

            Toggle("显示版面框", isOn: settingBinding(\.layoutBoxesVisible))
            Toggle("显示译文", isOn: settingBinding(\.translateVisible))
            Toggle("显示折叠线", isOn: settingBinding(\.foldLinesVisible))
            Toggle("显示译文折叠线", isOn: settingBinding(\.translateFoldLinesVisible))
            Toggle("显示左侧引用竖条", isOn: settingBinding(\.referenceBarLeft))
            Toggle("显示右侧引用竖条", isOn: settingBinding(\.referenceBarRight))
            Toggle("显示笔记引用标记", isOn: settingBinding(\.notesRefsVisible))
            Toggle("显示对话引用标记", isOn: settingBinding(\.chatRefsVisible))
        }
    }

    // MARK: - Section 2: Annotation & Apple Pencil

    private var annotationAndPencilSection: some View {
        Section("批注与 Apple Pencil") {
            Toggle("仅 Apple Pencil 手写", isOn: settingBinding(\.stylusOnlyInk))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("笔迹线宽")
                    Spacer()
                    Text(String(format: "%.1f pt", appState.settings.inkWidthPt))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: settingBinding(\.inkWidthPt), in: 0.8...10.0, step: 0.2)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("默认批注颜色")
                    .font(.subheadline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(annotColors) { preset in
                            let selected = appState.settings.defaultAnnotColorId == preset.id
                            Button {
                                appState.updateSettings { $0.defaultAnnotColorId = preset.id }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(preset.opaqueColor)
                                        .frame(width: 16, height: 16)
                                        .overlay(
                                            Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1)
                                        )
                                    Text(preset.name)
                                        .font(.caption.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(appState.theme.primaryText)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    selected ? appState.theme.accent.opacity(0.16) : appState.theme.elevatedBackground,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(
                                        selected ? appState.theme.accent : appState.theme.borderColor,
                                        lineWidth: selected ? 1.5 : 1
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Section 3: Model & Translation API

    private var modelAndTranslationSection: some View {
        Section("模型与翻译接口") {
            VStack(alignment: .leading, spacing: 4) {
                Text("API Base URL")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("https://api.deepseek.com/v1", text: settingBinding(\.apiBaseUrl))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("API Key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if showApiKey {
                        TextField("sk-...", text: settingBinding(\.apiKey))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    } else {
                        SecureField("sk-...", text: settingBinding(\.apiKey))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                    }
                    Button {
                        showApiKey.toggle()
                    } label: {
                        Image(systemName: showApiKey ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Button {
                    fetchModels()
                } label: {
                    HStack(spacing: 6) {
                        if isFetchingModels {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "network")
                        }
                        Text(isFetchingModels ? "拉取模型列表中..." : "测试并拉取模型列表")
                    }
                }
                .disabled(isFetchingModels)

                Spacer()

                if let status = modelStatusText {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
            }

            modelFieldRow(
                title: "对话模型",
                placeholder: "deepseek-chat",
                text: settingBinding(\.chatModel)
            )

            Picker("推理档位", selection: settingBinding(\.chatReasoning)) {
                Text("关闭").tag("off")
                Text("低").tag("low")
                Text("中").tag("medium")
                Text("高").tag("high")
            }
            .pickerStyle(.segmented)

            modelFieldRow(
                title: "翻译模型",
                placeholder: "deepseek-chat",
                text: settingBinding(\.translateModel)
            )

            HStack {
                Text("目标语言")
                Spacer()
                TextField("中文", text: settingBinding(\.translateTargetLang))
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 160)
                Menu {
                    ForEach(targetLangPresets, id: \.self) { lang in
                        Button(lang) {
                            appState.updateSettings { $0.translateTargetLang = lang }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                }
            }

            Toggle("翻译时保护数学公式", isOn: settingBinding(\.protectFormulas))

            DisclosureGroup("提示词设置（对话 / 翻译 / 拟题）", isExpanded: $showPromptsGroup) {
                promptEditor(
                    title: "对话系统提示词",
                    placeholder: "留空使用默认行为",
                    text: settingBinding(\.chatSystemPrompt)
                )
                promptEditor(
                    title: "划词解释提示词",
                    placeholder: "请解释这段内容。",
                    text: settingBinding(\.chatExplainPrompt)
                )
                promptEditor(
                    title: "翻译系统提示词",
                    placeholder: "留空使用默认学术翻译提示词",
                    text: settingBinding(\.translatePrompt)
                )
                promptEditor(
                    title: "笔记拟题提示词",
                    placeholder: "请根据以下笔记内容生成一个简短的中文标题...",
                    text: settingBinding(\.notesTitlePrompt)
                )
            }
        }
    }

    private func modelFieldRow(title: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .frame(maxWidth: 240)
            if !fetchedModels.isEmpty {
                Menu {
                    ForEach(fetchedModels, id: \.self) { id in
                        Button(id) {
                            text.wrappedValue = id
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet")
                }
            }
        }
    }

    private func promptEditor(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(2...6)
                .font(.callout)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Section 4: Offline Dictionary

    private var offlineDictionarySection: some View {
        let sources = currentDictSources
        return Section("离线词典") {
            if sources.isEmpty {
                Text("未检测到 .mdx 词典文件。可在「离线词典」中导入，或放入文件 App → 我的 iPad → Mud → dict/ 目录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sources) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 10) {
                            Text(entry.id)
                            Text("\(entry.reader.numEntries) 词条")
                            if !entry.mddReaders.isEmpty {
                                Text("\(entry.mddReaders.count) 个 .mdd")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }

            Button {
                appState.showSettings = false
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    appState.openDictionary()
                }
            } label: {
                Label("打开离线词典", systemImage: "character.book.closed")
            }

            Button {
                appState.dictController.reloadCatalog()
                dictRevision += 1
                appState.showToast("已重新扫描词典，共加载 \(appState.dictController.sources.count) 本")
            } label: {
                Label("重新扫描词典目录", systemImage: "arrow.clockwise")
            }
        }
    }

    // MARK: - Section 5: Database Interchange (data.db)

    private var databaseInterchangeSection: some View {
        Section {
            ForEach(Array(dbStats.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.label)
                    Spacer()
                    Text("\(item.count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Button {
                prepareDatabaseExport()
            } label: {
                Label("导出 data.db", systemImage: "square.and.arrow.up")
            }

            Button {
                showDbImporter = true
            } label: {
                Label("导入 data.db", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("数据互通（data.db）")
        } footer: {
            Text("本机 data.db 与桌面端、Android 端结构互通，可直接导入或导出备份。")
        }
    }

    // MARK: - Helpers & Actions

    private var currentDictSources: [DictSourceEntry] {
        _ = dictRevision
        return appState.dictController.sources
    }

    private func settingBinding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { appState.settings[keyPath: keyPath] },
            set: { newValue in
                appState.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func refreshLocalMetadata() {
        annotColors = appState.readerRepo.loadAnnotColors()
        dbStats = appState.workspaceRepo.getDatabaseStats()
        dictRevision += 1
    }

    private func fetchModels() {
        guard !isFetchingModels else { return }
        let baseUrl = appState.settings.apiBaseUrl
        let apiKey = appState.settings.apiKey
        isFetchingModels = true
        modelStatusText = nil
        Task {
            do {
                let models = try await LlmClient.listModels(baseUrl: baseUrl, apiKey: apiKey)
                isFetchingModels = false
                fetchedModels = models
                modelStatusText = "已获取 \(models.count) 个模型"
                appState.showToast("已拉取 \(models.count) 个可用模型")
            } catch {
                isFetchingModels = false
                modelStatusText = error.localizedDescription
            }
        }
    }

    private func prepareDatabaseExport() {
        do {
            cleanupExportTemp()
            let url = try appState.libraryRepo.exportDatabaseCopy()
            exportTempURL = url
            exportDocument = DatabaseExportDocument(fileURL: url)
            showDbExporter = true
        } catch {
            appState.showToast("准备导出 data.db 失败：\(error.localizedDescription)")
        }
    }

    private func cleanupExportTemp() {
        if let url = exportTempURL {
            try? FileManager.default.removeItem(at: url)
        }
        exportTempURL = nil
        exportDocument = nil
    }

    private func handleDbFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let sourceURL = urls.first else { return }
            let accessed = sourceURL.startAccessingSecurityScopedResource()
            defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

            cleanupStagedImport()
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("mud-staged-\(UUID().uuidString).db")
            do {
                try FileManager.default.copyItem(at: sourceURL, to: tempURL)
                let handle = try FileHandle(forReadingFrom: tempURL)
                let header = (try handle.read(upToCount: 16)) ?? Data()
                try? handle.close()
                let magic = String(data: header, encoding: .ascii) ?? ""
                guard magic.hasPrefix("SQLite format 3") else {
                    try? FileManager.default.removeItem(at: tempURL)
                    appState.showToast("所选文件不是有效的 SQLite data.db 数据库")
                    return
                }
                stagedImportURL = tempURL
                stagedImportName = sourceURL.lastPathComponent
                showImportConfirm = true
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                appState.showToast("读取数据库文件失败：\(error.localizedDescription)")
            }
        case .failure(let err):
            appState.showToast("选择文件失败：\(err.localizedDescription)")
        }
    }

    private func commitDatabaseImport() {
        guard let url = stagedImportURL else { return }
        defer { cleanupStagedImport() }
        do {
            _ = try appState.libraryRepo.importDatabase(from: url)
            appState.settings = appState.workspaceRepo.loadSettings()
            appState.refreshLibrary()
            refreshLocalMetadata()
            appState.showToast("已导入 data.db，配置与数据已刷新")
        } catch {
            appState.showToast("导入 data.db 失败：\(error.localizedDescription)")
        }
    }

    private func cleanupStagedImport() {
        if let url = stagedImportURL {
            try? FileManager.default.removeItem(at: url)
        }
        stagedImportURL = nil
        stagedImportName = ""
    }
}

// MARK: - SQLite Export FileDocument

private struct DatabaseExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }

    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: fileURL, options: .immediate)
    }
}
