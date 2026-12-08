import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Free image crop: the geometry of the crop frame and the rewrite of the file.
/// Crop rects are normalized (0...1) to the image as shown, origin at its top-left corner.
enum Crop {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Smallest crop, as a fraction of each side.
    static let minimumSize: CGFloat = 0.02

    enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
        /// Dragging inside the frame moves it.
        case move

        var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
        var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
        var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    }

    /// `rect` after dragging `handle` by `delta` (normalized), kept inside the image and
    /// no smaller than `minimumSize`.
    static func adjust(_ rect: CGRect, _ handle: Handle, by delta: CGSize) -> CGRect {
        if handle == .move {
            let x = min(max(rect.minX + delta.width, 0), 1 - rect.width)
            let y = min(max(rect.minY + delta.height, 0), 1 - rect.height)
            return CGRect(origin: CGPoint(x: x, y: y), size: rect.size)
        }
        var (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        if handle.movesLeft { minX = min(max(minX + delta.width, 0), maxX - minimumSize) }
        if handle.movesRight { maxX = max(min(maxX + delta.width, 1), minX + minimumSize) }
        if handle.movesTop { minY = min(max(minY + delta.height, 0), maxY - minimumSize) }
        if handle.movesBottom { maxY = max(min(maxY + delta.height, 1), minY + minimumSize) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Images ImageIO can write back in their own format (not RAW, for instance).
    static func canCrop(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) else { return false }
        return writableTypes.contains(type.identifier)
    }

    private static let writableTypes = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    /// Rewrites the image cropped to `rect`, in its own format with its metadata.
    /// The EXIF orientation is applied to the pixels, so the result is stored upright.
    @concurrent
    static func apply(_ rect: CGRect, to url: URL) async throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CropError.unreadable }
        guard CGImageSourceGetCount(source) == 1 else { throw CropError.animated }

        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init) ?? .up
        let upright = try uprighted(image, orientation)
        let bounds = CGRect(x: 0, y: 0, width: upright.width, height: upright.height)
        let pixels = CGRect(
            x: rect.minX * bounds.width,
            y: rect.minY * bounds.height,
            width: rect.width * bounds.width,
            height: rect.height * bounds.height
        ).integral.intersection(bounds)
        guard let cropped = upright.cropping(to: pixels) else { throw CropError.unreadable }

        properties[kCGImagePropertyOrientation] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = cropped.width
            exif[kCGImagePropertyExifPixelYDimension] = cropped.height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        properties[kCGImageDestinationLossyCompressionQuality] = 0.95

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { throw CropError.unsupported }
        CGImageDestinationAddImage(destination, cropped, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CropError.unsupported }
        try (data as Data).write(to: url, options: .atomic)
    }

    private nonisolated static func uprighted(_ image: CGImage, _ orientation: CGImagePropertyOrientation) throws -> CGImage {
        guard orientation != .up else { return image }
        let oriented = CIImage(cgImage: image).oriented(orientation)
        guard let result = CIContext().createCGImage(oriented, from: oriented.extent) else { throw CropError.unreadable }
        return result
    }
}

nonisolated enum CropError: LocalizedError {
    case unreadable, animated, unsupported

    var errorDescription: String? {
        switch self {
        case .unreadable: "No se pudo leer la imagen."
        case .animated: "Las imágenes animadas no se pueden recortar."
        case .unsupported: "GrosView no puede guardar imágenes en este formato."
        }
    }
}
