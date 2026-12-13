import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/infra/diag/file_diagnostics.dart';
import 'package:flowledger/ports/diagnostics.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('flowledger_diag_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('D-01 导出的诊断包含日志与解析诊断包', () async {
    final diagnostics = FileDiagnostics(directory: dir);
    diagnostics.log(LogLevel.info, 'import.start', {'source': 'wechat'});

    final ref = await diagnostics.exportBundle(
      payload: {'format': 'diag-1', 'batchId': 'batch-1'},
    );
    final exported =
        jsonDecode(await File(ref.path).readAsString()) as Map<String, Object?>;

    final logs = (exported['logs'] as List).cast<Map<String, Object?>>();
    expect(logs.single['event'], 'import.start');
    expect(logs.single['level'], 'info');
    expect((logs.single['fields'] as Map)['source'], 'wechat');

    final payload = exported['payload'] as Map<String, Object?>;
    expect(payload['batchId'], 'batch-1');
  });

  test('D-02 日志超过上限时丢弃最旧的行', () async {
    final diagnostics = FileDiagnostics(directory: dir, maxBytes: 300);
    for (var i = 0; i < 20; i++) {
      diagnostics.log(LogLevel.info, 'event-$i');
    }

    final content = await File('${dir.path}/diagnostics.log').readAsString();
    final events = content
        .trim()
        .split('\n')
        .map((line) => (jsonDecode(line) as Map<String, Object?>)['event']);

    expect(events.last, 'event-19');
    expect(events, isNot(contains('event-0')));
    expect(content.length, lessThanOrEqualTo(300));
  });

  test('D-03 导出文件只保留最近的若干份', () async {
    final diagnostics = FileDiagnostics(directory: dir, maxExports: 2);
    for (var i = 0; i < 3; i++) {
      await diagnostics.exportBundle(payload: {'n': i});
    }

    final files = dir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.contains('diagnostics-'))
        .toList();
    expect(files, hasLength(2));
  });

  test('D-04 导出包含 Kotlin 采集侧日志', () async {
    final diagnostics = FileDiagnostics(directory: dir);
    await File('${dir.path}/capture.log').writeAsString(
      '{"at":"2026-11-09T10:30:00.000+08:00","level":"info",'
      '"event":"capture.sms_received","fields":{"length":42}}\n',
    );

    final ref = await diagnostics.exportBundle();
    final exported =
        jsonDecode(await File(ref.path).readAsString()) as Map<String, Object?>;

    final captureLogs = (exported['captureLogs'] as List)
        .cast<Map<String, Object?>>();
    expect(captureLogs.single['event'], 'capture.sms_received');
    expect((captureLogs.single['fields'] as Map)['length'], 42);
  });

  test('D-06 导出包含 iOS Swift 共享采集日志', () async {
    final shared = await Directory.systemTemp.createTemp('ios_capture_log_');
    addTearDown(() => shared.delete(recursive: true));
    final sharedLog = File('${shared.path}/capture.log');
    await sharedLog.writeAsString(
      '{"at":"2026-11-09T10:30:00.000+08:00","level":"info",'
      '"event":"capture.ios_event_enqueued","fields":{"queue":"page"}}\n',
    );
    final diagnostics = FileDiagnostics(
      directory: dir,
      sharedCaptureLogPaths: () async => [sharedLog.path],
    );

    final ref = await diagnostics.exportBundle();
    final exported =
        jsonDecode(await File(ref.path).readAsString()) as Map<String, Object?>;
    final captureLogs = (exported['captureLogs'] as List)
        .cast<Map<String, Object?>>();

    expect(
      captureLogs.where((log) => log['event'] == 'capture.ios_event_enqueued'),
      hasLength(1),
    );
  });

  test('D-05 导出包含未识别页面的样本（包名、时间、页面文字）', () async {
    final diagnostics = FileDiagnostics(directory: dir);
    await File('${dir.path}/page_samples.jsonl').writeAsString(
      '{"at":"2026-11-13T22:40:00.000+08:00","package":"com.sankuai.meituan",'
      '"app":"美团","activity":"com.meituan.PayResultActivity",'
      '"reason":"no_success_word","lines":["丞心·美学","-19.88"]}\n',
    );

    final ref = await diagnostics.exportBundle();
    final exported =
        jsonDecode(await File(ref.path).readAsString()) as Map<String, Object?>;

    final samples = (exported['pageSamples'] as List)
        .cast<Map<String, Object?>>();
    expect(samples.single['package'], 'com.sankuai.meituan');
    expect(samples.single['at'], '2026-11-13T22:40:00.000+08:00');
    expect(samples.single['activity'], 'com.meituan.PayResultActivity');
    expect((samples.single['lines'] as List), ['丞心·美学', '-19.88']);
  });
}
