import AppKit
import OpenSnapCore

public enum Pasteboard {
    /// Copies an image so it pastes at its on-screen (point) size.
    ///
    /// When `fileURL` is given, the same pasteboard item also carries the file URL and its path as
    /// plain text, like a file copied in Finder. Image-aware apps (Slack, Mail, Notes, browsers) still
    /// take the image data; apps that only accept text, such as terminals and TUI apps running in
    /// them, paste the path instead.
    public static func copy(image: CGImage, scale: CGFloat, fileURL: URL? = nil) {
        let item = NSPasteboardItem()

        // PNG keeps transparency and the Retina DPI; TIFF is what older AppKit apps look for.
        if let png = try? ImageWriter.data(for: image, format: .png, scale: scale) {
            item.setData(png, forType: .png)
        }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: CGFloat(image.width) / max(scale, 1), height: CGFloat(image.height) / max(scale, 1))
        if let tiff = rep.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }

        if let fileURL {
            addFileReference(fileURL, to: item)
        }
        write(item)
    }

    /// Copies a file reference plus its path as text (what Finder does on ⌘C) — used for videos and GIFs.
    public static func copy(fileURL: URL) {
        let item = NSPasteboardItem()
        addFileReference(fileURL, to: item)
        write(item)
    }

    public static func copy(string: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
    }

    private static func addFileReference(_ fileURL: URL, to item: NSPasteboardItem) {
        item.setString(fileURL.absoluteString, forType: .fileURL)
        item.setString(fileURL.path(percentEncoded: false), forType: .string)
    }

    private static func write(_ item: NSPasteboardItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }
}
