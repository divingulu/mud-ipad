# Mud for iPad

纯原生 Swift（SwiftUI + UIKit + PDFKit + SQLite3）开发的 iPadOS 本地优先 PDF 阅读器，完整兼容 Mud 桌面端与 Android 原生版的 `data.db`（33 张业务表），通过 GitHub Actions 云端自动构建无签名 `.ipa`。

## 核心能力

- **跨端数据互通**：内置与 Mud 桌面端一致的 33 张 SQLite 表结构，支持在「设置」或系统「文件」App（`我的 iPad / Mud`）直接导入导出 `data.db`、PDF 文献与离线词典。
- **iPad 原生 PDF 阅读与双栏**：连续滚动画布、单/双栏分屏阅读、适宽/缩放锁定、页边裁剪、纸色/反色/亮度调节、页内及跨书全文搜索（兼容已有 OCR `layouts` 缓存）。
- **版面识别**：浏览模式下双击页面选中整块，不必先显示版面框。优先使用已有版面数据，缺页时按 PDF 文字行分块，无文字层时使用设备端 Vision 识别中英文。新识别只生成文字块，不替代桌面端的图表、公式分类。可截取整框、添加方框注释或将文字加入目录。
- **批注、Apple Pencil 手写与折叠**：选中普通批注后可编辑文字。支持高亮/下划线/波浪线/方框批注、Apple Pencil 压感手写（兼容 `mud-ink:` 跨端格式、仅笔模式、橡皮整笔擦除、撤销/重做）、区域折叠与插空译文显示。
- **多方案目录与侧栏**：内置 PDF 目录与 `outline_sets` 多方案切换、长按节点编辑标题和页码、添加子目录（内置目录另存副本）、按正文/接口生成目录、缩略图导航、批注管理。
- **工作区扩展面板**：
  - **笔记**：Markdown 笔记、自动保存草稿、双向页码引文、自动拟题；
  - **对话**：直连 OpenAI 兼容 / DeepSeek SSE 流式对话（支持思考过程折叠与页面截图引用）；
  - **翻译**：选区/本页/范围翻译、LaTeX 公式保护与还原、导出译文 PDF 入书库；
  - **独立白板**：无限画布摆放对话卡片，拖拽与缩放并跳回原文；
  - **名词图谱**：按页提取概念与关系、别名合并、重要度分级与画布/列表双视图；
  - **离线查词**：原生解析 MDict（`.mdx`/`.mdd`，支持 RIPEMD-128 解密与 zlib）并在离线沙盒 `WKWebView` 中渲染原版排版。

## 下载与使用万能签安装

1. 打开本仓库的 **[Releases](../../releases)** 页面（或最新一次成功的 **[Actions](../../actions)** 构建产物），直接用 iPad Safari 下载 `Mud-iPad-unsigned.ipa`。
2. 在 iPad 上打开**万能签**，导入下载的 `Mud-iPad-unsigned.ipa`。
3. 选择你的个人/企业证书与描述文件完成签名并安装即可。
4. 安装后，可在系统「文件」App →「我的 iPad」→「Mud」目录直接放 PDF 到 `samples/`、放 `.mdx`/`.mdd` 词典到 `dict/`，或在应用内「设置 → 数据管理」导入导出 `data.db`。

## 构建说明（CI / macOS）

```bash
brew install xcodegen
xcodegen generate

# 在 iPad 模拟器运行单元测试
xcodebuild test \
  -project Mud.xcodeproj \
  -scheme Mud \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)' \
  CODE_SIGNING_ALLOWED=NO

# 构建无签名 Release IPA
xcodebuild build \
  -project Mud.xcodeproj \
  -scheme Mud \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""

mkdir -p build/Payload
cp -R build/DerivedData/Build/Products/Release-iphoneos/Mud.app build/Payload/
(cd build && zip -qry Mud-iPad-unsigned.ipa Payload)
```

## 许可协议

AGPL-3.0-or-later
