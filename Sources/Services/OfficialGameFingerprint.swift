import Foundation

/// Steam 正版 Dirt Town.zip（用户新提供的游戏文件包）指纹，v0.4.0 起内置。
/// 用于识别从电脑导出的新游戏本体，避免误认其他压缩包。
enum OfficialGameFingerprint {
    static let zipName = "Dirt Town.zip"
    static let zipSize: Int64 = 328_306_421
    static let zipSHA256 = "93fda202d843121f7f57254f3970710958928c4aca5cbc3aceb9562f0a1b707a"
    static let exeName = "dirttown.exe"
    static let exeSize: Int64 = 34_397_464
    static let exeSHA256 = "9f02cd8c62056b51927afb3ed1f094f2ffa8d0e5589c74083d604a2231cc906c"
    static let dataPackName = "data.pack"
    static let dataPackSize: Int64 = 309_799_262
    static let dataPackSHA256 = "3827dc4bd9906fdae0b8ac4317e82b9d4ef337016a0ad54e84db0d22aead9cb4"
    static let entryCount = 182

    /// 轻量比对：只检查文件名与大小，不在 iPhone 11 上读取 310 MB 做哈希。
    static func matches(directory: URL) -> Bool {
        let exe = directory.appendingPathComponent(exeName)
        let pack = directory.appendingPathComponent(dataPackName)
        guard let a = try? exe.resourceValues(forKeys: [.fileSizeKey]),
              let b = try? pack.resourceValues(forKeys: [.fileSizeKey]) else { return false }
        return Int64(a.fileSize ?? 0) == exeSize && Int64(b.fileSize ?? 0) == dataPackSize
    }
}
