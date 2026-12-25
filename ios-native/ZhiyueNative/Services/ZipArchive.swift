import Foundation
#if canImport(Compression)
import Compression
#endif

/// 轻量 ZIP 读写：写出使用 STORE（无需压缩库，跨端完全一致）；读取支持 STORE 与 DEFLATE（用于 DOCX/XLSX）。
enum ZipError: LocalizedError {
    case invalidArchive(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive(let s): return "ZIP 损坏：" + s
        case .unsupported(let s): return "ZIP 不支持：" + s
        }
    }
}

struct ZipEntry: Sendable {
    var name: String
    var data: Data
    var method: UInt16
}

enum ZipArchive {

    // MARK: 写入

    private static func appendU16(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(v & 0xFF)); data.append(UInt8((v >> 8) & 0xFF))
    }

    private static func appendU32(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(v & 0xFF)); data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF)); data.append(UInt8((v >> 24) & 0xFF))
    }

    private static func readU16(_ data: Data, _ off: Int) -> UInt16 {
        UInt16(data[off]) | (UInt16(data[off + 1]) << 8)
    }

    private static func readU32(_ data: Data, _ off: Int) -> UInt32 {
        UInt32(data[off]) | (UInt32(data[off + 1]) << 8)
            | (UInt32(data[off + 2]) << 16) | (UInt32(data[off + 3]) << 24)
    }

    /// 写出 STORE 型 ZIP。entries 顺序即写入顺序。
    static func write(_ entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central: [(name: String, crc: UInt32, size: UInt32, offset: UInt32)] = []
        let dosTime: UInt16 = 0
        let dosDate: UInt16 = (0 << 9) | (1 << 5) | 1   // 1980-01-01，固定值保证可复现
        for e in entries {
            guard let nameData = e.name.data(using: .utf8), !e.name.isEmpty else { continue }
            let crc = HashUtil.crc32(e.data)
            let size = UInt32(e.data.count)
            let offset = UInt32(out.count)
            appendU32(&out, 0x04034b50)
            appendU16(&out, 20)
            appendU16(&out, 0x0800)             // UTF-8 文件名
            appendU16(&out, 0)                   // STORE
            appendU16(&out, dosTime)
            appendU16(&out, dosDate)
            appendU32(&out, crc)
            appendU32(&out, size)
            appendU32(&out, size)
            appendU16(&out, UInt16(nameData.count))
            appendU16(&out, 0)
            out.append(nameData)
            out.append(e.data)
            central.append((e.name, crc, size, offset))
        }
        let cdStart = UInt32(out.count)
        for c in central {
            guard let nameData = c.name.data(using: .utf8) else { continue }
            appendU32(&out, 0x02014b50)
            appendU16(&out, 20)
            appendU16(&out, 20)
            appendU16(&out, 0x0800)
            appendU16(&out, 0)
            appendU16(&out, dosTime)
            appendU16(&out, dosDate)
            appendU32(&out, c.crc)
            appendU32(&out, c.size)
            appendU32(&out, c.size)
            appendU16(&out, UInt16(nameData.count))
            appendU16(&out, 0)
            appendU16(&out, 0)
            appendU16(&out, 0)
            appendU16(&out, 0)
            appendU32(&out, 0)
            appendU32(&out, c.offset)
            out.append(nameData)
        }
        let cdSize = UInt32(out.count) - cdStart
        appendU32(&out, 0x06054b50)
        appendU16(&out, 0)
        appendU16(&out, 0)
        appendU16(&out, UInt16(central.count))
        appendU16(&out, UInt16(central.count))
        appendU32(&out, cdSize)
        appendU32(&out, cdStart)
        appendU16(&out, 0)
        return out
    }

    // MARK: 读取

    static func isSafePath(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix("/") || name.contains("\\") || name.contains("\0") { return false }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0 == ".." || $0 == "." || $0.isEmpty }
    }

    /// 解压安全上限（A03）：条目数、单文件大小、总解压大小与压缩比，防压缩炸弹 / 磁盘内存耗尽。
    static let maxEntries = 5000
    static let maxEntryBytes = 64 * 1024 * 1024
    static let maxTotalBytes = 512 * 1024 * 1024
    static let maxRatio = 1000

    static func read(_ data: Data) throws -> [ZipEntry] {
        guard data.count >= 22 else { throw ZipError.invalidArchive("文件过短") }
        let bytes = [UInt8](data)
        // 从尾部查找 EOCD
        let minPos = max(0, bytes.count - 22 - 65535)
        var eocd = -1
        var i = bytes.count - 22
        while i >= minPos {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocd = i; break
            }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.invalidArchive("找不到目录结尾标记") }
        let total = Int(readU16(data, eocd + 10))
        let cdSize = Int(readU32(data, eocd + 12))
        let cdOffset = Int(readU32(data, eocd + 16))
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count else {
            throw ZipError.invalidArchive("目录偏移越界")
        }
        guard total >= 0, total <= maxEntries else {
            throw ZipError.invalidArchive("条目数量超出安全上限（" + String(total) + "）")
        }
        var pos = cdOffset
        var out: [ZipEntry] = []
        var totalUncompressed = 0
        for _ in 0..<total {
            guard pos + 46 <= data.count, readU32(data, pos) == 0x02014b50 else {
                throw ZipError.invalidArchive("中央目录项损坏")
            }
            let method = readU16(data, pos + 10)
            let crc = readU32(data, pos + 16)
            let compSize = Int(readU32(data, pos + 20))
            let uncompSize = Int(readU32(data, pos + 24))
            guard uncompSize >= 0, uncompSize <= maxEntryBytes else {
                throw ZipError.invalidArchive("单个文件解压后过大：" + String(uncompSize) + " 字节")
            }
            guard compSize >= 0, compSize <= data.count else {
                throw ZipError.invalidArchive("压缩数据大小异常")
            }
            let nameLen = Int(readU16(data, pos + 28))
            let extraLen = Int(readU16(data, pos + 30))
            let commentLen = Int(readU16(data, pos + 32))
            let localOffset = Int(readU32(data, pos + 42))
            guard pos + 46 + nameLen <= data.count else { throw ZipError.invalidArchive("文件名越界") }
            let nameData = data.subdata(in: (pos + 46)..<(pos + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            pos += 46 + nameLen + extraLen + commentLen
            if name.hasSuffix("/") { continue }
            guard isSafePath(name) else { throw ZipError.invalidArchive("非法路径：" + name) }
            guard localOffset + 30 <= data.count, readU32(data, localOffset) == 0x04034b50 else {
                throw ZipError.invalidArchive("本地文件头损坏：" + name)
            }
            let lNameLen = Int(readU16(data, localOffset + 26))
            let lExtraLen = Int(readU16(data, localOffset + 28))
            let start = localOffset + 30 + lNameLen + lExtraLen
            guard start + compSize <= data.count else { throw ZipError.invalidArchive("数据越界：" + name) }
            let comp = data.subdata(in: start..<(start + compSize))
            let raw: Data
            if method == 0 {
                raw = comp
            } else if method == 8 {
                guard compSize == 0 || uncompSize <= compSize * maxRatio + 1024 * 1024 else {
                    throw ZipError.invalidArchive("压缩比异常（疑似压缩炸弹）：" + name)
                }
                guard let inf = inflateRaw(comp, expected: uncompSize) else {
                    throw ZipError.unsupported("无法解压：" + name)
                }
                raw = inf
            } else {
                throw ZipError.unsupported("压缩方式 " + String(method) + "：" + name)
            }
            guard raw.count == uncompSize else {
                throw ZipError.invalidArchive("解压后大小与声明不一致：" + name)
            }
            totalUncompressed += raw.count
            guard totalUncompressed <= maxTotalBytes else {
                throw ZipError.invalidArchive("解压总量超出安全上限")
            }
            if !raw.isEmpty || crc != 0 {
                guard HashUtil.crc32(raw) == crc else { throw ZipError.invalidArchive("CRC 校验失败：" + name) }
            }
            out.append(ZipEntry(name: name, data: raw, method: method))
        }
        return out
    }

    // MARK: DEFLATE

    private static func inflateRaw(_ data: Data, expected: Int) -> Data? {
        #if canImport(Compression)
        if expected == 0 { return Data() }
        if expected > maxEntryBytes { return nil }
        var capacity = max(expected, 1)
        for _ in 0..<6 {
            var dst = [UInt8](repeating: 0, count: capacity)
            let got = data.withUnsafeBytes { src -> Int in
                guard let sp = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return dst.withUnsafeMutableBufferPointer { dp -> Int in
                    guard let dpBase = dp.baseAddress else { return 0 }
                    return compression_decode_buffer(dpBase, capacity, sp, data.count, nil, COMPRESSION_ZLIB)
                }
            }
            if got > 0 {
                if got == capacity && capacity < 64 * 1024 * 1024 {
                    capacity *= 2
                    continue
                }
                return Data(dst[0..<got])
            }
            if capacity >= 64 * 1024 * 1024 { break }
            capacity *= 2
        }
        return nil
        #else
        return nil
        #endif
    }
}
