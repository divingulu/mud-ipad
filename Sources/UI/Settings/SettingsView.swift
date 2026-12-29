import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var annotColors: [AnnotColorPreset] = []
    @State private var annotHexInputs: [Int: String] = [:]
    @State private var annotHexErrors: [Int: String] = [:]
    @State private var expandedAnnotColorId: Int? = nil

    @State private var showApiKey: Bool = false
    @State private var isFetchingModels: Bool = false
    @State private var fetchedModels: [String] = []
    @State private var modelSearchQuery: String = ""
    @State private var modelStatusText: String?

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

    private struct SettingsTabItem: Identifiable {
        let id: String
        let label: String
    }

    private struct AnnotColorSwatchPreset: Identifiable {
        let name: String
        let hex: String
        var id: String { hex }
    }

    private static let settingsTabs: [SettingsTabItem] = [
        SettingsTabItem(id: "reading", label: "阅读"),
        SettingsTabItem(id: "annot", label: "注释"),
        SettingsTabItem(id: "analyze", label: "分析"),
        SettingsTabItem(id: "translate", label: "翻译"),
        SettingsTabItem(id: "chat", label: "对话"),
        SettingsTabItem(id: "data", label: "数据"),
    ]

    private static let annotColorPresets: [AnnotColorSwatchPreset] = [
        AnnotColorSwatchPreset(name: "荧光黄", hex: "#FFE066"),
        AnnotColorSwatchPreset(name: "暖黄", hex: "#FFD43B"),
        AnnotColorSwatchPreset(name: "柔橙", hex: "#FFA94D"),
        AnnotColorSwatchPreset(name: "珊瑚红", hex: "#FF8787"),
        AnnotColorSwatchPreset(name: "玫粉", hex: "#F783AC"),
        AnnotColorSwatchPreset(name: "薄荷绿", hex: "#8CE99A"),
        AnnotColorSwatchPreset(name: "草绿", hex: "#69DB7C"),
        AnnotColorSwatchPreset(name: "青碧", hex: "#66D9E8"),
        AnnotColorSwatchPreset(name: "天蓝", hex: "#74C0FC"),
        AnnotColorSwatchPreset(name: "柔蓝", hex: "#91A7FF"),
        AnnotColorSwatchPreset(name: "薰衣草", hex: "#B197FC"),
        AnnotColorSwatchPreset(name: "淡紫", hex: "#DA77F2"),
        AnnotColorSwatchPreset(name: "浅青柠", hex: "#C0EB75"),
        AnnotColorSwatchPreset(name: "杏桃", hex: "#FFC078"),
        AnnotColorSwatchPreset(name: "浅灰", hex: "#CED4DA"),
    ]

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("设置分组", selection: settingBinding(\.settingsTab)) {
                    ForEach(Self.settingsTabs) { tab in
                        Text(tab.label).tag(tab.id)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(appState.theme.surface)

                Divider()

                Form {
                    switch appState.settings.settingsTab {
                    case "annot":
                        annotTabSections
                    case "analyze":
                        analyzeTabSections
                    case "translate":
                        translateTabSections
                    case "chat":
                        chatTabSections
                    case "data":
                        dataTabSections
                    default:
                        readingTabSections
                    }
                }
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
                    appState.showToast("已导出 data.db", kind: "general")
                case .failure(let err):
                    appState.showToast("导出失败：\(err.localizedDescription)", kind: "general", isError: true)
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

    // MARK: - Tab 1: 阅读

    @ViewBuilder
    private var readingTabSections: some View {
        Section("界面主题") {
            Picker("外观模式", selection: settingBinding(\.colorMode)) {
                Text("跟随系统").tag("auto")
                Text("日间").tag("light")
                Text("夜间").tag("dark")
            }
            .pickerStyle(.segmented)

            Toggle("纸质界面配色", isOn: Binding(
                get: { appState.settings.uiPalette == "paper" },
                set: { isPaper in
                    appState.updateSettings { $0.uiPalette = isPaper ? "paper" : "default" }
                }
            ))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("主题强调色")
                        .font(.subheadline)
                    Spacer()
                    if let current = MudTheme.themeColorPresets.first(where: { $0.id == appState.settings.themeColor }) {
                        Text(current.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(MudTheme.themeColorPresets) { preset in
                        let selected = appState.settings.themeColor == preset.id
                        let swatch = appState.theme.isDark ? preset.darkColor : preset.lightColor
                        Button {
                            appState.updateSettings { $0.themeColor = preset.id }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(swatch)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle().stroke(
                                                selected ? appState.theme.ink : Color.primary.opacity(0.18),
                                                lineWidth: selected ? 2 : 1
                                            )
                                        )
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.caption2.bold())
                                            .foregroundStyle(appState.theme.onAccent)
                                    }
                                }
                                Text(preset.label)
                                    .font(.system(size: 10))
                                    .foregroundStyle(selected ? appState.theme.ink : appState.theme.muted)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }

        Section("PDF 与显示") {
            Toggle("PDF 纸色滤镜", isOn: settingBinding(\.pdfPaperTint))
            Toggle("PDF 反色", isOn: settingBinding(\.pdfInverted))
            Toggle("全界面图片反色", isOn: settingBinding(\.imageInverted))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("整体亮度")
                    Spacer()
                    Text("\(Int((appState.settings.pdfBrightness * 100).rounded()))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if appState.settings.pdfBrightness < 0.995 {
                        Button("重置") {
                            appState.updateSettings { $0.pdfBrightness = 1.0 }
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    }
                }
                Slider(value: settingBinding(\.pdfBrightness), in: 0.50...1.00, step: 0.01)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("页间距")
                    Spacer()
                    Text("\(appState.settings.pageGapPt) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { Double(appState.settings.pageGapPt) },
                        set: { val in
                            let snapped = Int((val / 4.0).rounded()) * 4
                            appState.updateSettings { $0.pageGapPt = min(max(snapped, 0), 160) }
                        }
                    ),
                    in: 0...160,
                    step: 4
                )
            }

            Toggle("显示折叠线", isOn: settingBinding(\.foldLinesVisible))
        }

        Section("引用条与跳转余量") {
            Toggle("显示左侧引用竖条", isOn: settingBinding(\.referenceBarLeft))
            Toggle("显示右侧引用竖条", isOn: settingBinding(\.referenceBarRight))
            Toggle("显示笔记引用标记", isOn: settingBinding(\.notesRefsVisible))
            Toggle("显示对话引用标记", isOn: settingBinding(\.chatRefsVisible))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("引用跳转纵向余量")
                    Spacer()
                    Text("\(appState.settings.referenceJumpMarginY)%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { Double(appState.settings.referenceJumpMarginY) },
                        set: { val in
                            appState.updateSettings { $0.referenceJumpMarginY = min(max(Int(val.rounded()), 0), 100) }
                        }
                    ),
                    in: 0...100,
                    step: 1
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("引用跳转横向余量")
                    Spacer()
                    Text("\(appState.settings.referenceJumpMarginX)%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { Double(appState.settings.referenceJumpMarginX) },
                        set: { val in
                            appState.updateSettings { $0.referenceJumpMarginX = min(max(Int(val.rounded()), 0), 100) }
                        }
                    ),
                    in: 0...100,
                    step: 1
                )
            }
        }

        Section("通知提示") {
            ForEach(AppSettings.allToastKinds) { item in
                Toggle(item.label, isOn: Binding(
                    get: { appState.settings.isToastEnabled(item.key) },
                    set: { enabled in
                        appState.updateSettings { $0.toastKinds[item.key] = enabled }
                    }
                ))
            }
        }

        ReaderToolbarSettings()
    }

    // MARK: - Tab 2: 注释

    @ViewBuilder
    private var annotTabSections: some View {
        Section("默认批注颜色") {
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
                                selected ? appState.theme.accentBg : appState.theme.elevatedBackground,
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

        Section("批注配色方案（实时同步数据库）") {
            ForEach(annotColors) { preset in
                annotColorEditorRow(preset)
            }
        }

        Section("Apple Pencil 手写") {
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
        }
    }

    private func annotColorEditorRow(_ preset: AnnotColorPreset) -> some View {
        let isExpanded = Binding<Bool>(
            get: { expandedAnnotColorId == preset.id },
            set: { open in
                expandedAnnotColorId = open ? preset.id : nil
            }
        )
        let hexBinding = Binding<String>(
            get: { annotHexInputs[preset.id] ?? preset.hexString },
            set: { annotHexInputs[preset.id] = $0 }
        )
        let opacityPct = Int((preset.opacity * 100.0).rounded())

        return DisclosureGroup(isExpanded: isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                // 15 色预设网格
                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Self.annotColorPresets) { item in
                        let rgb = AnnotColorPreset.rgbFromHex(item.hex) ?? [1, 0.9, 0.4]
                        let isCurrent = preset.hexString.caseInsensitiveCompare(item.hex) == .orderedSame
                        Button {
                            applyAnnotColorHex(id: preset.id, hex: item.hex)
                        } label: {
                            VStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(red: rgb[0], green: rgb[1], blue: rgb[2]))
                                    .frame(height: 24)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(
                                                isCurrent ? appState.theme.ink : Color.primary.opacity(0.18),
                                                lineWidth: isCurrent ? 2 : 1
                                            )
                                    )
                                Text(item.name)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)

                // Hex 输入框
                HStack(spacing: 8) {
                    Text("色值")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("#RRGGBB", text: hexBinding)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .font(.callout.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            applyAnnotColorHex(id: preset.id, hex: hexBinding.wrappedValue)
                        }
                    Button("应用") {
                        applyAnnotColorHex(id: preset.id, hex: hexBinding.wrappedValue)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if let err = annotHexErrors[preset.id] {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(appState.theme.danger)
                }

                // 5%-100% 不透明度滑块
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("不透明度")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(opacityPct)%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { Double(opacityPct) },
                            set: { val in
                                updateAnnotColorOpacity(id: preset.id, percent: Int(val.rounded()))
                            }
                        ),
                        in: 5...100,
                        step: 1
                    )
                }
            }
            .padding(.vertical, 6)
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(preset.swiftUIColor())
                    .frame(width: 28, height: 22)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(preset.opaqueColor.opacity(0.8), lineWidth: 1)
                    )
                Text("批注色 \(preset.id) · \(preset.name)")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(preset.hexString) · \(opacityPct)%")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Tab 3: 分析

    @ViewBuilder
    private var analyzeTabSections: some View {
        Section {
            Picker("文本层来源", selection: settingBinding(\.textSource)) {
                Text("自动").tag("auto")
                Text("原始文本").tag("native")
                Text("MinerU").tag("mineru")
            }
            .pickerStyle(.segmented)
        } header: {
            Text("文本层来源")
        } footer: {
            Text("自动：逐页检测，有原始文本用原始，否则使用版面分析结果。")
        }

        Section {
            Toggle("显示版面框", isOn: settingBinding(\.layoutBoxesVisible))
            Toggle("显示行框", isOn: settingBinding(\.mineruLines))
            Toggle("显示逐字框", isOn: settingBinding(\.charBoxes))
            Toggle("显示 CRAFT 检测框", isOn: settingBinding(\.craftBoxes))
            Toggle("文本选区按版面块着色", isOn: settingBinding(\.selLayoutColor))
            Toggle("框选区按版面块着色", isOn: settingBinding(\.marqueeLayoutColor))
            Toggle("标题块旁显示加入目录按钮", isOn: settingBinding(\.outlineButton))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("框选区透明度")
                    Spacer()
                    Text("\(appState.settings.marqueeAlpha)%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { Double(appState.settings.marqueeAlpha) },
                        set: { val in
                            appState.updateSettings { $0.marqueeAlpha = min(max(Int(val.rounded()), 1), 60) }
                        }
                    ),
                    in: 1...60,
                    step: 1
                )
            }
        } header: {
            Text("版面框显示")
        } footer: {
            Text("框选区域的填充透明度（1%–60%，默认 10%）。关闭版面框显示不影响点选块与目录按钮。")
        }
    }

    // MARK: - Tab 4: 翻译

    @ViewBuilder
    private var translateTabSections: some View {
        Section("译文显示与发送方式") {
            Toggle("显示译文", isOn: settingBinding(\.translateVisible))
            Toggle("显示译文折叠边线", isOn: settingBinding(\.translateFoldLinesVisible))
            Toggle("翻译时保护数学公式", isOn: settingBinding(\.protectFormulas))

            Picker("发送方式", selection: settingBinding(\.translateMode)) {
                Text("图片（视觉）").tag("image")
                Text("文本").tag("text")
            }
            .pickerStyle(.segmented)
        }

        Section {
            let columns = [GridItem(.adaptive(minimum: 120), spacing: 8)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(AppSettings.allTranslateBlockTypes) { item in
                    let active = appState.settings.translateBlockTypes.contains(item.key)
                    Button {
                        toggleTranslateBlockType(item.key)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: active ? "checkmark.square.fill" : "square")
                                .font(.caption)
                                .foregroundStyle(active ? appState.theme.accent : appState.theme.muted)
                            Text(item.label)
                                .font(.caption)
                                .foregroundStyle(active ? appState.theme.ink : appState.theme.muted)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            active ? appState.theme.accentBg : appState.theme.elevatedBackground,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(active ? appState.theme.accent.opacity(0.6) : appState.theme.borderColor, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("翻译版面块类型（已选 \(appState.settings.translateBlockTypes.count)/16）")
        } footer: {
            Text("至少保留 1 种版面块类型。仅在按版面块批量翻译或导出译文时生效。")
        }

        Section("翻译模型与提示词") {
            modelFieldRow(
                title: "独立翻译模型",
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

            promptEditorWithReset(
                title: "自定义翻译提示词",
                placeholder: "留空使用内置提示词（已处理公式、上下标与分段）",
                text: settingBinding(\.translatePrompt),
                resetLabel: "恢复内置",
                isDefault: appState.settings.translatePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                appState.updateSettings { $0.translatePrompt = "" }
            }
        }
    }

    // MARK: - Tab 5: 对话

    @ViewBuilder
    private var chatTabSections: some View {
        Section("模型接口配置") {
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

            if !fetchedModels.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索已拉取的模型（共 \(fetchedModels.count) 个）", text: $modelSearchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    if !modelSearchQuery.isEmpty {
                        Button {
                            modelSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        Section {
            modelFieldRow(title: "对话模型", placeholder: "deepseek-chat", text: settingBinding(\.chatModel))
            modelFieldRow(title: "翻译模型", placeholder: "deepseek-chat", text: settingBinding(\.translateModel))
            modelFieldRow(title: "生成目录", placeholder: "留空跟随对话模型", text: settingBinding(\.outlineModel))
            modelFieldRow(title: "笔记拟题", placeholder: "留空跟随对话模型", text: settingBinding(\.titleModel))
            modelFieldRow(title: "提取名词", placeholder: "留空跟随对话模型", text: settingBinding(\.conceptsModel))
            modelFieldRow(title: "图片识别", placeholder: "留空跟随对话模型", text: settingBinding(\.recognizeModel))

            VStack(alignment: .leading, spacing: 6) {
                Text("思考强度")
                    .font(.subheadline)
                Picker("思考强度", selection: settingBinding(\.chatReasoning)) {
                    Text("关闭").tag("off")
                    Text("低").tag("low")
                    Text("中").tag("medium")
                    Text("高").tag("high")
                }
                .pickerStyle(.segmented)
            }
        } header: {
            Text("任务模型分配")
        } footer: {
            Text("目录、拟题、名词与识别模型留空时，自动回退使用当前对话模型（\(appState.settings.chatModel)）。")
        }

        Section("交互行为") {
            VStack(alignment: .leading, spacing: 6) {
                Text("流式回答自动滚动")
                    .font(.subheadline)
                Picker("流式自动滚动", selection: settingBinding(\.chatAutoScroll)) {
                    Text("关闭").tag("off")
                    Text("问题置顶").tag("top")
                    Text("跟随底部").tag("follow")
                }
                .pickerStyle(.segmented)
            }

            Toggle("笔记默认只读", isOn: settingBinding(\.notesReadonly))
        }

        Section("提示词模板") {
            promptEditorWithReset(
                title: "对话系统提示词（chat.system）",
                placeholder: "（默认不加，可直接输入）",
                text: settingBinding(\.chatSystemPrompt),
                resetLabel: "恢复默认",
                isDefault: appState.settings.chatSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                appState.updateSettings { $0.chatSystemPrompt = "" }
            }

            promptEditorWithReset(
                title: "划词解释提示词（chat.explainPrompt）",
                placeholder: AppSettings.defaultExplainPrompt,
                text: settingBinding(\.chatExplainPrompt),
                resetLabel: "恢复默认",
                isDefault: appState.settings.chatExplainPrompt == AppSettings.defaultExplainPrompt
            ) {
                appState.updateSettings { $0.chatExplainPrompt = AppSettings.defaultExplainPrompt }
            }

            promptEditorWithReset(
                title: "图片识别提示词（chat.recognizePrompt）",
                placeholder: AppSettings.defaultRecognizePrompt,
                text: settingBinding(\.recognizePrompt),
                resetLabel: "恢复默认",
                isDefault: appState.settings.recognizePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ) {
                appState.updateSettings { $0.recognizePrompt = "" }
            }

            promptEditorWithReset(
                title: "笔记拟题提示词（notes.titlePrompt）",
                placeholder: AppSettings.defaultNotesTitlePrompt,
                text: settingBinding(\.notesTitlePrompt),
                resetLabel: "恢复默认",
                isDefault: appState.settings.notesTitlePrompt == AppSettings.defaultNotesTitlePrompt
            ) {
                appState.updateSettings { $0.notesTitlePrompt = AppSettings.defaultNotesTitlePrompt }
            }
        }
    }

    // MARK: - Tab 6: 数据

    @ViewBuilder
    private var dataTabSections: some View {
        offlineDictionarySection
        databaseInterchangeSection
    }

    private var offlineDictionarySection: some View {
        let sources = currentDictSources
        return Section("离线词典") {
            if sources.isEmpty {
                Text("未检测到 .mdx / .zim 词典文件。可在「离线词典」中导入，或放入文件 App → 我的 iPad → Mud → dict/ 目录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sources) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 10) {
                            Text(entry.id)
                            Text("\(entry.entryCount) 词条")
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
                appState.showToast("已重新扫描词典，共加载 \(appState.dictController.sources.count) 本", kind: "general")
            } label: {
                Label("重新扫描词典目录", systemImage: "arrow.clockwise")
            }
        }
    }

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

    // MARK: - Reusable Subviews

    private var filteredModels: [String] {
        let q = modelSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return fetchedModels }
        return fetchedModels.filter { $0.lowercased().contains(q) }
    }

    private func modelFieldRow(title: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .frame(maxWidth: 220)
            if !filteredModels.isEmpty {
                Menu {
                    if !text.wrappedValue.isEmpty && placeholder.contains("留空") {
                        Button("恢复跟随对话模型") {
                            text.wrappedValue = ""
                        }
                        Divider()
                    }
                    ForEach(filteredModels, id: \.self) { id in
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

    private func promptEditorWithReset(
        title: String,
        placeholder: String,
        text: Binding<String>,
        resetLabel: String,
        isDefault: Bool,
        onReset: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if !isDefault {
                    Button(resetLabel, action: onReset)
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
            }
            TextField(placeholder, text: text, axis: .vertical)
                .lineLimit(2...6)
                .font(.callout)
        }
        .padding(.vertical, 4)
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
        let colors = appState.readerRepo.loadAnnotColors()
        annotColors = colors
        for c in colors {
            annotHexInputs[c.id] = c.hexString
        }
        annotHexErrors.removeAll()
        dbStats = appState.workspaceRepo.getDatabaseStats()
        dictRevision += 1
    }

    private func applyAnnotColorHex(id: Int, hex: String) {
        guard let rgb = AnnotColorPreset.rgbFromHex(hex) else {
            annotHexErrors[id] = "请输入 6 位十六进制颜色（如 #FFE066）"
            return
        }
        annotHexErrors.removeValue(forKey: id)
        guard let idx = annotColors.firstIndex(where: { $0.id == id }) else { return }
        var updated = annotColors[idx]
        updated.rgb = rgb
        annotColors[idx] = updated
        annotHexInputs[id] = updated.hexString
        appState.readerRepo.saveAnnotColor(updated)
    }

    private func updateAnnotColorOpacity(id: Int, percent: Int) {
        let clamped = min(max(percent, 5), 100)
        guard let idx = annotColors.firstIndex(where: { $0.id == id }) else { return }
        var updated = annotColors[idx]
        updated.opacity = Double(clamped) / 100.0
        annotColors[idx] = updated
        appState.readerRepo.saveAnnotColor(updated)
    }

    private func toggleTranslateBlockType(_ key: String) {
        appState.updateSettings { s in
            var list = s.translateBlockTypes
            if let idx = list.firstIndex(of: key) {
                if list.count > 1 {
                    list.remove(at: idx)
                }
            } else {
                list.append(key)
            }
            s.translateBlockTypes = list
        }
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
                appState.showToast("已拉取 \(models.count) 个可用模型", kind: "models")
            } catch {
                isFetchingModels = false
                modelStatusText = error.localizedDescription
                appState.showToast("拉取模型失败：\(error.localizedDescription)", kind: "models", isError: true)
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
            appState.showToast("准备导出 data.db 失败：\(error.localizedDescription)", kind: "general", isError: true)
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
                    appState.showToast("所选文件不是有效的 SQLite data.db 数据库", kind: "general", isError: true)
                    return
                }
                stagedImportURL = tempURL
                stagedImportName = sourceURL.lastPathComponent
                showImportConfirm = true
            } catch {
                try? FileManager.default.removeItem(at: tempURL)
                appState.showToast("读取数据库文件失败：\(error.localizedDescription)", kind: "general", isError: true)
            }
        case .failure(let err):
            appState.showToast("选择文件失败：\(err.localizedDescription)", kind: "general", isError: true)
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
            appState.showToast("已导入 data.db，配置与数据已刷新", kind: "general")
        } catch {
            appState.showToast("导入 data.db 失败：\(error.localizedDescription)", kind: "general", isError: true)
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
