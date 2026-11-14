import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/infra/capture/android_capture_signals.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = EventChannel('test/capture_events');
  late TestDefaultBinaryMessenger messenger;

  setUp(() {
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  });

  tearDown(() {
    messenger.setMockStreamHandler(channel, null);
  });

  test('把 {queue: ...} 事件映射成来源名，未知载荷返回空字符串', () async {
    messenger.setMockStreamHandler(
      channel,
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          events.success({'queue': 'page'});
          events.success('unexpected');
        },
      ),
    );

    final signals = AndroidCaptureSignals(channel: channel);
    final received = <String>[];
    final subscription = signals.pending.listen(received.add);

    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(received, ['page', '']);

    await subscription.cancel();
  });
}
