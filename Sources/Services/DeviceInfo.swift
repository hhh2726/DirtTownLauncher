import Foundation
import Darwin
import UIKit

/// 设备内存档位：iPhone 11 为 4GB 级，是本项目主要优化目标
enum DeviceTier {
    case lowMemory      // 约 3GB 及以下
    case fourGB         // 4GB（iPhone 11 / 11 Pro / SE2 等）
    case modern         // 6GB 及以上

    var title: String {
        switch self {
        case .lowMemory: return "低内存机型（≤3GB）"
        case .fourGB:    return "4GB 机型（iPhone 11 等）"
        case .modern:    return "较大内存机型（≥6GB）"
        }
    }

    /// 自动推荐档位
    var preset: PerformancePreset {
        switch self {
        case .lowMemory: return .iphone11Safe
        case .fourGB:    return .iphone11Balanced
        case .modern:    return .modernHigh
        }
    }
}

struct DeviceInfo {

    /// utsname 机型标识，例如 iPhone12,1
    static var modelIdentifier: String {
        var system = utsname()
        uname(&system)
        let mirror = Mirror(reflecting: system.machine)
        return mirror.children.reduce("") { partial, element in
            guard let value = element.value as? Int8, value != 0 else { return partial }
            return partial + String(UnicodeScalar(UInt8(value)))
        }
    }

    static var marketingName: String {
        modelNames[modelIdentifier] ?? modelIdentifier
    }

    static var physicalMemoryGB: Double {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    }

    static var iosVersion: String {
        UIDevice.current.systemVersion
    }

    static var processorCount: Int {
        ProcessInfo.processInfo.processorCount
    }

    static var tier: DeviceTier {
        let gb = physicalMemoryGB
        if gb < 3.5 { return .lowMemory }
        if gb < 5.5 { return .fourGB }
        return .modern
    }

    /// 当前 App 仍可申请的内存估算（MB），仅作启动前参考
    static var availableMemoryMB: Int? {
        let bytes = os_proc_available_memory()
        guard bytes > 0 else { return nil }
        return Int(bytes) / 1_048_576
    }

    /// 按当前设备自动推荐运行档位
    static func recommendedProfile() -> PerformanceProfile {
        tier.preset.profile
    }

    /// 启动前内存状态建议
    static func memoryAdvice(availableMB: Int?) -> String {
        switch tier {
        case .lowMemory:
            return "约 3GB 内存：进游戏前重启手机并清空后台，建议使用「4GB 稳定优先」档。"
        case .fourGB:
            if let mb = availableMB, mb < 1000 {
                return "当前可用内存约 \(mb)MB，偏低：建议点「清理缓存」、清空后台或重启手机后再进游戏；若仍闪退请切到「4GB 稳定优先」档。"
            }
            return "iPhone 11 / 4GB：已默认 30 帧、渲染 65%、纹理 384MB、内存预算 1400MB、关阴影与 MSAA、开启着色器缓存。若加载期闪退，一键切到「稳定优先」档。"
        case .modern:
            return "内存较充裕，默认 60 帧档；若需要更长续航可切到 iPhone 11 推荐档。"
        }
    }

    /// 是否建议在启动前降档
    static func shouldWarnBeforeLaunch(availableMB: Int?) -> Bool {
        guard tier == .fourGB || tier == .lowMemory, let mb = availableMB else { return false }
        return mb < 1000
    }

    private static let modelNames: [String: String] = [
        "iPhone10,1": "iPhone 8",
        "iPhone10,4": "iPhone 8",
        "iPhone10,2": "iPhone 8 Plus",
        "iPhone10,5": "iPhone 8 Plus",
        "iPhone10,3": "iPhone X",
        "iPhone10,6": "iPhone X",
        "iPhone11,2": "iPhone XS",
        "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max",
        "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11",
        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE（第 2 代）",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,6": "iPhone SE（第 3 代）"
    ]
}
