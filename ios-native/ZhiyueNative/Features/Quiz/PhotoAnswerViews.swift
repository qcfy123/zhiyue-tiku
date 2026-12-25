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
                    // 预览与删除是两个并列按钮，避免点击删除时手势冒泡触发预览（217）。
                    ZStack(alignment: .topTrailing) {
                        Button {
                            viewing = name
                        } label: {
                            PhotoThumb(name: name)
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看照片")
                        if let onDelete {
                            Button {
                                onDelete(name)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 17))
                                    .foregroundStyle(.white, Color.black.opacity(0.5))
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(2)
                            .accessibilityLabel("删除照片")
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
    var body: some View {
        NavigationStack {
            ZStack {
                pal.bg.ignoresSafeArea()
                if let image {
                    // 用 UIScrollView 原生缩放 / 平移，避免 MagnifyGesture 与双向滚动竞争（224）。
                    ZoomablePhotoView(image: image)
                        .ignoresSafeArea()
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

}

/// 原生缩放图片查看：UIScrollView 负责捏合缩放与拖动，双击放大 / 还原。
private struct ZoomablePhotoView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator(image: image) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.delegate = context.coordinator
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.isUserInteractionEnabled = true
        scroll.addSubview(iv)
        context.coordinator.imageView = iv
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.layout(scroll: uiView)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let image: UIImage
        weak var imageView: UIImageView?

        init(image: UIImage) { self.image = image }

        func layout(scroll: UIScrollView) {
            guard let iv = imageView else { return }
            let bounds = scroll.bounds.size
            guard bounds.width > 0, bounds.height > 0 else { return }
            iv.frame = CGRect(origin: .zero, size: bounds)
            scroll.contentSize = bounds
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let iv = imageView else { return }
            let w = scrollView.bounds.width, h = scrollView.bounds.height
            let cw = iv.frame.width, ch = iv.frame.height
            let x = cw < w ? (w - cw) / 2 : 0
            let y = ch < h ? (h - ch) / 2 : 0
            scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let scroll = g.view as? UIScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                scroll.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// UIImage 不是 Sendable：后台读图、回到主线程赋值时用它包一层。
private struct ImageBox: @unchecked Sendable {
    let image: UIImage?
}
