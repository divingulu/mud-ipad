import SwiftUI

struct AnnotationEditor: View {
    let original: StoredAnnot
    @ObservedObject var viewModel: ReaderViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var failed = false

    init(original: StoredAnnot, viewModel: ReaderViewModel) {
        self.original = original
        self.viewModel = viewModel
        _text = State(initialValue: original.contents)
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .padding()
                .navigationTitle("编辑注释")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if viewModel.editAnnotation(original, text: text) { dismiss() }
                            else { failed = true }
                        }
                        .disabled(text == original.contents || text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("mud-"))
                    }
                }
                .alert("未能保存，请确认注释未被修改", isPresented: $failed) {
                    Button("确定", role: .cancel) {}
                }
        }
    }
}
