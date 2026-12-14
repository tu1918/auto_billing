import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/recognition/capture_recognizer.dart';
import 'package:flowledger/application/recognition/recognition_registry.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/domain/recognition/recognition_result.dart';
import 'package:flowledger/ports/billing_watcher.dart';

final class _SmsRecognizer implements CaptureRecognizer {
  @override
  String get id => 'sms';

  @override
  int get version => smsParserVersion;

  @override
  bool supports(CapturedEvent event) => event.kind == CaptureKind.bankSms;

  @override
  Future<RecognitionResult> recognize(RecognitionRequest request) async =>
      parseSmsEvent(request.event);
}

void main() {
  test('注册表按事件类型选择短信识别器', () async {
    final registry = RecognitionRegistry([_SmsRecognizer()]);
    final event = CapturedEvent(
      id: 'sms-1',
      kind: CaptureKind.bankSms,
      payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
      occurredAt: DateTime(2026, 11, 9, 10, 30),
      meta: const {'sender': '95555'},
    );

    final recognized = await registry.recognize(
      RecognitionRequest(event: event),
    );

    expect(recognized.recognizerId, 'sms');
    expect(recognized.result.drafts.single.amountCents, 1200);
    expect(recognized.result.drafts.single.direction, Direction.outflow);
  });

  test('没有识别器时返回可诊断问题而不是抛异常', () async {
    final registry = RecognitionRegistry(const []);
    final event = CapturedEvent(
      id: 'page-1',
      kind: CaptureKind.page,
      payload: '任意页面',
      occurredAt: DateTime(2026, 12, 14),
    );

    final recognized = await registry.recognize(
      RecognitionRequest(event: event),
    );

    expect(recognized.result.drafts, isEmpty);
    expect(recognized.result.issues.single.message, contains('没有可用的识别器'));
  });
}
