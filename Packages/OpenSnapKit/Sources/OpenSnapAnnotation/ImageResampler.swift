import Accelerate
import CoreGraphics

/// High-quality resizing for the editor's on-screen copy of the screenshot.
enum ImageResampler {
    /// `image` resized to `size` pixels with Lanczos resampling, or `nil` if it can't be converted.
    static func resample(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0 else { return nil }
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        // BGRA, premultiplied: what ScreenCaptureKit delivers, so converting the source is cheap.
        guard let format = vImage_CGImageFormat(
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            colorSpace: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ) else { return nil }
        guard var source = try? vImage_Buffer(cgImage: image, format: format) else { return nil }
        defer { source.free() }
        guard var destination = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 32) else { return nil }
        defer { destination.free() }
        let error = vImageScale_ARGB8888(&source, &destination, nil, vImage_Flags(kvImageHighQualityResampling))
        guard error == kvImageNoError else { return nil }
        return try? destination.createCGImage(format: format)
    }
}
