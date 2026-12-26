import Combine
import SwiftUI

/// 标签管理：列出全部标签；删除标签只解除关联，不删除任何名片。
struct TagManagerView: View {

    let environment: AppEnvironment
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var screen: TagManagerScreenModel
    @State private var pendingDeletion: String?
    @State private var resultMessage: String?

    init(environment: AppEnvironment, onChanged: @escaping () -> Void) {
        self.environment = environment
        self.onChanged = onChanged
        _screen = StateObject(wrappedValue: TagManagerScreenModel(environment: environment))
    }

    var body: some View {
        NavigationStack {
            List {
                if let resultMessage {
                    Section {
                        Text(resultMessage)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("tags.resultMessage")
                    }
                }

                if screen.tags.isEmpty {
                    Section {
                        Text("暂无标签。可在名片详情里创建标签。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("tags.emptyState")
                    }
                } else {
                    Section("全部标签") {
                        ForEach(screen.tags, id: \.self) { tag in
                            HStack {
                                Text(tag)
                                Spacer(minLength: 12)
                                Button(role: .destructive) {
                                    pendingDeletion = tag
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除标签 \(tag)")
                                .accessibilityIdentifier("tags.delete.\(tag)")
                            }
                            .accessibilityIdentifier("tags.row.\(tag)")
                        }
                    }
                }
            }
            .navigationTitle("标签管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("tags.doneButton")
                }
            }
            .task { screen.loadIfNeeded() }
            .confirmationDialog(
                "删除标签？",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { newValue in
                        if !newValue {
                            pendingDeletion = nil
                        }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button("删除标签", role: .destructive) {
                    guard let tag = pendingDeletion else {
                        return
                    }
                    pendingDeletion = nil
                    screen.deleteTag(tag) { report in
                        onChanged()
                        if report.isComplete {
                            resultMessage = nil
                        } else {
                            resultMessage = "有 \(report.failedCardIDs.count) 张名片未能解除标签「\(report.tag)」，可稍后重试。"
                        }
                    }
                }
                .accessibilityIdentifier("tags.confirmDeleteButton")
                Button("取消", role: .cancel) { pendingDeletion = nil }
            } message: {
                Text("删除标签只会解除全部名片上的该标签，名片本身不会被删除。")
            }
        }
    }
}

/// 标签管理桥接：界面只转发动作。
final class TagManagerScreenModel: ObservableObject {

    @Published private(set) var tags: [String] = []

    private let model: TagLibraryViewModel
    private var didLoad = false

    init(environment: AppEnvironment) {
        let model = TagLibraryViewModel(repository: environment.repository)
        self.model = model
        model.onChange = { [weak self] in
            guard let self else {
                return
            }
            self.tags = self.model.tags
        }
    }

    func loadIfNeeded() {
        guard !didLoad else {
            return
        }
        didLoad = true
        model.load()
    }

    func deleteTag(_ tag: String, completion: @escaping (TagDeletionReport) -> Void) {
        model.deleteTagEverywhere(tag) { report in
            completion(report)
        }
    }
}
