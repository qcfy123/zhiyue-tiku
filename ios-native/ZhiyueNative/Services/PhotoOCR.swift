//
//  PhotoOCR.swift
//  智阅题库 · 拍照识别文字与符号
//
//  端侧 Vision 文字识别：离线、免费、不耗 AI Key。
//  中英文、数字、常见标点与符号按行认；公式里的根号、分式、上下标这类结构 Vision 认不准，
//  认不准的部分靠留在本机的照片对照。
//

import Foundation
import UIKit
import Vision

enum PhotoOCR {
    /// 识别一张照片里的文字，按行拼好返回；认不出任何文字时返回空串。
    static func recognize(_ image: UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        let orientation = cgOrientation(image.imageOrientation)
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                // 扩展语言覆盖：简体 / 繁体中文、英文、日文、韩文；系统不支持的语言自动剔除（A58）。
                let desired = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
                if let supported = try? VNRecognizeTextRequest.supportedRecognitionLanguages(
                    for: .accurate, revision: VNRecognizeTextRequestRevision3) {
                    let picked = desired.filter { supported.contains($0) }
                    req.recognitionLanguages = picked.isEmpty ? ["zh-Hans", "en-US"] : picked
                } else {
                    req.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                }
                let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
                var text = ""
                do {
                    try handler.perform([req])
                    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    text = lines.joined(separator: "\n")
                } catch {
                    text = ""
                }
                cont.resume(returning: text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    /// UIImage 的方向 → CGImage 的方向：Vision 只认后者，不换算会把倒着拍的照片认反。
    private static func cgOrientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
