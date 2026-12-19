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

  @Test
  func captureOutcomeNoticeRoundTripClearsAfterConsume() {
    SharedCaptureOutcomeNotice.record(
      title: "截图未识别",
      message: "截图里没有可识别文字"
    )

    let notice = SharedCaptureOutcomeNotice.consume()

    #expect(notice?["title"] as? String == "截图未识别")
    #expect(notice?["message"] as? String == "截图里没有可识别文字")
    // 消费即清空：弹过一次的说明不能在下一次激活时再来一遍。
    #expect(SharedCaptureOutcomeNotice.consume() == nil)
  }

  @Test
  func captureStoreDeduplicatesSameImageAcrossEntries() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = CaptureEventStore(root: root)
    let capturedAt = Date()

    let first = try store.enqueue(
      captureSource: "page",
      payload: "支付成功\n¥12.00",
      occurredAt: capturedAt,
      meta: ["imageSha256": "hash-1", "manual": "true"]
    )
    #expect(first != nil)

    // 分享扩展走 prepared 元数据，没有 pageKind，也必须命中同一张图。
    let duplicate = try store.enqueue(
      captureSource: "page",
      payload: "支付成功\n¥12.00",
      occurredAt: capturedAt.addingTimeInterval(15),
      meta: ["imageSha256": "hash-1", "prepared": "true"]
    )
    #expect(duplicate == nil)

    let different = try store.enqueue(
      captureSource: "page",
      payload: "支付成功\n¥19.00",
      occurredAt: capturedAt.addingTimeInterval(15),
      meta: ["imageSha256": "hash-2", "prepared": "true"]
    )
    #expect(different != nil)

    // 删除流水后重新截图：超过秒级窗口必须重新入队，交给 Dart 按偏好处理。
    let laterReshare = try store.enqueue(
      captureSource: "page",
      payload: "支付成功\n¥12.00",
      occurredAt: capturedAt.addingTimeInterval(10 * 60),
      meta: ["imageSha256": "hash-1", "prepared": "true"]
    )
    #expect(laterReshare != nil)
  }

  @Test
  func activityHintReadsLatestOpenApp() throws {
    let capturedAt = Date()
    SharedActivityHint.record(app: "微信", event: "open", at: capturedAt)
    #expect(
      SharedActivityHint.recentApp(before: capturedAt.addingTimeInterval(5))
        == "微信"
    )
    SharedActivityHint.record(
      app: "微信",
      event: "close",
      at: capturedAt.addingTimeInterval(10)
    )
    #expect(
      SharedActivityHint.recentApp(
        before: capturedAt.addingTimeInterval(20)
      ) == nil
    )
  }
}
