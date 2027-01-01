import Foundation

/// 画质档位（阴影、特效等分级字段）
enum QualityLevel: String, Codable, CaseIterable, Identifiable {
    case off
    case low
    case medium
    case high

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "关闭"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }
}

/// 面向 iPhone 11（A13 / 4GB）的原生 iOS 核心运行档位。
/// 字段写入 dirtlauncher.json，供游戏核心启动时直接读取。
struct PerformanceProfile: Codable, Equatable {
    var targetFPS: Int = 30
    /// 渲染比例（0.4 ~ 1.0）
    var renderScale: Double = 0.65
    /// 纹理显存预算（MB）
    var textureBudgetMB: Int = 384
    /// 单张贴图最大边长
    var maxTextureSize: Int = 1024
    var shadowQuality: QualityLevel = .off
    var effectsQuality: QualityLevel = .low
    /// 粒子密度（0.2 ~ 1.0）
    var particleDensity: Double = 0.35
    /// 视距比例（0.3 ~ 1.0）
    var drawDistance: Double = 0.6
    var msaaEnabled: Bool = false
    /// 着色器/管线缓存落盘，减少二次启动编译卡顿与峰值内存
    var shaderCacheEnabled: Bool = true
    /// 核心软内存预算（MB）
    var memoryBudgetMB: Int = 1400
    /// 核心自定义启动参数 key=value
    var extraFlags: [String: String] = [:]

    var summary: String {
        "\(targetFPS) FPS · 渲染 \(Int(renderScale * 100))% · 纹理 \(textureBudgetMB)MB · 内存预算 \(memoryBudgetMB)MB"
    }
}

/// 内置预设，按设备档位自动选择
enum PerformancePreset: String, Codable, CaseIterable, Identifiable {
    case iphone11Safe
    case iphone11Balanced
    case iphone11Performance
    case modernHigh

    var id: String { rawValue }

    var title: String {
        switch self {
        case .iphone11Safe: return "4GB 稳定优先（24 FPS）"
        case .iphone11Balanced: return "iPhone 11 推荐（30 FPS）"
        case .iphone11Performance: return "4GB 画质优先（30 FPS）"
        case .modernHigh: return "大内存机型（60 FPS）"
        }
    }

    var detail: String {
        switch self {
        case .iphone11Safe:
            return "加载期最不容易被系统杀掉：渲染 50%、纹理 256MB、内存预算 1150MB。"
        case .iphone11Balanced:
            return "iPhone 11 默认档：30 帧、渲染 65%、纹理 384MB、关阴影与 MSAA。"
        case .iphone11Performance:
            return "画面更清楚但更吃内存：渲染 75%、纹理 512MB、低阴影；闪退时退回推荐档。"
        case .modernHigh:
            return "6GB 及以上机型：60 帧、原生分辨率、纹理 1024MB、中阴影。"
        }
    }

    var profile: PerformanceProfile {
        switch self {
        case .iphone11Safe:
            return PerformanceProfile(
                targetFPS: 24, renderScale: 0.5, textureBudgetMB: 256,
                maxTextureSize: 512, shadowQuality: .off, effectsQuality: .off,
                particleDensity: 0.2, drawDistance: 0.45, msaaEnabled: false,
                shaderCacheEnabled: true, memoryBudgetMB: 1150, extraFlags: [:]
            )
        case .iphone11Balanced:
            return PerformanceProfile(
                targetFPS: 30, renderScale: 0.65, textureBudgetMB: 384,
                maxTextureSize: 1024, shadowQuality: .off, effectsQuality: .low,
                particleDensity: 0.35, drawDistance: 0.6, msaaEnabled: false,
                shaderCacheEnabled: true, memoryBudgetMB: 1400, extraFlags: [:]
            )
        case .iphone11Performance:
            return PerformanceProfile(
                targetFPS: 30, renderScale: 0.75, textureBudgetMB: 512,
                maxTextureSize: 1024, shadowQuality: .low, effectsQuality: .low,
                particleDensity: 0.5, drawDistance: 0.75, msaaEnabled: false,
                shaderCacheEnabled: true, memoryBudgetMB: 1650, extraFlags: [:]
            )
        case .modernHigh:
            return PerformanceProfile(
                targetFPS: 60, renderScale: 1.0, textureBudgetMB: 1024,
                maxTextureSize: 2048, shadowQuality: .medium, effectsQuality: .medium,
                particleDensity: 1.0, drawDistance: 1.0, msaaEnabled: true,
                shaderCacheEnabled: true, memoryBudgetMB: 2800, extraFlags: [:]
            )
        }
    }
}

/// 一个原生 iOS 游戏条目：关联游戏本体 + 运行档位 + 核心启动接口
struct GameItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "Dirt Town 泥土小镇"
    /// 游戏内容版本（可选，仅用于记录）
    var version: String = ""
    /// 本体目录的安全域书签（原地读取模式，零拷贝）
    var bookmarkData: Data? = nil
    /// 选择项的显示名
    var pickedName: String? = nil
    /// true：本体已位于启动器沙盒内（Documents 下，同 IPA 核心最稳）
    var installedInApp: Bool = false
    /// 位于启动器 Documents 下相对路径（由“文件”App 复制进来后自动识别，零拷贝）
    var sharedRelativePath: String = ""
    /// 本体根目录相对所选文件夹的子路径（通常留空）
    var contentRoot: String = ""
    /// 启动前必须存在的相对路径列表（可选，用于识别校验）
    var requiredFiles: [String] = []
    /// 传递给原生核心的启动参数（可选）
    var arguments: String = ""
    /// 单游戏覆盖的 URL Scheme 模板；留空使用全局默认
    var schemeTemplate: String = ""
    /// iPhone 11 / 4GB 运行档位
    var profile: PerformanceProfile = PerformancePreset.iphone11Balanced.profile
    var notes: String = ""

    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

extension GameItem {
    static let configSchema = "dirttown-native-launch/3"
    /// 默认游戏核心 URL Scheme 模板（内部可按实际注册协议修改）
    static let defaultSchemeTemplate = "dirttown://play?config={config}&fps={fps}&memory={memory}&steamid={steamid}"
    static let urlPlaceholders = ["{name}", "{package}", "{config}", "{fps}", "{memory}", "{args}", "{steamid}"]

    var hasContent: Bool { installedInApp || bookmarkData != nil }

    /// 本体根目录 URL（沙盒内副本优先；否则解析安全域书签）
    func resolvedContentURL() -> URL? {
        if installedInApp {
            let base: URL
            if !sharedRelativePath.isEmpty {
                base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent(sharedRelativePath, isDirectory: true)
            } else {
                base = GameContentService.installedDirectory(for: id)
            }
            return contentRoot.isEmpty ? base : base.appendingPathComponent(contentRoot)
        }
        guard let bookmark = bookmarkData else { return nil }
        guard let root = GameContentService.resolvedURL(bookmark: bookmark) else { return nil }
        return contentRoot.isEmpty ? root : root.appendingPathComponent(contentRoot)
    }

    static func sampleDirtTown() -> GameItem {
        GameItem(
            name: "Dirt Town 泥土小镇",
            contentRoot: "",
            requiredFiles: [],
            arguments: "",
            schemeTemplate: "",
            profile: PerformancePreset.iphone11Balanced.profile,
            notes: "导入游戏本体文件夹后点「开始游戏」。默认套用 iPhone 11 / 4GB 推荐档位。"
        )
    }
}
