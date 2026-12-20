import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'dart:convert';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/privacy.dart';
import 'package:flowledger/infra/privacy/file_local_data.dart';
import 'package:flowledger/infra/privacy/file_privacy_marker.dart';
import 'package:flowledger/infra/store/sqlite_event_store.dart';
import 'package:flowledger/ports/secure_store.dart';

final class _MemorySecureStore implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<void> deleteAll() async => values.clear();
}

void main() {
  test('导出账本保留 op_log 原文，并清理旧导出', () async {
    final support = await Directory.systemTemp.createTemp('local_data');
    addTearDown(() => support.delete(recursive: true));
    final ledger = Directory('${support.path}/ledger');
    await ledger.create(recursive: true);
    await File('${ledger.path}/op_log.jsonl').writeAsString('{"op":1}\n');

    final data = FileLocalData(
      support: support,
      secure: _MemorySecureStore(),
      clock: () => DateTime(2026, 11, 17, 9, 30, 5),
    );
    final path = await data.exportLedger();

    expect(path, contains('ledger-export-20261117-093005.jsonl'));
    expect(await File(path).readAsString(), '{"op":1}\n');
  });

  test('SQLite 权威事件按批次导出为兼容 JSONL', () async {
    final support = await Directory.systemTemp.createTemp('local_data_sqlite');
    addTearDown(() => support.delete(recursive: true));
    final ledger = Directory('${support.path}/ledger');
    await ledger.create(recursive: true);
    final store = SqliteEventStore(
      file: File('${ledger.path}/ledger.sqlite3'),
      legacyLogFile: File('${ledger.path}/absent.jsonl'),
      clock: () => DateTime(2026, 12, 20, 9),
    );
    addTearDown(store.close);
    await store.append([
      RawCaptured(
        id: 'a',
        deviceId: 'dev',
        recordedAt: DateTime.utc(2026, 12, 20, 9),
        source: CaptureKind.bankSms,
        payload: '原文',
        occurredAt: DateTime.utc(2026, 12, 20, 9),
        meta: const {},
      ),
    ], base: 0);

    final data = FileLocalData(
      support: support,
      secure: _MemorySecureStore(),
      ledgerStore: store,
      clock: () => DateTime(2026, 12, 20, 9, 30, 5),
    );
    final path = await data.exportLedger();
    final line = (await File(path).readAsString()).trim();
    final decoded = jsonDecode(line) as Map<String, Object?>;
    expect(decoded['format'], 1);
    expect(decoded['base'], 0);
    final ops = decoded['ops']! as List<Object?>;
    expect((ops.single! as Map<String, Object?>)['id'], 'a');
  });

  test('清除全部数据会删除私有目录与系统凭据', () async {
    final support = await Directory.systemTemp.createTemp('local_data');
    addTearDown(() => support.delete(recursive: true));
    await Directory('${support.path}/ledger').create(recursive: true);
    await File('${support.path}/ledger/op_log.jsonl').writeAsString('x');
    await File('${support.path}/ledger/ledger.sqlite3').writeAsString('db');
    await File('${support.path}/ledger/ledger.sqlite3-wal')
        .writeAsString('wal');
    await File('${support.path}/ledger/ledger.sqlite3-shm')
        .writeAsString('shm');
    await Directory('${support.path}/bills').create(recursive: true);
    await File('${support.path}/ui_prefs.json').writeAsString('{}');
    final secure = _MemorySecureStore();
    await secure.write('mail_settings', 'secret');

    final data = FileLocalData(support: support, secure: secure);
    await data.eraseAll();

    expect(await support.list().toList(), isEmpty);
    expect(secure.values, isEmpty);
  });

  test('原生门禁标记写入同意版本与页面开关', () async {
    final support = await Directory.systemTemp.createTemp('privacy_marker');
    addTearDown(() => support.delete(recursive: true));
    final file = File('${support.path}/privacy_consent.json');
    final marker = FilePrivacyMarker(
      directory: support,
      isAndroid: true,
      isIOS: false,
    );

    await marker.write(
      granted: true,
      policyVersion: privacyPolicyVersion,
      pageRead: true,
      pageOcr: false,
    );
    var json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    expect(json['granted'], isTrue);
    expect(json['policyVersion'], privacyPolicyVersion);
    expect(json['pageRead'], isTrue);
    expect(json['pageOcr'], isFalse);

    await marker.write(
      granted: false,
      policyVersion: privacyPolicyVersion,
      pageRead: true,
      pageOcr: true,
    );
    json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    expect(json['granted'], isFalse);
    expect(json['pageRead'], isFalse);
    expect(json['pageOcr'], isFalse);
  });

  test('iOS 门禁只跟随整体同意，不借用安卓后台页面开关', () async {
    final support = await Directory.systemTemp.createTemp('privacy_marker_ios');
    addTearDown(() => support.delete(recursive: true));
    final file = File('${support.path}/privacy_consent.json');
    final marker = FilePrivacyMarker(
      directory: support,
      isAndroid: false,
      isIOS: true,
    );

    await marker.write(
      granted: true,
      policyVersion: privacyPolicyVersion,
      pageRead: false,
      pageOcr: false,
    );
    var json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    expect(json['granted'], isTrue);
    expect(json['pageRead'], isTrue);
    expect(json['pageOcr'], isTrue);

    await marker.write(
      granted: false,
      policyVersion: privacyPolicyVersion,
      pageRead: true,
      pageOcr: true,
    );
    json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    expect(json['granted'], isFalse);
    expect(json['pageRead'], isFalse);
    expect(json['pageOcr'], isFalse);
  });

  test('iOS 门禁每次写入后把同一状态镜像到原生侧', () async {
    final support = await Directory.systemTemp.createTemp('privacy_mirror');
    addTearDown(() => support.delete(recursive: true));
    final mirrored = <Map<String, Object?>>[];
    final marker = FilePrivacyMarker(
      directory: support,
      isAndroid: false,
      isIOS: true,
      onWritten: (payload) async => mirrored.add(payload),
    );

    await marker.write(
      granted: true,
      policyVersion: privacyPolicyVersion,
      pageRead: false,
      pageOcr: false,
      autoOpenCaptureReview: true,
      captureMissedNotify: true,
    );

    expect(mirrored, hasLength(1));
    expect(mirrored.single['granted'], isTrue);
    expect(mirrored.single['pageRead'], isTrue);
    expect(mirrored.single['pageOcr'], isTrue);
    expect(mirrored.single['autoOpenCaptureReview'], isTrue);
    expect(mirrored.single['captureMissedNotify'], isTrue);
  });
}
