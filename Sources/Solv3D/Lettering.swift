import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif
#if canImport(CoreText) && !PORTABLE
import CoreText
#endif

enum Lettering {
    private struct Glyph: Decodable {
        let width: Float
        let loops: [[[Float]]]
    }

    private static let embedded = try? JSONDecoder().decode([String: Glyph].self, from: Data(Embedded.outlines.utf8))

    static func solid(_ text: String, size: Float, height: Float, tracking: Float, font: String?) throws -> SDFNode {
        guard size.isFinite, size > 0, height.isFinite, height > 0,
              tracking.isFinite, tracking >= 0, (1...100).contains(text.unicodeScalars.count),
              !text.contains(where: { $0.isNewline }) else {
            throw DSLError("text requires one line, positive size and h, nonnegative tracking and up to 100 characters")
        }
        var loops: [[Vec2]] = []
        if let font {
            #if canImport(CoreText) && !PORTABLE
            loops = try systemOutlines(text, font, size, tracking)
            #else
            throw DSLError("named system fonts need Core Text, omit font for the portable alphabet")
            #endif
        } else {
            let scale = size / Embedded.capHeight
            var x: Float = 0
            for c in text {
                guard let glyph = embedded?[String(c)] else {
                    throw DSLError("no embedded outline for '\(c)'. Use a named system font on macOS")
                }
                for loop in glyph.loops {
                    loops.append(loop.map { Vec2(x+$0[0]*scale, $0[1]*scale) })
                }
                x += glyph.width * scale + tracking
            }
        }
        let points = loops.flatMap { $0 }
        guard !points.isEmpty, points.count <= 8192,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            throw DSLError("expected visible text with up to 8192 outline points")
        }
        var lo = points[0], hi = points[0]
        for p in points {
            lo = Vec2(min(p.x,lo.x),min(p.y,lo.y))
            hi = Vec2(max(p.x,hi.x),max(p.y,hi.y))
        }
        let center = (lo+hi)/2
        let centered = loops.map { loop in loop.map { $0-center } }
        return try Prism.contours(centered, halfHeight: height / 2)
    }

    #if canImport(CoreText) && !PORTABLE
    static func systemOutlines(_ text: String, _ name: String, _ size: Float, _ tracking: Float) throws -> [[Vec2]] {
        let font = CTFontCreateWithName(name as CFString, 1000, nil)
        let available = [CTFontCopyPostScriptName(font),CTFontCopyFamilyName(font),CTFontCopyFullName(font)]
        guard available.contains(where: { ($0 as String).lowercased() == name.lowercased() }) else {
            throw DSLError("unknown system font '\(name)'")
        }
        let cap = CTFontGetCapHeight(font)
        let scale = size / (cap > 0 ? Float(cap) : 1000)
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String):font,
            NSAttributedString.Key(kCTKernAttributeName as String):CGFloat(tracking/scale)])
        let line = CTLineCreateWithAttributedString(attr)
        var loops: [[Vec2]] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let face = attributes[kCTFontAttributeName] as! CTFont
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var offsets = [CGPoint](repeating:.zero,count:count)
            CTRunGetGlyphs(run,CFRange(),&glyphs)
            CTRunGetPositions(run,CFRange(),&offsets)
            for i in 0..<count {
                guard glyphs[i] != 0 else { throw DSLError("system font has a missing glyph") }
                guard let path = CTFontCreatePathForGlyph(face,glyphs[i],nil) else { continue }
                var loop:[Vec2]=[]
                func close() {
                    if loop.last == loop.first && !loop.isEmpty { loop.removeLast() }
                    if loop.count >= 3 { loops.append(loop) }
                    loop = []
                }
                path.applyWithBlock { element in
                    let e = element.pointee
                    func p(_ j: Int) -> Vec2 {
                        let q = e.points[j], shift = offsets[i]
                        return Vec2(Float(q.x+shift.x),Float(q.y+shift.y))*scale
                    }
                    switch e.type {
                    case .moveToPoint: close(); loop.append(p(0))
                    case .addLineToPoint: loop.append(p(0))
                    case .addQuadCurveToPoint, .addCurveToPoint:
                        guard let start = loop.last else { return }
                        let a = p(0), b = p(1)
                        for j in 1...6 {
                            let t = Float(j)/6, u = 1-t
                            if e.type == .addQuadCurveToPoint {
                                loop.append(start*(u*u) + a*(2*u*t) + b*(t*t))
                            } else {
                                let left = start*(u*u*u) + a*(3*t*u*u)
                                let right = b*(3*t*t*u) + p(2)*(t*t*t)
                                loop.append(left+right)
                            }
                        }
                    case .closeSubpath: close()
                    @unknown default: break
                    }
                }
                close()
            }
        }
        return loops
    }
    #endif
}
