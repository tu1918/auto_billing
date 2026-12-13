import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/infra/capture/ios_file_billing_watcher.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';

final t0 = DateTime(2026, 11, 15, 14, 32);

String sep = Platform.pathSeparator;

String qpath(Directory root, String queue, String folder) =>
    '${root.path}$sep$queue$sep$folder';

Future<File> writeEvent(
  Directory root,
  String queue, {
  required String id,
  required String kind,
  String payload = '支付成功\n¥ 12.00',
  int? occurredAtMs,
  Map<String, String> meta = const {},
}) async {
  final directory = Directory('${root.path}$sep$queue${sep}pending');
  await directory.create(recursive: true);
  final at = occurredAtMs ?? t0.millisecondsSinceEpoch;
  final file = File(
    '${directory.path}$sep${at.toString().padLeft(13, '0')}-$id.json',
  );
  await file.writeAsString(
    jsonEncode({
      'id': id,
      'source': kind,
      'payload': payload,
      'occurredAtMs': at,
      'meta': meta,
    }),
  );
  return file;
}

final class RecordingDiagnostics implements Diagnostics {
  final logs =
      <({LogLevel level, String event, Map<String, Object?>? fields})>[];

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {
    logs.add((level: level, event: event, fields: fields));
  }

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

IosFileBillingWatcher watcher(
  TxnSource source,
  Directory root, {
  int Function()? liveParserVersion,
  Diagnostics? diagnostics,
}) => IosFileBillingWatcher(
  source: source,
  parserVersion: 1,
  parser: (_) => const CsvParseResult(),
  root: root,
  diagnostics: diagnostics,
  liveParserVersion: liveParserVersion,
);

void main() {
  test('I-01 drain 读完整文件，坏文件与错来源进 processed，ack 只移本轮文件', () async {
    final tmp = await Directory.systemTemp.createTemp('ios_queue');
    addTearDown(() => tmp.delete(recursive: true));
    final root = Directory('${tmp.path}${sep}capture');

    await writeEvent(
      root,
      'page',
      id: 'a',
      kind: 'wechatPage',
      occurredAtMs: t0.millisecondsSinceEpoch,
      meta: const {'package': 'ios.wechat', 'pageKind': 'result'},
    );
    await writeEvent(
      root,
      'page',
      id: 'b',
      kind: 'alipayPage',
      occurredAtMs: t0.millisecondsSinceEpoch + 1000,
    );
    await File('${qpath(root, 'page', 'pending')}${sep}bad.json')
        .writeAsString('{not json');

    // 页面队列里出现短信事件：不属于这个来源，按坏事件处理。
    await writeEvent(root, 'page', id: 'c', kind: 'bankSms');

    final queue = watcher(TxnSource.page, root);
    final status = await queue.status();
    expect(status.pending, 4);
    expect(
      status.lastEventAt,
      DateTime.fromMillisecondsSinceEpoch(t0.millisecondsSinceEpoch + 1000),
    );
    expect(status.setupHint, SetupHint.screenshot);

    final events = await queue.drain();
    expect(events.map((event) => event.id), ['a', 'b']);
    expect(events.first.meta['pageKind'], 'result');

    final processed = Directory(qpath(root, 'page', 'processed'));
    final quarantined = await processed
        .list()
        .where((entity) => entity.path.endsWith('.invalid'))
        .toList();
    expect(quarantined, hasLength(2));

    // drain 之后新落盘的文件不能被上一轮 ack 带走。
    await writeEvent(root, 'page', id: 'd', kind: 'page');
    await queue.ack();

    final statusAfter = await queue.status();
    expect(statusAfter.pending, 1);
    final processedNames = await processed
        .list()
        .map((entity) => entity.path)
        .toList();
    expect(
      processedNames.where((path) => path.endsWith('-a.json')),
      hasLength(1),
    );
    expect(processedNames.where((path) => path.endsWith('-d.json')), isEmpty);
  });

  test('I-02 短信来源只收 bankSms，stop 后 running 为 false', () async {
    final tmp = await Directory.systemTemp.createTemp('ios_queue');
    addTearDown(() => tmp.delete(recursive: true));
    final root = Directory('${tmp.path}${sep}capture');
    await writeEvent(root, 'sms', id: 's1', kind: 'bankSms');
    await writeEvent(root, 'sms', id: 's2', kind: 'wechatPage');

    final queue = watcher(TxnSource.sms, root);
    expect((await queue.status()).setupHint, SetupHint.sms);
    final events = await queue.drain();
    expect(events.map((event) => event.id), ['s1']);

    await queue.stop();
    expect((await queue.status()).running, isFalse);
    await queue.start();
    expect((await queue.status()).running, isTrue);
  });

  test('I-04 drain 与 ack 记录链路诊断', () async {
    final tmp = await Directory.systemTemp.createTemp('ios_queue_diag');
    addTearDown(() => tmp.delete(recursive: true));
    final root = Directory('${tmp.path}${sep}capture');
    final diagnostics = RecordingDiagnostics();
    await writeEvent(root, 'page', id: 'log-1', kind: 'page');
    final queue = watcher(TxnSource.page, root, diagnostics: diagnostics);

    final events = await queue.drain();
    await queue.ack();

    expect(events, hasLength(1));
    final eventsSeen = diagnostics.logs
        .map((entry) => entry.event)
        .toList();
    expect(eventsSeen, contains('capture.ios_drain_started'));
    expect(eventsSeen, contains('capture.ios_event_file_read'));
    expect(eventsSeen, contains('capture.ios_drained'));
    expect(eventsSeen, contains('capture.ios_ack_started'));
    expect(eventsSeen, contains('capture.ios_ack_moved'));
    expect(eventsSeen, contains('capture.ios_ack_finished'));

    final drained = diagnostics.logs
        .where((entry) => entry.event == 'capture.ios_drained')
        .single;
    expect(drained.fields?['eventCount'], 1);
    expect(drained.fields?['invalidCount'], 0);
  });

  test('I-05 坏事件与错来源记录具体拒绝原因', () async {
    final tmp = await Directory.systemTemp.createTemp('ios_queue_invalid');
    addTearDown(() => tmp.delete(recursive: true));
    final root = Directory('${tmp.path}${sep}capture');
    final diagnostics = RecordingDiagnostics();
    await Directory(qpath(root, 'page', 'pending')).create(recursive: true);
    await File('${qpath(root, 'page', 'pending')}$sep bad.json')
        .writeAsString(jsonEncode({'id': 'bad'}));
    await writeEvent(root, 'page', id: 'wrong', kind: 'bankSms');
    final queue = watcher(TxnSource.page, root, diagnostics: diagnostics);

    final events = await queue.drain();

    expect(events, isEmpty);
    final invalid = diagnostics.logs
        .where(
          (entry) =>
              entry.event == 'capture.ios_event_source_rejected' ||
              entry.event == 'capture.ios_event_invalid',
        )
        .map((entry) => entry.fields?['reason'] ?? entry.fields?['eventSource'])
        .toList();
    expect(invalid, contains('bankSms'));
    expect(invalid, contains('required_field'));
  });

  test('I-03 parserVersion 跟随适配文件动态变化', () async {
    final tmp = await Directory.systemTemp.createTemp('ios_queue');
    addTearDown(() => tmp.delete(recursive: true));
    var version = 1;
    final queue = watcher(
      TxnSource.page,
      Directory('${tmp.path}${sep}capture'),
      liveParserVersion: () => version,
    );

    expect(queue.parserVersion, 1);
    version = 3;
    expect(queue.parserVersion, 3);
  });
}
