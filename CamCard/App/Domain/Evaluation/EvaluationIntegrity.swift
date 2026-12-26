import Foundation

// B13：评估所需的最小完整性校验。只做纯计算，不读盘、不写盘，也不代表图像一定能被
// 系统解码器完整渲染——完整 inflate 证据由独立工具在验证记录中单列。

/// 纯 Swift SHA-256（FIPS 180-4）；Linux 容器没有 CryptoKit，因此不依赖系统框架。
public enum SHA256 {

    private static let constants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    public static func hexDigest(of data: Data) -> String {
        hexDigest(of: [UInt8](data))
    }

    public static func hexDigest(of bytes: [UInt8]) -> String {
        var state: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
        ]
        var message = bytes
        let bitLength = UInt64(bytes.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 {
            message.append(0)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
        }

        var schedule = [UInt32](repeating: 0, count: 64)
        var offset = 0
        while offset < message.count {
            for index in 0..<16 {
                let base = offset + index * 4
                schedule[index] = (UInt32(message[base]) << 24)
                    | (UInt32(message[base + 1]) << 16)
                    | (UInt32(message[base + 2]) << 8)
                    | UInt32(message[base + 3])
            }
            for index in 16..<64 {
                let s0 = rotateRight(schedule[index - 15], 7)
                    ^ rotateRight(schedule[index - 15], 18)
                    ^ (schedule[index - 15] >> 3)
                let s1 = rotateRight(schedule[index - 2], 17)
                    ^ rotateRight(schedule[index - 2], 19)
                    ^ (schedule[index - 2] >> 10)
                schedule[index] = schedule[index - 16] &+ s0 &+ schedule[index - 7] &+ s1
            }

            var a = state[0], b = state[1], c = state[2], d = state[3]
            var e = state[4], f = state[5], g = state[6], h = state[7]
            for index in 0..<64 {
                let s1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25)
                let choice = (e & f) ^ (~e & g)
                let temp1 = h &+ s1 &+ choice &+ constants[index] &+ schedule[index]
                let s0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ majority
                h = g; g = f; f = e; e = d &+ temp1
                d = c; c = b; b = a; a = temp1 &+ temp2
            }

            state[0] = state[0] &+ a
            state[1] = state[1] &+ b
            state[2] = state[2] &+ c
            state[3] = state[3] &+ d
            state[4] = state[4] &+ e
            state[5] = state[5] &+ f
            state[6] = state[6] &+ g
            state[7] = state[7] &+ h
            offset += 64
        }

        return state.map { String(format: "%08x", $0) }.joined()
    }

    private static func rotateRight(_ value: UInt32, _ amount: UInt32) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }
}

/// PNG 块校验用的 CRC-32（IEEE 802.3），与 zlib 的 `crc32` 一致。
public enum CRC32 {

    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (0xedb8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    public static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffff_ffff
    }
}

public struct PNGStructureInfo: Codable, Equatable {

    public let width: Int
    public let height: Int
    public let bitDepth: Int
    public let colorType: Int
    public let chunkCount: Int

    public init(width: Int, height: Int, bitDepth: Int, colorType: Int, chunkCount: Int) {
        self.width = width
        self.height = height
        self.bitDepth = bitDepth
        self.colorType = colorType
        self.chunkCount = chunkCount
    }
}

public enum PNGStructureError: Error, Equatable {

    case badSignature
    case truncated(offset: Int)
    case crcMismatch(chunk: String)
    case missingHeader
    case missingPixelData
    case missingEnd
}

/// 只校验结构：签名、IHDR、每个块的 CRC、IDAT 是否存在、IEND 是否收尾。
/// 不 inflate 像素数据，因此「结构通过」不等于「系统解码器一定能渲染」。
public enum PNGStructure {

    private static let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

    public static func inspect(_ data: Data) -> Result<PNGStructureInfo, PNGStructureError> {
        let bytes = [UInt8](data)
        guard bytes.count >= signature.count else {
            return .failure(.truncated(offset: 0))
        }
        guard Array(bytes[0..<signature.count]) == signature else {
            return .failure(.badSignature)
        }

        var offset = signature.count
        var width: Int?
        var height: Int?
        var bitDepth = 0
        var colorType = 0
        var chunkCount = 0
        var hasPixelData = false
        var reachedEnd = false

        while offset < bytes.count {
            guard offset + 8 <= bytes.count else {
                return .failure(.truncated(offset: offset))
            }
            let length = (Int(bytes[offset]) << 24)
                | (Int(bytes[offset + 1]) << 16)
                | (Int(bytes[offset + 2]) << 8)
                | Int(bytes[offset + 3])
            let typeBytes = Array(bytes[(offset + 4)..<(offset + 8)])
            let type = String(decoding: typeBytes, as: UTF8.self)
            let bodyStart = offset + 8
            let crcStart = bodyStart + length
            let nextOffset = crcStart + 4
            guard length >= 0, nextOffset <= bytes.count else {
                return .failure(.truncated(offset: offset))
            }
            if type == "IHDR" {
                guard length >= 13 else {
                    return .failure(.truncated(offset: offset))
                }
                let body = Array(bytes[bodyStart..<(bodyStart + length)])
                width = (Int(body[0]) << 24) | (Int(body[1]) << 16) | (Int(body[2]) << 8) | Int(body[3])
                height = (Int(body[4]) << 24) | (Int(body[5]) << 16) | (Int(body[6]) << 8) | Int(body[7])
                bitDepth = Int(body[8])
                colorType = Int(body[9])
            }
            let crcBytes = Array(bytes[bodyStart..<crcStart])
            let expected = (UInt32(bytes[crcStart]) << 24)
                | (UInt32(bytes[crcStart + 1]) << 16)
                | (UInt32(bytes[crcStart + 2]) << 8)
                | UInt32(bytes[crcStart + 3])
            guard CRC32.checksum(typeBytes + crcBytes) == expected else {
                return .failure(.crcMismatch(chunk: type))
            }
            if type == "IDAT" {
                hasPixelData = true
            }
            chunkCount += 1
            offset = nextOffset
            if type == "IEND" {
                reachedEnd = true
                break
            }
        }

        guard let width, let height else {
            return .failure(.missingHeader)
        }
        guard hasPixelData else {
            return .failure(.missingPixelData)
        }
        guard reachedEnd else {
            return .failure(.missingEnd)
        }
        return .success(
            PNGStructureInfo(
                width: width,
                height: height,
                bitDepth: bitDepth,
                colorType: colorType,
                chunkCount: chunkCount
            )
        )
    }
}
