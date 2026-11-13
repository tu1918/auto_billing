import 'package:flutter/services.dart';

import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';

/// 通过 platform channel 读取 Kotlin 侧按来源分目录的队列与权限状态。
/// 队列名与来源枚举同名：`notify`、`sms`、`page`。
final class AndroidBillingWatcher implements BillingWatcher {
  AndroidBillingWatcher({
    required this.source,
    required int parserVersion,
    required this.parser,
    int Function()? liveParserVersion,
    MethodChannel? channel,
  }) : _liveParserVersion = liveParserVersion ?? (() => parserVersion),
       _channel = channel ?? const MethodChannel('flowledger/capture');

  @override
  final TxnSource source;

  /// 页面适配文件在运行中导入时会推进版本号；其它来源用固定值。
  final int Function() _liveParserVersion;

  @override
  int get parserVersion => _liveParserVersion();

  @override
  final BillingEventParser parser;

  final MethodChannel _channel;

  String get _queue => source.name;

  @override
  Future<WatcherStatus> status() async {
    final raw = await _channel.invokeMapMethod<String, Object?>('status', {
      'queue': _queue,
    });
    if (raw == null) {
      return WatcherStatus(
        source: source,
        running: false,
        permissionGranted: false,
      );
    }
    final lastError = raw['lastError'];
    return WatcherStatus(
      source: source,
      running: raw['running'] == true,
      permissionGranted: raw['permissionGranted'] == true,
      pending: (raw['pending'] as num?)?.toInt() ?? 0,
      lastError: lastError is String ? lastError : null,
    );
  }

  @override
  Future<List<CapturedEvent>> drain() async {
    final raw =
        await _channel.invokeListMethod<Object?>('drain', {'queue': _queue}) ??
        const [];
    final events = <CapturedEvent>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final event = _eventOf(item.cast<Object?, Object?>());
      if (event != null) events.add(event);
    }
    return events;
  }

  CapturedEvent? _eventOf(Map<Object?, Object?> raw) {
    final kindName = raw['source'];
    final kind = kindName is String
        ? CaptureKind.values.asNameMap()[kindName]
        : null;
    final id = raw['id'];
    final payload = raw['payload'];
    if (kind == null || id is! String || payload is! String) return null;

    final occurredAtMs = (raw['occurredAtMs'] as num?)?.toInt();
    final metaRaw = raw['meta'];
    return CapturedEvent(
      id: id,
      kind: kind,
      payload: payload,
      occurredAt: DateTime.fromMillisecondsSinceEpoch(
        occurredAtMs ?? DateTime.now().millisecondsSinceEpoch,
      ),
      meta: metaRaw is Map
          ? {
              for (final entry in metaRaw.entries)
                if (entry.value != null) '${entry.key}': '${entry.value}',
            }
          : const {},
    );
  }

  @override
  Future<void> ack() => _channel.invokeMethod<void>('ack', {'queue': _queue});

  @override
  Future<void> start() =>
      _channel.invokeMethod<void>('start', {'queue': _queue});

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop', {'queue': _queue});

  @override
  Future<void> requestPermission() =>
      _channel.invokeMethod<void>('requestPermission', {'queue': _queue});
}
