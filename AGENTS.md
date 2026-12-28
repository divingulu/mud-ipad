# mud-ipad 开发约定

## 定位与目标

- 纯原生 Swift / SwiftUI / UIKit 的 iPadOS 阅读器（仅针对 iPad：`TARGETED_DEVICE_FAMILY = 2`，最低 iPadOS 17.0）。
- 工程文件由 `project.yml` 经 XcodeGen 生成，不手工提交 `.xcodeproj`；所有源码与资源归属见 `Sources/` 与 `Resources/`。
- 界面文案采用直白功能命名（如「对话」「翻译」「生成目录」「提取名词」「拟题」），不加宣传性前缀。

## 数据兼容与几何契约

- 私有数据目录位于应用 `Documents/`（已开启「文件」App 共享）：`data.db`、`samples/`、`dict/`。
- `Sources/Data/MudDatabase.swift` 完整维护 mud 全部 33 张业务表结构；写回 `session`、`folds`、`chat_messages.parts_json`、`concept_layouts` 时必须无损合并已有未知字段，禁止覆盖丢失桌面端或 Android 原生端字段。
- 所有持久化坐标（批注 `quads`、手写 `mud-ink:`、折叠/译文 `folds`、版面框 `layouts`、名词定义 `rects`、引用锚点 `chat_anchors`/`note_links`）一律使用 **PDF 页内 pt、自顶向下** 坐标系；与 `PDFKit`/`CoreGraphics` 交互时在 `Sources/PDF/PdfEngine.swift` 内完成与左下原点坐标系的双向转换。
- 绝不在本仓库提交真实用户 `data.db`、私有 PDF 或 API 密钥。

## 构建与验证入口

- 云端 CI：`.github/workflows/build-ipa.yml`（macOS runner）自动执行：
  1. `xcodegen generate` 生成 `Mud.xcodeproj`
  2. `xcodebuild test` 在 iPad 模拟器上运行 `MudTests`
  3. `xcodebuild build` 生成 `arm64` Release 无签名 `.app` 并打包为标准无签名 `Mud-iPad-unsigned.ipa`（适配万能签等重签工具）
  4. 上传 Actions Artifact，并在 `workflow_dispatch` / tag / release 场景自动发布到 GitHub Releases。
