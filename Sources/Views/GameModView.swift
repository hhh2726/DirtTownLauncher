import SwiftUI

/// 本地 MOD 管理：对齐 DirtTownModLoader 的 mods/ 目录约定
/// （每个 MOD 一个文件夹或 zip；名称加 `_` 前缀表示禁用）。
struct GameModView: View {
    let game: GameItem

    @EnvironmentObject private var store: GameStore

    struct ModEntry: Identifiable {
        let id = UUID()
        var name: String
        var enabled: Bool
    }

    @State private var entries: [ModEntry] = []
    @State private var showRootPicker = false
    @State private var showModPicker = false
    @State private var message: String?

    private var current: GameItem {
        store.games.first(where: { $0.id == game.id }) ?? game
    }

    var body: some View {
        Form {
            directorySection
            modListSection
            linksSection
        }
        .navigationTitle("MOD 管理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .sheet(isPresented: $showRootPicker) {
            GameDocumentPicker(kind: .contentFolder) { urls in
                if let url = urls.first { handleRootPicked(url) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showModPicker) {
            GameDocumentPicker(kind: .modImport) { urls in
                if let url = urls.first { handleModImport(url) }
            }
            .ignoresSafeArea()
        }
        .alert("MOD 管理", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    // MARK: - Sections

    private var directorySection: some View {
        Section("游戏本体目录（mods 所在目录）") {
            if let name = current.pickedName {
                Text(name).font(.footnote)
            }

            if current.bookmarkData == nil {
                Text("尚未授权游戏目录。选择后会在其中定位或创建 mods 文件夹。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("选择游戏文件夹") { showRootPicker = true }
            } else {
                HStack {
                    Button("重新扫描") { refresh() }
                    Spacer()
                    Button("更换目录") { showRootPicker = true }
                        .font(.footnote)
                }
            }
        }
    }

    private var modListSection: some View {
        Section {
            if current.bookmarkData == nil {
                Text("选择游戏目录后可导入和启停 MOD。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if entries.isEmpty {
                Text("mods 文件夹为空。可导入 MOD 文件夹或 zip，也可以在「文件」App 中手动放入。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: entry.enabled ? "cube.box.fill" : "cube.box")
                            .foregroundStyle(entry.enabled ? Color.primary : Color.secondary)

                        Text(entry.name)
                            .font(.system(.footnote, design: .monospaced))
                            .lineLimit(2)
                            .foregroundStyle(entry.enabled ? .primary : .secondary)

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { entry.enabled },
                            set: { newValue in setEnabled(entry, enabled: newValue) }
                        ))
                        .labelsHidden()
                    }
                }
            }

            Button {
                showModPicker = true
            } label: {
                Label("导入 MOD 文件夹 / ZIP", systemImage: "square.and.arrow.down")
            }
            .disabled(current.bookmarkData == nil)
        } header: {
            Text("mods/ 中的内容")
        } footer: {
            Text("禁用原理是按加载器约定给名称加/去 `_` 前缀；需要先安装 DirtTownModLoader（version.dll）。若游戏更新后加载器失效，请到 Nexus/GitHub 更新版本。")
        }
    }

    private var linksSection: some View {
        Section("下载与目录说明") {
            Link("Dirt Town Nexus Mods",
                 destination: URL(string: "https://www.nexusmods.com/dirttown/mods")!)
            Link("DirtTownModLoader（GitHub）",
                 destination: URL(string: "https://github.com/veilednet/DirtTownModLoader")!)

            Text("Loader MOD（地图、代码 MOD 等）放在游戏本体根目录的 mods/；zip 可先在「文件」App 解压后再导入文件夹。禁用通过给名称加 `_` 前缀实现。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 文件操作

    private func handleRootPicked(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        var updated = current
        updated.bookmarkData = GameContentService.makeBookmark(for: url)
        updated.installedInApp = false
        updated.sharedRelativePath = ""
        updated.pickedName = url.lastPathComponent
        updated.contentRoot = ""
        if updated.name.trimmingCharacters(in: .whitespaces).isEmpty || updated.name == "新游戏" {
            updated.name = url.lastPathComponent
        }
        store.upsert(updated)
        refresh()
    }

    private func handleModImport(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        withModsDirectory { mods in
            let fileManager = FileManager.default
            var finalName = url.lastPathComponent
            var destination = mods.appendingPathComponent(finalName)

            if fileManager.fileExists(atPath: destination.path) {
                let stamp = Int(Date().timeIntervalSince1970)
                let ext = url.pathExtension
                let base = (finalName as NSString).deletingPathExtension
                finalName = ext.isEmpty ? "\(base)_\(stamp)" : "\(base)_\(stamp).\(ext)"
                destination = mods.appendingPathComponent(finalName)
            }

            try fileManager.copyItem(at: url, to: destination)
            message = "已导入 \(finalName)"
            refresh()
        }
    }

    private func setEnabled(_ entry: ModEntry, enabled: Bool) {
        withModsDirectory { mods in
            let oldName = entry.name
            var newName = oldName

            if enabled {
                if oldName.hasPrefix("_") {
                    newName = String(oldName.dropFirst())
                }
            } else if !oldName.hasPrefix("_") {
                newName = "_" + oldName
            }

            guard newName != oldName, !newName.isEmpty else { return }

            try FileManager.default.moveItem(
                at: mods.appendingPathComponent(oldName),
                to: mods.appendingPathComponent(newName)
            )
            refresh()
        }
    }

    private func refresh() {
        withModsDirectory(create: true) { mods in
            let items = try FileManager.default.contentsOfDirectory(
                at: mods,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            entries = items
                .filter { $0.lastPathComponent != ".DS_Store" }
                .map { url in
                    let name = url.lastPathComponent
                    return ModEntry(name: name, enabled: !name.hasPrefix("_"))
                }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    /// 访问书签并定位/创建 mods 目录；错误统一弹窗
    private func withModsDirectory(create: Bool = true, _ work: (URL) throws -> Void) {
        guard let bookmark = current.bookmarkData else {
            message = "请先选择游戏根目录。"
            return
        }

        do {
            let root = try GameContentService.access(bookmark: bookmark)
            defer { GameContentService.stopAccess(root) }

            let mods = root.appendingPathComponent("mods")
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: mods.path, isDirectory: &isDirectory)

            if !exists {
                if create {
                    try FileManager.default.createDirectory(
                        at: mods,
                        withIntermediateDirectories: true
                    )
                } else {
                    message = "mods 文件夹不存在。"
                    return
                }
            } else if !isDirectory.boolValue {
                message = "mods 已存在但它是一个文件，不是文件夹。"
                return
            }

            try work(mods)
        } catch {
            message = error.localizedDescription
        }
    }
}
