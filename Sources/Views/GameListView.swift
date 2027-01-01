import SwiftUI

struct GameListView: View {
    @EnvironmentObject private var store: GameStore
    @ObservedObject private var steam = SteamAuthService.shared
    @AppStorage("defaultSchemeTemplate") private var defaultScheme: String = GameItem.defaultSchemeTemplate

    @State private var showAdd = false
    @State private var showFolderPicker = false
    @State private var showFilePicker = false
    @State private var showSettings = false
    @State private var importMessage: String?
    @State private var toast: String?

    var body: some View {
        NavigationView {
            Group {
                if store.games.isEmpty {
                    emptyState
                } else {
                    gameList
                }
            }
            .navigationTitle("泥土启动器")
            .onAppear(perform: autoImport)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                autoImport()
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置、Steam 联机登录与 4GB 优化")
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showFolderPicker = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .accessibilityLabel("导入游戏本体文件夹")

                    Button {
                        showAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("手动添加游戏")
                }
            }
            .sheet(isPresented: $showAdd) {
                GameEditView(game: GameItem(name: "新游戏"), isNew: true)
            }
            .sheet(isPresented: $showFolderPicker) {
                GameDocumentPicker(
                    kind: .contentFolder,
                    onPick: { urls in
                        if let url = urls.first { handleFolderImport(url) }
                    },
                    onCancel: {
                        importMessage = "没有收到选中的文件夹。\n\n请退到 Dirt Town 文件夹的上一级，点一下 Dirt Town 文件夹让它高亮，再点右上角「打开」；或把 Dirt Town 文件夹复制到「文件 → 我的 iPhone → 泥土启动器」，回到启动器会自动识别。"
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showFilePicker) {
                GameDocumentPicker(kind: .contentFiles) { urls in
                    handleFilesImport(urls)
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(defaultScheme: $defaultScheme)
            }
            .alert("导入结果", isPresented: Binding(
                get: { importMessage != nil },
                set: { if !$0 { importMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importMessage ?? "")
            }
        }
        .navigationViewStyle(.stack)
        .overlay(alignment: .bottom) {
            if let message = toast {
                Text(message)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.bottom, 24)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var gameList: some View {
        List {
            Section {
                ForEach(store.games) { game in
                    NavigationLink {
                        GameDetailView(game: game, defaultScheme: defaultScheme)
                    } label: {
                        row(game)
                    }
                }
                .onDelete(perform: store.delete)
            } footer: {
                Text("导入游戏本体后自动识别，点右侧 ▶ 启动；默认套用 iPhone 11 / 4GB 优化档。")
            }

            Section("如何把电脑导出的游戏放进 iPhone") {
                Text("1. 电脑导出 Dirt Town 完整文件夹（含 dirttown.exe 与 data.pack），可压缩成 zip 传输。\n2. 手机收到后，在「文件」App 长按 zip → 解压，得到 Dirt Town 文件夹。\n3. 二选一：① 把 Dirt Town 文件夹复制到「我的 iPhone → 泥土启动器」，回到本 App 自动识别；② 点右上角文件夹图标，选中 Dirt Town 文件夹（或在文件夹内部直接点「打开」），启动器会自动复制并永久保存。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ game: GameItem) -> some View {
        let probe = GameContentService.probe(game: game)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(game.name).font(.headline)
                Text(game.pickedName ?? "未导入本体")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Label(probe.isRecognized ? "识别成功" : "待导入",
                          systemImage: probe.isRecognized ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(probe.isRecognized ? .green : .orange)
                    if probe.isRecognized {
                        Text(game.profile.summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .font(.caption2)
            }

            Spacer(minLength: 4)

            Button {
                startGame(game)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(probe.isRecognized ? .blue : .secondary)
            }
            .buttonStyle(.borderless)
            .disabled(!probe.isRecognized)
            .accessibilityLabel("开始游戏")
        }
        .padding(.vertical, 3)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("导入游戏本体即可开玩").font(.headline)

            Text("在「文件」App 解压 zip 后，把 Dirt Town 文件夹放到「我的 iPhone → 泥土启动器」，回到本 App 即自动识别；或直接点下方按钮选中解压后的文件夹。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                showFolderPicker = true
            } label: {
                Label("从「文件」选择 Dirt Town 文件夹", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)

            Button("选择多个本体文件") {
                showFilePicker = true
            }
            .font(.footnote)

            if !steam.isLoggedIn {
                Text("联机前可在设置中登录 Steam 账号获取身份 ID（不校验购买/票据）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 28)
    }

    // MARK: - 导入

    /// 自动识别“文件”App 放进启动器 Documents 的本体文件夹 / zip
    private func autoImport() {
        let found = GameContentService.autoDiscoverSharedContent()
        guard !found.isEmpty else { return }
        var changed = false
        for discovered in found {
            var existing = store.games.first { $0.sharedRelativePath == discovered.sharedRelativePath }
            // 优先复用尚未关联本体的默认条目，避免列表出现重复游戏
            if existing == nil {
                existing = store.games.first {
                    !$0.hasContent && ($0.name.contains("Dirt Town") || store.games.count == 1)
                }
            }
            if var item = existing {
                item.installedInApp = true
                item.sharedRelativePath = discovered.sharedRelativePath
                item.contentRoot = discovered.contentRoot
                item.pickedName = discovered.pickedName
                item.bookmarkData = nil
                if item.name.isEmpty || item.name == "新游戏" {
                    item.name = discovered.name
                }
                store.upsert(item)
            } else {
                store.upsert(discovered)
            }
            changed = true
        }
        if changed {
            showToast("已自动识别启动器文件夹中的游戏本体")
        }
    }

    private func handleFolderImport(_ url: URL) {
        switch GameContentService.importGameDetailed(from: url) {
        case .success(let game, let probe):
            store.upsert(game)
            importMessage = "\(probe.statusText)\n\(game.name) · \(probe.fileCount) 个文件 · \(GameContentService.sizeText(probe.totalBytes))\n已套用 \(DeviceInfo.tier.title) 档位，重启后无需重复导入。"
        case .failed(let reason):
            importMessage = "导入失败\n\n\(reason)"
        }
    }

    private func handleFilesImport(_ urls: [URL]) {
        let name = urls.first?.deletingPathExtension().lastPathComponent ?? "游戏本体"
        guard let game = GameContentService.importFiles(urls, name: name) else {
            importMessage = "导入失败：无法复制所选文件，请检查存储空间。"
            return
        }
        store.upsert(game)
        let probe = GameContentService.probe(game: game)
        importMessage = "\(probe.statusText)\n已导入 \(urls.count) 个文件并套用 iPhone 11 优化档。"
    }

    private func startGame(_ game: GameItem) {
        switch CoreLauncher.start(game: game, defaultTemplate: defaultScheme) {
        case .embeddedCore, .openedURL:
            showToast("已启动 \(game.name)")
        case .failed(let message):
            showToast(message)
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation { toast = nil }
        }
    }
}
