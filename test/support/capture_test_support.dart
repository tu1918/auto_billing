import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/application/recognition/capture_recognizer.dart';
import 'package:flowledger/application/recognition/recognition_registry.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/ports/billing_watcher.dart';

/// Test helper for the queue-only watcher contract: recognition is assembled
/// separately from the queues and may inject parser doubles.
RecognitionRegistry legacyRecognitionRegistry({
  CsvParseResult Function(CapturedEvent event)? notify,
  CsvParseResult Function(CapturedEvent event)? sms,
  CsvParseResult Function(CapturedEvent event)? page,
  CsvParseResult Function(CapturedEvent event)? method,
  int pageVersion = 1,
}) {
  return RecognitionRegistry([
    if (method != null)
      LegacyCaptureRecognizer(
        id: 'payment-method',
        version: () => 1,
        kinds: const {CaptureKind.paymentMethod},
        parse: method,
      ),
    if (notify != null)
      LegacyCaptureRecognizer(
        id: 'notify',
        version: () => 1,
        kinds: const {CaptureKind.wechatNotify, CaptureKind.alipayNotify},
        parse: notify,
      ),
    if (sms != null)
      LegacyCaptureRecognizer(
        id: 'sms',
        version: () => 1,
        kinds: const {CaptureKind.bankSms},
        parse: sms,
      ),
    if (page != null)
      LegacyCaptureRecognizer(
        id: 'page',
        version: () => pageVersion,
        kinds: const {
          CaptureKind.wechatPage,
          CaptureKind.alipayPage,
          CaptureKind.page,
        },
        parse: page,
      ),
  ]);
}
