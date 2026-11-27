import CoreGraphics
import Foundation
import Vision

/// On-device OCR for "capture text" (copy the text in a screen region).
public enum TextRecognizer {
    public static func recognizeText(in image: CGImage, languages: [String]? = nil) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = languages == nil
            if let languages { request.recognitionLanguages = languages }

            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }
}
