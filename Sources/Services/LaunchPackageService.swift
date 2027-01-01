import Foundation

/// 可分发启动配置包（单文件 JSON）：便于内部团队同步游戏档位与启动参数。
/// 不携带设备专属的安全域书签，导入后需重新关联本机游戏本体。
enum LaunchPackageService {

    static let format = "dirttown-launch-package/2"
    static let appVersion = "0.3.0"

    enum PackageError: LocalizedError {
        case unsupportedFormat(String)
        case invalidContent

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat(let format):
                return "不支持的启动包格式：\(format)（需要 \(LaunchPackageService.format)）。"
            case .invalidContent:
                return "启动包内容损坏或缺少必要字段。"
            }
        }
    }

    struct LaunchPackage: Codable {
        let format: String
        let exportedAt: String
        let appVersion: String
        let game: PortableGame
        let runtime: RuntimeSnapshot
        let files: GeneratedFiles
        let diagnostics: DiagnosticSnapshot?

        struct PortableGame: Codable {
            let name: String
            let version: String
            let contentRoot: String
            let requiredFiles: [String]
            let arguments: String
            let schemeTemplate: String
            let profile: PerformanceProfile
            let notes: String
            let installedInApp: Bool
        }

        struct RuntimeSnapshot: Codable {
            let deviceName: String
            let modelIdentifier: String
            let iosVersion: String
            let physicalMemoryGB: Double
            let availableMemoryMB: Int?
            let tier: String
        }

        struct GeneratedFiles: Codable {
            let launchConfig: String
            let profileText: String
        }

        struct DiagnosticSnapshot: Codable {
            let directoryAccessible: Bool
            let fileCount: Int
            let totalBytes: Int64
            let manifestFound: Bool
            let hasLaunchConfig: Bool
            let missingRequired: [String]
            let enabledMods: [String]
            let disabledMods: [String]
            let error: String?
        }
    }

    static func make(
        for game: GameItem,
        probe: GameContentService.ContentProbe? = nil
    ) -> LaunchPackage {
        let portable = LaunchPackage.PortableGame(
            name: game.name,
            version: game.version,
            contentRoot: game.contentRoot,
            requiredFiles: game.requiredFiles,
            arguments: game.arguments,
            schemeTemplate: game.schemeTemplate,
            profile: game.profile,
            notes: game.notes,
            installedInApp: game.installedInApp
        )
        let runtime = LaunchPackage.RuntimeSnapshot(
            deviceName: DeviceInfo.marketingName,
            modelIdentifier: DeviceInfo.modelIdentifier,
            iosVersion: DeviceInfo.iosVersion,
            physicalMemoryGB: DeviceInfo.physicalMemoryGB,
            availableMemoryMB: DeviceInfo.availableMemoryMB,
            tier: DeviceInfo.tier.title
        )
        let files = LaunchPackage.GeneratedFiles(
            launchConfig: LaunchBuilder.launchConfigText(for: game, probe: probe),
            profileText: LaunchBuilder.profileText(for: game)
        )
        let diagnostics = probe.map {
            LaunchPackage.DiagnosticSnapshot(
                directoryAccessible: $0.accessible,
                fileCount: $0.fileCount,
                totalBytes: $0.totalBytes,
                manifestFound: $0.manifestFound,
                hasLaunchConfig: $0.hasLaunchConfig,
                missingRequired: $0.missingRequired,
                enabledMods: $0.enabledMods,
                disabledMods: $0.disabledMods,
                error: $0.error
            )
        }
        return LaunchPackage(
            format: format,
            exportedAt: ISO8601DateFormatter().string(from: Date()),
            appVersion: appVersion,
            game: portable,
            runtime: runtime,
            files: files,
            diagnostics: diagnostics
        )
    }

    @discardableResult
    static func writeExport(
        for game: GameItem,
        probe: GameContentService.ContentProbe? = nil
    ) throws -> URL {
        let package = make(for: game, probe: probe)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let data = try encoder.encode(package)

        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|")
        let safeName = game.name.components(separatedBy: forbidden).joined(separator: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName).dirttownlauncher.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func read(from url: URL) throws -> LaunchPackage {
        let data = try Data(contentsOf: url)
        let package = try JSONDecoder().decode(LaunchPackage.self, from: data)
        guard package.format == format else {
            throw PackageError.unsupportedFormat(package.format)
        }
        guard !package.game.name.isEmpty else {
            throw PackageError.invalidContent
        }
        return package
    }

    static func gameItem(from package: LaunchPackage) -> GameItem {
        let g = package.game
        return GameItem(
            name: g.name,
            version: g.version,
            bookmarkData: nil,
            pickedName: nil,
            installedInApp: false,
            contentRoot: g.contentRoot,
            requiredFiles: g.requiredFiles,
            arguments: g.arguments,
            schemeTemplate: g.schemeTemplate,
            profile: g.profile,
            notes: g.notes
        )
    }

    /// 人类可读的诊断报告（便于内部反馈问题）
    static func diagnosticReport(
        for game: GameItem,
        probe: GameContentService.ContentProbe
    ) -> String {
        let package = make(for: game, probe: probe)
        let url = LaunchBuilder.launchURL(
            for: game,
            defaultTemplate: GameItem.defaultSchemeTemplate,
            contentURL: game.resolvedContentURL()
        )

        var lines: [String] = [
            "=== 泥土启动器 诊断报告 ===",
            "导出时间: \(package.exportedAt)",
            "启动器版本: \(package.appVersion)",
            "",
            "[设备]",
            "机型: \(package.runtime.deviceName) (\(package.runtime.modelIdentifier))",
            "系统: iOS \(package.runtime.iosVersion)",
            "物理内存: \(String(format: "%.1f GB", package.runtime.physicalMemoryGB))",
            "当前可用估算: \(package.runtime.availableMemoryMB.map { "\($0) MB" } ?? "无法读取")",
            "内存档位: \(package.runtime.tier)",
            "",
            "[游戏与档位]",
            "名称: \(game.name)",
            "版本: \(game.version.isEmpty ? "—" : game.version)",
            "识别状态: \(probe.statusText)",
            "文件数: \(probe.fileCount)",
            "总大小: \(GameContentService.sizeText(probe.totalBytes))",
            "清单文件: \(probe.manifestFound ? "已找到" : "未找到")",
            "档位摘要: \(game.profile.summary)",
            "内存预算: \(game.profile.memoryBudgetMB) MB",
            "Steam 联机身份: \(SteamAuthService.shared.steamID64 ?? "未登录")",
            "核心启动 URL: \(url?.absoluteString ?? "未配置")",
            "",
            "[本体目录]",
            "目录已授权: \(probe.accessible ? "是" : "否")",
            "dirtlauncher.json: \(probe.hasLaunchConfig ? "已生成" : "未生成")",
            "MOD 启用: \(probe.enabledMods.isEmpty ? "—" : probe.enabledMods.joined(separator: ", "))",
            "MOD 禁用: \(probe.disabledMods.isEmpty ? "—" : probe.disabledMods.joined(separator: ", "))"
        ]
        if let error = probe.error {
            lines.append("目录错误: \(error)")
        }
        if !probe.missingRequired.isEmpty {
            lines.append("缺少必需文件: \(probe.missingRequired.joined(separator: ", "))")
        }
        lines.append(contentsOf: [
            "",
            "[档位参数]",
            package.files.profileText,
            "",
            "[生成的 dirtlauncher.json]",
            package.files.launchConfig
        ])
        return lines.joined(separator: "\n")
    }
}
