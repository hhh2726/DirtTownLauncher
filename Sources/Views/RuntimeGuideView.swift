import SwiftUI

/// 内部说明：导入识别流程、iPhone 11 4GB 优化、Steam 联机身份、核心与虚拟手柄对接
struct RuntimeGuideView: View {
    var body: some View {
        Form {
            flowSection
            memorySection
            steamSection
            gamepadSection
            integrationSection
            linksSection
        }
        .navigationTitle("4GB 优化与核心对接")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var flowSection: some View {
        Section("从导入到开玩") {
            step("在电脑上导出游戏本体文件夹，放到 iPhone 的「文件 → 我的 iPhone」（纯英文路径更稳），确认已下载到本地。")
            step("启动器点「导入游戏本体文件夹」，自动扫描文件、识别清单并套用本机推荐档位。")
            step("详情页显示「识别成功」后点「开始游戏」：启动器写入 dirtlauncher.json、释放缓存，并拉起原生核心进入游戏。")
            step("可在编辑页填写「必需文件」列表做更严格的识别校验；缺失时会明确提示缺少哪些文件。")
        }
    }

    private var memorySection: some View {
        Section("iPhone 11 / 4GB 防闪退") {
            step("默认档位：30 FPS、渲染 65%、纹理 384MB、单张贴图 1024、内存预算 1400MB、关阴影与 MSAA、开启着色器缓存。")
            step("闪退兜底：详情页「清缓存 + 稳定优先档」切到 24 FPS / 渲染 50% / 纹理 256MB / 预算 1150MB；进游戏前重启手机并清空后台。")
            step("签名工具安装时勾选「增加内存限制」（com.apple.developer.kernel.increased-memory-limit）。该权限仅部分机型生效，且不突破 4GB 物理上限。")
            step("档位参数由游戏核心读取 dirtlauncher.json 生效；核心应把纹理池与渲染目标控制在 memoryBudgetMB 内。")
        }
    }

    private var steamSection: some View {
        Section("Steam 联机身份") {
            step("设置页「登录 Steam 账号」走 Steam OpenID 2.0，回调后由 Steam check_authentication 校验，得到 17 位 SteamID64。")
            step("SteamID64 写入 dirtlauncher.json 的 steam 字段，并通过 URL 占位符 {steamid} 传给核心，用于联机识别。")
            step("不校验游戏购买、不读取 Steam 票据、不需要 API Key；未登录也不影响启动游戏。")
        }
    }

    private var gamepadSection: some View {
        Section("虚拟手柄") {
            step("详情页可打开虚拟手柄覆盖层：左摇杆、方向键、A/B/X/Y、L1/L2/R1/R2、START/SELECT，支持多点触控。")
            step("按键与摇杆事件通过 GameCoreBridge.sendInput(_:) 发送 GamepadEvent，内置核心注册 GameCoreBridge.registerInput 即可接收。")
            step("iOS 不允许一个 App 的界面悬浮在另一个 App 之上，因此外置核心模式下虚拟手柄无法覆盖游戏画面；需要把核心合并进同一 IPA。")
        }
    }

    private var integrationSection: some View {
        Section("核心对接（内部合并 IPA）") {
            step("把原生游戏引擎 target 与启动器编译进同一 IPA。")
            step("在 DirtLauncherApp.init() 调用 GameCoreBridge.register { game, contentURL, configURL in ... } 直接启动引擎，并调用 GameCoreBridge.registerInput 接收虚拟手柄事件。")
            step("外置核心模式则在设置中填写核心注册的 URL Scheme，占位符：\(GameItem.urlPlaceholders.joined(separator: " "))。")
            step("生成配置位于本体根目录 dirtlauncher.json（schema \(GameItem.configSchema)），包含 content、profile、device、steam、launch 字段。")
        }
    }

    private var linksSection: some View {
        Section("参考") {
            Link("Apple：Increased Memory Limit 权限",
                 destination: URL(string: "https://developer.apple.com/cn/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit")!)
            Link("Steam OpenID 2.0 登录规范",
                 destination: URL(string: "https://partner.steamgames.com/doc/webapi/openid")!)
        }
    }

    @ViewBuilder
    private func step(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(text).font(.footnote)
        }
    }
}
