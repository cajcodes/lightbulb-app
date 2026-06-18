import Foundation
import UIKit
import Vision

enum OCRService {
    static func recognizeText(in data: Data) async -> String {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            return ""
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let strings = request.results?
                .compactMap { $0.topCandidates(1).first?.string }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? []
            return strings.joined(separator: "\n")
        } catch {
            return ""
        }
    }
}
