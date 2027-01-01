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

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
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

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !urls.isEmpty else { return }
            onPick(urls)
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

    /// 导入游戏本体文件夹 / zip 压缩包；默认零拷贝原地读取，copyIntoApp=true 时复制到启动器沙盒。
    static func importGame(
        from url: URL,
        copyIntoApp: Bool = false,
        applyRecommendedProfile: Bool = true
    ) -> GameItem? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        let isFolder = fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue

        // zip 压缩包：直接解压到启动器沙盒并识别
        if !isFolder && url.pathExtension.lowercased() == "zip" {
            return importZip(from: url, applyRecommendedProfile: applyRecommendedProfile)
        }

        // UIDocumentPicker 返回的文件夹 URL 可能不带尾部斜杠，必须用 FileManager 判断
        let contentURL = isFolder ? URL(fileURLWithPath: url.path, isDirectory: true) : url.deletingLastPathComponent()
        let stats = probe(directory: contentURL, game: nil)
        guard stats.accessible, stats.fileCount > 0 else { return nil }

        let displayName = isFolder ? contentURL.lastPathComponent : url.lastPathComponent
        var game = GameItem(name: displayName)
        game.pickedName = contentURL.lastPathComponent
        game.profile = applyRecommendedProfile
            ? DeviceInfo.recommendedProfile()
            : PerformancePreset.iphone11Balanced.profile

        // 若选中的是外层文件夹，自动下探到含 dirttown.exe / data.pack 的本体根
        if let (_, sub) = findBodyRoot(in: contentURL), !sub.isEmpty {
            game.contentRoot = sub
        }

        if copyIntoApp {
            let target = installedDirectory(for: game.id)
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                let source = game.contentRoot.isEmpty ? contentURL : contentURL.appendingPathComponent(game.contentRoot)
                for item in try fm.contentsOfDirectory(
                    at: source, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                ) {
                    try fm.copyItem(at: item, to: target.appendingPathComponent(item.lastPathComponent))
                }
                game.contentRoot = ""
                game.installedInApp = true
                game.bookmarkData = nil
            } catch {
                return nil
            }
        } else {
            game.bookmarkData = makeBookmark(for: contentURL)
            game.installedInApp = false
        }

        return game
    }

    /// 解压 zip 到 Documents/DirtTownGames/<包名>/，并自动识别本体根
    private static func importZip(from url: URL, applyRecommendedProfile: Bool) -> GameItem? {
        let fm = FileManager.default
        let name = url.deletingPathExtension().lastPathComponent
        let target = installedDirectoryBase().appendingPathComponent(name, isDirectory: true)
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            try ZipExtractor.extract(zipFile: url, to: target)
        } catch {
            return nil
        }
        var game = GameItem(name: name)
        game.installedInApp = true
        game.sharedRelativePath = relativeToDocuments(target)
        game.pickedName = url.lastPathComponent
        game.profile = applyRecommendedProfile
            ? DeviceInfo.recommendedProfile()
            : PerformancePreset.iphone11Balanced.profile
        if let (_, sub) = findBodyRoot(in: target), !sub.isEmpty {
            game.contentRoot = sub
        }
        return game
    }

    /// 自动扫描启动器 Documents 目录：用户在“文件”App 中复制进来的游戏文件夹 / zip 会自动识别。
    /// 零拷贝，不需要系统文件选择器授权；返回待合并的 GameItem（调用方按 sharedRelativePath 去重）。
    static func autoDiscoverSharedContent() -> [GameItem] {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let base = installedDirectoryBase()
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)

        var dirs: [URL] = []
        let tops = (try? fm.contentsOfDirectory(
            at: docs, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        for top in tops {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: top.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                dirs.append(top)
                if top.lastPathComponent == "DirtTownGames",
                   let subs = try? fm.contentsOfDirectory(
                       at: top, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
                   ) {
                    for sub in subs {
                        var subIsDir: ObjCBool = false
                        if fm.fileExists(atPath: sub.path, isDirectory: &subIsDir), subIsDir.boolValue {
                            dirs.append(sub)
                        }
                    }
                }
            } else if top.pathExtension.lowercased() == "zip" {
                let target = base.appendingPathComponent(top.deletingPathExtension().lastPathComponent, isDirectory: true)
                if !fm.fileExists(atPath: target.path) {
                    try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                    if (try? ZipExtractor.extract(zipFile: top, to: target)) != nil {
                        try? fm.removeItem(at: top)
                    }
                }
                dirs.append(target)
            }
        }

        var results: [GameItem] = []
        for dir in dirs {
            guard let (root, sub) = findBodyRoot(in: dir) else { continue }
            let rel = relativeToDocuments(root)
            guard !rel.isEmpty else { continue }
            var game = GameItem(name: dir.lastPathComponent == "DirtTownGames" ? "Dirt Town 泥土小镇" : root.lastPathComponent)
            game.installedInApp = true
            game.sharedRelativePath = rel
            game.contentRoot = ""
            game.pickedName = root.lastPathComponent
            game.profile = DeviceInfo.recommendedProfile()
            _ = sub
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
            manifestFound: false, hasLaunchConfig: false,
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
