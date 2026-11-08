import 'package:flutter/services.dart';

import '../../domain/model/draft.dart';
import '../../ports/capture_source.dart';

/// 通过 platform channel 读取 Kotlin 侧的采集队列与权限状态。
final class AndroidCaptureSource implements CaptureSource {
  AndroidCaptureSource({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('flowledger/capture');

  final MethodChannel _channel;

  @override
  Future<CaptureStatus> status() async {
    final raw = await _channel.invokeMapMethod<String, Object?>('status');
    if (raw == null) return const CaptureStatus();
    return CaptureStatus(
      notificationAccess: raw['notificationAccess'] == true,
      smsPermission: raw['smsPermission'] == true,
      pending: (raw['pending'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<List<CapturedEvent>> drain() async {
    final raw = await _channel.invokeListMethod<Object?>('drain') ?? const [];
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
  Future<void> ack() => _channel.invokeMethod<void>('ack');

  @override
  Future<void> openNotificationSettings() =>
      _channel.invokeMethod<void>('openNotificationSettings');

  @override
  Future<void> requestSmsPermission() =>
      _channel.invokeMethod<void>('requestSmsPermission');

  @override
  Future<bool> saveFile(String path) async {
    final saved = await _channel.invokeMethod<bool>('saveFile', {'path': path});
    return saved ?? false;
  }
}
