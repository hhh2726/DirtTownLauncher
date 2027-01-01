import Foundation

/// 原生 iOS 游戏启动协议：生成 dirtlauncher.json 与拉起核心的 URL。
/// 不包含 bat / Wine / DXVK / UTM 等转译层内容。
enum LaunchBuilder {

    static let configFileName = "dirtlauncher.json"
    static let launcherVersion = "0.3.0"

    /// 用模板生成拉起原生核心的 URL；占位符做 query 编码。
    static func launchURL(
        for game: GameItem,
        defaultTemplate: String,
        contentURL: URL? = nil
    ) -> URL? {
        let custom = game.schemeTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = defaultTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = custom.isEmpty ? fallback : custom
        guard !template.isEmpty else { return nil }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "=&+#?/")

        func encode(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        }

        let packageString = contentURL?.absoluteString ?? ""
        let configString = contentURL?.appendingPathComponent(configFileName).absoluteString ?? ""

        var result = template
        result = result.replacingOccurrences(of: "{name}", with: encode(game.name))
        result = result.replacingOccurrences(of: "{package}", with: encode(packageString))
        result = result.replacingOccurrences(of: "{config}", with: encode(configString))
        result = result.replacingOccurrences(of: "{fps}", with: "\(max(1, game.profile.targetFPS))")
        result = result.replacingOccurrences(of: "{memory}", with: "\(max(1, game.profile.memoryBudgetMB))")
        result = result.replacingOccurrences(of: "{args}", with: encode(game.arguments))
        result = result.replacingOccurrences(of: "{steamid}", with: encode(SteamAuthService.shared.steamID64 ?? ""))

        return URL(string: result)
    }

    static func schemeOf(_ template: String) -> String? {
        guard let url = URL(string: template.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme, !scheme.isEmpty else { return nil }
        return scheme
    }

    // MARK: - 原生启动配置

    static func launchConfigData(
        for game: GameItem,
        probe: GameContentService.ContentProbe? = nil
    ) -> Data {
        let config = DirtLaunchConfig.make(from: game, probe: probe)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(config)) ?? Data("{}".utf8)
    }

    static func launchConfigText(
        for game: GameItem,
        probe: GameContentService.ContentProbe? = nil
    ) -> String {
        String(data: launchConfigData(for: game, probe: probe), encoding: .utf8) ?? "{}"
    }

    /// 把 dirtlauncher.json 写到指定本体目录，返回临时分享副本 URL
    @discardableResult
    static func writeConfig(into directory: URL, for game: GameItem) throws -> (String, URL) {
        let probe = GameContentService.probe(directory: directory, game: game)
        let data = launchConfigData(for: game, probe: probe)
        let target = directory.appendingPathComponent(configFileName)
        try data.write(to: target, options: .atomic)

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(configFileName)
        try? FileManager.default.removeItem(at: temp)
        try data.write(to: temp, options: .atomic)
        return (configFileName, temp)
    }

    /// 档位输出为可读 key=value 文本
    static func profileText(for game: GameItem) -> String {
        let p = game.profile
        var lines: [String] = [
            "targetFPS=\(p.targetFPS)",
            "renderScale=\(p.renderScale)",
            "textureBudgetMB=\(p.textureBudgetMB)",
            "maxTextureSize=\(p.maxTextureSize)",
            "shadowQuality=\(p.shadowQuality.rawValue)",
            "effectsQuality=\(p.effectsQuality.rawValue)",
            "particleDensity=\(p.particleDensity)",
            "drawDistance=\(p.drawDistance)",
            "msaaEnabled=\(p.msaaEnabled)",
            "shaderCacheEnabled=\(p.shaderCacheEnabled)",
            "memoryBudgetMB=\(p.memoryBudgetMB)"
        ]
        for key in p.extraFlags.keys.sorted() {
            lines.append("\(key)=\(p.extraFlags[key] ?? "")")
        }
        if let steamID = SteamAuthService.shared.steamID64 {
            lines.append("steamID64=\(steamID)")
        }
        return lines.joined(separator: "\n")
    }
}

/// 写入游戏本体根目录的原生启动配置 `dirtlauncher.json`
struct DirtLaunchConfig: Codable {
    let schema: String
    let generatedAt: String
    let launcher: String
    let launcherVersion: String
    let game: GameInfo
    let content: ContentInfo
    let profile: ProfileInfo
    let device: DeviceSnapshot
    let steam: SteamInfo?
    let launch: LaunchInfo

    struct GameInfo: Codable {
        let name: String
        let version: String
        let arguments: String
        let contentRoot: String
    }

    struct ContentInfo: Codable {
        let rootURL: String?
        let rootRelativePath: String
        let fileCount: Int?
        let totalBytes: Int64?
        let requiredFiles: [String]
        let missingRequiredFiles: [String]
        let manifestFound: Bool
        let configFile: String
        let note: String
    }

    struct ProfileInfo: Codable {
        let targetFPS: Int
        let renderScale: Double
        let textureBudgetMB: Int
        let maxTextureSize: Int
        let shadowQuality: String
        let effectsQuality: String
        let particleDensity: Double
        let drawDistance: Double
        let msaaEnabled: Bool
        let shaderCacheEnabled: Bool
        let memoryBudgetMB: Int
        let extraFlags: [String: String]
    }

    struct DeviceSnapshot: Codable {
        let marketingName: String
        let modelIdentifier: String
        let iosVersion: String
        let physicalMemoryGB: Double
        let availableMemoryMB: Int?
        let tier: String
    }

    /// 联机身份：仅 Steam OpenID 验证得到的 SteamID64，不含购买信息或票据
    struct SteamInfo: Codable {
        let steamID64: String
        let verifiedAt: String
        let method: String
        let note: String
    }

    struct LaunchInfo: Codable {
        let schemeTemplate: String
        let placeholders: [String]
        let integrationNote: String
    }

    static func make(
        from item: GameItem,
        probe: GameContentService.ContentProbe? = nil
    ) -> DirtLaunchConfig {
        let p = item.profile
        let rootURL = item.resolvedContentURL()
        let effectiveScheme = item.schemeTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? GameItem.defaultSchemeTemplate
            : item.schemeTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let steamInfo: SteamInfo? = SteamAuthService.shared.steamID64.map {
            SteamInfo(
                steamID64: $0,
                verifiedAt: SteamAuthService.shared.verifiedAt ?? "",
                method: "steam-openid-2.0",
                note: "仅用于联机身份标识；不校验游戏购买、不含 Steam 票据。"
            )
        }

        return DirtLaunchConfig(
            schema: GameItem.configSchema,
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            launcher: "DirtTownLauncher",
            launcherVersion: LaunchBuilder.launcherVersion,
            game: GameInfo(
                name: item.name,
                version: item.version,
                arguments: item.arguments.trimmingCharacters(in: .whitespacesAndNewlines),
                contentRoot: item.contentRoot
            ),
            content: ContentInfo(
                rootURL: rootURL?.absoluteString,
                rootRelativePath: item.contentRoot.isEmpty ? "." : item.contentRoot,
                fileCount: probe?.fileCount,
                totalBytes: probe?.totalBytes,
                requiredFiles: item.requiredFiles,
                missingRequiredFiles: probe?.missingRequired ?? item.requiredFiles,
                manifestFound: probe?.manifestFound ?? false,
                configFile: LaunchBuilder.configFileName,
                note: "rootURL 为 file:// 路径；跨 App 沙盒通常不可直接访问，合并为同一 IPA 或使用共享容器时最可靠。"
            ),
            profile: ProfileInfo(
                targetFPS: max(1, p.targetFPS),
                renderScale: p.renderScale,
                textureBudgetMB: max(1, p.textureBudgetMB),
                maxTextureSize: max(64, p.maxTextureSize),
                shadowQuality: p.shadowQuality.rawValue,
                effectsQuality: p.effectsQuality.rawValue,
                particleDensity: p.particleDensity,
                drawDistance: p.drawDistance,
                msaaEnabled: p.msaaEnabled,
                shaderCacheEnabled: p.shaderCacheEnabled,
                memoryBudgetMB: max(1, p.memoryBudgetMB),
                extraFlags: p.extraFlags
            ),
            device: DeviceSnapshot(
                marketingName: DeviceInfo.marketingName,
                modelIdentifier: DeviceInfo.modelIdentifier,
                iosVersion: DeviceInfo.iosVersion,
                physicalMemoryGB: DeviceInfo.physicalMemoryGB,
                availableMemoryMB: DeviceInfo.availableMemoryMB,
                tier: DeviceInfo.tier.title
            ),
            steam: steamInfo,
            launch: LaunchInfo(
                schemeTemplate: effectiveScheme,
                placeholders: GameItem.urlPlaceholders,
                integrationNote: "内置核心可直接读取本 JSON（含 SteamID64 联机身份）；外置核心由启动器按 schemeTemplate 拉起并传参。"
            )
        )
    }
}
