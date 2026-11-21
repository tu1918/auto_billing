import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/capture/ios_capture_signals.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = EventChannel('flowledger/capture_events');
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  });

  tearDown(() => messenger.setMockStreamHandler(channel, null));

  test('把 App Intent 写入后的 queue 信号映射为来源名', () async {
    messenger.setMockStreamHandler(
      channel,
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          events.success({'queue': 'page'});
          events.success({'queue': 'sms'});
        },
      ),
    );

    final signals = IosCaptureSignals();
    final received = <String>[];
    final subscription = signals.pending.listen(received.add);

    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(received, ['page', 'sms']);

    await subscription.cancel();
  });
}
