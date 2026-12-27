import Foundation

/// Geometry-only interchange with coordinates in metres except where a
/// format specifies millimetres. No sidecars or external interpreter.
enum PortableMesh {
    static func encode(_ meshes:[ExtractedMesh], format:String) throws -> Data {
        let vertices = meshes.reduce(0) { $0 + $1.positions.count }
        let triangles = meshes.reduce(0) { $0 + $1.triangleCount }
        guard triangles <= 2_000_000 else { throw DSLError("split exports above two million triangles") }
        var result = ""
        switch format {
        case "off": result = "OFF\n\(vertices) \(triangles) 0\n"
        case "ply":
            result = "ply\nformat ascii 1.0\nelement vertex \(vertices)\nproperty float x\nproperty float y\nproperty float z\nelement face \(triangles)\nproperty list uchar int vertex_indices\nend_header\n"
        case "amf": result = #"<amf unit="millimeter"><object id="0"><mesh><vertices>"#
        case "3mf":
            result = #"<model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><resources>"#
            for (i,m) in meshes.enumerated() {
                result += "<object id=\"\(i+1)\" type=\"model\"><mesh><vertices>"
                for p in m.positions {
                    result += "<vertex x=\"\(1000*p.x)\" y=\"\(1000*p.y)\" z=\"\(1000*p.z)\"/>"
                }
                result += "</vertices><triangles>"
                for j in stride(from:0,to:m.indices.count,by:3) {
                    result += "<triangle v1=\"\(m.indices[j])\" v2=\"\(m.indices[j+1])\" v3=\"\(m.indices[j+2])\"/>"
                }
                result += "</triangles></mesh></object>"
            }
            result += "</resources><build>"
            for i in meshes.indices { result += "<item objectid=\"\(i+1)\"/>" }
            result += "</build></model>"
            return archive([
                ("[Content_Types].xml", #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>"#),
                ("_rels/.rels", #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>"#),
                ("3D/3dmodel.model",result)
            ])
        case "wrl": result = "#VRML V2.0 utf8\nShape { geometry IndexedFaceSet { coord Coordinate { point [ "
        case "x3d": result = "<X3D profile=\"Interchange\" version=\"3.3\"><Scene><Shape><IndexedFaceSet coordIndex=\""
        default: throw DSLError("unsupported native format")
        }
        var head = "", faces = ""
        var offset = 0
        for m in meshes {
            for p in m.positions {
                switch format {
                case "amf": head += "<vertex><coordinates><x>\(p.x*1000)</x><y>\(p.y*1000)</y><z>\(p.z*1000)</z></coordinates></vertex>"
                case "x3d","wrl": head += "\(p.x) \(p.z) \(-p.y) "
                default: head += "\(p.x) \(p.y) \(p.z)\n"
                }
            }
            for i in stride(from:0,to:m.indices.count,by:3) {
                let a = Int(m.indices[i])+offset, b = Int(m.indices[i+1])+offset, c = Int(m.indices[i+2])+offset
                switch format {
                case "amf": faces += "<triangle><v1>\(a)</v1><v2>\(b)</v2><v3>\(c)</v3></triangle>"
                case "x3d","wrl": faces += "\(a) \(b) \(c) -1 "
                default: faces += "3 \(a) \(b) \(c)\n"
                }
            }
            offset += m.positions.count
        }
        switch format {
        case "amf": result += head+"</vertices><volume>"+faces+"</volume></mesh></object></amf>"
        case "wrl": result += head+"] } coordIndex [ "+faces+"] } }\n"
        case "x3d": result += faces+"\"><Coordinate point=\""+head+"\"/></IndexedFaceSet></Shape></Scene></X3D>"
        default: result += head+faces
        }
        return Data(result.utf8)
    }

    // Three fixed, uncompressed ZIP members. Geometry limits above keep
    // the sizes and offsets below the classic ZIP limit.
    private static func archive(_ entries:[(String,String)]) -> Data {
        var out=Data(), directory=Data()
        for (path,content) in entries {
            let name = Data(path.utf8), bytes = Data(content.utf8)
            let start = out.count
            var common=Data()
            for n in [20,0,0,0,33] { common.le16(n) }
            common.le32(Int(PNGWriter.crc32(bytes)))
            common.le32(bytes.count); common.le32(bytes.count)
            common.le16(name.count); common.le16(0)
            out.le32(0x04034b50); out.append(common); out.append(name); out.append(bytes)
            directory.le32(0x02014b50); directory.le16(20); directory.append(common)
            directory.append(Data(repeating:0,count:10))
            directory.le32(start); directory.append(name)
        }
        let start = out.count
        out.append(directory)
        out.le32(0x06054b50); out.le32(0)
        out.le16(entries.count); out.le16(entries.count)
        out.le32(directory.count); out.le32(start); out.le16(0)
        return out
    }
}

private extension Data {
    mutating func le16(_ n:Int) {
        Swift.withUnsafeBytes(of:UInt16(n).littleEndian) { append(contentsOf:$0) }
    }
    mutating func le32(_ n:Int) {
        Swift.withUnsafeBytes(of:UInt32(n).littleEndian) { append(contentsOf:$0) }
    }
}
