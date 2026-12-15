//
//  PhotoAnswerViews.swift
//  智阅题库 · 拍照答题的界面部件
//
//  相机取景、缩略图条与全屏查看。拍完照之后「只存照片 / 只识别文字 / 两者都留」
//  由做题页弹窗决定，这里只管取图与展示。
//

import SwiftUI
import UIKit

/// 相机取景。没有相机的设备（模拟器、部分 iPad）调用处先看 isAvailable 再决定要不要给入口。
/// 关闭由调用处改绑定完成（弹层是 SwiftUI 的 fullScreenCover），这里不自己 dismiss。
struct CameraPicker: UIViewControllerRepresentable {
    /// 取到照片就回调；取消时回调 nil。
    var onFinish: (UIImage?) -> Void

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.allowsEditing = false
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraPicker

        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onFinish(nil)
        }
    }
}

/// 一条照片缩略图：点开看大图；给了 onDelete 就在右上角带删除钮。
/// 文件丢了（换机 / 恢复备份后 data.json 里的文件名指向不存在的照片）只占一块灰底，不崩。
struct PhotoStrip: View {
    let names: [String]
    /// 非 nil 时可删。
    var onDelete: ((String) -> Void)? = nil
    @State private var viewing: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(names, id: \.self) { name in
                    PhotoThumb(name: name)
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onTapGesture { viewing = name }
                        .overlay(alignment: .topTrailing) {
                            if let onDelete {
                                Button { onDelete(name) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(.white, Color.black.opacity(0.5))
                                }
                                .padding(4)
                            }
                        }
                }
            }
            .padding(.vertical, 2)
        }
        .sheet(item: Binding(get: { viewing.map { PhotoName(id: $0) } },
                             set: { viewing = $0?.id })) { item in
            PhotoViewer(name: item.id)
        }
    }
}

private struct PhotoName: Identifiable { let id: String }

/// 单张缩略图：按需降采样加载，不在列表里解码整张大图。
struct PhotoThumb: View {
    let name: String
    var side: CGFloat = 84
    @Environment(\.pal) private var pal
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                pal.fill
                Image(systemName: "photo")
                    .font(.system(size: 18))
                    .foregroundColor(.secondary.opacity(0.6))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(pal.line, lineWidth: 1)
        }
        .task(id: name) {
            let n = name
            let px = side * 3
            let box = await Task.detached(priority: .utility) {
                ImageBox(image: PhotoStore.thumbnail(n, maxPixel: px))
            }.value
            image = box.image
        }
    }
}

/// 全屏看照片：双指捏合缩放，右上角关闭。
struct PhotoViewer: View {
    let name: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pal) private var pal
    @State private var image: UIImage?
    /// 读完了没有：读不到（照片不随备份 / 云同步走，换机或恢复备份后文件可能不在）要明说，不能一直转圈。
    @State private var loaded = false
    /// 当前缩放倍数，以及这次捏合开始时的倍数。
    @State private var zoom: CGFloat = 1
    @State private var base: CGFloat = 1

    var body: some View {
        NavigationStack {
            ZStack {
                pal.bg.ignoresSafeArea()
                if let image {
                    GeometryReader { g in
                        // 缩放改用「改尺寸」而不是 scaleEffect：scaleEffect 不改布局尺寸，
                        // 放大后超出原框的那部分滚不到，等于只能看到中间一块。
                        let fit = aspectFit(image.size, in: g.size)
                        ScrollView([.horizontal, .vertical]) {
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: fit.width * zoom, height: fit.height * zoom)
                        }
                        .gesture(
                            MagnifyGesture()
                                .onChanged { zoom = min(4, max(1, base * $0.magnification)) }
                                .onEnded { _ in base = zoom }
                        )
                    }
                } else if loaded {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.system(size: 34))
                            .foregroundColor(.secondary)
                        Text("这张照片已不在本机")
                            .font(.subheadline.weight(.semibold))
                        Text("照片只存本机，不随备份导出和云同步走。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(24)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("照片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    GlassIconButton(system: "xmark", inToolbar: true) { dismiss() }
                }
            }
            .task(id: name) {
                let n = name
                let box = await Task.detached(priority: .userInitiated) {
                    ImageBox(image: PhotoStore.load(n))
                }.value
                image = box.image
                loaded = true
            }
        }
    }

    /// 图片按比例放进给定范围后的尺寸。
    private func aspectFit(_ image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return box }
        let k = min(box.width / image.width, box.height / image.height)
        return CGSize(width: image.width * k, height: image.height * k)
    }
}

/// UIImage 不是 Sendable：后台读图、回到主线程赋值时用它包一层。
private struct ImageBox: @unchecked Sendable {
    let image: UIImage?
}
