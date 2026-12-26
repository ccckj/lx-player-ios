import Foundation
import CommonCrypto
import Compression
import CryptoKit
import Security

/// 洛雪脚本 `lx.utils` 的原生实现：md5 / randomBytes / aesEncrypt / rsaEncrypt / buffer / zlib
enum LXCrypto {

    // MARK: MD5 / 随机数

    static func md5Hex(_ string: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func randomBytes(_ size: Int) -> [UInt8] {
        let count = max(0, min(size, 4096))
        var bytes = [UInt8](repeating: 0, count: count)
        if count > 0 {
            _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        }
        return bytes
    }

    // MARK: AES（mode 形如 aes-128-ecb / aes-256-cbc，PKCS7 填充，与 Node createCipheriv 一致）

    static func aesEncrypt(data: [UInt8], mode: String, key: [UInt8], iv: [UInt8]) -> [UInt8]? {
        let lower = mode.lowercased()
        let isECB = lower.contains("ecb")
        let keyLength: Int
        if lower.contains("256") { keyLength = kCCKeySizeAES256 }
        else if lower.contains("192") { keyLength = kCCKeySizeAES192 }
        else { keyLength = kCCKeySizeAES128 }

        var keyBytes = key
        if keyBytes.count < keyLength {
            keyBytes += [UInt8](repeating: 0, count: keyLength - keyBytes.count)
        } else if keyBytes.count > keyLength {
            keyBytes = Array(keyBytes.prefix(keyLength))
        }
        var ivBytes = iv
        if ivBytes.count < kCCBlockSizeAES128 {
            ivBytes += [UInt8](repeating: 0, count: kCCBlockSizeAES128 - ivBytes.count)
        }

        let outCapacity = data.count + kCCBlockSizeAES128
        var out = [UInt8](repeating: 0, count: outCapacity)
        var outLength = 0
        let options = CCOptions(kCCOptionPKCS7Padding | (isECB ? kCCOptionECBMode : 0))
        let status: CCCryptorStatus = keyBytes.withUnsafeBufferPointer { keyPtr in
            ivBytes.withUnsafeBufferPointer { ivPtr in
                data.withUnsafeBufferPointer { dataPtr in
                    out.withUnsafeMutableBufferPointer { outPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            options,
                            keyPtr.baseAddress, keyLength,
                            isECB ? nil : UnsafeRawPointer(ivPtr.baseAddress),
                            dataPtr.baseAddress, data.count,
                            outPtr.baseAddress, outCapacity,
                            &outLength
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return Array(out.prefix(outLength))
    }

    // MARK: RSA（无填充，输入左侧补零到密钥长度，与洛雪宿主实现一致）

    static func rsaEncrypt(data: [UInt8], pemKey: String) -> [UInt8]? {
        guard let key = makeRSAPublicKey(pem: pemKey) else { return nil }
        let blockSize = SecKeyGetBlockSize(key)
        guard blockSize > 0, data.count <= blockSize else { return nil }
        var padded = [UInt8](repeating: 0, count: blockSize - data.count)
        padded.append(contentsOf: data)
        var error: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(
            key, .rsaEncryptionRaw, Data(padded) as CFData, &error
        ) as Data? else { return nil }
        return [UInt8](encrypted)
    }

    private static func makeRSAPublicKey(pem: String) -> SecKey? {
        let base64 = pem
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN RSA PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PUBLIC KEY-----", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let der = Data(base64Encoded: base64) else { return nil }
        // SubjectPublicKeyInfo 需要剥掉 ASN.1 头，取出内部 PKCS#1 序列
        let keyData = extractRSAPublicKeyData(from: der) ?? der
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        var error: Unmanaged<CFError>?
        return SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error)
    }

    /// 解析 SPKI: SEQUENCE { SEQUENCE { OID, NULL }, BIT STRING { PKCS#1 } }
    private static func extractRSAPublicKeyData(from der: Data) -> Data? {
        let bytes = [UInt8](der)
        var index = 0
        func readLength() -> Int? {
            guard index < bytes.count else { return nil }
            let first = Int(bytes[index]); index += 1
            if first < 0x80 { return first }
            let count = first & 0x7F
            guard count > 0, count <= 4, index + count <= bytes.count else { return nil }
            var length = 0
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[index]); index += 1
            }
            return length
        }
        func skipTLV() -> Bool {
            guard index < bytes.count else { return false }
            index += 1 // tag
            guard let length = readLength(), index + length <= bytes.count else { return false }
            index += length
            return true
        }
        // 外层 SEQUENCE
        guard index < bytes.count, bytes[index] == 0x30 else { return nil }
        index += 1
        guard readLength() != nil else { return nil }
        // 算法标识 SEQUENCE
        guard skipTLV() else { return nil }
        // BIT STRING
        guard index < bytes.count, bytes[index] == 0x03 else { return nil }
        index += 1
        guard let length = readLength(), length > 1, index + length <= bytes.count else { return nil }
        // 第一个字节是未使用位数
        return Data(bytes[(index + 1)..<(index + length)])
    }

    // MARK: Buffer 编解码

    static func bufferFrom(string: String, encoding: String) -> [UInt8] {
        switch encoding.lowercased() {
        case "base64":
            return Data(base64Encoded: string).map { [UInt8]($0) } ?? []
        case "hex":
            var bytes: [UInt8] = []
            var chars = Array(string.filter { !$0.isWhitespace })
            if chars.count % 2 == 1 { chars.insert("0", at: 0) }
            var i = 0
            while i + 1 < chars.count {
                if let byte = UInt8(String(chars[i...i + 1]), radix: 16) {
                    bytes.append(byte)
                }
                i += 2
            }
            return bytes
        case "binary", "latin1":
            return string.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
        default: // utf8 / utf-8
            return [UInt8](string.utf8)
        }
    }

    static func bufToString(bytes: [UInt8], format: String) -> String {
        switch format.lowercased() {
        case "base64":
            return Data(bytes).base64EncodedString()
        case "hex":
            return bytes.map { String(format: "%02x", $0) }.joined()
        case "binary", "latin1":
            return String(bytes.map { Character(UnicodeScalar($0)) })
        default:
            return String(bytes: bytes, encoding: .utf8) ?? ""
        }
    }

    // MARK: zlib（Node zlib.deflate/inflate 是 zlib 格式；Apple Compression 是裸 deflate 流）

    static func zlibDeflate(_ data: [UInt8]) -> [UInt8]? {
        guard let raw = compress(data, operation: COMPRESSION_STREAM_ENCODE) else { return nil }
        var out: [UInt8] = [0x78, 0x9C]
        out.append(contentsOf: raw)
        let adler = adler32(data)
        out.append(UInt8((adler >> 24) & 0xFF))
        out.append(UInt8((adler >> 16) & 0xFF))
        out.append(UInt8((adler >> 8) & 0xFF))
        out.append(UInt8(adler & 0xFF))
        return out
    }

    static func zlibInflate(_ data: [UInt8]) -> [UInt8]? {
        // 先按裸 deflate 试
        if let out = compress(data, operation: COMPRESSION_STREAM_DECODE) { return out }
        // zlib 格式：2 字节头 + deflate + 4 字节 adler
        if data.count > 6, let out = compress(Array(data[2..<(data.count - 4)]),
                                              operation: COMPRESSION_STREAM_DECODE) {
            return out
        }
        // gzip 格式：跳过 10 字节头（不处理 FEXTRA/FNAME 等可选字段的复杂情况）
        if data.count > 18, data[0] == 0x1F, data[1] == 0x8B,
           let out = compress(Array(data[10..<(data.count - 8)]),
                              operation: COMPRESSION_STREAM_DECODE) {
            return out
        }
        return nil
    }

    private static func compress(_ data: [UInt8], operation: compression_stream_operation) -> [UInt8]? {
        guard !data.isEmpty else { return [] }
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0,
            state: nil
        )
        guard compression_stream_init(&stream, operation, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { return nil }
        defer { compression_stream_destroy(&stream) }

        let bufferSize = 64 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { dstBuffer.deallocate() }

        var output: [UInt8] = []
        var status = COMPRESSION_STATUS_OK
        data.withUnsafeBufferPointer { src in
            stream.src_ptr = src.baseAddress!
            stream.src_size = src.count
            repeat {
                stream.dst_ptr = dstBuffer
                stream.dst_size = bufferSize
                let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                status = compression_stream_process(&stream, flags)
                let produced = bufferSize - stream.dst_size
                if produced > 0 {
                    output.append(contentsOf: UnsafeBufferPointer(start: dstBuffer, count: produced))
                }
            } while status == COMPRESSION_STATUS_OK
        }
        guard status == COMPRESSION_STATUS_END else { return nil }
        return output
    }

    private static func adler32(_ data: [UInt8]) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }
}
