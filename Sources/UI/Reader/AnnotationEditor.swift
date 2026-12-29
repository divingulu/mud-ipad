import SwiftUI
import UIKit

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
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("第 \(original.pageIndex + 1) 页 · \(original.type)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = text
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(text.isEmpty)

                    Button(role: .destructive) {
                        text = ""
                    } label: {
                        Label("清空", systemImage: "xmark.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(text.isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()
                TextEditor(text: $text)
                    .padding()
            }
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
