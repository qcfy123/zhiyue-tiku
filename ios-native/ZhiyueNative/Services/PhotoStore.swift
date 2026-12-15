//
//  PhotoStore.swift
//  智阅题库 · 拍照作答的照片存取
//
//  照片只放本机 Documents/tiku/photos，data.json 里只记文件名；
//  不进备份导出、不进 WebDAV 同步，换机 / 恢复备份后文件名可能指向不存在的照片，读取处一律容错。
//  存的时候统一压到长边 2048：够 Vision 认字，又不至于一张几 MB。
//

import Foundation
import ImageIO
import UIKit

enum PhotoStore {
    /// 长边上限（点）。
    static let maxDimension: CGFloat = 2048

    /// 照片目录：Documents/tiku/photos。
    static var directory: URL {
        let d = DataFile.directory.appendingPathComponent("photos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    /// 存一张照片，返回文件名；写盘失败返回 nil。
    @discardableResult
    static func save(_ image: UIImage) -> String? {
        let name = UUID().uuidString + ".jpg"
        guard let data = downscaled(image, maxDimension: maxDimension).jpegData(compressionQuality: 0.82) else {
            return nil
        }
        do {
            try data.write(to: url(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// 原图（长边 2048）。全屏查看用。
    static func load(_ name: String) -> UIImage? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return UIImage(data: data)
    }

    /// 缩略图：按需降采样，不解码整张大图，列表里用。
    static func thumbnail(_ name: String, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url(name) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    static func delete(_ names: [String]) {
        for n in names { delete(n) }
    }

    /// 缩小到长边不超过 maxDimension；原图更小就原样返回。
    private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let w = image.size.width
        let h = image.size.height
        let m = max(w, h)
        guard m > maxDimension, m > 0 else { return image }
        let k = maxDimension / m
        let size = CGSize(width: w * k, height: h * k)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        // 重画一遍顺带把方向摆正：后面 Vision 直接拿这张图的 cgImage 认字，不用再管方向。
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
