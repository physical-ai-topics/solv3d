import Foundation

/// Stream frames so a long clip does not require keeping the movie in memory.
final class FrameWriter {
    private let output: URL
    private let ext: String
    private let width, height, fps: Int
    private var file: FileHandle?

    init?(_ path: String, width: Int, height: Int, fps: Int) throws {
        output = URL(fileURLWithPath: path)
        ext = output.pathExtension.lowercased()
        guard ["png", "y4m", "gif"].contains(ext) else { return nil }
        guard (2...8192).contains(width), (2...8192).contains(height), width * height <= 33_554_432 else {
            throw DSLError("video frames must fit within 32 megapixels")
        }
        self.width = width
        self.height = height
        self.fps = fps
        guard ext != "png" else { return }
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data()
        if ext == "gif" {
            data.append(contentsOf: "GIF89a".utf8)
            data.append(contentsOf: word(width) + word(height) + [0xf7, 0, 0])
            // Shared 3:3:2 RGB palette. A fixed palette avoids inter-frame flicker.
            for i in 0..<256 {
                data.append(UInt8((i >> 5) * 255 / 7))
                data.append(UInt8(((i >> 2) & 7) * 255 / 7))
                data.append(UInt8((i & 3) * 85))
            }
            data.append(contentsOf: [33, 255, 11])
            data.append(contentsOf: "NETSCAPE2.0".utf8)
            data.append(contentsOf: [3, 1, 0, 0, 0])
        } else {
            data = Data("YUV4MPEG2 W\(width) H\(height) F\(fps):1 Ip A1:1 C444\n".utf8)
        }
        try data.write(to: output, options: .atomic)
        file = try FileHandle(forWritingTo: output)
        try file?.seekToEnd()
    }

    private func word(_ x: Int) -> [UInt8] { [UInt8(x & 255), UInt8(x >> 8)] }

    func append(_ rgba: [UInt8], frame: Int) throws {
        guard rgba.count == width * height * 4 else { throw DSLError("invalid frame size") }
        if ext == "png" {
            let stem = output.deletingPathExtension().path
            let path = stem + String(format: "-%04d.png", frame)
            try PNGWriter.writeRGBA(rgba, width: width, height: height, to: path)
        } else if ext == "gif" {
            // Round cumulative time to the nearest centisecond.
            func time(_ i: Int) -> Int { (i * 100 + fps / 2) / fps }
            var data = Data([33, 249, 4, 0] + word(time(frame + 1) - time(frame)) + [0, 0])
            data.append(contentsOf: [44, 0, 0, 0, 0])
            data.append(contentsOf: word(width) + word(height) + [0, 8])
            let encoded = lzw(rgba)
            for start in stride(from: 0, to: encoded.count, by: 255) {
                let n = min(255, encoded.count - start)
                data.append(UInt8(n))
                data.append(contentsOf: encoded[start..<(start + n)])
            }
            data.append(0)
            try file?.write(contentsOf: data)
        } else {
            let n = width * height
            var planes = [UInt8](repeating: 0, count: 3 * n)
            for i in 0..<n {
                let r = Int(rgba[4 * i])
                let g = Int(rgba[4 * i + 1])
                let b = Int(rgba[4 * i + 2])
                planes[i] = UInt8(16 + ((66 * r + 129 * g + 25 * b + 128) >> 8))
                planes[n + i] = UInt8(128 + ((-38 * r - 74 * g + 112 * b + 128) >> 8))
                planes[2 * n + i] = UInt8(128 + ((112 * r - 94 * g - 18 * b + 128) >> 8))
            }
            try file?.write(contentsOf: Data("FRAME\n".utf8))
            try file?.write(contentsOf: Data(planes))
        }
    }

    func finish() throws {
        if ext == "gif" { try file?.write(contentsOf: Data([0x3b])) }
        try file?.close()
        file = nil
    }

    private func lzw(_ rgba: [UInt8]) -> [UInt8] {
        var bytes = [UInt8]()
        var table = [Int: Int]()
        var width = 9
        var next = 258
        var bits = 0
        var pending = 0
        func emit(_ code: Int) {
            pending |= code << bits
            bits += width
            while bits >= 8 {
                bytes.append(UInt8(pending & 255))
                pending >>= 8
                bits -= 8
            }
            if next == 1 << width && width < 12 { width += 1 }
        }
        emit(256)
        var prefix = -1
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = (Int(rgba[i]) * 7 + 127) / 255
            let g = (Int(rgba[i + 1]) * 7 + 127) / 255
            let b = (Int(rgba[i + 2]) * 3 + 127) / 255
            let pixel = (r << 5) | (g << 2) | b
            if prefix < 0 {
                prefix = pixel
                continue
            }
            let key = prefix << 8 | pixel
            if let match = table[key] {
                prefix = match
                continue
            }
            emit(prefix)
            if next < 4096 {
                table[key] = next
                next += 1
            } else {
                emit(256)
                table.removeAll(keepingCapacity: true)
                next = 258
                width = 9
            }
            prefix = pixel
        }
        emit(prefix)
        emit(257)
        if bits > 0 { bytes.append(UInt8(pending)) }
        return bytes
    }
}
