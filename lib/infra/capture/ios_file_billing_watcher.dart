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
    return events;
  }

  @override
  Future<void> ack() async {
    if (_drained.isEmpty) return;
    await _processedDirectory.create(recursive: true);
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
      } on FileSystemException catch (error) {
        diagnostics?.log(LogLevel.warning, 'capture.ios_ack_failed', {
          'source': source.name,
          'file': name,
          'error': '$error',
        });
      }
    }
    _drained.clear();
    await _prune();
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
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return null;
      final sourceName = raw['source'];
      final id = raw['id'];
      final payload = raw['payload'];
      if (sourceName is! String || id is! String || payload is! String) {
        return null;
      }
      final kind = CaptureKind.values.asNameMap()[sourceName];
      if (kind == null || !_accepts(kind)) return null;

      final occurredAtMs = raw['occurredAtMs'];
      final metaRaw = raw['meta'];
      return CapturedEvent(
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
    } on Object {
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
    } on FileSystemException catch (error) {
      diagnostics?.log(LogLevel.warning, 'capture.ios_bad_event', {
        'source': source.name,
        'file': name,
        'error': '$error',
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
