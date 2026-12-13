import Foundation
import UIKit
import Vision

enum CaptureError: LocalizedError {
    case invalidImage
    case consentRequired
    case rulesUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidImage: return "截图无法读取"
        case .consentRequired: return "请先在 App 内同意隐私政策并开启截图识别"
        case .rulesUnavailable: return "页面识别词表未加载"
        }
    }
}

final class VisionTextRecognizer {
    func recognize(imageData: Data) throws -> [String] {
        guard let image = UIImage(data: imageData),
              let cgImage = image.cgImage else {
            throw CaptureError.invalidImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: cgImageOrientation(image.imageOrientation),
            options: [:]
        )
        try handler.perform([request])

        let observations = request.results ?? []
        let lines: [TextLine] = observations.compactMap {
            observation -> TextLine? in
            guard let candidate = observation.topCandidates(1).first else {
                return nil
            }
            return TextLine(
                text: candidate.string,
                box: observation.boundingBox
            )
        }
        return lines.sorted { left, right in
            let yDelta = left.box.midY - right.box.midY
            if abs(yDelta) > 0.012 { return yDelta > 0 }
            return left.box.minX < right.box.minX
        }.map(\.text)
    }

    private func cgImageOrientation(
        _ orientation: UIImage.Orientation
    ) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    private struct TextLine {
        let text: String
        let box: CGRect
    }
}
