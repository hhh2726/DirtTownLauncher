import SwiftUI
import UIKit

/// 内部对接与排障：本体识别状态、配置预览、诊断报告与可分发配置导出
struct DiagnosticsView: View {
    let game: GameItem

    @EnvironmentObject private var store: GameStore
    @State private var probe: GameContentService.ContentProbe
    @State private var previewKind: PreviewKind = .json
    @State private var showShare = false
    @State private var shareURL: URL?
    @State private var toast: String?

    enum PreviewKind: String, CaseIterable, Identifiable {
        case json = "dirtlauncher.json"
        case profile = "档位参数"
        case report = "诊断报告"

        var id: String { rawValue }
    }

    init(game: GameItem) {
        self.game = game
        _probe = State(initialValue: GameContentService.probe(game: game))
    }

    private var current: GameItem {
        store.games.first(where: { $0.id == game.id }) ?? game
    }

    var body: some View {
        Form {
            statusSection
            previewSection
            exportSection
        }
        .navigationTitle("本体与诊断")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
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
            }
        }
    }

    private var statusSection: some View {
        Section {
            statusRow("识别状态", ok: probe.isRecognized, detail: probe.statusText)
            statusRow("目录授权", ok: probe.accessible, detail: probe.error)
            statusRow("清单文件", ok: probe.manifestFound, detail: probe.manifestFound ? "已找到" : "未找到（按文件数识别）")
            statusRow("dirtlauncher.json", ok: probe.hasLaunchConfig, detail: probe.hasLaunchConfig ? "已生成" : "未生成")
            InfoRow(label: "文件数", value: "\(probe.fileCount)")
            InfoRow(label: "总大小", value: GameContentService.sizeText(probe.totalBytes))
            InfoRow(label: "内存预算", value: "\(current.profile.memoryBudgetMB) MB")
            InfoRow(label: "Steam ID", value: SteamAuthService.shared.steamID64 ?? "未登录")
            InfoRow(label: "已启用 MOD", value: probe.enabledMods.isEmpty ? "—" : probe.enabledMods.joined(separator: ", "))
            InfoRow(label: "已禁用 MOD", value: probe.disabledMods.isEmpty ? "—" : probe.disabledMods.joined(separator: ", "))
            if !probe.missingRequired.isEmpty {
                InfoRow(label: "缺少必需文件", value: probe.missingRequired.joined(separator: ", "))
            }
            Button("重新检测本体") { refresh() }
        } header: {
            Text("本体识别状态")
        } footer: {
            Text("检测为只读操作，不会修改游戏本体。若识别失败，请在编辑页重新选择本体的文件夹。")
        }
    }

    private var previewSection: some View {
        Section("生成内容预览") {
            Picker("查看内容", selection: $previewKind) {
                ForEach(PreviewKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .font(.footnote)

            ScrollView(.horizontal) {
                Text(previewText)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.vertical, 4)
            }
            .frame(maxHeight: 260)

            Button {
                UIPasteboard.general.string = previewText
                showToast("已复制 \(previewKind.rawValue)")
            } label: {
                Label("复制当前预览内容", systemImage: "doc.on.doc")
            }
        }
    }

    private var exportSection: some View {
        Section("内部对接与导出") {
            Button {
                exportPackage()
            } label: {
                Label("导出可分发启动配置（.dirttownlauncher.json）",
                      systemImage: "square.and.arrow.up")
            }
            Button {
                exportReport()
            } label: {
                Label("导出诊断报告（.txt）", systemImage: "doc.text")
            }
            Text("可分发启动配置包含档位、必需文件与启动参数，不含设备专属目录授权。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var previewText: String {
        switch previewKind {
        case .json:
            return LaunchBuilder.launchConfigText(for: current, probe: probe)
        case .profile:
            return LaunchBuilder.profileText(for: current)
        case .report:
            return LaunchPackageService.diagnosticReport(for: current, probe: probe)
        }
    }

    @ViewBuilder
    private func statusRow(_ title: String, ok: Bool, detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
                .font(.footnote)
            Text(title).font(.footnote)
            Spacer(minLength: 8)
            if let detail = detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func refresh() {
        probe = GameContentService.probe(game: current)
    }

    private func exportPackage() {
        do {
            shareURL = try LaunchPackageService.writeExport(for: current, probe: probe)
            showShare = true
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
        }
    }

    private func exportReport() {
        let report = LaunchPackageService.diagnosticReport(for: current, probe: probe)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DirtTownLauncher-diagnostics.txt")
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
            showShare = true
        } catch {
            showToast("导出诊断报告失败：\(error.localizedDescription)")
        }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation { toast = nil }
        }
    }
}
