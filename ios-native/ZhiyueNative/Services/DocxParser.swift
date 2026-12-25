import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct ImportImage: Sendable {
    var data: Data
    var mimeType: String
    var paragraphIndex: Int
    var name: String
}

/// DOCX 解析：读取 word/document.xml 段落与 word/media 图片（仅 .docx）。
enum DocxParser {

    private final class DocDelegate: NSObject, XMLParserDelegate {
        var paragraphs: [String] = []
        var current = ""
        var inText = false
        var paragraphIndex = -1
        var embeds: [(rid: String, paragraph: Int)] = []
        // 自动编号（A59）：按 numId + 层级维护计数器，把 Word 列表序号写回段落文本。
        var numberingCounters: [String: Int] = [:]
        var paragraphHasNumber = false
        var currentNumId = ""
        var currentLevel = 0

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            switch name {
            case "p":
                current = ""
                paragraphHasNumber = false
                currentNumId = ""
                currentLevel = 0
                paragraphIndex += 1
            case "numPr":
                paragraphHasNumber = true
            case "numId":
                if let v = attributeDict["w:val"] ?? attributeDict["val"] { currentNumId = v }
            case "ilvl":
                if let v = attributeDict["w:val"] ?? attributeDict["val"], let n = Int(v) { currentLevel = n }
            case "t":
                inText = true
            case "tab":
                current += "\t"
            case "br", "cr":
                current += "\n"
            case "blip":
                let rid = attributeDict["r:embed"] ?? attributeDict["embed"] ?? attributeDict["r:link"] ?? ""
                if !rid.isEmpty {
                    embeds.append((rid, max(0, paragraphIndex)))
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { current += string }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if name == "t" { inText = false }
            if name == "p" {
                if paragraphHasNumber {
                    let key = (currentNumId.isEmpty ? "1" : currentNumId) + "-" + String(currentLevel)
                    // 进入更深层级时重置该层及更深的计数器；同级递增。
                    var n = (numberingCounters[key] ?? 0) + 1
                    for k in Array(numberingCounters.keys) where k.hasPrefix((currentNumId.isEmpty ? "1" : currentNumId) + "-") {
                        if let lv = Int(k.split(separator: "-").last ?? ""), lv > currentLevel { numberingCounters[k] = 0 }
                    }
                    if n < 1 { n = 1 }
                    numberingCounters[key] = n
                    let indent = String(repeating: "  ", count: max(0, currentLevel))
                    let marker: String
                    if currentLevel == 0 {
                        marker = String(n) + ". "
                    } else {
                        marker = "(" + String(n) + ") "
                    }
                    current = indent + marker + current
                }
                paragraphs.append(current)
                current = ""
            }
        }
    }

    private final class RelDelegate: NSObject, XMLParserDelegate {
        var map: [String: String] = [:]
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if name == "Relationship", let id = attributeDict["Id"], let target = attributeDict["Target"] {
                map[id] = target
            }
        }
    }

    static func parse(data: Data) -> (paragraphs: [String], images: [ImportImage], error: String?) {
        let entries: [ZipEntry]
        do { entries = try ZipArchive.read(data) } catch {
            return ([], [], "DOCX 读取失败：" + error.localizedDescription)
        }
        var map: [String: Data] = [:]
        for e in entries { map[e.name.lowercased()] = e.data }
        guard let docData = map["word/document.xml"] else {
            return ([], [], "不是有效的 DOCX：缺少 word/document.xml")
        }
        let del = DocDelegate()
        let parser = XMLParser(data: docData)
        parser.delegate = del
        guard parser.parse() else {
            return ([], [], "DOCX 正文解析失败：" + (parser.parserError?.localizedDescription ?? "XML 格式错误"))
        }
        var rels: [String: String] = [:]
        if let relData = map["word/_rels/document.xml.rels"] {
            let rd = RelDelegate()
            let rp = XMLParser(data: relData)
            rp.delegate = rd
            _ = rp.parse()
            rels = rd.map
        }
        var images: [ImportImage] = []
        var seen = Set<String>()
        for emb in del.embeds {
            guard let target = rels[emb.rid] else { continue }
            var path = target
            if path.hasPrefix("/") { path.removeFirst() }
            if !path.lowercased().hasPrefix("word/") { path = "word/" + path }
            // 处理 ../media/xxx
            let parts = path.split(separator: "/")
            var stack: [String] = []
            for p in parts {
                if p == ".." { if !stack.isEmpty { stack.removeLast() } }
                else if p != "." { stack.append(String(p)) }
            }
            let normalized = stack.joined(separator: "/").lowercased()
            let key = String(emb.paragraph) + "|" + normalized
            guard seen.insert(key).inserted else { continue }
            guard let d = map[normalized], !d.isEmpty else { continue }
            let ext = (normalized as NSString).pathExtension.lowercased()
            let mime: String
            switch ext {
            case "png": mime = "image/png"
            case "gif": mime = "image/gif"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "webp": mime = "image/webp"
            case "svg": mime = "image/svg+xml"
            default: mime = "application/octet-stream"
            }
            images.append(ImportImage(data: d, mimeType: mime, paragraphIndex: emb.paragraph, name: (normalized as NSString).lastPathComponent))
        }
        // 保留空段落，保证段落下标与图片记录的 paragraphIndex 对应
        return (del.paragraphs, images, nil)
    }
}
