import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/infra/capture/android_billing_watcher.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flowledger/capture');
  final calls = <MethodCall>[];
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    calls.clear();
    messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'status' => {'running': true, 'permissionGranted': true, 'pending': 3},
        'drain' => [
          {
            'id': 'e1',
            'source': 'wechatNotify',
            'payload': '微信支付\n支付成功 ¥12.00',
            'occurredAtMs': 1000,
            'meta': {'package': 'com.tencent.mm'},
          },
          {'id': 'bad', 'source': '不存在的来源', 'payload': 'x'},
        ],
        _ => null,
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('状态、drain 与生命周期方法都带上来源队列名', () async {
    final watcher = AndroidBillingWatcher(
      source: TxnSource.notify,
      parserVersion: 1,
      parser: (_) => const CsvParseResult(),
    );

    final status = await watcher.status();
    expect(status.source, TxnSource.notify);
    expect(status.running, isTrue);
    expect(status.permissionGranted, isTrue);
    expect(status.pending, 3);
    expect(status.lastError, isNull);

    final events = await watcher.drain();
    expect(events, hasLength(1));
    expect(events.single.id, 'e1');
    expect(events.single.kind, CaptureKind.wechatNotify);
    expect(events.single.occurredAt, DateTime.fromMillisecondsSinceEpoch(1000));
    expect(events.single.meta['package'], 'com.tencent.mm');

    await watcher.ack();
    await watcher.requestPermission();
    await watcher.start();
    await watcher.stop();

    expect(calls.map((call) => call.method), [
      'status',
      'drain',
      'ack',
      'requestPermission',
      'start',
      'stop',
    ]);
    for (final call in calls) {
      expect(call.arguments, {'queue': 'notify'});
    }
  });

  test('缺权限字段时按未授权处理，并保留 lastError', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'pending': 2,
        'lastError': '权限被系统回收',
      },
    );
    final watcher = AndroidBillingWatcher(
      source: TxnSource.sms,
      parserVersion: 1,
      parser: (_) => const CsvParseResult(),
    );

    final status = await watcher.status();

    expect(status.source, TxnSource.sms);
    expect(status.running, isFalse);
    expect(status.permissionGranted, isFalse);
    expect(status.pending, 2);
    expect(status.lastError, '权限被系统回收');
  });
}
