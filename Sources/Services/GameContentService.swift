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
            types = [.folder]
        case .contentFiles:
            types = [.data, .json, .image, .movie, .audio]
        case .modImport:
            types = [.folder, .zip, .data]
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

    /// 原生本体副本存放位置：Documents/DirtTownGames/<gameID>/
    static func installedDirectory(for gameID: UUID) -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DirtTownGames", isDirectory: true)
        return base.appendingPathComponent(gameID.uuidString, isDirectory: true)
    }

    static func makeBookmark(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: [.minimalBookmark],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    /// 解析书签并 startAccessing，调用方结束时必须 stopAccess
    static func access(bookmark: Data) throws -> URL {
        var stale = false
        let url = try URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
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
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
    }

    // MARK: - 导入本体

    /// 导入游戏本体文件夹；默认零拷贝原地读取，copyIntoApp=true 时复制到启动器沙盒。
    static func importGame(
        from url: URL,
        copyIntoApp: Bool = false,
        applyRecommendedProfile: Bool = true
    ) -> GameItem? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let isFolder = url.hasDirectoryPath
        let contentURL = isFolder ? url : url.deletingLastPathComponent()
        let stats = probe(directory: contentURL, game: nil)
        guard stats.accessible, stats.fileCount > 0 else { return nil }

        var game = GameItem(name: url.lastPathComponent)
        game.pickedName = url.lastPathComponent
        game.profile = applyRecommendedProfile
            ? DeviceInfo.recommendedProfile()
            : PerformancePreset.iphone11Balanced.profile

        // 自动识别本体根：若选中的文件夹只含一个子目录且自身没有文件，深入一层
        if isFolder, stats.fileCount == 0 {
            if let sub = try? FileManager.default.contentsOfDirectory(at: url,
                includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]),
               sub.count == 1, sub[0].hasDirectoryPath {
                game.contentRoot = sub[0].lastPathComponent
            }
        }

        if copyIntoApp {
            let target = installedDirectory(for: game.id)
            do {
                try FileManager.default.createDirectory(
                    at: target, withIntermediateDirectories: true
                )
                let source = game.contentRoot.isEmpty ? contentURL : contentURL.appendingPathComponent(game.contentRoot)
                for item in try FileManager.default.contentsOfDirectory(
                    at: source, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                ) {
                    try FileManager.default.copyItem(
                        at: item,
                        to: target.appendingPathComponent(item.lastPathComponent)
                    )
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
            return manifestFound ? "识别成功：已找到游戏本体与清单" : "识别成功：已找到 \(fileCount) 个游戏文件"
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
                        "assets.manifest", "content.manifest"].contains(lower)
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
