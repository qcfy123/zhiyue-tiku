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

/// 遍历 PDF XObject 资源：发现任意 Image 子类型即标记为含图页。
private func zhiyuePdfXObjectCallback(_ key: UnsafePointer<CChar>, _ object: CGPDFObjectRef,
                                     _ info: UnsafeMutableRawPointer?) {
    var stream: CGPDFStreamRef?
    guard CGPDFObjectGetValue(object, .stream, &stream), let stream else { return }
    guard let dict = CGPDFStreamGetDictionary(stream) else { return }
    var subtype: UnsafePointer<CChar>?
    if CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype {
        if String(cString: subtype) == "Image" {
            info?.assumingMemoryBound(to: Bool.self).pointee = true
        }
    }
}

/// PDF 解析：文字型提取文本；扫描页用 Vision OCR（iOS）；含嵌入图片的文字页也保留页面快照供回查。
enum PDFTextParser {

    /// 页面资源里是否含嵌入图片（A55）：文字页里的插图不因只抽文字而丢失。
    private static func pageHasImages(_ page: PDFPage) -> Bool {
        guard let ref = page.pageRef, let dict = CGPDFPageGetDictionary(ref) else { return false }
        var resources: CGPDFDictionaryRef?
        if !CGPDFDictionaryGetDictionary(dict, "Resources", &resources) {
            return false
        }
        guard let res = resources else { return false }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(res, "XObject", &xobjects), let xo = xobjects else { return false }
        var found = false
        withUnsafeMutablePointer(to: &found) { ptr in
            CGPDFDictionaryApplyFunction(xo, zhiyuePdfXObjectCallback, UnsafeMutableRawPointer(ptr))
        }
        return found
    }

    private static func pageSnapshot(_ page: PDFPage) -> Data? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 && bounds.height > 0 else { return nil }
        let scale = min(1.0, 1600.0 / max(bounds.width, bounds.height))
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        return page.thumbnail(of: size, for: .mediaBox).jpegData(compressionQuality: 0.78)
    }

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
            // 只要文字层有内容就按文字页处理（短文本页不再被误判成扫描页，A54）；
            // 含嵌入图片的文字页保留页面快照，避免插图丢失（A55）。
            if !trimmed.isEmpty {
                let img = pageHasImages(page) ? pageSnapshot(page) : nil
                out.append(PDFPageResult(pageIndex: i + 1, text: trimmed, imageData: img, usedOCR: false))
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
                out.append(PDFPageResult(pageIndex: i + 1, text: text, imageData: imgData, usedOCR: true))
            }
        }
        return (out, nil)
        #else
        return ([], "当前环境不支持 PDFKit，请在 iOS 端导入 PDF")
        #endif
    }
}
