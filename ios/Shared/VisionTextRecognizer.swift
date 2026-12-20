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
        return readingOrder(lines).map(\.text)
    }

    /// Vision 返回的是每个文本块的包围盒，不是阅读顺序。先按纵向重叠把
    /// 同一视觉行的块合并，再在这一行内按 x 坐标排序；行间按 y 坐标从上到下
    /// 输出。这样「订单金额 / ¥17.20」这类左右分栏不会和下一行混排。
    private func readingOrder(_ lines: [TextLine]) -> [TextLine] {
        let topToBottom = lines.sorted { left, right in
            left.box.midY > right.box.midY
        }
        var rows: [[TextLine]] = []
        for line in topToBottom {
            if let lastRow = rows.last,
               let previous = lastRow.last,
               isSameRow(previous, line) {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { row in
            row.sorted { left, right in left.box.minX < right.box.minX }
        }
    }

    /// 相邻文本块的纵向重叠至少覆盖较短块的一半，才视为同一视觉行。
    /// 这比固定 midY 阈值更能适应不同字号与行距。
    private func isSameRow(_ left: TextLine, _ right: TextLine) -> Bool {
        let overlap = min(left.box.maxY, right.box.maxY)
            - max(left.box.minY, right.box.minY)
        let shorter = max(0.001, min(left.box.height, right.box.height))
        let centerDelta = abs(left.box.midY - right.box.midY)
        return overlap / shorter >= 0.5 || centerDelta <= 0.012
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
