import Foundation
import UIKit

/// 内部把原生游戏引擎与启动器合并进同一个 IPA 时的接入点。
///
/// 默认未注册：启动器通过 URL Scheme 拉起独立的游戏核心 App。
/// 内部集成时在 `DirtLauncherApp.init()` 注册一次：
///
/// ```
/// GameCoreBridge.register { game, contentURL, configURL in
///     // 调用你们自己的原生 iOS 游戏引擎启动接口
///     return true
/// }
/// ```
///
/// 注册后「开始游戏」优先走内核直启，无需跨 App 沙盒传路径。
enum GameCoreBridge {
    typealias LaunchHandler = (_ game: GameItem, _ contentURL: URL?, _ configURL: URL?) -> Bool
    typealias InputHandler = (_ event: GamepadEvent) -> Void

    private static var handler: LaunchHandler?
    private static var inputHandler: InputHandler?

    static func register(_ handler: @escaping LaunchHandler) {
        self.handler = handler
    }

    /// 内部核心接入虚拟手柄输入：在内核启动时注册，接收按键与摇杆事件
    static func registerInput(_ handler: @escaping InputHandler) {
        self.inputHandler = handler
    }

    static var isEmbeddedCoreAvailable: Bool { handler != nil }
    static var isInputConnected: Bool { inputHandler != nil }

    @discardableResult
    static func launch(game: GameItem, contentURL: URL?, configURL: URL?) -> Bool {
        handler?(game, contentURL, configURL) ?? false
    }

    static func sendInput(_ event: GamepadEvent) {
        inputHandler?(event)
    }
}

/// 虚拟手柄事件，供内置核心映射为游戏内操作
enum GamepadEvent {
    case button(GamepadButton, pressed: Bool)
    case stick(x: Double, y: Double)
}

enum GamepadButton: String, CaseIterable, Identifiable {
    case up, down, left, right
    case a, b, x, y
    case l1, r1, l2, r2
    case start, select

    var id: String { rawValue }

    var title: String {
        switch self {
        case .up: return "▲"
        case .down: return "▼"
        case .left: return "◀"
        case .right: return "▶"
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l1: return "L1"
        case .r1: return "R1"
        case .l2: return "L2"
        case .r2: return "R2"
        case .start: return "START"
        case .select: return "SELECT"
        }
    }
}

/// 统一启动入口：校验本体 → 释放缓存 → 写原生配置 → 内核直启或 URL Scheme 拉起
enum CoreLauncher {

    enum LaunchResult {
        case embeddedCore
        case openedURL(URL)
        case failed(String)
    }

    static func purgeLauncherCaches() {
        URLCache.shared.removeAllCachedResponses()
    }

    static func start(
        game: GameItem,
        defaultTemplate: String,
        writeConfig: Bool = true
    ) -> LaunchResult {
        guard let contentURL = game.resolvedContentURL() else {
            return .failed("尚未关联游戏本体目录，请先导入正版游戏文件。")
        }

        let probe = GameContentService.probe(directory: contentURL, game: game)
        guard probe.accessible, probe.fileCount > 0 else {
            return .failed("本体目录为空或授权失效，请重新导入游戏文件。")
        }
        if !probe.missingRequired.isEmpty {
            return .failed("识别失败：缺少必需文件 \(probe.missingRequired.prefix(3).joined(separator: "、"))。")
        }

        purgeLauncherCaches()

        var configURL: URL? = nil
        if writeConfig {
            configURL = try? LaunchBuilder.writeConfig(into: contentURL, for: game).1
        }

        if GameCoreBridge.isEmbeddedCoreAvailable {
            if GameCoreBridge.launch(game: game, contentURL: contentURL, configURL: configURL) {
                return .embeddedCore
            }
            return .failed("内置游戏核心启动失败，请检查本体文件与 dirtlauncher.json。")
        }

        guard let url = LaunchBuilder.launchURL(
            for: game,
            defaultTemplate: defaultTemplate,
            contentURL: contentURL
        ) else {
            return .failed("未配置可用的核心 URL Scheme，请在设置中填写。")
        }

        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                NSLog("[DirtTownLauncher] 无法拉起核心 URL: \(url.absoluteString)")
            }
        }
        return .openedURL(url)
    }

    /// 核心 App 是否安装（仅用于提示，不阻塞启动）
    static func isCoreInstalled(game: GameItem, defaultTemplate: String) -> Bool {
        if GameCoreBridge.isEmbeddedCoreAvailable { return true }
        guard let url = LaunchBuilder.launchURL(
            for: game,
            defaultTemplate: defaultTemplate,
            contentURL: game.resolvedContentURL()
        ) else { return false }
        return UIApplication.shared.canOpenURL(url)
    }
}
