# 泥土启动器 DirtTownLauncher（iPhone / iPad，iOS 15+）

> **v0.3.0：原生 iOS 游戏启动器（不含 UTM / Madeira / Wine / DXVK / bat）**
>
> 流程：**电脑导出正版游戏本体 → 导入 iPhone 启动器 → 自动识别 → 一键进游戏**。
> 针对 iPhone 11（A13 / 4GB）自动套用防闪退档位，支持 Steam OpenID 联机身份验证与虚拟手柄。

## 功能

- **导入即识别**：选择「我的 iPhone」里的游戏本体文件夹（零拷贝授权），或多选本体文件复制到启动器沙盒；自动扫描文件、识别清单，支持自定义「必需文件」校验，识别成功即可点「开始游戏」。
- **iPhone 11 / 4GB 优化**：按设备自动套用档位（iPhone 11 默认 30 FPS、渲染 65%、纹理 384MB、内存预算 1400MB、关阴影与 MSAA、开启着色器缓存）；实时可用内存提示、启动前释放缓存、一键「清缓存 + 稳定优先档」兜底。
- **Steam 联机身份验证**：Steam OpenID 2.0 登录，经 `check_authentication` 校验获得 SteamID64，写入 `dirtlauncher.json` 并通过 `{steamid}` 传给核心。**不校验游戏购买、不读取票据、不需要 API Key**，登录与否都不阻塞启动游戏。
- **虚拟手柄**：摇杆 + 方向键 + A/B/X/Y + L1/R1/L2/R2 + START/SELECT，多点触控，事件经 `GameCoreBridge.sendInput` 转发给内置核心。
- **原生启动配置**：`dirtlauncher.json`（schema `dirttown-native-launch/3`），含 `content`、`profile`、`device`、`steam`、`launch`；URL Scheme 占位符 `{name} {package} {config} {fps} {memory} {args} {steamid}`。
- **MOD 管理与内部诊断**：`mods/` 导入与 `_` 前缀启停；本体状态、档位预览、诊断报告与可分发配置导入导出。

## 使用步骤

1. 用签名工具安装本 IPA（建议勾选「增加内存限制」）。
2. 在电脑上导出正版游戏本体文件夹，放到 iPhone「文件 → 我的 iPhone」（纯英文路径），确认已下载到本地。
3. 打开启动器 → 点「导入游戏本体文件夹」→ 显示「识别成功」。
4. 点「开始游戏」：写入配置、释放缓存、拉起游戏核心。若提示未检测到核心，请在设置中填写你们核心实际注册的 URL Scheme；内部合并 IPA 时由 `GameCoreBridge` 直启。
5. 联机前可在设置中登录 Steam 账号获取 SteamID64；游戏内调出虚拟手柄（需核心合并进同一 IPA）。

## GitHub 云 Mac 编译 IPA

仓库内置 `.github/workflows/build-ipa.yml`，push 到 `main` 或手动 Run workflow 后会在 `macos-14` 上执行 `xcodegen generate` + `xcodebuild`，产出未签名 IPA 并发布到 Release（`latest` 标签）与 Artifacts。

本地 Mac 编译：`./build_ipa.sh unsigned` → `build/DirtTownLauncher-0.3.0-unsigned.ipa`。

## 内部核心接入（合并为同一 IPA）

在 `DirtLauncherApp.init()` 注册一次：

```swift
GameCoreBridge.register { game, contentURL, configURL in
    // 使用 contentURL 与 configURL 启动原生游戏引擎
    return true
}
GameCoreBridge.registerInput { event in
    switch event {
    case .button(let button, let pressed): /* 映射按键 */ break
    case .stick(let x, let y): /* 映射摇杆 */ break
    }
}
```

## 项目结构

```
DirtTownLauncher/
├── project.yml                      # XcodeGen：iOS 15、Steam 回调 Scheme、entitlements
├── DirtTownLauncher.entitlements    # increased-memory-limit
├── build_ipa.sh                     # gen/open/unsigned/install
├── .github/workflows/build-ipa.yml  # 云 Mac 编译并发布 IPA
└── Sources/
    ├── DirtLauncherApp.swift
    ├── Models/GameItem.swift        # GameItem / PerformanceProfile / PerformancePreset
    ├── Store/GameStore.swift
    ├── Services/
    │   ├── GameContentService.swift # 本体导入、自动识别、目录探测
    │   ├── LaunchBuilder.swift      # dirtlauncher.json v3、URL 模板
    │   ├── GameCoreBridge.swift     # 内核直启与虚拟手柄输入桥接、CoreLauncher
    │   ├── SteamAuthService.swift   # Steam OpenID 2.0 登录
    │   ├── DeviceInfo.swift         # 机型/内存/4GB 档位推荐
    │   ├── LaunchPackageService.swift
    │   └── ShareSheet.swift
    └── Views/
        ├── GameListView.swift
        ├── GameDetailView.swift
        ├── GameEditView.swift
        ├── VirtualGamepadView.swift
        ├── DiagnosticsView.swift
        ├── GameModView.swift
        ├── SettingsView.swift
        ├── RuntimeGuideView.swift
        └── InfoRow.swift
```

游戏配置保存于 `Application Support/DirtTownLauncher/games.json`；本体副本位于 `Documents/DirtTownGames/`；目录授权以安全域书签持久化。
