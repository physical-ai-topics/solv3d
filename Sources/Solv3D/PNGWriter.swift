import Foundation
#if canImport(Compression) && !PORTABLE
import Compression
#endif

/// Zero-dependency PNG encoder (RGBA8) + tiny bitmap label renderer for diagnostic contact sheets.
public enum PNGWriter {
    public static func writeRGBA(_ rgba: [UInt8], width: Int, height: Int, to path: String) throws {
        let data = encodeRGBA(rgba, width: width, height: height)
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    public static func encodeRGBA(_ rgba: [UInt8], width: Int, height: Int) -> Data {
        var out = Data()
        // PNG signature
        out.append(contentsOf: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        // IHDR
        var ihdr = Data()
        appendBE32(&ihdr, UInt32(width))
        appendBE32(&ihdr, UInt32(height))
        ihdr.append(contentsOf: [8, 6, 0, 0, 0]) // 8-bit RGBA
        appendChunk(&out, type: "IHDR", payload: ihdr)

        // Raw scanlines with filter byte 0 (None)
        let rowBytes = width * 4
        var raw = [UInt8](repeating: 0, count: height * (rowBytes + 1))
        rgba.withUnsafeBytes { src in
            raw.withUnsafeMutableBytes { dst in
                let s = src.baseAddress!
                let d = dst.baseAddress!
                for y in 0..<height {
                    d.storeBytes(of: UInt8(0), toByteOffset: y * (rowBytes + 1), as: UInt8.self)
                    memcpy(d.advanced(by: y * (rowBytes + 1) + 1), s.advanced(by: y * rowBytes), rowBytes)
                }
            }
        }

        // zlib stream: 0x78 0x01 + raw deflate + adler32
        let compressed = zlibCompress(raw)
        appendChunk(&out, type: "IDAT", payload: compressed)
        appendChunk(&out, type: "IEND", payload: Data())
        return out
    }

    private static func zlibCompress(_ raw: [UInt8]) -> Data {
        var result = Data([0x78, 0x01])
        #if canImport(Compression) && !PORTABLE
        let dstCap = max(raw.count + 1024, 4096)
        var dst = [UInt8](repeating: 0, count: dstCap)
        let compLen = raw.withUnsafeBytes { srcBuf -> Int in
            dst.withUnsafeMutableBytes { dstBuf -> Int in
                compression_encode_buffer(
                    dstBuf.bindMemory(to: UInt8.self).baseAddress!,
                    dstCap,
                    srcBuf.bindMemory(to: UInt8.self).baseAddress!,
                    raw.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        if compLen > 0 {
            result.append(dst, count: compLen)
            appendBE32(&result, adler32(raw))
            return result
        }
        #endif
        do {
            // Uncompressed deflate blocks when compression is unavailable
            var pos = 0
            while pos < raw.count {
                let len = min(65535, raw.count - pos)
                let finalFlag: UInt8 = (pos + len >= raw.count) ? 1 : 0
                result.append(finalFlag)
                let l = UInt16(len)
                let nl = ~l
                result.append(UInt8(l & 0xFF)); result.append(UInt8(l >> 8))
                result.append(UInt8(nl & 0xFF)); result.append(UInt8(nl >> 8))
                result.append(contentsOf: raw[pos..<(pos + len)])
                pos += len
            }
        }
        let adler = adler32(raw)
        appendBE32(&result, adler)
        return result
    }

    private static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for b in bytes {
            s1 = (s1 + UInt32(b)) % 65521
            s2 = (s2 + s1) % 65521
        }
        return (s2 << 16) | s1
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in data {
            c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
        }
        return c ^ 0xFFFFFFFF
    }

    private static func appendChunk(_ out: inout Data, type: String, payload: Data) {
        appendBE32(&out, UInt32(payload.count))
        var typeAndPayload = Data(type.utf8)
        typeAndPayload.append(payload)
        out.append(typeAndPayload)
        appendBE32(&out, crc32(typeAndPayload))
    }

    private static func appendBE32(_ out: inout Data, _ v: UInt32) {
        out.append(UInt8((v >> 24) & 0xFF))
        out.append(UInt8((v >> 16) & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8(v & 0xFF))
    }

    // MARK: - Tiny 5x7 Pixel Font & Overlay Drawing for Diagnostic Sheets

    public static func drawRect(_ buf: inout [UInt8], width: Int, height: Int, x: Int, y: Int, w: Int, h: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(width, x + w), y1 = min(height, y + h)
        let alpha = Float(a) / 255.0
        for py in y0..<y1 {
            for px in x0..<x1 {
                let idx = (py * width + px) * 4
                buf[idx]     = UInt8(Float(buf[idx]) * (1 - alpha) + Float(r) * alpha)
                buf[idx + 1] = UInt8(Float(buf[idx + 1]) * (1 - alpha) + Float(g) * alpha)
                buf[idx + 2] = UInt8(Float(buf[idx + 2]) * (1 - alpha) + Float(b) * alpha)
                buf[idx + 3] = 255
            }
        }
    }

    public static func drawCrosshair(_ buf: inout [UInt8], width: Int, height: Int, cx: Int, cy: Int, radius: Int, r: UInt8, g: UInt8, b: UInt8) {
        drawRect(&buf, width: width, height: height, x: cx - radius, y: cy - 1, w: radius * 2 + 1, h: 3, r: r, g: g, b: b, a: 230)
        drawRect(&buf, width: width, height: height, x: cx - 1, y: cy - radius, w: 3, h: radius * 2 + 1, r: r, g: g, b: b, a: 230)
    }

    public static func drawLabel(_ buf: inout [UInt8], width: Int, height: Int, text: String, x: Int, y: Int, scale: Int = 2) {
        let upper = text.uppercased()
        let padX = 8, padY = 5
        let textW = upper.count * 6 * scale
        let textH = 7 * scale
        drawRect(&buf, width: width, height: height, x: x, y: y, w: textW + padX * 2, h: textH + padY * 2, r: 16, g: 20, b: 28, a: 205)
        var cursorX = x + padX
        let startY = y + padY
        for ch in upper {
            let rows = glyph5x7(ch)
            for (ry, bits) in rows.enumerated() {
                for rx in 0..<5 {
                    if (bits & (1 << (4 - rx))) != 0 {
                        drawRect(&buf, width: width, height: height, x: cursorX + rx * scale, y: startY + ry * scale, w: scale, h: scale, r: 242, g: 246, b: 252, a: 255)
                    }
                }
            }
            cursorX += 6 * scale
        }
    }

    private static func glyph5x7(_ ch: Character) -> [UInt8] {
        switch ch {
        case "A": return [0x0E,0x11,0x11,0x1F,0x11,0x11,0x11]
        case "B": return [0x1E,0x11,0x11,0x1E,0x11,0x11,0x1E]
        case "C": return [0x0E,0x11,0x10,0x10,0x10,0x11,0x0E]
        case "D": return [0x1C,0x12,0x11,0x11,0x11,0x12,0x1C]
        case "E": return [0x1F,0x10,0x10,0x1E,0x10,0x10,0x1F]
        case "F": return [0x1F,0x10,0x10,0x1E,0x10,0x10,0x10]
        case "G": return [0x0E,0x11,0x10,0x17,0x11,0x11,0x0E]
        case "H": return [0x11,0x11,0x11,0x1F,0x11,0x11,0x11]
        case "I": return [0x0E,0x04,0x04,0x04,0x04,0x04,0x0E]
        case "J": return [0x07,0x02,0x02,0x02,0x12,0x12,0x0C]
        case "K": return [0x11,0x12,0x14,0x18,0x14,0x12,0x11]
        case "L": return [0x10,0x10,0x10,0x10,0x10,0x10,0x1F]
        case "M": return [0x11,0x1B,0x15,0x15,0x11,0x11,0x11]
        case "N": return [0x11,0x19,0x15,0x13,0x11,0x11,0x11]
        case "O": return [0x0E,0x11,0x11,0x11,0x11,0x11,0x0E]
        case "P": return [0x1E,0x11,0x11,0x1E,0x10,0x10,0x10]
        case "Q": return [0x0E,0x11,0x11,0x11,0x15,0x12,0x0D]
        case "R": return [0x1E,0x11,0x11,0x1E,0x14,0x12,0x11]
        case "S": return [0x0F,0x10,0x10,0x0E,0x01,0x01,0x1E]
        case "T": return [0x1F,0x04,0x04,0x04,0x04,0x04,0x04]
        case "U": return [0x11,0x11,0x11,0x11,0x11,0x11,0x0E]
        case "V": return [0x11,0x11,0x11,0x11,0x11,0x0A,0x04]
        case "W": return [0x11,0x11,0x11,0x15,0x15,0x1B,0x11]
        case "X": return [0x11,0x11,0x0A,0x04,0x0A,0x11,0x11]
        case "Y": return [0x11,0x11,0x0A,0x04,0x04,0x04,0x04]
        case "Z": return [0x1F,0x01,0x02,0x04,0x08,0x10,0x1F]
        case "0": return [0x0E,0x11,0x13,0x15,0x19,0x11,0x0E]
        case "1": return [0x04,0x0C,0x04,0x04,0x04,0x04,0x0E]
        case "2": return [0x0E,0x11,0x01,0x06,0x08,0x10,0x1F]
        case "3": return [0x1E,0x01,0x01,0x0E,0x01,0x01,0x1E]
        case "4": return [0x02,0x06,0x0A,0x12,0x1F,0x02,0x02]
        case "5": return [0x1F,0x10,0x1E,0x01,0x01,0x11,0x0E]
        case "6": return [0x0E,0x10,0x1E,0x11,0x11,0x11,0x0E]
        case "7": return [0x1F,0x01,0x02,0x04,0x08,0x08,0x08]
        case "8": return [0x0E,0x11,0x11,0x0E,0x11,0x11,0x0E]
        case "9": return [0x0E,0x11,0x11,0x0F,0x01,0x02,0x0C]
        case "+": return [0x00,0x04,0x04,0x1F,0x04,0x04,0x00]
        case "-": return [0x00,0x00,0x00,0x1F,0x00,0x00,0x00]
        case "=": return [0x00,0x00,0x1F,0x00,0x1F,0x00,0x00]
        case ".": return [0x00,0x00,0x00,0x00,0x00,0x0C,0x0C]
        case ":": return [0x00,0x0C,0x0C,0x00,0x0C,0x0C,0x00]
        case "/": return [0x01,0x02,0x02,0x04,0x08,0x08,0x10]
        case "(": return [0x02,0x04,0x08,0x08,0x08,0x04,0x02]
        case ")": return [0x08,0x04,0x02,0x02,0x02,0x04,0x08]
        default:  return [0x00,0x00,0x00,0x00,0x00,0x00,0x00]
        }
    }
}
