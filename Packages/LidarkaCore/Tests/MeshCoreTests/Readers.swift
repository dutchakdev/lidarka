import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import MeshCore

/// Independent readers for the writers' output: each test parses the bytes back the way a
/// consumer would, instead of trusting the writer's own constants.

struct ParsedOBJ {
    var materialLibrary: String?
    var objectName: String?
    var material: String?
    var positions: [SIMD3<Float>] = []
    var uvs: [SIMD2<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Per corner: (v, vt, vn), 1-based; nil where absent.
    var faces: [[(Int, Int?, Int?)]] = []

    init(_ text: String) throws {
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard let keyword = parts.first else { continue }
            let numbers = parts.dropFirst().compactMap { Float($0) }
            switch keyword {
            case "#": continue
            case "mtllib": materialLibrary = String(parts[1])
            case "o": objectName = String(parts[1])
            case "usemtl": material = String(parts[1])
            case "v": positions.append(SIMD3(numbers[0], numbers[1], numbers[2]))
            case "vt": uvs.append(SIMD2(numbers[0], numbers[1]))
            case "vn": normals.append(SIMD3(numbers[0], numbers[1], numbers[2]))
            case "f":
                faces.append(parts.dropFirst().map { corner in
                    let fields = corner.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
                    return (fields[0]!, fields.count > 1 ? fields[1] : nil, fields.count > 2 ? fields[2] : nil)
                })
            default: throw ReaderError.unexpected("OBJ keyword \(keyword)")
            }
        }
    }
}

struct ParsedPLY {
    var format = ""
    var comments: [String] = []
    /// (element name, count, property names)
    var elements: [(String, Int, [String])] = []
    var payloadOffset = 0
    var vertices: [[Float]] = []  // every property as Float (uchar colours too)
    var faces: [[UInt32]] = []

    init(_ data: Data) throws {
        guard let end = data.range(of: Data("end_header\n".utf8)) else { throw ReaderError.unexpected("no end_header") }
        let header = data[data.startIndex..<end.lowerBound].text
        payloadOffset = end.upperBound - data.startIndex
        var types: [String: [String]] = [:]
        for line in header.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            switch parts[0] {
            case "ply": continue
            case "format": format = parts[1] + " " + parts[2]
            case "comment": comments.append(parts.dropFirst().joined(separator: " "))
            case "element": elements.append((parts[1], Int(parts[2])!, []))
            case "property":
                elements[elements.count - 1].2.append(parts.last!)
                types[elements[elements.count - 1].0, default: []].append(parts.dropLast().dropFirst().joined(separator: " "))
            default: throw ReaderError.unexpected("PLY header line \(line)")
            }
        }
        var offset = payloadOffset
        for (name, count, _) in elements {
            let propertyTypes = types[name] ?? []
            for _ in 0..<count {
                if name == "face" {
                    guard propertyTypes == ["list uchar uint"] else { throw ReaderError.unexpected("face properties") }
                    let corners = Int(data[data.startIndex + offset])
                    faces.append((0..<corners).map { data.uint32(at: offset + 1 + 4 * $0) })
                    offset += 1 + 4 * corners
                } else {
                    var vertex: [Float] = []
                    for type in propertyTypes {
                        switch type {
                        case "float": vertex.append(data.float(at: offset)); offset += 4
                        case "uchar": vertex.append(Float(data[data.startIndex + offset])); offset += 1
                        default: throw ReaderError.unexpected("PLY type \(type)")
                        }
                    }
                    vertices.append(vertex)
                }
            }
        }
        guard offset == data.count else { throw ReaderError.unexpected("PLY payload \(offset) of \(data.count)") }
    }
}

struct ParsedGLB {
    var version: UInt32
    var json: [String: Any]
    var jsonChunkLength: Int
    var bin: Data

    init(_ data: Data) throws {
        guard data.uint32(at: 0) == 0x4654_6C67 else { throw ReaderError.unexpected("magic") }
        version = data.uint32(at: 4)
        guard Int(data.uint32(at: 8)) == data.count else { throw ReaderError.unexpected("total length") }
        jsonChunkLength = Int(data.uint32(at: 12))
        guard data.uint32(at: 16) == 0x4E4F_534A, jsonChunkLength % 4 == 0 else { throw ReaderError.unexpected("JSON chunk") }
        let jsonData = data.bytes(20, jsonChunkLength)
        json = try JSONSerialization.jsonObject(with: jsonData) as! [String: Any]
        let binOffset = 20 + jsonChunkLength
        let binLength = Int(data.uint32(at: binOffset))
        guard data.uint32(at: binOffset + 4) == 0x004E_4942, binLength % 4 == 0,
              binOffset + 8 + binLength == data.count else { throw ReaderError.unexpected("BIN chunk") }
        bin = data.bytes(binOffset + 8, binLength)
    }

    func array(_ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }

    /// The bytes of accessor `index`'s buffer view (accessors here are tightly packed).
    func viewData(accessor index: Int) -> Data {
        let accessor = array("accessors")[index]
        return viewData(view: accessor["bufferView"] as! Int)
    }

    func viewData(view index: Int) -> Data {
        let view = array("bufferViews")[index]
        return bin.bytes(view["byteOffset"] as? Int ?? 0, view["byteLength"] as! Int)
    }

    func floats(accessor index: Int) -> [Float] {
        let data = viewData(accessor: index)
        return (0..<data.count / 4).map { data.float(at: $0 * 4) }
    }
}

/// A ZIP reader that walks the central directory (as unzip does) and checks every local header
/// and CRC against it.
struct ParsedZip {
    struct Entry {
        var name: String
        var data: Data
        var method: UInt16
        var flags: UInt16
    }

    var entries: [Entry] = []

    init(_ data: Data) throws {
        guard data.count >= 22, data.uint32(at: data.count - 22) == 0x0605_4B50 else {
            throw ReaderError.unexpected("no end of central directory (comment-less) record")
        }
        let eocd = data.count - 22
        let count = Int(data.uint16(at: eocd + 10))
        let centralSize = Int(data.uint32(at: eocd + 12))
        var offset = Int(data.uint32(at: eocd + 16))
        guard offset + centralSize == eocd, Int(data.uint16(at: eocd + 8)) == count else {
            throw ReaderError.unexpected("central directory bounds")
        }
        for _ in 0..<count {
            guard data.uint32(at: offset) == 0x0201_4B50 else { throw ReaderError.unexpected("central header") }
            let flags = data.uint16(at: offset + 8)
            let method = data.uint16(at: offset + 10)
            let crc = data.uint32(at: offset + 16)
            let compressed = Int(data.uint32(at: offset + 20))
            let size = Int(data.uint32(at: offset + 24))
            let nameLength = Int(data.uint16(at: offset + 28))
            let extra = Int(data.uint16(at: offset + 30)), comment = Int(data.uint16(at: offset + 32))
            let local = Int(data.uint32(at: offset + 42))
            let name = data.bytes(offset + 46, nameLength).text
            guard data.uint32(at: local) == 0x0403_4B50,
                  data.uint32(at: local + 14) == crc,
                  Int(data.uint32(at: local + 18)) == compressed,
                  Int(data.uint32(at: local + 22)) == size,
                  data.bytes(local + 30, Int(data.uint16(at: local + 26))).text == name else {
                throw ReaderError.unexpected("local header of \(name)")
            }
            let content = data.bytes(local + 30 + nameLength + Int(data.uint16(at: local + 28)), compressed)
            guard method == 0, compressed == size, CRC32.checksum(content) == crc else {
                throw ReaderError.unexpected("payload of \(name)")
            }
            entries.append(Entry(name: name, data: content, method: method, flags: flags))
            offset += 46 + nameLength + extra + comment
        }
    }

    subscript(name: String) -> Data? { entries.first { $0.name == name }?.data }
}

/// Collects elements and attributes of an XML document with Foundation's parser.
final class XMLCollector: NSObject, XMLParserDelegate {
    var elements: [(name: String, attributes: [String: String])] = []
    var text: [String: String] = [:]
    private var current = ""

    static func parse(_ data: Data) throws -> XMLCollector {
        let collector = XMLCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        guard parser.parse() else { throw ReaderError.unexpected("XML: \(parser.parserError.map { "\($0)" } ?? "?")") }
        return collector
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        elements.append((name, attributes))
        current = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        current += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { text[name + (elements.last(where: { $0.name == name })?.attributes["name"].map { ":" + $0 } ?? "")] = value }
        current = ""
    }

    func all(_ name: String) -> [[String: String]] {
        elements.filter { $0.name == name }.map(\.attributes)
    }
}

enum ReaderError: Error {
    case unexpected(String)
}
