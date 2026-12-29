import SwiftUI

struct OutlineEdit: Identifiable {
    let node: OutlineNode
    let setID: String?
    let addChild: Bool
    var id: String { node.id }

    func apply(to nodes: inout [OutlineNode], title: String, page: Int) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == node.id {
                if addChild {
                    nodes[i].children.append(OutlineNode(title: title, page: page))
                    nodes[i].open = true
                } else {
                    nodes[i].title = title
                    if nodes[i].page != page {
                        nodes[i].page = page
                        nodes[i].y = nil
                        nodes[i].uri = nil
                    }
                }
                return true
            }
            if apply(to: &nodes[i].children, title: title, page: page) { return true }
        }
        return false
    }
}

struct OutlineEditor: View {
    let edit: OutlineEdit
    @ObservedObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var page: String
    @State private var failed = false

    init(edit: OutlineEdit, viewModel: ReaderViewModel) {
        self.edit = edit
        self.viewModel = viewModel
        _title = State(initialValue: edit.addChild ? "" : edit.node.title)
        _page = State(initialValue: String((edit.addChild ? viewModel.currentPage : edit.node.page) + 1))
    }

    var body: some View {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = Int(page) ?? 0
        return NavigationStack {
            Form {
                if edit.addChild { Text("上级：\(edit.node.title)") }
                TextField("标题", text: $title, axis: .vertical)
                LabeledContent("页码（共 \(viewModel.pageCount) 页）") {
                    TextField("页码", text: $page).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                }
                Button("使用当前页（第 \(viewModel.currentPage + 1) 页）") { page = String(viewModel.currentPage + 1) }
                if let uri = edit.node.uri, uri.hasPrefix("mud-img:") {
                    LabeledContent("类型") {
                        Text("截图目录项").foregroundStyle(.secondary)
                    }
                }
                if edit.setID == nil { Text("将另存为自定义目录，不修改 PDF 内置目录。").foregroundStyle(.secondary) }
            }
            .navigationTitle(edit.addChild ? "添加子目录" : "编辑目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if viewModel.applyOutlineEdit(edit, title: clean, page: number - 1) { dismiss() }
                        else { failed = true }
                    }
                    .disabled(clean.isEmpty || number < 1 || number > viewModel.pageCount)
                }
            }
            .alert("目录已变更，请重新选择节点", isPresented: $failed) { Button("确定", role: .cancel) {} }
        }
    }
}
