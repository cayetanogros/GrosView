import AppKit
import AVKit
import ImageIO
import Quartz
import SwiftUI

/// Shows the selected file over the whole screen in a borderless window.
/// The keyboard keeps driving `Browser` through `KeyboardControl` while it is up.
final class ViewerPresenter {
    private var window: NSWindow?
    private var previousKeyWindow: NSWindow?

    func show(_ browser: Browser) {
        guard window == nil, let screen = NSApp.keyWindow?.screen ?? NSScreen.main else { return }
        previousKeyWindow = NSApp.keyWindow
        let window = FullScreenWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = .fullScreenAuxiliary
        window.contentView = NSHostingView(rootView: ViewerView(browser: browser))
        window.setFrame(screen.frame, display: false)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    func hide() {
        guard let window else { return }
        NSApp.presentationOptions = []
        window.orderOut(nil)
        self.window = nil
        previousKeyWindow?.makeKeyAndOrderFront(nil)
        previousKeyWindow = nil
    }
}

/// Borderless windows refuse key status by default, which would leave the keyboard dead.
private final class FullScreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private struct ViewerView: View {
    let browser: Browser

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black
            if let item = browser.selectedItem {
                Group {
                    if item.isImage {
                        FullImage(item: item, browser: browser)
                    } else if item.isPlayable {
                        PlayerView(url: item.url)
                    } else {
                        QuickLookView(url: item.url)
                    }
                }
                // A new version of the file (edited elsewhere, or cropped) reloads it too.
                .id(Thumbnails.key(item, 0))

                if browser.isCropping {
                    cropBar
                } else {
                    caption(item)
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private func caption(_ item: FileItem) -> some View {
        HStack(spacing: 12) {
            Text(item.name)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))
            if Crop.canCrop(item.url) {
                Button("Recortar", systemImage: "crop") { browser.startCrop() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.white.opacity(0.7))
                    .help("Recortar (C)")
            }
        }
        .shadow(radius: 2)
        .padding(.bottom, 12)
    }

    private var cropBar: some View {
        HStack(spacing: 12) {
            Text("Arrastra el marco para recortar")
                .foregroundStyle(.white.opacity(0.8))
            Button("Cancelar") { browser.cancelCrop() }
                .help("Esc")
            Button("Recortar") { Task { await browser.applyCrop() } }
                .buttonStyle(.borderedProminent)
                .help("Intro")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black.opacity(0.7), in: Capsule())
        .padding(.bottom, 20)
    }
}

/// Shows the cached grid thumbnail at once, then the image decoded at screen resolution.
/// Falls back to Quick Look for formats ImageIO cannot decode. Hosts the crop frame.
private struct FullImage: View {
    let item: FileItem
    let browser: Browser
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            if failed {
                QuickLookView(url: item.url)
            } else if let shown = image ?? Thumbnails.largestCached(item) {
                let frame = Self.fit(shown.size, in: geometry.size)
                Image(nsImage: shown)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                if browser.isCropping {
                    CropOverlay(imageFrame: frame, crop: Binding(get: { browser.cropRect }, set: { browser.cropRect = $0 }))
                }
            }
        }
        .task {
            let screen = NSScreen.main
            let size = screen?.frame.size ?? CGSize(width: 2560, height: 1600)
            let maxPixels = Int(max(size.width, size.height) * (screen?.backingScaleFactor ?? 2))
            if let decoded = await decodeImage(at: item.url, maxPixels: maxPixels) {
                image = NSImage(cgImage: decoded, size: .zero)
            } else {
                failed = true
            }
        }
    }

    /// Largest rect with the image's aspect ratio that fits, centered.
    private static func fit(_ image: CGSize, in container: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        let scale = min(container.width / image.width, container.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(
            x: (container.width - size.width) / 2,
            y: (container.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

/// Crop frame over the image: drag corners and edges to resize, inside to move.
/// Outside the frame is dimmed; thirds lines help framing.
private struct CropOverlay: View {
    /// Where the image is drawn, in this view's coordinates.
    let imageFrame: CGRect
    @Binding var crop: CGRect
    @State private var dragStart: CGRect?

    var body: some View {
        let rect = CGRect(
            x: imageFrame.minX + crop.minX * imageFrame.width,
            y: imageFrame.minY + crop.minY * imageFrame.height,
            width: crop.width * imageFrame.width,
            height: crop.height * imageFrame.height
        )
        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(imageFrame)
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))

            Path { path in
                for third in [CGFloat(1) / 3, CGFloat(2) / 3] {
                    path.move(to: CGPoint(x: rect.minX + rect.width * third, y: rect.minY))
                    path.addLine(to: CGPoint(x: rect.minX + rect.width * third, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * third))
                    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * third))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)

            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .contentShape(.rect)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .gesture(drag(.move))

            ForEach(Crop.Handle.allCases.filter { $0 != .move }, id: \.self) { handle in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .shadow(radius: 1)
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
                    .position(position(of: handle, in: rect))
                    .gesture(drag(handle))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func position(of handle: Crop.Handle, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: handle.movesLeft ? rect.minX : handle.movesRight ? rect.maxX : rect.midX,
            y: handle.movesTop ? rect.minY : handle.movesBottom ? rect.maxY : rect.midY
        )
    }

    private func drag(_ handle: Crop.Handle) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? crop
                dragStart = start
                let delta = CGSize(
                    width: value.translation.width / max(imageFrame.width, 1),
                    height: value.translation.height / max(imageFrame.height, 1)
                )
                crop = Crop.adjust(start, handle, by: delta)
            }
            .onEnded { _ in dragStart = nil }
    }
}

/// Decodes off the main thread, downsampled to `maxPixels` on the long side, EXIF orientation applied.
@concurrent
private func decodeImage(at url: URL, maxPixels: Int) async -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

/// Quick Look preview for everything that is not a plain image: video, PDF, text...
private struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}

/// Video and audio start playing as soon as the viewer shows them. Space and the arrows
/// keep their viewer meaning (close, previous/next): the keyboard monitor sees them first.
private struct PlayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = AVPlayer(url: url)
        view.player?.play()
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
