import Foundation

public struct StreamChunk: Equatable {
    public let textDelta: String
    public let reasoningDelta: String

    public init(textDelta: String = "", reasoningDelta: String = "") {
        self.textDelta = textDelta
        self.reasoningDelta = reasoningDelta
    }
}

public struct ExtractedConceptsResult {
    public let definitions: [ConceptDefinition]
    public let relations: [ConceptRelation]
}

public enum LlmError: LocalizedError {
    case missingApiKey
    case invalidEndpoint
    case httpError(Int, String)
    case parseFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingApiKey: return "请先在「设置 → 模型」中填写 API Key"
        case .invalidEndpoint: return "模型接口地址无效"
        case .httpError(let code, let body): return "HTTP \(code): \(body.prefix(240))"
        case .parseFailed(let msg): return "解析响应失败: \(msg)"
        }
    }
}

/// 原生 OpenAI / DeepSeek 兼容 HTTP + SSE 流式客户端。
public enum LlmClient {
    /// 分任务模型选取辅助方法：优先使用任务覆盖模型，为空时回退到 fallback（若均为空则回退 `deepseek-chat`）。
    public static func resolveModel(override: String, fallback: String) -> String {
        let cleanOverride = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanOverride.isEmpty {
            return cleanOverride
        }
        let cleanFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanFallback.isEmpty ? "deepseek-chat" : cleanFallback
    }

    public static func parseSseLine(_ line: String) -> StreamChunk? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty, payload != "[DONE]" else { return nil }
        guard let obj = MudJSON.parseDict(payload),
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first,
              let delta = first["delta"] as? [String: Any] else { return nil }
        let content = (delta["content"] as? String) ?? ""
        let reasoning = (delta["reasoning_content"] as? String) ?? ""
        if content.isEmpty && reasoning.isEmpty { return nil }
        return StreamChunk(textDelta: content, reasoningDelta: reasoning)
    }

    public static func listModels(baseUrl: String, apiKey: String) async throws -> [String] {
        let endpoint = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/models"
        guard let url = URL(string: endpoint) else { throw LlmError.invalidEndpoint }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty {
            req.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw LlmError.httpError(code, String(data: data, encoding: .utf8) ?? "")
        }
        let raw = String(data: data, encoding: .utf8)
        let arr = (MudJSON.parseDict(raw)?["data"] as? [[String: Any]]) ?? []
        return arr.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }.sorted()
    }

    public static func streamChat(
        settings: AppSettings,
        history: [ChatMessage],
        onDelta: @escaping @Sendable (StreamChunk) -> Void
    ) async throws -> (text: String, reasoning: String) {
        guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LlmError.missingApiKey
        }
        var messages: [[String: Any]] = []
        if !settings.chatSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append(["role": "system", "content": settings.chatSystemPrompt])
        }
        for msg in history {
            let textBody = msg.parts.filter { $0.type == "text" }.map { $0.text }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let images = msg.parts.compactMap { $0.imageBase64 }
            if !images.isEmpty && msg.role == "user" {
                var contentArr: [[String: Any]] = []
                if !textBody.isEmpty {
                    contentArr.append(["type": "text", "text": textBody])
                }
                for img in images {
                    let dataUri = normalizeImageDataURI(img)
                    contentArr.append([
                        "type": "image_url",
                        "image_url": ["url": dataUri],
                    ])
                }
                messages.append(["role": msg.role, "content": contentArr])
            } else if !textBody.isEmpty {
                messages.append(["role": msg.role, "content": textBody])
            }
        }
        return try await streamCompletion(
            baseUrl: settings.apiBaseUrl,
            apiKey: settings.apiKey,
            model: resolveModel(override: settings.chatModel, fallback: "deepseek-chat"),
            messages: messages,
            reasoningEffort: settings.chatReasoning,
            onDelta: onDelta
        )
    }

    public static func translateText(
        settings: AppSettings,
        sourceText: String,
        onDelta: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LlmError.missingApiKey
        }
        let protected = settings.protectFormulas
            ? FormulaProtector.protect(sourceText)
            : ProtectedText(masked: sourceText, tokens: [])

        let customPrompt = settings.translatePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let sysPrompt: String
        if !customPrompt.isEmpty {
            sysPrompt = customPrompt
        } else {
            let formulaRule = protected.tokens.isEmpty
                ? ""
                : "原文中的 {{M0}}、{{M1}} 等占位符代表数学公式，必须原样保留，不要修改或删除。"
            sysPrompt = "你是严谨的学术文献翻译助手。请将用户输入精准、流畅地翻译为\(settings.translateTargetLang)，只输出译文本身，不要加额外解释。\(formulaRule)"
        }
        let messages: [[String: Any]] = [
            ["role": "system", "content": sysPrompt],
            ["role": "user", "content": protected.masked],
        ]
        let result = try await streamCompletion(
            baseUrl: settings.apiBaseUrl,
            apiKey: settings.apiKey,
            model: resolveModel(override: settings.translateModel, fallback: settings.chatModel),
            messages: messages,
            reasoningEffort: "off",
            onDelta: { chunk in
                if !chunk.textDelta.isEmpty {
                    onDelta(chunk.textDelta)
                }
            }
        )
        return FormulaProtector.restore(result.text, tokens: protected.tokens)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 图片选区 / 扫描页视觉直译（OpenAI Vision multimodal `image_url` data URI）。
    public static func streamTranslateImage(
        imageBase64: String,
        targetLang: String? = nil,
        prompt: String? = nil,
        settings: AppSettings,
        onDelta: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> String {
        guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LlmError.missingApiKey
        }
        let resolvedLang = (targetLang ?? settings.translateTargetLang)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLang = resolvedLang.isEmpty ? "中文" : resolvedLang
        let customPrompt = (prompt ?? settings.translatePrompt)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction: String
        if !customPrompt.isEmpty {
            instruction = customPrompt
        } else {
            instruction = "你是严谨的学术文献视觉翻译助手。请直接阅读图片中的全部文字与公式，按原有阅读顺序精准、流畅地翻译为\(effectiveLang)。数学公式请使用 LaTeX（$...$ 或 $$...$$）保留，表格使用 Markdown；只输出译文本身，不要添加额外说明。"
        }

        let dataUri = normalizeImageDataURI(imageBase64)
        let userContent: [[String: Any]] = [
            ["type": "text", "text": instruction],
            [
                "type": "image_url",
                "image_url": ["url": dataUri],
            ],
        ]
        let messages: [[String: Any]] = [
            ["role": "user", "content": userContent],
        ]
        let model = resolveModel(override: settings.translateModel, fallback: settings.chatModel)
        let result = try await streamCompletion(
            baseUrl: settings.apiBaseUrl,
            apiKey: settings.apiKey,
            model: model,
            messages: messages,
            reasoningEffort: "off",
            onDelta: { chunk in
                if !chunk.textDelta.isEmpty {
                    onDelta(chunk.textDelta)
                }
            }
        )
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func generateNoteTitle(settings: AppSettings, contentMd: String) async throws -> String {
        guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LlmError.missingApiKey
        }
        let messages: [[String: Any]] = [
            ["role": "system", "content": settings.notesTitlePrompt],
            ["role": "user", "content": String(contentMd.prefix(3000))],
        ]
        let (text, _) = try await streamCompletion(
            baseUrl: settings.apiBaseUrl,
            apiKey: settings.apiKey,
            model: resolveModel(override: settings.titleModel, fallback: settings.chatModel),
            messages: messages,
            reasoningEffort: "off",
            onDelta: { _ in }
        )
        return text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'《》")))
    }

    public static func generateOutline(settings: AppSettings, sampledPages: [(page: Int, text: String)]) async throws -> [OutlineNode] {
        guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LlmError.missingApiKey
        }
        let digest = sampledPages.map { "【第 \($0.page + 1) 页】\n\($0.text.prefix(500))" }.joined(separator: "\n\n")
        let prompt = """
        根据以下 PDF 页面摘要提取文档目录结构。
        只返回严格 JSON 数组，不要包含 markdown 代码块，格式：
        [{"title":"章节名","page":0,"children":[{"title":"小节名","page":2}]}]
        其中 page 为从 0 开始的页码整数。
        """
        let messages: [[String: Any]] = [
            ["role": "system", "content": prompt],
            ["role": "user", "content": String(digest.prefix(10000))],
        ]
        let (raw, _) = try await streamCompletion(
            baseUrl: settings.apiBaseUrl,
            apiKey: settings.apiKey,
            model: resolveModel(override: settings.outlineModel, fallback: settings.chatModel),
            messages: messages,
            reasoningEffort: "off",
            onDelta: { _ in }
        )
        let cleaned = stripMarkdownCodeFence(raw)
        let nodes = ReaderRepo.parseOutlineNodes(cleaned)
        guard !nodes.isEmpty else { throw LlmError.parseFailed("未解析出有效目录条目") }
        return nodes
    }

    public static func extractConcepts(settings: AppSettings, pageIndex: Int, pageText: String) async throws -> ExtractedConceptsResult {
        guard !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LlmError.missingApiKey
        }
        let prompt = """
        从以下文档第 \(pageIndex + 1) 页文本中提取核心名词/概念及其定义句与相互关系。
        只返回严格 JSON 对象，不要包含 markdown 代码块，格式如下：
        {"concepts":[{"name":"名词","quote":"原文中相关句子或定义"}],"relations":[{"source":"名词A","target":"名词B","label":"关系","reason":"依据"}]}
        最多提取 8 个核心概念。
        """
        let messages: [[String: Any]] = [
            ["role": "system", "content": prompt],
            ["role": "user", "content": String(pageText.prefix(6000))],
        ]
        let (raw, _) = try await streamCompletion(
            baseUrl: settings.apiBaseUrl,
            apiKey: settings.apiKey,
            model: resolveModel(override: settings.conceptsModel, fallback: settings.chatModel),
            messages: messages,
            reasoningEffort: "off",
            onDelta: { _ in }
        )
        let cleaned = stripMarkdownCodeFence(raw)
        guard let obj = MudJSON.parseDict(cleaned) else {
            throw LlmError.parseFailed("模型返回非合法 JSON")
        }
        let cArr = (obj["concepts"] as? [[String: Any]]) ?? []
        let rArr = (obj["relations"] as? [[String: Any]]) ?? []
        let defs: [ConceptDefinition] = cArr.compactMap { o in
            let name = ((o["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let quote = ((o["quote"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ConceptDefinition(name: name, page: pageIndex, rects: [], quote: quote, mention: false)
        }
        let rels: [ConceptRelation] = rArr.compactMap { o in
            let s = ((o["source"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let t = ((o["target"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let l = ((o["label"] as? String) ?? "相关").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, !t.isEmpty, s != t else { return nil }
            return ConceptRelation(
                source: s,
                target: t,
                label: l.isEmpty ? "相关" : l,
                reason: ((o["reason"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return ExtractedConceptsResult(definitions: defs, relations: rels)
    }

    private static func normalizeImageDataURI(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("data:image/") {
            return trimmed
        }
        let clean = trimmed
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        return "data:image/png;base64,\(clean)"
    }

    private static func streamCompletion(
        baseUrl: String,
        apiKey: String,
        model: String,
        messages: [[String: Any]],
        reasoningEffort: String,
        onDelta: @escaping @Sendable (StreamChunk) -> Void
    ) async throws -> (text: String, reasoning: String) {
        let endpoint = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions"
        guard let url = URL(string: endpoint) else { throw LlmError.invalidEndpoint }

        var payload: [String: Any] = [
            "model": model.isEmpty ? "deepseek-chat" : model,
            "stream": true,
            "messages": messages,
        ]
        if ["low", "medium", "high", "xhigh"].contains(reasoningEffort) {
            payload["reasoning_effort"] = reasoningEffort
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200...299).contains(code) {
            var errText = ""
            for try await line in bytes.lines {
                errText += line
                if errText.count > 400 { break }
            }
            throw LlmError.httpError(code, errText)
        }

        var textAcc = ""
        var reasonAcc = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let chunk = parseSseLine(line) else { continue }
            if !chunk.textDelta.isEmpty { textAcc.append(chunk.textDelta) }
            if !chunk.reasoningDelta.isEmpty { reasonAcc.append(chunk.reasoningDelta) }
            onDelta(chunk)
        }
        return (textAcc, reasonAcc)
    }

    private static func stripMarkdownCodeFence(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```json") { s = String(s.dropFirst(7)) }
        else if s.hasPrefix("```") { s = String(s.dropFirst(3)) }
        if s.hasSuffix("```") { s = String(s.dropLast(3)) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
