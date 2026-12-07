import Foundation
import Vision

/// Extracts searchable text from a saved image using Apple's on-device Vision framework.
enum ImageTextRecognizer {
    static func recognize(at url: URL) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true

        do {
            try VNImageRequestHandler(url: url).perform([request])
            let text = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
            return String(text.prefix(20_000))
        } catch {
            NSLog("Image text recognition failed: %@", error.localizedDescription)
            return nil
        }
    }
}
