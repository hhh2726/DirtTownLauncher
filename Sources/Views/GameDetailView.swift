import SwiftUI
import UIKit

struct GameDetailView: View {
    let game: GameItem
    let defaultScheme: String

    @EnvironmentObject private var store: GameStore
    @ObservedObject private var steam = SteamAuthService.shared

    @State private var probe: GameContentService.ContentProbe
    @State private var availableMB: Int? = DeviceInfo.availableMemoryMB
    @State private var showEdit = false
    @State private var showFolderPicker = false
    @State private var showGamepad = false
    @State private var showShare = false
    @State private var shareURL: URL?
    @State private var toast: String?

    init(game: GameItem, defaultScheme: String) {
        self.game = game
        self.defaultScheme = defaultScheme
        _probe = State(initialValue: GameContentService.probe(game: game))
    }

    private var current: GameItem {
        store.games.first(where: { $0.id == game.id }) ?? game
    }

    var body: some View {
        let item = current

        Form {
            playSection(item)
            memorySection(item)
            profileSection(item)
            contentSection(item)
            steamSection
            packageSection(item)
            modSection(item)
            infoSection(item)
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            availableMB = DeviceInfo.availableMemoryMB
            refreshProbe()
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("编辑") { showEdit = true }
            }
        }
        .sheet(isPresented: $showEdit) {
            GameEditView(game: item, isNew: false)
        }
        .sheet(isPresented: $showFolderPicker) {
            GameDocumentPicker(kind: .contentFolder) { urls in
                if let url = urls.first { replaceContent(url) }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showGamepad) {
            VirtualGamepadView()
        }
        .sheet(isPresented: $showShare) {
            if let url = shareURL {
                ShareSheet(activityItems: [url])
            }
        }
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

    // MARK: - 启动

    private func playSection(_ item: GameItem) -> some View {
        Section {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: probe.isRecognized ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(probe.isRecognized ? .green : .orange)
                    .font(.headline)
                VStack(alignment: .leading, spacing: 2) {
                    Text(probe.statusText)
                        .font(.subheadline.weight(.medium))
                    if probe.accessible {
                        Text("\(probe.fileCount) 个文件 · \(GameContentService.sizeText(probe.totalBytes)) · \(item.profile.summary)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Button {
                launch(item)
            } label: {
                Label("开始游戏", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!probe.isRecognized)

            HStack {
                Button("重新识别") { refreshProbe() }
                Spacer()
                Button("更换本体") { showFolderPicker = true }
            }
            .font(.footnote)

            Button {
                showGamepad = true
            } label: {
                Label("打开虚拟手柄（摇杆 / 方向键 / A B X Y / L R）",
                      systemImage: "gamecontroller")
                    .font(.footnote)
            }

            if !CoreLauncher.isCoreInstalled(game: item, defaultTemplate: defaultScheme) {
                Text("未检测到已安装的游戏核心 App（\(LaunchBuilder.schemeOf(item.schemeTemplate.isEmpty ? defaultScheme : item.schemeTemplate) ?? "未配置")）。默认模板可在设置中修改；内部合并版由内置内核直接启动。")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            NavigationLink {
                RuntimeGuideView()
            } label: {
                Label("iPhone 11 防闪退与联机说明", systemImage: "questionmark.circle")
                    .font(.footnote)
            }
        } header: {
            Text("游戏本体与启动")
        }
    }

    // MARK: - 4GB 内存守护

    private func memorySection(_ item: GameItem) -> some View {
        Section("iPhone 11 / 4GB 内存守护") {
            InfoRow(label: "机型", value: DeviceInfo.marketingName)
            InfoRow(label: "系统", value: "iOS \(DeviceInfo.iosVersion)")
            InfoRow(label: "物理内存", value: String(format: "%.1f GB", DeviceInfo.physicalMemoryGB))
            HStack {
                Text("当前可用估算").font(.footnote)
                Spacer()
                Text(availableMB.map { "\($0) MB" } ?? "无法读取")
                    .font(.footnote)
                    .foregroundStyle((availableMB ?? 9999) < 1000 ? .red : .secondary)
                Button {
                    availableMB = DeviceInfo.availableMemoryMB
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
            }

            Text(DeviceInfo.memoryAdvice(availableMB: availableMB))
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button {
                CoreLauncher.purgeLauncherCaches()
                var updated = item
                updated.profile = PerformancePreset.iphone11Safe.profile
                store.upsert(updated)
                availableMB = DeviceInfo.availableMemoryMB
                showToast("已清理缓存并切到「4GB 稳定优先」档")
            } label: {
                Label("闪退兜底：清缓存 + 稳定优先档（24 FPS / 渲染 50%）",
                      systemImage: "shield.lefthalf.filled")
                    .font(.footnote)
            }
        }
    }

    // MARK: - 档位

    private func profileSection(_ item: GameItem) -> some View {
        Section {
            Picker("一键档位", selection: Binding(
                get: { PerformancePreset.allCases.first { $0.profile == item.profile } ?? .iphone11Balanced },
                set: { preset in
                    var updated = item
                    updated.profile = preset.profile
                    store.upsert(updated)
                }
            )) {
                ForEach(PerformancePreset.allCases) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .font(.footnote)

            if let preset = PerformancePreset.allCases.first(where: { $0.profile == item.profile }) {
                Text(preset.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Picker("目标帧率", selection: binding(for: item, keyPath: \.targetFPS)) {
                ForEach([20, 24, 30, 40, 60], id: \.self) { Text("\($0) FPS").tag($0) }
            }
            .font(.footnote)

            Picker("纹理预算", selection: binding(for: item, keyPath: \.textureBudgetMB)) {
                ForEach([256, 384, 512, 768, 1024], id: \.self) { Text("\($0) MB").tag($0) }
            }
            .font(.footnote)

            VStack(alignment: .leading) {
                HStack {
                    Text("渲染比例").font(.footnote)
                    Spacer()
                    Text("\(Int(item.profile.renderScale * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Slider(value: binding(for: item, keyPath: \.renderScale), in: 0.4...1.0, step: 0.05)
            }

            Picker("阴影", selection: binding(for: item, keyPath: \.shadowQuality)) {
                ForEach(QualityLevel.allCases) { Text($0.displayName).tag($0) }
            }
            .font(.footnote)

            Toggle("MSAA 抗锯齿（4GB 建议关闭）", isOn: binding(for: item, keyPath: \.msaaEnabled))
                .font(.footnote)

            Toggle("开启着色器缓存（降低二次启动卡顿）",
                   isOn: binding(for: item, keyPath: \.shaderCacheEnabled))
                .font(.footnote)

            Button("恢复本机推荐档位") {
                var updated = item
                updated.profile = DeviceInfo.recommendedProfile()
                store.upsert(updated)
                showToast("已恢复 \(DeviceInfo.tier.title) 推荐档")
            }
            .font(.footnote)
        } header: {
            Text("画质与内存档位（写入 dirtlauncher.json）")
        }
    }

    /// 生成对 PerformanceProfile 某字段的绑定并持久化
    private func binding<V>(for item: GameItem, keyPath: WritableKeyPath<PerformanceProfile, V>) -> Binding<V> {
        Binding(
            get: { item.profile[keyPath: keyPath] },
            set: { value in
                var updated = item
                updated.profile[keyPath: keyPath] = value
                store.upsert(updated)
            }
        )
    }

    // MARK: - 本体信息

    private func contentSection(_ item: GameItem) -> some View {
        Section("本体与配置") {
            InfoRow(label: "来源", value: item.installedInApp
                    ? (item.sharedRelativePath.isEmpty ? "已复制到启动器沙盒" : "启动器文件夹内（自动识别）")
                    : (item.pickedName ?? "未关联"))
            if !item.contentRoot.isEmpty {
                InfoRow(label: "本体子目录", value: item.contentRoot)
            }
            if !item.requiredFiles.isEmpty {
                InfoRow(label: "必需文件", value: item.requiredFiles.joined(separator: ", "))
            }
            if !item.arguments.isEmpty {
                InfoRow(label: "启动参数", value: item.arguments)
            }
            InfoRow(label: "内存预算", value: "\(item.profile.memoryBudgetMB) MB")

            Button {
                writeConfig(item)
            } label: {
                Label("写入 / 分享 dirtlauncher.json", systemImage: "doc.badge.gearshape")
            }
        }
    }

    // MARK: - Steam 联机身份

    private var steamSection: some View {
        Section("Steam 联机身份验证") {
            if let id = steam.steamID64 {
                InfoRow(label: "SteamID64", value: id)
                Text("已通过 Steam OpenID 验证，仅用于联机身份识别；不校验购买、不含票据。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("退出 Steam 登录", role: .destructive) {
                    steam.logout()
                }
                .font(.footnote)
            } else {
                Text("联机需要 Steam 身份 ID。登录仅验证 Steam 账号，不检查游戏购买、不读取票据。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await steam.login() }
                } label: {
                    Label(steam.isBusy ? "正在打开 Steam 登录…" : "登录 Steam 账号",
                          systemImage: "person.badge.key")
                }
                .disabled(steam.isBusy)
            }
            if let error = steam.errorMessage {
                Text(error).font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    private func packageSection(_ item: GameItem) -> some View {
        Section("内部对接与诊断") {
            NavigationLink {
                DiagnosticsView(game: item)
            } label: {
                Label("本体状态、配置预览与诊断报告", systemImage: "stethoscope")
            }
            Button {
                exportPackage(item)
            } label: {
                Label("导出可分发启动配置（.dirttownlauncher.json）",
                      systemImage: "square.and.arrow.up")
            }
        }
    }

    private func modSection(_ item: GameItem) -> some View {
        Section("MOD") {
            NavigationLink {
                GameModView(game: item)
            } label: {
                Label("管理 mods 文件夹（导入 / 启用 / 禁用）", systemImage: "cube.box.2")
            }
        }
    }

    private func infoSection(_ item: GameItem) -> some View {
        Section("备注") {
            if item.notes.isEmpty {
                Text("可在编辑页填写版本、测试备注等。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(item.notes).font(.footnote)
            }
        }
    }

    // MARK: - Actions

    private func launch(_ item: GameItem) {
        switch CoreLauncher.start(game: item, defaultTemplate: defaultScheme) {
        case .embeddedCore:
            showToast("已通过内置核心启动 \(item.name)")
        case .openedURL(let url):
            showToast(CoreLauncher.isCoreInstalled(game: item, defaultTemplate: defaultScheme)
                      ? "已拉起游戏核心"
                      : "已发送启动请求；如未进入游戏，请确认核心 App 已安装或 Scheme 正确")
            _ = url
        case .failed(let message):
            showToast(message)
        }
    }

    private func refreshProbe() {
        probe = GameContentService.probe(game: current)
        availableMB = DeviceInfo.availableMemoryMB
    }

    private func replaceContent(_ url: URL) {
        var original = current
        original.bookmarkData = nil
        original.installedInApp = false
        original.sharedRelativePath = ""
        original.contentRoot = ""
        original.pickedName = nil
        if let imported = GameContentService.importGame(from: url) {
            original.id = imported.id
            original.bookmarkData = imported.bookmarkData
            original.installedInApp = imported.installedInApp
            original.sharedRelativePath = imported.sharedRelativePath
            original.contentRoot = imported.contentRoot
            original.pickedName = imported.pickedName
            original.profile = imported.profile
            store.upsert(original)
            refreshProbe()
            showToast(probe.statusText)
        } else {
            showToast("更换本体失败：无法读取所选文件夹")
        }
    }

    private func writeConfig(_ item: GameItem) {
        do {
            let temp: URL
            if let bookmark = item.bookmarkData {
                temp = try GameContentService.writeConfigIntoGameFolder(bookmark: bookmark, game: item).1
            } else if let dir = item.resolvedContentURL() {
                temp = try LaunchBuilder.writeConfig(into: dir, for: item).1
            } else {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent(LaunchBuilder.configFileName)
                try LaunchBuilder.launchConfigData(for: item, probe: probe)
                    .write(to: url, options: .atomic)
                temp = url
            }
            shareURL = temp
            showShare = true
        } catch {
            showToast("生成配置失败：\(error.localizedDescription)")
        }
    }

    private func exportPackage(_ item: GameItem) {
        do {
            shareURL = try LaunchPackageService.writeExport(for: item, probe: probe)
            showShare = true
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation { toast = nil }
        }
    }
}
