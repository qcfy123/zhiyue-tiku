import Foundation
#if canImport(PDFKit)
import PDFKit
import UIKit
#endif

struct PDFPageResult: Sendable {
    var pageIndex: Int
    var text: String
    var imageData: Data?
    var usedOCR: Bool
}

/// PDF 解析：文字型提取文本；扫描页用 Vision OCR（iOS）；扫描页同时保留页面快照供回查。
enum PDFTextParser {

    @MainActor
    static func parse(data: Data) async -> (pages: [PDFPageResult], error: String?) {
        #if canImport(PDFKit)
        guard let doc = PDFDocument(data: data) else {
            return ([], "PDF 无法读取（可能已加密或损坏）")
        }
        guard doc.pageCount > 0 else { return ([], "PDF 没有页面") }
        if doc.pageCount > 100 { return ([], "PDF 页数过多（" + String(doc.pageCount) + " 页），请先拆分后导入") }
        var out: [PDFPageResult] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let raw = page.string ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 10 {
                out.append(PDFPageResult(pageIndex: i + 1, text: trimmed, imageData: nil, usedOCR: false))
            } else {
                // 扫描页 / 图片页：渲染后 OCR
                var text = ""
                var imgData: Data? = nil
                let bounds = page.bounds(for: .mediaBox)
                if bounds.width > 0 && bounds.height > 0 {
                    let scale = min(1.0, 1600.0 / max(bounds.width, bounds.height))
                    let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
                    let img = page.thumbnail(of: size, for: .mediaBox)
                    imgData = img.jpegData(compressionQuality: 0.78)
                    let ocr = await PhotoOCR.recognize(img)
                    if !ocr.isEmpty { text = ocr }
                }
                if text.isEmpty {
                    out.append(PDFPageResult(pageIndex: i + 1, text: "", imageData: imgData, usedOCR: true))
                } else {
                    out.append(PDFPageResult(pageIndex: i + 1, text: text, imageData: imgData, usedOCR: true))
                }
            }
        }
        return (out, nil)
        #else
        return ([], "当前环境不支持 PDFKit，请在 iOS 端导入 PDF")
        #endif
    }
}
