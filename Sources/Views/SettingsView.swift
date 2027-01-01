import SwiftUI

struct SettingsView: View {
    @Binding var defaultScheme: String
    @EnvironmentObject private var store: GameStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var steam = SteamAuthService.shared

    @State private var showPackageImport = false
    @State private var importMessage: String?

    var body: some View {
        NavigationView {
            Form {
                coreSection
                steamSection
                gamepadSection
                templateSection
                iphone11Section
                packageSection
                guideSection
            }
            .navigationTitle("设置与优化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.bold)
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showPackageImport) {
            GameDocumentPicker(kind: .packageImport) { urls in
                if let url = urls.first { handlePackageImport(url) }
            }
            .ignoresSafeArea()
        }
        .alert("导入启动配置", isPresented: Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }

    private var coreSection: some View {
        Section("运行核心") {
            Text("本启动器负责导入并自动识别游戏本体、按 iPhone 11 4GB 生成优化档位、提供虚拟手柄与 Steam 联机身份，然后拉起原生 iOS 游戏核心进入游玩。")
                .font(.footnote)
            if GameCoreBridge.isEmbeddedCoreAvailable {
                Label("已接入内置游戏核心（同一 IPA 直启）", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
            } else {
                Text("当前为外置核心模式：通过下方 URL Scheme 拉起核心 App。内部合并 IPA 时可注册 GameCoreBridge 直启。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var steamSection: some View {
        Section("Steam 联机身份验证") {
            if let id = steam.steamID64 {
                InfoRow(label: "SteamID64", value: id)
                Text("身份已由 Steam OpenID 2.0 验证，会写入 dirtlauncher.json 并通过 {steamid} 传给核心。不校验购买、不含票据。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("退出登录", role: .destructive) {
                    steam.logout()
                }
                .font(.footnote)
            } else {
                Text("联机需要 Steam 身份 ID；登录只确认 Steam 账号，不检查游戏是否购买、不读取票据。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await steam.login() }
                } label: {
                    Label(steam.isBusy ? "正在打开 Steam…" : "登录 Steam 账号",
                          systemImage: "person.badge.key")
                }
                .disabled(steam.isBusy)
            }
            if let error = steam.errorMessage {
                Text(error).font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    private var gamepadSection: some View {
        Section("虚拟手柄") {
            Label("摇杆 + 方向键 + A/B/X/Y + L1/R1/L2/R2 + START/SELECT",
                  systemImage: "gamecontroller.fill")
                .font(.footnote)
            Text("在游戏详情页可随时打开虚拟手柄覆盖层，支持多点触控，按键与摇杆事件经 GameCoreBridge 转发给内置核心。iOS 不允许覆盖层悬浮在另一个 App 之上，因此虚拟手柄需与游戏核心合并为同一 IPA 才能在游戏中直接显示。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var templateSection: some View {
        Section("默认核心 URL Scheme 模板") {
            TextField("例：dirttown://play?config={config}&fps={fps}&memory={memory}&steamid={steamid}",
                      text: $defaultScheme)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
            Text("占位符：\(GameItem.urlPlaceholders.joined(separator: " "))。按你们核心实际注册的 Scheme 修改。")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Button("恢复默认模板") {
                defaultScheme = GameItem.defaultSchemeTemplate
            }
            .font(.footnote)
        }
    }

    private var iphone11Section: some View {
        Section("iPhone 11（A13 / 4GB）防闪退优化") {
            bullet("导入本体时自动按设备档位套用：iPhone 11 默认 30 FPS、渲染 65%、纹理 384MB、内存预算 1400MB、关阴影与 MSAA、开启着色器缓存。")
            bullet("进入游戏前会释放启动器缓存并写入 dirtlauncher.json；可用内存低于约 1000MB 时在详情页给出提示，并提供「清缓存 + 稳定优先档」一键兜底。")
            bullet("若加载期闪退：切到「4GB 稳定优先（24 FPS / 渲染 50% / 纹理 256MB）」，并重启手机、清空后台后再试。")
            bullet("「增加内存限制」权限已在 entitlements 声明；重签安装时勾上签名工具的「增加内存限制」开关。该权限仅部分机型生效，不能突破 4GB 物理上限。")
            bullet("档位字段需由游戏核心读取生效；虚拟手柄与内核直启需要核心合并进同一 IPA。")
        }
    }

    private var packageSection: some View {
        Section("内部配置同步") {
            Button {
                showPackageImport = true
            } label: {
                Label("导入可分发启动配置（.dirttownlauncher.json）",
                      systemImage: "square.and.arrow.down")
            }
            Text("导入档位与必需文件清单后，重新关联本机游戏本体即可。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var guideSection: some View {
        Section("说明") {
            NavigationLink {
                RuntimeGuideView()
            } label: {
                Label("iPhone 11 4GB、联机身份与核心对接说明",
                      systemImage: "questionmark.circle")
            }
        }
    }

    private func handlePackageImport(_ url: URL) {
        do {
            let package = try LaunchPackageService.read(from: url)
            let item = LaunchPackageService.gameItem(from: package)
            store.upsert(item)
            importMessage = "已导入 \(item.name) 的档位与识别配置。请在游戏详情页选择本机游戏本体文件夹。"
        } catch {
            importMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    @ViewBuilder
    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .padding(.top, 7)
                .foregroundStyle(.secondary)
            Text(text).font(.footnote)
        }
    }
}
