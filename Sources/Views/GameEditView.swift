import SwiftUI

struct GameEditView: View {
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss

    private let isNew: Bool
    @State private var draft: GameItem
    @State private var showFolderPicker = false
    @State private var showFilePicker = false
    @State private var requiredText: String
    @State private var pickerMessage: String?

    init(game: GameItem, isNew: Bool) {
        self.isNew = isNew
        _draft = State(initialValue: game)
        _requiredText = State(initialValue: game.requiredFiles.joined(separator: "\n"))
    }

    var body: some View {
        NavigationView {
            Form {
                importSection
                basicSection
                performanceSection
                schemeSection
                notesSection
            }
            .navigationTitle(isNew ? "添加游戏" : "编辑游戏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }
                        .font(.headline)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $showFolderPicker) {
                GameDocumentPicker(kind: .contentFolder) { urls in
                    if let url = urls.first { handlePicked(url) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showFilePicker) {
                GameDocumentPicker(kind: .contentFiles) { urls in
                    handleFiles(urls)
                }
                .ignoresSafeArea()
            }
            .alert("导入结果", isPresented: Binding(
                get: { pickerMessage != nil },
                set: { if !$0 { pickerMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(pickerMessage ?? "")
            }
        }
        .navigationViewStyle(.stack)
    }

    private var importSection: some View {
        Section {
            Button {
                showFolderPicker = true
            } label: {
                Label("选择游戏本体文件夹", systemImage: "folder")
            }
            Button {
                showFilePicker = true
            } label: {
                Label("多选本体文件（复制到启动器）", systemImage: "doc.on.doc")
            }

            if let picked = draft.pickedName {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(picked).font(.footnote).lineLimit(2)
                }
            }
            if draft.installedInApp {
                Text("本体已复制到启动器沙盒内，可随 App 一起长期保存。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text("导入后启动器会自动扫描文件并识别清单；若本体在子目录里，可填写下方「本体子目录」。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } header: {
            Text("游戏本体")
        }
    }

    private var basicSection: some View {
        Section("基本信息") {
            TextField("游戏名称", text: $draft.name)
            TextField("版本（可选）", text: $draft.version)
            TextField("本体子目录（根目录留空）", text: $draft.contentRoot)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            TextField("启动参数（可选）", text: $draft.arguments)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("必需文件（每行一个，可选，用于识别校验）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $requiredText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 64)
                    .border(Color.secondary.opacity(0.25), width: 1)
            }
        }
    }

    private var performanceSection: some View {
        Section {
            Picker("一键档位", selection: Binding(
                get: { PerformancePreset.allCases.first { $0.profile == draft.profile } ?? .iphone11Balanced },
                set: { draft.profile = $0.profile }
            )) {
                ForEach(PerformancePreset.allCases) { Text($0.title).tag($0) }
            }
            .font(.footnote)

            Picker("目标帧率", selection: $draft.profile.targetFPS) {
                ForEach([20, 24, 30, 40, 60], id: \.self) { Text("\($0) FPS").tag($0) }
            }
            .font(.footnote)

            VStack(alignment: .leading) {
                HStack {
                    Text("渲染比例").font(.footnote)
                    Spacer()
                    Text("\(Int(draft.profile.renderScale * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Slider(value: $draft.profile.renderScale, in: 0.4...1.0, step: 0.05)
            }

            Picker("纹理预算", selection: $draft.profile.textureBudgetMB) {
                ForEach([256, 384, 512, 768, 1024], id: \.self) { Text("\($0) MB").tag($0) }
            }
            .font(.footnote)

            Stepper("核心内存预算 \(draft.profile.memoryBudgetMB) MB",
                    value: $draft.profile.memoryBudgetMB, in: 800...3500, step: 100)
                .font(.footnote)
        } header: {
            Text("iPhone 11 / 4GB 档位")
        } footer: {
            Text("档位参数会写入 dirtlauncher.json，并在拉起核心时通过 URL 传递帧率与内存预算。")
        }
    }

    private var schemeSection: some View {
        Section {
            TextField("核心 URL Scheme 模板（留空用全局默认）", text: $draft.schemeTemplate)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            Text("占位符：\(GameItem.urlPlaceholders.joined(separator: " "))。默认：\(GameItem.defaultSchemeTemplate)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } header: {
            Text("核心启动接口")
        }
    }

    private var notesSection: some View {
        Section("备注") {
            TextEditor(text: $draft.notes)
                .frame(minHeight: 72)
        }
    }

    // MARK: - 导入

    private func handlePicked(_ url: URL) {
        guard let imported = GameContentService.importGame(from: url) else {
            pickerMessage = "无法读取所选文件夹，请确认本体在“我的 iPhone”并已下载到本地。"
            return
        }
        draft.id = imported.id
        draft.bookmarkData = imported.bookmarkData
        draft.installedInApp = imported.installedInApp
        draft.sharedRelativePath = imported.sharedRelativePath
        draft.contentRoot = imported.contentRoot
        draft.pickedName = imported.pickedName
        draft.profile = imported.profile
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.name == "新游戏" {
            draft.name = imported.name
        }
        let probe = GameContentService.probe(game: draft)
        pickerMessage = "\(probe.statusText)\n\(probe.fileCount) 个文件 · \(GameContentService.sizeText(probe.totalBytes))"
    }

    private func handleFiles(_ urls: [URL]) {
        let name = urls.first?.deletingPathExtension().lastPathComponent ?? "游戏本体"
        guard let imported = GameContentService.importFiles(urls, name: name) else {
            pickerMessage = "复制本体文件失败，请检查存储空间。"
            return
        }
        draft.bookmarkData = nil
        draft.installedInApp = true
        draft.sharedRelativePath = ""
        draft.contentRoot = ""
        draft.pickedName = imported.pickedName
        if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.name == "新游戏" {
            draft.name = name
        }
        pickerMessage = "已复制 \(urls.count) 个本体文件到启动器沙盒。"
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.version = draft.version.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.contentRoot = draft.contentRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.arguments = draft.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.requiredFiles = requiredText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        store.upsert(draft)
        dismiss()
    }
}
