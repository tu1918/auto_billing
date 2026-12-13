import Flutter
import Testing
import UIKit
@testable import Runner

struct RunnerTests {

  @Test
  func preparedCaptureFileKeepsPayloadTimeAndMetadata() throws {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
      .appendingPathExtension("json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(
      """
      {
        "id": "event-1",
        "source": "page",
        "payload": "支付成功\\n¥19.30",
        "occurredAtMs": 1797137883755,
        "meta": {
          "pageKind": "result",
          "imageSha256": "hash"
        }
      }
      """.utf8
    ).write(to: url)

    let prepared = try PreparedCaptureFile.load(url)

    #expect(prepared.payload.contains("¥19.30"))
    #expect(prepared.meta["pageKind"] == "result")
    #expect(
      abs(
        prepared.occurredAt.timeIntervalSince1970 - 1_797_137_883.755
      ) < 0.001
    )
  }
}
