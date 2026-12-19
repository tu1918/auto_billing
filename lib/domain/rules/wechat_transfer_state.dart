import '../model/op.dart';
import '../model/wechat_transfer.dart';

final class _Transfer {
  _Transfer(WechatTransferEvent event)
    : transferId = event.sourceRawId,
      state = WechatTransferEventKind.initiated,
      amountCents = event.amountCents,
      occurredAt = event.occurredAt,
      counterparty = event.counterparty,
      sourceRawId = event.sourceRawId,
      accountHint = event.accountHint,
      accountInferred = event.accountInferred,
      timeInferred = event.timeInferred,
      receivedAt = event.receivedAt;

  final String transferId;
  WechatTransferEventKind state;
  int? amountCents;
  DateTime occurredAt;
  String counterparty;
  final String sourceRawId;
  String? accountHint;
  bool accountInferred;
  bool timeInferred;
  DateTime? receivedAt;
  DateTime? refundedAt;
  String? refundTxnId;
  String? refundAccountHint;

  bool get accountMissing => (accountHint ?? '').isEmpty;

  /// 页面写的时间只到秒；带毫秒的只能是截图时刻，也就是占位时间。
  /// 历史事件没有 `timeInferred` 标记，靠毫秒兜底。
  bool get timeIsPlaceholder => _isPlaceholder(occurredAt, timeInferred);

  WechatTransferView toView() => WechatTransferView(
    transferId: transferId,
    state: state,
    amountCents: amountCents,
    occurredAt: occurredAt,
    counterparty: counterparty,
    sourceRawId: sourceRawId,
    accountHint: accountHint,
    accountInferred: accountInferred,
    timeInferred: timeInferred,
    originalTxnId: wechatTransferTxnId(transferId),
    refundTxnId: refundTxnId,
    refundAccountHint: refundAccountHint,
    receivedAt: receivedAt,
    refundedAt: refundedAt,
  );
}

final class _EventGroup {
  _EventGroup(this.events);

  final List<WechatTransferEvent> events;

  List<String> get rawIds {
    final seen = <String>{};
    return [
      for (final event in events)
        if (seen.add(event.sourceRawId)) event.sourceRawId,
    ];
  }

  WechatTransferEvent get representative {
    for (final event in events.reversed) {
      if (event.receivedAt != null) return event;
    }
    return events.last;
  }

  DateTime? get receivedAt {
    for (final event in events.reversed) {
      if (event.receivedAt != null) return event.receivedAt;
    }
    return null;
  }
}

/// 页面写的时间只到秒；带毫秒的只能是截图时刻，是占位时间。
bool _isPlaceholder(DateTime at, bool inferred) =>
    inferred || at.millisecond != 0 || at.microsecond != 0;

bool _isLater(Op left, Op right) {
  final byTime = left.recordedAt.compareTo(right.recordedAt);
  return byTime != 0 ? byTime > 0 : left.id.compareTo(right.id) > 0;
}

String _baseCounterparty(String value) =>
    value.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '').trim();

DateTime _second(DateTime at) =>
    DateTime(at.year, at.month, at.day, at.hour, at.minute, at.second);

bool _sameSecond(DateTime left, DateTime right) =>
    _second(left) == _second(right);

String _eventGroupKey(WechatTransferEvent event) {
  final terminal =
      event.eventKind != WechatTransferEventKind.initiated &&
      event.eventKind != WechatTransferEventKind.intent;
  // 页面实际转账时间 + 金额是同一笔的明确证据。通知没有这两项时各自保留。
  if (terminal && event.amountCents != null) {
    return '${event.eventKind.name}|'
        '${event.occurredAt.toIso8601String()}|${event.amountCents}';
  }
  return '${event.sourceRawId}\u0000${event.eventKind.name}';
}

/// 账户一边没读到不算冲突；两边都写了才比较。
bool _sameAccount(String? left, String? right) {
  final a = (left ?? '').trim();
  final b = (right ?? '').trim();
  return a.isEmpty || b.isEmpty || a == b;
}

bool _expiryHit(_Transfer transfer, DateTime recordedAt) =>
    (transfer.occurredAt
        .add(wechatTransferExpiry)
        .difference(recordedAt)
        .abs() <=
    wechatTransferExpiryTolerance);

bool _withinDuplicateWindow(_Transfer transfer, DateTime recordedAt) {
  if (transfer.occurredAt.isAfter(recordedAt)) return false;
  return recordedAt.difference(transfer.occurredAt) <=
      wechatTransferDuplicateWindow;
}

WechatTransferState resolveWechatTransfers(Iterable<Op> decisions) {
  final eventsByKey = <String, WechatTransferEvent>{};
  final ignoredRawIds = <String>{};
  final handledRawIds = <String>{};
  final assignments = <String, WechatTransferAccountAssigned>{};
  final manualMatches = <String, WechatTransferMatched>{};

  for (final op in decisions) {
    switch (op) {
      case WechatTransferEvent():
        final key = '${op.sourceRawId}\u0000${op.eventKind.name}';
        final existing = eventsByKey[key];
        if (existing == null || _isLater(op, existing)) {
          eventsByKey[key] = op;
        }
      case WechatTransferIgnored():
        ignoredRawIds.add(op.sourceRawId);
      case WechatTransferHandled():
        handledRawIds.addAll(op.sourceRawIds);
      case WechatTransferAccountAssigned():
        final existing = assignments[op.transferId];
        if (existing == null || _isLater(op, existing)) {
          assignments[op.transferId] = op;
        }
      case WechatTransferMatched():
        final existing = manualMatches[op.sourceRawId];
        if (existing == null || _isLater(op, existing)) {
          manualMatches[op.sourceRawId] = op;
        }
      default:
        break;
    }
  }

  final rawEvents = eventsByKey.values.toList()
    ..sort((left, right) {
      final byTime = left.recordedAt.compareTo(right.recordedAt);
      return byTime != 0 ? byTime : left.id.compareTo(right.id);
    });
  final byGroup = <String, List<WechatTransferEvent>>{};
  for (final event in rawEvents) {
    byGroup.putIfAbsent(_eventGroupKey(event), () => []).add(event);
  }
  final groups = <_EventGroup>[];
  for (final group in byGroup.values) {
    if (group.any(
      (event) =>
          ignoredRawIds.contains(event.sourceRawId) ||
          handledRawIds.contains(event.sourceRawId),
    )) {
      continue;
    }
    groups.add(_EventGroup(group));
  }
  final groupByRaw = <String, _EventGroup>{
    for (final group in groups)
      for (final rawId in group.rawIds) rawId: group,
  };
  final events = [for (final group in groups) group.representative];

  final intents = <WechatTransferIntent>[
    for (final event in events)
      if (event.eventKind == WechatTransferEventKind.intent &&
          event.amountCents != null)
        WechatTransferIntent(
          at: event.occurredAt,
          counterparty: event.counterparty,
          amountCents: event.amountCents!,
          accountHint: event.accountHint,
        ),
  ];

  /// 先建所有发起视图，再应用状态事件：通知先到、发起页后到也不会丢候选。
  final transfers = <String, _Transfer>{};

  /// 支付成功页用观察时刻占位，详情页带真实转账时间；两者按对方、金额与
  /// 时间窗认成同一笔，只保留一条并把推断时间校正为真实时间。
  _Transfer? inferredPeer(WechatTransferEvent event) {
    final eventPlaceholder = _isPlaceholder(
      event.occurredAt,
      event.timeInferred,
    );
    final candidates = <_Transfer>[
      for (final transfer in transfers.values)
        if (transfer.timeIsPlaceholder != eventPlaceholder &&
            (transfer.amountCents == null ||
                event.amountCents == null ||
                transfer.amountCents == event.amountCents) &&
            transfer.occurredAt.difference(event.occurredAt).abs() <=
                wechatTransferResultWindow)
          transfer,
    ];
    if (candidates.isEmpty) return null;
    for (final transfer in candidates) {
      if (_baseCounterparty(transfer.counterparty) ==
          _baseCounterparty(event.counterparty)) {
        return transfer;
      }
    }
    // 对方昵称常被 OCR 读歪（胡子怡 / 胡子恰）；只有一笔候选时按同一笔处理，
    // 否则会把同一笔转账记成两条，一条永远停在待确认。
    return candidates.length == 1 ? candidates.single : null;
  }

  /// 同一笔转账的详情页可能被反复打开，采集会产生多条 raw；身份相同的
  /// 观察只留最早一条。身份 = 转账时间到秒 + 金额 + 账户 + 对方。
  _Transfer? sameIdentityPeer(WechatTransferEvent event) {
    for (final transfer in transfers.values) {
      if (transfer.timeIsPlaceholder !=
          _isPlaceholder(event.occurredAt, event.timeInferred)) {
        continue;
      }
      if (!_sameSecond(transfer.occurredAt, event.occurredAt)) continue;
      if (_baseCounterparty(transfer.counterparty) !=
          _baseCounterparty(event.counterparty)) {
        continue;
      }
      final left = transfer.amountCents;
      final right = event.amountCents;
      if (left != null && right != null && left != right) continue;
      if (!_sameAccount(transfer.accountHint, event.accountHint)) continue;
      return transfer;
    }
    return null;
  }

  for (final event in events) {
    if (event.eventKind != WechatTransferEventKind.initiated) continue;
    final existing = inferredPeer(event) ?? sameIdentityPeer(event);
    if (existing != null) {
      if (existing.timeIsPlaceholder &&
          !_isPlaceholder(event.occurredAt, event.timeInferred)) {
        existing.occurredAt = event.occurredAt;
        existing.timeInferred = false;
        // 支付成功页只有小屏截图，昵称最容易读歪；详情页的名字更可信。
        if (event.counterparty.trim().isNotEmpty) {
          existing.counterparty = event.counterparty;
        }
      }
      existing.amountCents ??= event.amountCents;
      if (existing.accountMissing &&
          (event.accountHint ?? '').trim().isNotEmpty) {
        existing.accountHint = event.accountHint;
        existing.accountInferred = event.accountInferred;
      }
      continue;
    }
    transfers.putIfAbsent(event.sourceRawId, () => _Transfer(event));
  }

  /// 发起页没读到账户时，借用最近 10 分钟内金额与对方一致的意图页账户。
  for (final transfer in transfers.values) {
    if (!transfer.accountMissing) continue;
    final candidates =
        intents
            .where(
              (intent) =>
                  (intent.accountHint ?? '').isNotEmpty &&
                  intent.amountCents == transfer.amountCents &&
                  (transfer.counterparty.isEmpty ||
                      intent.counterparty == transfer.counterparty) &&
                  !intent.at.isAfter(transfer.occurredAt) &&
                  transfer.occurredAt.difference(intent.at) <=
                      wechatTransferIntentWindow,
            )
            .toList()
          ..sort((left, right) => right.at.compareTo(left.at));
    if (candidates.isEmpty) continue;
    transfer.accountHint = candidates.first.accountHint;
    transfer.accountInferred = false;
  }

  for (final entry in assignments.entries) {
    final transfer = transfers[entry.key];
    if (transfer == null) continue;
    transfer.accountHint = entry.value.accountHint;
    transfer.accountInferred = false;
  }

  final received = <WechatTransferNotice>[];
  final refunded = <WechatTransferNotice>[];
  final refunds = <RefundLink>[];

  bool isMatched(_Transfer transfer, WechatTransferEventKind kind) =>
      transfer.state == kind;

  void applyTerminal(_Transfer transfer, WechatTransferEvent event) {
    final kind = event.eventKind;
    transfer.state = kind;
    transfer.receivedAt = event.receivedAt ?? transfer.receivedAt;
    if (kind == WechatTransferEventKind.refunded ||
        kind == WechatTransferEventKind.expired) {
      transfer.refundedAt = event.recordedAt;
      final refundHint = event.accountHint;
      if (refundHint != null && refundHint.trim().isNotEmpty) {
        transfer.refundAccountHint = refundHint;
      }
      transfer.refundTxnId = wechatTransferTxnId(
        transfer.transferId,
        refund: true,
      );
      refunds.add(
        RefundLink(
          originalTxnId: wechatTransferTxnId(transfer.transferId),
          refundTxnId: transfer.refundTxnId!,
        ),
      );
    }
  }

  void addNotice(_EventGroup group, {List<String> candidates = const []}) {
    final event = group.representative;
    final rawIds = List<String>.unmodifiable(group.rawIds);
    final notice = WechatTransferNotice(
      kind: event.eventKind,
      sourceRawId: rawIds.first,
      recordedAt: event.recordedAt,
      occurredAt: event.occurredAt,
      amountCents: event.amountCents,
      counterparty: event.counterparty,
      candidateTransferIds: List.unmodifiable(candidates),
      receivedAt: group.receivedAt,
      sourceRawIds: rawIds,
    );
    if (event.eventKind == WechatTransferEventKind.confirmed) {
      received.add(notice);
    } else {
      refunded.add(notice);
    }
  }

  /// 页面事件已经匹配成功时，桶里更早的同终态无身份通知是同一事件的
  /// 重复证据：按时间顺序消费一条。桶里剩下的不再因为等待桶变少而改配。
  void consumeOlderNotice(_Transfer transfer, WechatTransferEvent event) {
    final bucket = event.eventKind == WechatTransferEventKind.confirmed
        ? received
        : refunded;
    final candidates =
        bucket
            .where(
              (notice) =>
                  notice.kind == event.eventKind &&
                  notice.counterparty.trim().isEmpty &&
                  notice.amountCents == null &&
                  !notice.recordedAt.isAfter(event.recordedAt) &&
                  (event.eventKind == WechatTransferEventKind.expired
                      ? _expiryHit(transfer, notice.recordedAt)
                      : _withinDuplicateWindow(transfer, notice.recordedAt)),
            )
            .toList()
          ..sort((left, right) => left.recordedAt.compareTo(right.recordedAt));
    if (candidates.isNotEmpty) bucket.remove(candidates.first);
  }

  /// 无身份通知落桶前先看同终态转账：恰好一笔时视为页面已经处理过的
  /// 同一事件并消费，避免页面 + 通知各记一次。
  bool consumedAsDuplicate(WechatTransferEvent event) {
    final matches = transfers.values
        .where(
          (transfer) =>
              transfer.state == event.eventKind &&
              (event.eventKind == WechatTransferEventKind.expired
                  ? _expiryHit(transfer, event.recordedAt)
                  : _withinDuplicateWindow(transfer, event.recordedAt)),
        )
        .toList();
    return matches.length == 1;
  }

  for (final event in events) {
    if (event.eventKind == WechatTransferEventKind.initiated ||
        event.eventKind == WechatTransferEventKind.intent) {
      continue;
    }

    final group = groupByRaw[event.sourceRawId]!;
    WechatTransferMatched? manual;
    for (final rawId in group.rawIds) {
      manual = manualMatches[rawId];
      if (manual != null) break;
    }
    if (manual != null) {
      final transfer = transfers[manual.transferId];
      if (transfer == null) {
        addNotice(group);
      } else if (transfer.state == WechatTransferEventKind.initiated) {
        applyTerminal(transfer, event);
      } else if (!isMatched(transfer, event.eventKind)) {
        addNotice(group);
      }
      continue;
    }

    final identityless =
        event.counterparty.trim().isEmpty && event.amountCents == null;

    if (event.eventKind == WechatTransferEventKind.expired) {
      // 过期事件用「转账时间 + 24 小时」与观察时刻比对，窗口 30 秒；
      // 不依赖页面是否读到对方/金额。
      final candidates = transfers.values
          .where(
            (transfer) =>
                transfer.state == WechatTransferEventKind.initiated &&
                _expiryHit(transfer, event.recordedAt),
          )
          .toList();
      if (candidates.length == 1) {
        applyTerminal(candidates.single, event);
      } else if (candidates.isEmpty) {
        if (!consumedAsDuplicate(event)) addNotice(group);
      } else {
        addNotice(
          group,
          candidates: [for (final transfer in candidates) transfer.transferId],
        );
      }
      continue;
    }

    if (identityless) {
      final candidates = transfers.values
          .where(
            (transfer) =>
                transfer.state == WechatTransferEventKind.initiated &&
                !transfer.occurredAt.isAfter(event.recordedAt),
          )
          .toList();
      if (candidates.length == 1) {
        applyTerminal(candidates.single, event);
      } else if (candidates.isEmpty) {
        if (!consumedAsDuplicate(event)) addNotice(group);
      } else {
        addNotice(
          group,
          candidates: [for (final transfer in candidates) transfer.transferId],
        );
      }
      continue;
    }

    // 页面终态事件：先按转账时间到秒对齐，同一秒多笔再用金额筛一次。
    var candidates = transfers.values
        .where((transfer) => _sameSecond(transfer.occurredAt, event.occurredAt))
        .toList();
    if (candidates.length > 1 && event.amountCents != null) {
      final byAmount = candidates
          .where((transfer) => transfer.amountCents == event.amountCents)
          .toList();
      if (byAmount.isNotEmpty) candidates = byAmount;
    }

    if (candidates.isEmpty) {
      // 支付成功页没有转账时间，只能用观察时刻占位；对方收款页带来真实转账时间，
      // 两者对不上秒。占位时间与真实转账时间只差截图延迟（实测 13 秒），
      // 一分钟窗内只有一笔同额占位转账时认成同一笔，用真实时间覆盖占位。
      // 对方昵称常被 OCR 读歪（胡子怡/胡子恰），不作为硬条件。
      final placeholders = transfers.values
          .where(
            (transfer) =>
                transfer.timeIsPlaceholder &&
                transfer.state == WechatTransferEventKind.initiated &&
                (event.amountCents == null ||
                    transfer.amountCents == null ||
                    transfer.amountCents == event.amountCents) &&
                transfer.occurredAt.difference(event.occurredAt).abs() <=
                    wechatTransferResultWindow,
          )
          .toList();
      if (placeholders.length == 1) {
        final transfer = placeholders.single;
        transfer.occurredAt = event.occurredAt;
        transfer.timeInferred = false;
        candidates = [transfer];
      }
    }

    if (candidates.length != 1) {
      addNotice(
        group,
        candidates: [for (final transfer in candidates) transfer.transferId],
      );
      continue;
    }

    final transfer = candidates.single;
    if (transfer.state == WechatTransferEventKind.initiated) {
      applyTerminal(transfer, event);
      consumeOlderNotice(transfer, event);
    } else if (!isMatched(transfer, event.eventKind)) {
      addNotice(group);
    }
  }

  final transferViews =
      transfers.values.map((transfer) => transfer.toView()).toList()
        ..sort((left, right) {
          final byTime = right.occurredAt.compareTo(left.occurredAt);
          return byTime != 0
              ? byTime
              : left.transferId.compareTo(right.transferId);
        });
  int byActualTime(WechatTransferNotice left, WechatTransferNotice right) =>
      (right.receivedAt ?? right.occurredAt).compareTo(
        left.receivedAt ?? left.occurredAt,
      );
  received.sort(byActualTime);
  refunded.sort(byActualTime);

  return WechatTransferState(
    transfers: transferViews,
    received: List.unmodifiable(received),
    refunded: List.unmodifiable(refunded),
    refunds: List.unmodifiable(refunds),
    intents: List.unmodifiable(intents),
  );
}
