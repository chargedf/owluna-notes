import Foundation
import Compression

/// 轻量 docx(zip) 读取器：用系统 Compression framework 解压 word/document.xml，
/// 零第三方依赖，iOS 9+（兼容 16.6）。支持 store(0) 与 deflate(8) 两种压缩方法。
enum DocxZipError: LocalizedError {
    case notFound
    case badZip
    case unsupported(Method)

    enum Method: Int { case store = 0, deflate = 8 }

    var errorDescription: String? {
        switch self {
        case .notFound: return "docx 内找不到正文（word/document.xml）"
        case .badZip: return "docx 文件损坏或不受支持"
        case .unsupported(let m): return "不支持的 docx 压缩方式：\(m.rawValue)"
        }
    }
}

struct DocxZipReader {
    /// 从 docx(zip) 中读取指定条目（如 "word/document.xml"）的解压后字节。
    static func read(_ entry: String, in zipURL: URL) throws -> Data {
        let data = try Data(contentsOf: zipURL)
        let bytes = [UInt8](data)
        var i = 0
        while i + 30 <= bytes.count {
            guard read32(bytes, i) == 0x04034b50 else { // PK\x03\x04 local file header
                // 跳过数据描述符或非本地头，逐字节寻找下一个签名。
                i += 1
                continue
            }
            let method = Int(read16(bytes, i + 8))
            let flags = Int(read16(bytes, i + 6))
            let compSize = Int(read32(bytes, i + 18))
            let nameLen = Int(read16(bytes, i + 26))
            let extraLen = Int(read16(bytes, i + 28))
            let nameStart = i + 30
            guard nameStart + nameLen + extraLen <= bytes.count else { throw DocxZipError.badZip }
            let name = String(decoding: bytes[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            var dataStart = nameStart + nameLen + extraLen

            // 若设置了 bit 3，local header 里没有大小，需到 central directory 查真实大小。
            var size = compSize
            if flags & 0x08 != 0 || size == 0 {
                if let central = findInCentralDirectory(name, in: bytes) { size = central }
            }
            guard dataStart + size <= bytes.count else { throw DocxZipError.badZip }

            if name == entry {
                let compressed = Array(bytes[dataStart..<(dataStart + size)])
                switch method {
                case 0: return Data(compressed)
                case 8: return try inflate(compressed)
                default: throw DocxZipError.unsupported(.init(rawValue: method) ?? .deflate)
                }
            }
            dataStart += size
            i = dataStart
        }
        throw DocxZipError.notFound
    }

    /// 在 central directory 中查条目的压缩大小（local header 缺大小时）。
    private static func findInCentralDirectory(_ entry: String, in bytes: [UInt8]) -> Int? {
        var i = 0
        while i + 46 <= bytes.count {
            if read32(bytes, i) == 0x02014b50 { // PK\x01\x02
                let compSize = Int(read32(bytes, i + 20))
                let nameLen = Int(read16(bytes, i + 28))
                let extraLen = Int(read16(bytes, i + 30))
                let commentLen = Int(read16(bytes, i + 32))
                let nameStart = i + 46
                guard nameStart + nameLen <= bytes.count else { return nil }
                let name = String(decoding: bytes[nameStart..<(nameStart + nameLen)], as: UTF8.self)
                if name == entry { return compSize }
                i = nameStart + nameLen + extraLen + commentLen
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func read16(_ b: [UInt8], _ i: Int) -> UInt16 {
        UInt16(b[i]) | UInt16(b[i + 1]) << 8
    }

    private static func read32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }

    /// 用 zlib inflate 解压。逐块写出，直到流结束。
    private static func inflate(_ data: [UInt8]) throws -> Data {
        let bufferSize = 1 << 14
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        let dest = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer {
            compression_stream_destroy(stream)
            dest.deallocate()
            stream.deallocate()
        }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            throw DocxZipError.badZip
        }
        stream.pointee.dest_ptr = dest
        stream.pointee.dest_size = bufferSize

        var output = Data()
        var status = COMPRESSION_STATUS_OK
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = data.count
            repeat {
                status = compression_stream_process(stream, 0)
                let produced = bufferSize - stream.pointee.dest_size
                if produced > 0 {
                    output.append(dest, count: produced)
                    stream.pointee.dest_ptr = dest
                    stream.pointee.dest_size = bufferSize
                }
            } while status == COMPRESSION_STATUS_OK && stream.pointee.src_size > 0
        }
        guard status == COMPRESSION_STATUS_END || status == COMPRESSION_STATUS_OK else {
            throw DocxZipError.badZip
        }
        return output
    }
}
