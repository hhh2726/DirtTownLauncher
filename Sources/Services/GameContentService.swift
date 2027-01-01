import SwiftUI
import UniformTypeIdentifiers

/// 系统文件选择器：导入游戏本体文件夹 / 多个本体文件 / MOD / 启动配置包
struct GameDocumentPicker: UIViewControllerRepresentable {
    enum PickKind {
        case contentFolder
        case contentFiles
        case modImport
        case packageImport
    }

    let kind: PickKind
    let onPick: ([URL]) -> Void
    var onCancel: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType]
        switch kind {
        case .contentFolder:
            // 同时允许文件夹、zip 压缩包与任意本体文件，避免 iOS 选择器过滤掉游戏文件
            types = [.folder, .zip, .item]
        case .contentFiles:
            types = [.item, .data, .json, .image, .movie, .audio]
        case .modImport:
            types = [.folder, .zip, .data, .item]
        case .packageImport:
            types = [.json]
        }

        // 按 Apple 官方目录访问规范：选文件夹必须 asCopy=false 以获取安全作用域 URL；
        // App 拿到 URL 后会立即复制进自己的 Documents 永久保存，避免重启后授权失效。
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types,
            asCopy: kind == .packageImport
        )
        picker.allowsMultipleSelection = (kind == .contentFiles)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        let onCancel: (() -> Void)?

        init(onPick: @escaping ([URL]) -> Void, onCancel: (() -> Void)? = nil) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel?()
        }
    }
}

/// 游戏本体目录的访问、导入、自动识别与配置写入
enum GameContentService {

    enum ContentError: Error, LocalizedError {
        case cannotResolveBookmark
        case cannotAccessDirectory
        case emptyContent
        case copyFailed

        var errorDescription: String? {
            switch self {
            case .cannotResolveBookmark:
                return "无法恢复所选本体目录的访问授权，请重新导入游戏文件夹。"
            case .cannotAccessDirectory:
                return "系统拒绝访问该目录，请确认本体已放在“我的 iPhone”并已下载到本地。"
            case .emptyContent:
                return "所选目录为空，未找到游戏本体文件。"
            case .copyFailed:
                return "复制本体文件失败，请检查剩余存储空间。"
            }
        }
    }

    /// 原生本体存放根目录：Documents/DirtTownGames/
    static func installedDirectoryBase() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DirtTownGames", isDirectory: true)
    }

    /// 原生本体副本存放位置：Documents/DirtTownGames/<gameID>/
    static func installedDirectory(for gameID: UUID) -> URL {
        installedDirectoryBase().appendingPathComponent(gameID.uuidString, isDirectory: true)
    }

    /// 转换为相对 Documents 的路径，供“文件”App 直接放入的目录零拷贝使用
    static func relativeToDocuments(_ url: URL) -> String {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        let path = url.path
        if path == docs { return "" }
        if path.hasPrefix(docs + "/") {
            return String(path.dropFirst(docs.count + 1))
        }
        return ""
    }

    static func makeBookmark(for url: URL) -> Data? {
        // iOS 上不能传 .withSecurityScope，但必须用默认选项生成包含安全作用域的书签，
        // 否则重启后无法再访问“文件”App 中授权的目录。
        try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    /// 解析书签并 startAccessing，调用方结束时必须 stopAccess
    static func access(bookmark: Data) throws -> URL {
        var stale = false
        let url = try URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        guard url.startAccessingSecurityScopedResource() else {
            throw ContentError.cannotAccessDirectory
        }
        return url
    }

    static func stopAccess(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }

    /// 只解析 URL，不开启访问
    static func resolvedURL(bookmark: Data) -> URL? {
        var stale = false
        return try? URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }

    // MARK: - 导入本体

    /// 判断目录是否包含 Dirt Town 本体特征文件（不依赖内部清单格式）
    static func looksLikeGameBody(_ dir: URL) -> Bool {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.contains { name in
            let lower = name.lowercased()
            return lower == "dirttown.exe" || lower == "data.pack"
                || lower == "manifest.json" || lower == "game.manifest"
                || lower.hasSuffix(".pak") || lower.hasSuffix(".bundle")
        }
    }

    /// 在目录中定位真正的本体根（支持多套一层目录的情况）
    static func findBodyRoot(in dir: URL) -> (URL, String)? {
        let fm = FileManager.default
        if looksLikeGameBody(dir) { return (dir, "") }
        guard let subs = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return nil }
        for sub in subs {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue,
               looksLikeGameBody(sub) {
                return (sub, sub.lastPathComponent)
            }
        }
        return nil
    }

    /// 精确识别 Dirt Town 本体特征（视频中的文件夹含 dirttown.exe 与 data.pack）
    static func hasDirtTownSignature(_ dir: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.contains { name in
            let lower = name.lowercased()
            return lower == "dirttown.exe" || lower == "data.pack"
        }
    }

    /// 从用户点选的任意 URL（文件夹 / 文件夹内部某个文件 / 外层目录）定位本体根。
    /// allowParent=true 时向上回溯最多 3 级，覆盖「进入文件夹内部直接点打开」的情况。
    private static func locateBodyRoot(from url: URL, allowParent: Bool) -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
        let startDir = (exists && isDir.boolValue) ? url : url.deletingLastPathComponent()

        var cursor: URL? = startDir
        let maxLevels = allowParent ? 3 : 0
        for level in 0...maxLevels {
            guard let dir = cursor else { break }
            if hasDirtTownSignature(dir) { return dir }
            // 下探一层子目录（兼容多套了一层文件夹的情况）
            if let subs = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            ) {
                for sub in subs {
                    var subIsDir: ObjCBool = false
                    if fm.fileExists(atPath: sub.path, isDirectory: &subIsDir),
                       subIsDir.boolValue, hasDirtTownSignature(sub) {
                        return sub
                    }
                }
            }
            if level >= maxLevels { break }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            cursor = parent
        }
        return nil
    }

    /// 导入结果：成功返回条目与探测报告，失败返回可直接展示给用户的具体原因
    enum ImportOutcome {
        case success(GameItem, ContentProbe)
        case failed(String)
    }

    private static func makeGame(from bodyRoot: URL, applyRecommendedProfile: Bool) -> GameItem {
        let folderName = bodyRoot.lastPathComponent
        var game = GameItem(name: folderName == "Dirt Town" ? "Dirt Town 泥土小镇" : folderName)
        game.pickedName = folderName
        game.profile = applyRecommendedProfile
            ? DeviceInfo.recommendedProfile()
            : PerformancePreset.iphone11Balanced.profile
        return game
    }

    /// 清理文件选择器 asCopy 复制进 Documents/Inbox 的临时副本，避免 300MB 重复占用
    private static func cleanupInboxIfNeeded(for url: URL) {
        let fm = FileManager.default
        let inbox = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox", isDirectory: true)
        guard url.path.hasPrefix(inbox.path + "/") else { return }
        let relative = String(url.path.dropFirst(inbox.path.count + 1))
        guard let first = relative.split(separator: "/").first else { return }
        try? fm.removeItem(at: inbox.appendingPathComponent(String(first)))
    }

    /// 新版导入：把选中的本体复制进启动器永久目录，消除 iOS 安全作用域失效与重启后识别不了的问题。
    static func importGameDetailed(
        from url: URL,
        applyRecommendedProfile: Bool = true
    ) -> ImportOutcome {
        let fm = FileManager.default
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        guard fm.fileExists(atPath: url.path) else {
            return .failed("系统没有返回可读取的路径。\n请在「文件」App 退到 Dirt Town 文件夹的上一级，选中 Dirt Town 文件夹后再点右上角「打开」。")
        }

        var isDir: ObjCBool = false
        _ = fm.fileExists(atPath: url.path, isDirectory: &isDir)
        if !isDir.boolValue && url.pathExtension.lowercased() == "zip" {
            return .failed("你选中的是 Dirt Town.zip 压缩包。\n请先在系统「文件」App 长按 zip → 解压，再选中解压出的 Dirt Town 文件夹点「打开」。")
        }

        guard let bodyRoot = locateBodyRoot(from: url, allowParent: true) else {
            let startDir = isDir.boolValue ? url : url.deletingLastPathComponent()
            let entries = (try? fm.contentsOfDirectory(atPath: startDir.path)) ?? []
            let preview = entries.prefix(8).joined(separator: "、")
            return .failed("在「\(startDir.lastPathComponent)」及其上级目录里没有找到 dirttown.exe 或 data.pack。\n当前目录看到：\(preview.isEmpty ? "（空目录）" : preview)")
        }

        let installedBase = installedDirectoryBase()
        var game = makeGame(from: bodyRoot, applyRecommendedProfile: applyRecommendedProfile)

        // 已经在启动器管理目录内，零拷贝直接关联
        if bodyRoot.path.hasPrefix(installedBase.path + "/") {
            game.installedInApp = true
            game.sharedRelativePath = relativeToDocuments(bodyRoot)
            game.bookmarkData = nil
            return .success(game, probe(directory: bodyRoot, game: game))
        }

        let target = installedDirectory(for: game.id)
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            let items = try fm.contentsOfDirectory(
                at: bodyRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )
            guard !items.isEmpty else {
                try? fm.removeItem(at: target)
                return .failed("游戏文件夹为空，没有找到任何本体文件。")
            }
            for item in items {
                let dest = target.appendingPathComponent(item.lastPathComponent)
                if !fm.fileExists(atPath: dest.path) {
                    try fm.copyItem(at: item, to: dest)
                }
            }
            game.installedInApp = true
            game.sharedRelativePath = ""
            game.contentRoot = ""
            game.bookmarkData = nil
            cleanupInboxIfNeeded(for: url)
            let result = probe(directory: target, game: game)
            return .success(game, result)
        } catch {
            // 复制失败（多为空间不足）时，退回原地授权书签模式
            if relativeToDocuments(bodyRoot).isEmpty,
               let bookmark = makeBookmark(for: bodyRoot) {
                game.bookmarkData = bookmark
                game.installedInApp = false
                let fallback = probe(bookmark: bookmark, game: game)
                if fallback.isRecognized { return .success(game, fallback) }
            }
            try? fm.removeItem(at: target)
            return .failed("复制游戏文件失败：\(error.localizedDescription)\n请确认 iPhone 剩余空间大于 1 GB。")
        }
    }

    /// 兼容旧调用入口
    static func importGame(
        from url: URL,
        copyIntoApp: Bool = false,
        applyRecommendedProfile: Bool = true
    ) -> GameItem? {
        switch importGameDetailed(from: url, applyRecommendedProfile: applyRecommendedProfile) {
        case .success(let game, _):
            return game
        case .failed:
            return nil
        }
    }

    /// 自动扫描启动器 Documents 目录：用户在“文件”App 中复制进来的游戏文件夹会自动识别。
    /// 只扫描顶层用户目录，跳过启动器自己管理的 DirtTownGames，避免重复条目。
    static func autoDiscoverSharedContent() -> [GameItem] {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let base = installedDirectoryBase()
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)

        var results: [GameItem] = []
        var seen = Set<String>()
        let tops = (try? fm.contentsOfDirectory(
            at: docs, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        for top in tops {
            let name = top.lastPathComponent
            if name == "DirtTownGames" || name == "Inbox" { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: top.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let bodyRoot = locateBodyRoot(from: top, allowParent: false) else { continue }
            let rel = relativeToDocuments(bodyRoot)
            guard !rel.isEmpty, !seen.contains(rel) else { continue }
            seen.insert(rel)
            var game = makeGame(from: bodyRoot, applyRecommendedProfile: true)
            game.installedInApp = true
            game.sharedRelativePath = rel
            game.contentRoot = ""
            game.bookmarkData = nil
            results.append(game)
        }
        return results
    }

    /// 多选本体文件导入：全部复制到启动器 Documents/DirtTownGames/<id>/
    static func importFiles(_ urls: [URL], name: String) -> GameItem? {
        guard !urls.isEmpty else { return nil }
        var game = GameItem(name: name)
        game.pickedName = "\(urls.count) 个本体文件"
        game.profile = DeviceInfo.recommendedProfile()
        let target = installedDirectory(for: game.id)

        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for url in urls {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                let dest = target.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: url, to: dest)
            }
            game.installedInApp = true
            game.bookmarkData = nil
            return game
        } catch {
            return nil
        }
    }

    /// 删除 App 沙盒内的本体副本（原地授权模式不会删除手机上的原文件）
    static func removeInstalledContent(for gameID: UUID) throws {
        let dir = installedDirectory(for: gameID)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }

    // MARK: - 自动识别与校验

    struct ContentProbe {
        let accessible: Bool
        let rootName: String?
        let fileCount: Int
        let totalBytes: Int64
        let manifestFound: Bool
        let officialMatch: Bool
        let hasLaunchConfig: Bool
        let requiredFiles: [String]
        let missingRequired: [String]
        let enabledMods: [String]
        let disabledMods: [String]
        let error: String?

        var modsCount: Int { enabledMods.count + disabledMods.count }
        /// 识别成功：目录可读、有文件、必需文件齐全
        var isRecognized: Bool {
            accessible && fileCount > 0 && missingRequired.isEmpty
        }
        var statusText: String {
            if !accessible { return "识别失败：\(error ?? "目录不可访问")" }
            if fileCount == 0 { return "识别失败：目录为空" }
            if !missingRequired.isEmpty {
                return "识别失败：缺少 \(missingRequired.prefix(2).joined(separator: "、"))"
            }
            if officialMatch {
                return "识别成功：已匹配官方 Dirt Town.zip 正版本体指纹（dirttown.exe / data.pack）"
            }
            if manifestFound {
                return "识别成功：已找到 Dirt Town 游戏本体（dirttown.exe / data.pack）"
            }
            return "识别成功：已找到 \(fileCount) 个游戏文件"
        }
    }

    /// 只读检查本体目录（限制遍历规模，避免在超大目录卡顿）
    static func probe(directory: URL, game: GameItem?) -> ContentProbe {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else {
            return emptyProbe(error: "本体目录不存在或授权失效，请重新导入。")
        }

        var fileCount = 0
        var totalBytes: Int64 = 0
        var manifestFound = false
        var visited = 0
        let maxFiles = 4000
        let maxDirectories = 250

        func walk(_ dir: URL, depth: Int) {
            guard depth <= 6, visited < maxDirectories, fileCount < maxFiles else { return }
            visited += 1
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            for item in items {
                if fileCount >= maxFiles { break }
                let name = item.lastPathComponent
                if name == ".DS_Store" { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: item.path, isDirectory: &isDir) else { continue }

                if isDir.boolValue {
                    if name == "mods" { continue }
                    walk(item, depth: depth + 1)
                } else {
                    fileCount += 1
                    let values = try? item.resourceValues(forKeys: [.fileSizeKey])
                    totalBytes += Int64(values?.fileSize ?? 0)
                    let lower = name.lowercased()
                    if ["manifest.json", "game.manifest", "dirtlauncher.json",
                        "assets.manifest", "content.manifest", "dirttown.exe", "data.pack"].contains(lower)
                        || lower.hasSuffix(".pak") || lower.hasSuffix(".bundle") {
                        manifestFound = true
                    }
                }
            }
        }
        walk(directory, depth: 0)

        let modsURL = directory.appendingPathComponent("mods", isDirectory: true)
        let mods = (try? fm.contentsOfDirectory(
            at: modsURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ).map { $0.lastPathComponent }) ?? []
        let enabledMods = mods.filter { !$0.hasPrefix("_") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let disabledMods = mods.filter { $0.hasPrefix("_") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        let required = game?.requiredFiles ?? []
        let missing = required.filter { path in
            let cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\\", with: "/")
            guard !cleaned.isEmpty else { return false }
            return !fm.fileExists(atPath: directory.appendingPathComponent(cleaned).path)
        }

        return ContentProbe(
            accessible: true,
            rootName: directory.lastPathComponent,
            fileCount: fileCount,
            totalBytes: totalBytes,
            manifestFound: manifestFound,
            officialMatch: OfficialGameFingerprint.matches(directory: directory),
            hasLaunchConfig: fm.fileExists(
                atPath: directory.appendingPathComponent(LaunchBuilder.configFileName).path
            ),
            requiredFiles: required,
            missingRequired: missing,
            enabledMods: enabledMods,
            disabledMods: disabledMods,
            error: nil
        )
    }

    /// 通过书签只读探测
    static func probe(bookmark: Data?, game: GameItem?) -> ContentProbe {
        guard let bookmark = bookmark else {
            return emptyProbe(error: "未关联本机游戏本体目录")
        }
        do {
            let root = try access(bookmark: bookmark)
            defer { stopAccess(root) }
            let dir: URL
            if let sub = game?.contentRoot, !sub.isEmpty {
                dir = root.appendingPathComponent(sub)
            } else {
                dir = root
            }
            return probe(directory: dir, game: game)
        } catch {
            return emptyProbe(error: error.localizedDescription)
        }
    }

    /// 按当前 GameItem 探测其本体目录
    static func probe(game: GameItem) -> ContentProbe {
        if let url = game.resolvedContentURL() {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            return probe(directory: url, game: game)
        }
        return emptyProbe(error: "未关联本机游戏本体目录")
    }

    /// 写入 dirtlauncher.json 到书签授权的本体目录
    @discardableResult
    static func writeConfigIntoGameFolder(bookmark: Data, game: GameItem) throws -> (String, URL) {
        let root = try access(bookmark: bookmark)
        defer { stopAccess(root) }
        let dir = game.contentRoot.isEmpty ? root : root.appendingPathComponent(game.contentRoot)
        return try LaunchBuilder.writeConfig(into: dir, for: game)
    }

    private static func emptyProbe(error: String) -> ContentProbe {
        ContentProbe(
            accessible: false, rootName: nil, fileCount: 0, totalBytes: 0,
            manifestFound: false, officialMatch: false, hasLaunchConfig: false,
            requiredFiles: [], missingRequired: [],
            enabledMods: [], disabledMods: [], error: error
        )
    }

    static func sizeText(_ bytes: Int64) -> String {
        if bytes >= 1_073_741_824 {
            return String(format: "%.2f GB", Double(bytes) / 1_073_741_824.0)
        }
        if bytes >= 1_048_576 {
            return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
        }
        if bytes >= 1024 {
            return String(format: "%.0f KB", Double(bytes) / 1024.0)
        }
        return "\(bytes) B"
    }
}
