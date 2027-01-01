import Foundation
import Compression

/// iOS 兼容的流式 ZIP 解压器（FileManager.unzipItem 仅 macOS 可用）。
/// 支持 store(0) 与 deflate(8)，逐块解压，避免 300MB 级数据包造成内存峰值。
enum ZipExtractor {

    enum ZipError: Error, LocalizedError {
        case cannotOpen
        case invalidArchive
        case unsupportedMethod(UInt16)
        case inflateFailed
        case unsafePath(String)

        var errorDescription: String? {
            switch self {
            case .cannotOpen: return "无法打开 zip 文件"
            case .invalidArchive: return "zip 格式无效或已损坏"
            case .unsupportedMethod(let m): return "不支持的 zip 压缩方式：\(m)"
            case .inflateFailed: return "解压失败，文件可能不完整"
            case .unsafePath(let p): return "zip 包含不安全路径：\(p)"
            }
        }
    }

    private static let eocdSignature: UInt32 = 0x06054b50
    private static let cdSignature: UInt32 = 0x02014b50
    private static let localSignature: UInt32 = 0x04034b50

    static func extract(zipFile zipURL: URL, to destDir: URL) throws {
        guard let handle = FileHandle(forReadingAtPath: zipURL.path) else {
            throw ZipError.cannotOpen
        }
        defer { try? handle.close() }

        let fileLength = handle.seekToEndOfFile()
        guard fileLength >= 22 else { throw ZipError.invalidArchive }

        // 1. 定位 End of Central Directory（注释最长 65535 字节）
        let tailLength = UInt64(min(fileLength, 65557))
        let tailStart = fileLength - tailLength
        try handle.seek(toOffset: tailStart)
        guard let tail = try handle.read(upToCount: Int(tailLength)) else {
            throw ZipError.invalidArchive
        }
        let tailBytes = [UInt8](tail)
        var eocdRelative: Int? = nil
        if tailBytes.count >= 22 {
            for i in stride(from: tailBytes.count - 22, through: 0, by: -1) {
                if readU32(tailBytes, i) == eocdSignature {
                    let commentLen = Int(readU16(tailBytes, i + 20))
                    if i + 22 + commentLen == tailBytes.count {
                        eocdRelative = i
                        break
                    }
                }
            }
        }
        guard let eocd = eocdRelative else { throw ZipError.invalidArchive }

        let totalEntries = Int(readU16(tailBytes, eocd + 10))
        let cdSize = UInt64(readU32(tailBytes, eocd + 12))
        let cdOffset = UInt64(readU32(tailBytes, eocd + 16))
        guard cdOffset + cdSize <= fileLength, totalEntries > 0 else {
            throw ZipError.invalidArchive
        }

        // 2. 读取 Central Directory
        try handle.seek(toOffset: cdOffset)
        guard let cdData = try handle.read(upToCount: Int(cdSize)) else {
            throw ZipError.invalidArchive
        }
        let cd = [UInt8](cdData)
        let fm = FileManager.default
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        var pos = 0
        for _ in 0..<totalEntries {
            guard pos + 46 <= cd.count, readU32(cd, pos) == cdSignature else {
                throw ZipError.invalidArchive
            }
            let method = readU16(cd, pos + 10)
            let compressedSize = UInt64(readU32(cd, pos + 20))
            let nameLen = Int(readU16(cd, pos + 28))
            let extraLen = Int(readU16(cd, pos + 30))
            let commentLen = Int(readU16(cd, pos + 32))
            let localOffset = UInt64(readU32(cd, pos + 42))
            guard pos + 46 + nameLen <= cd.count else { throw ZipError.invalidArchive }
            let nameData = Data(cd[(pos + 46)..<(pos + 46 + nameLen)])
            let name = String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1)
                ?? ""
            pos += 46 + nameLen + extraLen + commentLen

            guard !name.isEmpty else { continue }
            let cleaned = name.replacingOccurrences(of: "\\", with: "/")
            guard !cleaned.contains("..") && !cleaned.hasPrefix("/") else {
                throw ZipError.unsafePath(name)
            }
            let target = destDir.appendingPathComponent(cleaned, isDirectory: cleaned.hasSuffix("/"))
            if cleaned.hasSuffix("/") {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

            // 3. 读 Local File Header 定位数据区
            guard localOffset + 30 <= fileLength else { throw ZipError.invalidArchive }
            try handle.seek(toOffset: localOffset)
            guard let localHead = try handle.read(upToCount: 30),
                  localHead.count == 30 else { throw ZipError.invalidArchive }
            let lh = [UInt8](localHead)
            guard readU32(lh, 0) == localSignature else { throw ZipError.invalidArchive }
            let lhNameLen = Int(readU16(lh, 26))
            let lhExtraLen = Int(readU16(lh, 28))
            let dataOffset = localOffset + 30 + UInt64(lhNameLen) + UInt64(lhExtraLen)
            guard dataOffset <= fileLength else { throw ZipError.invalidArchive }
            try handle.seek(toOffset: dataOffset)

            guard method == 0 || method == 8 else { throw ZipError.unsupportedMethod(method) }
            try fm.createFile(atPath: target.path, contents: nil)
            guard let outHandle = FileHandle(forWritingAtPath: target.path) else {
                throw ZipError.cannotOpen
            }
            defer { try? outHandle.close() }

            if method == 0 {
                try copyExact(from: handle, to: outHandle, count: compressedSize)
            } else {
                try inflateStream(from: handle, to: outHandle, compressedSize: compressedSize)
            }
        }
    }

    private static func copyExact(from input: FileHandle, to output: FileHandle, count: UInt64) throws {
        var remaining = count
        let chunk = 256 * 1024
        while remaining > 0 {
            let want = UInt64(min(UInt64(chunk), remaining))
            guard let data = try input.read(upToCount: Int(want)), !data.isEmpty else {
                throw ZipError.invalidArchive
            }
            try output.write(contentsOf: data)
            remaining -= UInt64(data.count)
        }
    }

    private static func inflateStream(from input: FileHandle, to output: FileHandle, compressedSize: UInt64) throws {
        var stream = z_stream()
        stream.zalloc = nil
        stream.zfree = nil
        stream.opaque = nil
        // -MAX_WBITS = raw DEFLATE（ZIP 使用的格式）
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ZipError.inflateFailed
        }
        defer { _ = inflateEnd(&stream) }

        let inSize = 64 * 1024
        let outSize = 64 * 1024
        let inBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: inSize)
        let outBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: outSize)
        defer {
            inBuf.deallocate()
            outBuf.deallocate()
        }

        var remaining = compressedSize
        var finished = false
        while !finished {
            let want = Int(min(UInt64(inSize), remaining))
            if want == 0 {
                stream.next_in = nil
                stream.avail_in = 0
            } else {
                guard let data = try input.read(upToCount: want), !data.isEmpty else {
                    throw ZipError.invalidArchive
                }
                data.copyBytes(to: inBuf, count: data.count)
                remaining -= UInt64(data.count)
                stream.next_in = inBuf
                stream.avail_in = UInt32(data.count)
            }

            repeat {
                stream.next_out = outBuf
                stream.avail_out = UInt32(outSize)
                let status = inflate(&stream, Z_NO_FLUSH)
                let produced = outSize - Int(stream.avail_out)
                if produced > 0 {
                    try output.write(contentsOf: Data(bytes: outBuf, count: produced))
                }
                if status == Z_STREAM_END {
                    finished = true
                    break
                }
                if status != Z_OK && status != Z_BUF_ERROR {
                    throw ZipError.inflateFailed
                }
                if stream.avail_in == 0 && produced == 0 { break }
            } while true

            if remaining == 0 && !finished {
                throw ZipError.inflateFailed
            }
        }
    }

    private static func readU16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
