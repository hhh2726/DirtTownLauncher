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
                GameDocumentPicker(kind: .contentFolder) { urls in
                    if let url = urls.first { handleFolderImport(url) }
                }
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
                Text("导入游戏本体后自动识别，点右侧 ▶ 直接进游戏；默认套用 iPhone 11 / 4GB 优化档。")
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

            Text("把电脑导出的游戏文件夹放到“我的 iPhone”，选中后启动器自动识别并套用 iPhone 11 / 4GB 优化档。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                showFolderPicker = true
            } label: {
                Label("导入游戏本体文件夹", systemImage: "folder.badge.plus")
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

    private func handleFolderImport(_ url: URL) {
        guard let game = GameContentService.importGame(from: url) else {
            importMessage = "导入失败：无法读取所选目录。请确认游戏文件已放到“我的 iPhone”并下载到本地。"
            return
        }
        store.upsert(game)
        let probe = GameContentService.probe(game: game)
        importMessage = "\(probe.statusText)\n\(game.name) · \(probe.fileCount) 个文件 · \(GameContentService.sizeText(probe.totalBytes))\n已套用 \(DeviceInfo.tier.title) 档位，点「开始游戏」即可进入。"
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
