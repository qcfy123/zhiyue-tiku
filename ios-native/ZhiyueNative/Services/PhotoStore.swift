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

    /// 照片名 → 文件地址。名字来自 data.json（也可能是别人给的备份），只认纯文件名：
    /// 带路径的名字（`../` 之类）一律不认，免得读写到 photos 目录外面去。
    static func url(_ name: String) -> URL? {
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\") else { return nil }
        return directory.appendingPathComponent(name)
    }

    /// 存一张照片，返回文件名；写盘失败返回 nil。
    @discardableResult
    static func save(_ image: UIImage) -> String? {
        let name = UUID().uuidString + ".jpg"
        guard let target = url(name),
              let data = redrawn(image, maxDimension: maxDimension).jpegData(compressionQuality: 0.82) else {
            return nil
        }
        do {
            try data.write(to: target, options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// 原图（长边 2048）。全屏查看用。
    static func load(_ name: String) -> UIImage? {
        guard let u = url(name), let data = try? Data(contentsOf: u) else { return nil }
        return UIImage(data: data)
    }

    /// 缩略图：按需降采样，不解码整张大图，列表里用。
    static func thumbnail(_ name: String, maxPixel: CGFloat) -> UIImage? {
        guard let u = url(name), let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func delete(_ name: String) {
        guard let u = url(name) else { return }
        try? FileManager.default.removeItem(at: u)
    }

    static func delete(_ names: [String]) {
        for n in names { delete(n) }
    }

    /// 重画一遍再存：长边超过上限就等比缩小，并把方向摆正。
    /// 相机 / 相册给的照片方向信息在 CGImage 之外，直接 jpegData 存下来可能躺着；
    /// 重画后存盘的 JPEG 不带方向标记，缩略图与全屏查看都按正的方向来。
    private static func redrawn(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let w = image.size.width
        let h = image.size.height
        let m = max(w, h)
        let k = (m > maxDimension && m > 0) ? maxDimension / m : 1
        let size = CGSize(width: w * k, height: h * k)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
