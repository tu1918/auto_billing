import 'dart:convert';
import 'dart:io';

import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/diagnostics.dart';

/// iOS 的采集队列：快捷指令里的 App Intent 把事件写成 JSON 文件，Dart 侧
/// 只做 drain 与 ack。目录结构与 Android 的 CaptureStore 一致：
/// `capture/<source>/pending/`、`capture/<source>/processed/`。
///
/// 文件格式与 Android 相同：`{id, source, payload, occurredAtMs, meta}`，
/// 文件名是 `<occurredAtMs>-<id>.json`，所以按文件名排序就是按时间排序。
final class IosFileBillingWatcher implements BillingWatcher {
  IosFileBillingWatcher({
    required this.source,
    required int parserVersion,
    required this.parser,
    required this.root,
    this.diagnostics,
    SetupHint? setupHint,
    int Function()? liveParserVersion,
  }) : _liveParserVersion = liveParserVersion ?? (() => parserVersion),
       _setupHint = setupHint ?? _defaultHint(source);

  @override
  final TxnSource source;
  @override
  final BillingEventParser parser;
  final int Function() _liveParserVersion;
  final Directory root;
  final Diagnostics? diagnostics;
  final SetupHint _setupHint;

  final List<File> _drained = [];
  bool _running = true;

  @override
  int get parserVersion => _liveParserVersion();

  Directory get _pendingDirectory => Directory(
    '${root.path}${Platform.pathSeparator}${source.name}'
    '${Platform.pathSeparator}pending',
  );

  Directory get _processedDirectory => Directory(
    '${root.path}${Platform.pathSeparator}${source.name}'
    '${Platform.pathSeparator}processed',
  );

  @override
  Future<WatcherStatus> status() async {
    final pending = await _eventFiles(_pendingDirectory);
    return WatcherStatus(
      source: source,
      running: _running,
      permissionGranted: true,
      pending: pending.length,
      lastEventAt: await _lastEventAt(),
      setupHint: _setupHint,
    );
  }

  @override
  Future<List<CapturedEvent>> drain() async {
    _drained.clear();
    final files = await _eventFiles(_pendingDirectory);
    if (files.isNotEmpty) {
      diagnostics?.log(LogLevel.debug, 'capture.ios_drain_started', {
        'source': source.name,
        'root': root.path,
        'fileCount': files.length,
        'files': [for (final file in files) _nameOf(file)],
      });
    }
    final events = <CapturedEvent>[];
    for (final file in files) {
      final event = await _read(file);
      if (event == null) {
        await _quarantine(file);
        continue;
      }
      events.add(event);
      _drained.add(file);
    }
    if (files.isNotEmpty) {
      diagnostics?.log(LogLevel.info, 'capture.ios_drained', {
        'source': source.name,
        'fileCount': files.length,
        'eventCount': events.length,
        'invalidCount': files.length - events.length,
        'eventIds': [for (final event in events) event.id],
      });
    }
    return events;
  }

  @override
  Future<void> ack() async {
    if (_drained.isEmpty) return;
    diagnostics?.log(LogLevel.info, 'capture.ios_ack_started', {
      'source': source.name,
      'count': _drained.length,
      'files': [for (final file in _drained) _nameOf(file)],
    });
    await _processedDirectory.create(recursive: true);
    var moved = 0;
    for (final file in _drained) {
      if (!await file.exists()) continue;
      final name = _nameOf(file);
      var target = File(
        '${_processedDirectory.path}${Platform.pathSeparator}$name',
      );
      if (await target.exists()) {
        target = File(
          '${_processedDirectory.path}${Platform.pathSeparator}$name.'
          '${DateTime.now().microsecondsSinceEpoch}',
        );
      }
      try {
        await file.rename(target.path);
        moved++;
        diagnostics?.log(LogLevel.debug, 'capture.ios_ack_moved', {
          'source': source.name,
          'file': name,
          'target': _nameOf(target),
        });
      } on FileSystemException catch (error, stack) {
        diagnostics?.log(LogLevel.error, 'capture.ios_ack_failed', {
          'source': source.name,
          'file': name,
          'error': '$error',
          'stack': '$stack',
        });
      }
    }
    final requested = _drained.length;
    _drained.clear();
    await _prune();
    diagnostics?.log(LogLevel.info, 'capture.ios_ack_finished', {
      'source': source.name,
      'requested': requested,
      'moved': moved,
    });
  }

  @override
  Future<void> start() async {
    _running = true;
  }

  @override
  Future<void> stop() async {
    _running = false;
  }

  @override
  Future<void> requestPermission() async {}

  Future<CapturedEvent?> _read(File file) async {
    final name = _nameOf(file);
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) {
        diagnostics?.log(LogLevel.warning, 'capture.ios_event_invalid', {
          'source': source.name,
          'file': name,
          'reason': 'not_object',
        });
        return null;
      }
      final sourceName = raw['source'];
      final id = raw['id'];
      final payload = raw['payload'];
      if (sourceName is! String || id is! String || payload is! String) {
        diagnostics?.log(LogLevel.warning, 'capture.ios_event_invalid', {
          'source': source.name,
          'file': name,
          'reason': 'required_field',
          'hasSource': sourceName is String,
          'hasId': id is String,
          'hasPayload': payload is String,
        });
        return null;
      }
      final kind = CaptureKind.values.asNameMap()[sourceName];
      if (kind == null || !_accepts(kind)) {
        diagnostics?.log(LogLevel.warning, 'capture.ios_event_source_rejected', {
          'source': source.name,
          'file': name,
          'eventSource': sourceName,
        });
        return null;
      }

      final occurredAtMs = raw['occurredAtMs'];
      final metaRaw = raw['meta'];
      final event = CapturedEvent(
        id: id,
        kind: kind,
        payload: payload,
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          occurredAtMs is num
              ? occurredAtMs.toInt()
              : (await _occurredAtOf(file)),
        ),
        meta: metaRaw is Map
            ? {
                for (final entry in metaRaw.entries)
                  if (entry.value != null) '${entry.key}': '${entry.value}',
              }
            : const {},
      );
      diagnostics?.log(LogLevel.debug, 'capture.ios_event_file_read', {
        'source': source.name,
        'file': name,
        'eventId': event.id,
        'eventSource': event.kind.name,
        'occurredAt': event.occurredAt.toIso8601String(),
        'payload': event.payload,
        'meta': event.meta,
      });
      return event;
    } on Object catch (error, stack) {
      diagnostics?.log(LogLevel.error, 'capture.ios_event_read_failed', {
        'source': source.name,
        'file': name,
        'error': '$error',
        'stack': '$stack',
      });
      return null;
    }
  }

  bool _accepts(CaptureKind kind) => switch (source) {
    TxnSource.page => const {
      CaptureKind.wechatPage,
      CaptureKind.alipayPage,
      CaptureKind.page,
    }.contains(kind),
    TxnSource.sms => kind == CaptureKind.bankSms,
    TxnSource.notify => const {
      CaptureKind.wechatNotify,
      CaptureKind.alipayNotify,
    }.contains(kind),
    _ => false,
  };

  Future<List<File>> _eventFiles(Directory directory) async {
    final files = await _allFiles(directory);
    return [
      for (final file in files)
        if (_nameOf(file).endsWith('.json')) file,
    ];
  }

  Future<List<File>> _allFiles(Directory directory) async {
    if (!await directory.exists()) return const [];
    final files = <File>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = _nameOf(entity);
      if (name.startsWith('.')) continue;
      files.add(entity);
    }
    files.sort((a, b) => _nameOf(a).compareTo(_nameOf(b)));
    return files;
  }

  Future<int> _occurredAtOf(File file) async {
    final match = _timestampPrefix.firstMatch(_nameOf(file));
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 0;
    }
    try {
      final stat = await file.stat();
      return stat.modified.millisecondsSinceEpoch;
    } on FileSystemException {
      return 0;
    }
  }

  Future<DateTime?> _lastEventAt() async {
    final files = [
      ...await _eventFiles(_pendingDirectory),
      ...await _eventFiles(_processedDirectory),
    ];
    var newest = 0;
    for (final file in files) {
      final match = _timestampPrefix.firstMatch(_nameOf(file));
      if (match == null) continue;
      final value = int.tryParse(match.group(1)!) ?? 0;
      if (value > newest) newest = value;
    }
    return newest == 0 ? null : DateTime.fromMillisecondsSinceEpoch(newest);
  }

  Future<void> _quarantine(File file) async {
    await _processedDirectory.create(recursive: true);
    final name = _nameOf(file);
    var target = File(
      '${_processedDirectory.path}${Platform.pathSeparator}$name.invalid',
    );
    if (await target.exists()) {
      target = File(
        '${_processedDirectory.path}${Platform.pathSeparator}$name.'
        '${DateTime.now().microsecondsSinceEpoch}.invalid',
      );
    }
    try {
      await file.rename(target.path);
      diagnostics?.log(LogLevel.warning, 'capture.ios_event_quarantined', {
        'source': source.name,
        'file': name,
        'target': _nameOf(target),
      });
    } on FileSystemException catch (error, stack) {
      diagnostics?.log(LogLevel.error, 'capture.ios_bad_event', {
        'source': source.name,
        'file': name,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }

  /// 每个来源只保留最近 200 条已处理文件，与 Android 的保留量一致。
  Future<void> _prune() async {
    final files = await _allFiles(_processedDirectory);
    if (files.length <= 200) return;
    for (final file in files.take(files.length - 200)) {
      try {
        await file.delete();
      } on FileSystemException {
        // 下一次 drain 再清。
      }
    }
  }

  static String _nameOf(File file) =>
      file.uri.pathSegments.isEmpty ? file.path : file.uri.pathSegments.last;

  static SetupHint _defaultHint(TxnSource source) => switch (source) {
    TxnSource.page => SetupHint.screenshot,
    TxnSource.sms => SetupHint.sms,
    _ => SetupHint.none,
  };
}

final _timestampPrefix = RegExp(r'^(\d{13})-');
