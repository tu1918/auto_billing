import '../../core/money.dart';
import '../../domain/derive.dart' show txnIdOf;
import '../../domain/model/bill_password.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/payment_method.dart';
import '../../domain/parser/bill_password_extract.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/payment_method_recognizers.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/capture_trace.dart';
import '../../ports/diagnostics.dart';
import '../capture/watcher_registry.dart';
import '../recognition/account_recognition_post_processor.dart';
import '../recognition/recognition_post_processor.dart';
import '../session/ledger_session.dart';
import 'bill_passwords.dart';
import 'ui_prefs.dart';

final class CaptureReport {
  const CaptureReport({
    this.received = 0,
    this.stored = 0,
    this.skipped = 0,
    this.drafts = 0,
    this.issues = 0,
    this.newTxns = 0,
    this.newTxnIds = const [],
    this.perSource = const {},
  });

  /// 本次 drain 拿到的事件数。
  final int received;

  /// 新写入账本的原始事件数。
  final int stored;

  /// 已经入过账、被幂等跳过的数量。
  final int skipped;

  /// 解析出的候选流水数。
  final int drafts;

  /// 解析问题数。
  final int issues;

  /// 本轮确实新增的流水条数；合并进已有流水的不算。
  final int newTxns;

  /// 本轮新增流水的 id，按时间从新到旧。通知点开时用第一条。
  final List<String> newTxnIds;

  /// 每个来源本轮 drain 到的事件数。没有事件的来源也在，值为 0，
  /// 这样界面上能区分「这个来源没跑」和「跑了但没有事件」。
  final Map<TxnSource, int> perSource;
}

/// 一条已解析、还没写进账本的采集事件。
typedef _FreshCapture = ({
  TxnSource source,
  CapturedEvent event,
  CsvParseResult parsed,
  int parserVersion,
});

/// 把各来源的采集队列写进账本。每个事件都保留原文，
/// 解析失败也不丢，问题以 ParseIssue 的形式挂在同一条 raw 上。
/// 采到新解压码后的回调；由组合根决定怎么拿新码回头试解压缩包。
typedef NewBillPasswords = Future<void> Function(
  BillPasswordPlatform platform,
  List<String> codes,
);

final class CaptureEventsUseCase {
  const CaptureEventsUseCase({
    required this.session,
    required this.registry,
    required this.diagnostics,
    this.passwords,
    this.onNewPasswords,
    this.trace,
    this.postProcessors = const [AccountRecognitionPostProcessor()],
    this.uiPrefs,
  });

  final LedgerSession session;
  final WatcherRegistry registry;
  final Diagnostics diagnostics;

  /// 关键识别节点同时写一份到 logcat；不传时只写诊断文件。
  final CaptureTrace? trace;

  /// 业务对象识别后处理器；组合根在账户模块关闭时显式传空列表。
  final List<RecognitionPostProcessor> postProcessors;

  /// 用户对删除截图后续识别的偏好；未注入时保持旧行为。
  final UiPrefsUseCase? uiPrefs;

  /// 页面 / 通知里读到的解压码进这个密码本；不传时只采集流水。
  final BillPasswords? passwords;

  /// 新码入桶后触发；不需要回头试解时可以不传。
  final NewBillPasswords? onNewPasswords;

  /// 平台的码只在自己平台里试：页面看包名，通知看来源。
  BillPasswordPlatform? _platformOf(CapturedEvent event) =>
      switch (event.kind) {
        CaptureKind.alipayPage ||
        CaptureKind.alipayNotify => BillPasswordPlatform.alipay,
        CaptureKind.wechatPage ||
        CaptureKind.wechatNotify => BillPasswordPlatform.wechat,
        CaptureKind.page => switch (event.meta['package']) {
          'com.eg.android.AlipayGphone' => BillPasswordPlatform.alipay,
          'com.tencent.mm' => BillPasswordPlatform.wechat,
          _ => null,
        },
        _ => null,
      };

  Future<void> _rememberPasswords(CapturedEvent event) async {
    final book = passwords;
    if (book == null) return;
    final platform = _platformOf(event);
    if (platform == null) return;
    final lines = event.payload.split('\n');
    final codes = extractBillPasswords(lines);
    if (codes.isEmpty) return;
    final known = book.book.codesFor(platform).toSet();
    try {
      await book.remember(
        platform,
        codes,
        at: event.occurredAt,
        // 页面上写了申请时间就用它，界面显示比「读到的时间」更贴近事实。
        requestedAt: extractRequestedAt(lines),
      );
      // 只记数量，不把码本身写进日志。
      diagnostics.log(LogLevel.info, 'capture.bill_password', {
        'platform': platform.name,
        'count': codes.length,
      });
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.bill_password_failed', {
        'platform': platform.name,
        'error': '$error',
        'stack': '$stack',
      });
      return;
    }

    final fresh = [
      for (final code in codes)
        if (!known.contains(code)) code,
    ];
    if (fresh.isEmpty) return;
    try {
      await onNewPasswords?.call(platform, fresh);
    } catch (error, stack) {
      // 自动解压失败不能影响已经记下的码。
      diagnostics.log(LogLevel.error, 'capture.bill_password_unpack_failed', {
        'platform': platform.name,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }

  Future<CaptureReport> call() async {
    final batches = await registry.drainAll();
    final perSource = <TxnSource, int>{
      for (final watcher in registry.all) watcher.source: 0,
    };
    for (final batch in batches) {
      final source = batch.watcher.source;
      perSource[source] = (perSource[source] ?? 0) + batch.events.length;
    }
    if (batches.isEmpty) {
      return CaptureReport(
        perSource: Map<TxnSource, int>.unmodifiable(perSource),
      );
    }

    final received = batches.fold(0, (sum, batch) => sum + batch.events.length);
    diagnostics.log(LogLevel.info, 'capture.drained', {
      'count': received,
      'sources': [for (final batch in batches) batch.watcher.source.name],
    });

    final fresh = <_FreshCapture>[];
    final paymentMethods = _activePaymentMethods();
    final deletedTxnsByCaptureHash = _deletedTxnsByCaptureHash();
    var skipped = 0;
    final skippedBySource = <TxnSource, int>{};
    for (final batch in batches) {
      final source = batch.watcher.source;
      for (final event in batch.events) {
        final rawId = _rawIdOf(event);
        if (session.evidence.raws.containsKey(rawId)) {
          skipped++;
          skippedBySource.update(
            source,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          diagnostics.log(LogLevel.info, 'capture.event_skipped', {
            'eventId': event.id,
            'rawId': rawId,
            'reason': 'raw_exists',
          });
          continue;
        }

        final imageHash = event.meta['imageSha256']?.trim() ?? '';
        final deletedTxnIds = deletedTxnsByCaptureHash[imageHash];
        if (uiPrefs != null &&
            imageHash.isNotEmpty &&
            deletedTxnIds?.isNotEmpty == true) {
          if (uiPrefs!.ignoreDeletedCaptures) {
            skipped++;
            skippedBySource.update(
              source,
              (value) => value + 1,
              ifAbsent: () => 1,
            );
            diagnostics.log(LogLevel.info, 'capture.event_skipped', {
              'eventId': event.id,
              'rawId': rawId,
              'reason': 'deleted_capture',
              'imageSha256': imageHash,
            });
            continue;
          }
          await _restoreDeletedCaptureTxn(deletedTxnIds!);
          deletedTxnsByCaptureHash.remove(imageHash);
        }

        // 页面/通知里如果带了解压码，先记进对应平台的桶；不影响下面的流水解析。
        await _rememberPasswords(event);
        // 手动识别（悬浮球 / 快捷指令）送来的是整页文字，只用来取码，
        // 不当成支付页解析，也不写进账本。
        if (event.meta['passwordPage'] == 'true') {
          diagnostics.log(LogLevel.debug, 'capture.password_page_skipped', {
            'eventId': event.id,
          });
          continue;
        }

        final hinted = _eventWithPaymentMethodHint(event, paymentMethods);
        CsvParseResult parsed;
        try {
          parsed = batch.watcher.parser(hinted);
        } catch (error, stack) {
          diagnostics.log(LogLevel.error, 'capture.watcher_failed', {
            'source': source.name,
            'phase': 'parse',
            'id': event.id,
            'payload': event.payload,
            'error': '$error',
            'stack': '$stack',
          });
          parsed = CsvParseResult(
            issues: [
              ParseIssue(rowIndex: 0, field: '采集', message: '解析异常：$error'),
            ],
          );
        }
        parsed = await runRecognitionPostProcessors(
          processors: postProcessors,
          context: RecognitionContext(
            event: event,
            parsed: parsed,
            accounts: session.view.accounts,
          ),
          diagnostics: diagnostics,
        );
        final paymentMethod = parsed.paymentMethod;
        if (paymentMethod != null) {
          paymentMethods[paymentMethod.platform] = paymentMethod;
          await _trace('capture.payment_method_observed', {
            'platform': paymentMethod.platform.name,
            'method': paymentMethod.method,
            'eventId': event.id,
            'package': event.meta['package'],
            'activity': event.meta['activity'],
          });
        }
        final paymentOutcome = parsed.paymentOutcome;
        if (paymentOutcome != null) {
          paymentMethods.remove(paymentOutcome.platform);
          await _trace('capture.payment_outcome', {
            'platform': paymentOutcome.platform.name,
            'outcome': paymentOutcome.outcome.name,
            'eventId': event.id,
          });
        }
        if (source == TxnSource.page &&
            (event.kind == CaptureKind.wechatPage ||
                event.kind == CaptureKind.alipayPage ||
                event.kind == CaptureKind.page)) {
          final hint = hinted.meta['paymentMethodHint'];
          for (final draft in parsed.drafts) {
            if (draft.enrichmentOnly) continue;
            await _trace('capture.page_draft', {
              'eventId': event.id,
              'package': event.meta['package'],
              'activity': event.meta['activity'],
              'accountHint': draft.accountHint,
              'accountInferred': draft.accountInferred,
              'amountCents': draft.amountCents,
              'direction': draft.direction.name,
              'methodHint': hint,
            });
          }
        }

        diagnostics.log(LogLevel.info, 'capture.event', {
          'id': event.id,
          'source': event.kind.name,
          'occurredAt': event.occurredAt.toIso8601String(),
          'payload': event.payload,
          'drafts': parsed.drafts.length,
          'issues': parsed.issues.length,
          'balanceCents': parsed.balanceCents,
          'wechatTransfer': parsed.wechatTransfer?.kind.name,
          'meta': {
            for (final entry in event.meta.entries)
              if (entry.key != 'hidden') entry.key: entry.value,
          },
        });
        fresh.add((
          source: source,
          event: event,
          parsed: parsed,
          parserVersion: batch.watcher.parserVersion,
        ));
      }
    }

    var stored = 0;
    var drafts = 0;
    var issues = 0;
    var newTxns = 0;
    var newTxnIds = const <String>[];
    final storedBySource = <TxnSource, int>{};
    if (fresh.isNotEmpty) {
      final beforeIds = {for (final txn in session.view.txns) txn.id};
      await session.run((tx) async {
        for (final item in fresh) {
          final event = item.event;
          final parsed = item.parsed;
          final meta = <String, String>{
            ...event.meta,
            'capturedAt': event.occurredAt.toIso8601String(),
            if (parsed.balanceCents != null)
              'balance': Money(parsed.balanceCents!).toString(),
          };
          tx.append(
            (_, now) => RawCaptured(
              id: _rawIdOf(event),
              deviceId: tx.deviceId,
              recordedAt: now,
              source: event.kind,
              payload: event.payload,
              occurredAt: event.occurredAt,
              meta: meta,
            ),
          );
          tx.append(
            (id, now) => Parsed(
              id: id,
              deviceId: tx.deviceId,
              recordedAt: now,
              rawId: _rawIdOf(event),
              parserVersion: item.parserVersion,
              drafts: parsed.drafts,
              issues: parsed.issues,
              paymentMethod: parsed.paymentMethod,
              paymentOutcome: parsed.paymentOutcome,
            ),
          );
          final observation = parsed.wechatTransfer;
          if (observation != null) {
            tx.append(
              (id, now) => WechatTransferEvent(
                id: id,
                deviceId: tx.deviceId,
                recordedAt: now,
                eventKind: observation.kind,
                direction: observation.direction,
                amountCents: observation.amountCents,
                counterparty: observation.counterparty,
                occurredAt: observation.occurredAt,
                accountHint: observation.accountHint,
                accountInferred: observation.accountInferred,
                timeInferred: observation.timeInferred,
                receivedAt: observation.receivedAt,
                sourceRawId: _rawIdOf(event),
                parserVersion: item.parserVersion,
              ),
            );
          }
          stored++;
          storedBySource.update(
            item.source,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          drafts += parsed.drafts.length;
          issues += parsed.issues.length;
        }
      });
      newTxns = session.view.txns
          .where((txn) => !beforeIds.contains(txn.id))
          .length;
      final freshTxns =
          session.view.txns.where((txn) => !beforeIds.contains(txn.id)).toList()
            ..sort((a, b) {
              final byTime = b.occurredAt.compareTo(a.occurredAt);
              return byTime != 0 ? byTime : b.id.compareTo(a.id);
            });
      newTxnIds = [for (final txn in freshTxns) txn.id];
      for (final txn in freshTxns) {
        diagnostics.log(LogLevel.info, 'capture.txn_created', {
          'txnId': txn.id,
          'rawId': txn.rawId,
          'occurredAt': txn.occurredAt.toIso8601String(),
          'amountCents': txn.amountCents,
          'direction': txn.direction.name,
          'counterparty': txn.counterparty,
          'description': txn.description,
          'status': txn.status.name,
        });
      }
    }

    for (final watcher in registry.all) {
      final source = watcher.source;
      diagnostics.log(LogLevel.info, 'capture.watcher_drained', {
        'source': source.name,
        'received': perSource[source] ?? 0,
        'stored': storedBySource[source] ?? 0,
        'skipped': skippedBySource[source] ?? 0,
      });
    }

    await registry.ackAll(batches);

    final report = CaptureReport(
      received: received,
      stored: stored,
      skipped: skipped,
      drafts: drafts,
      issues: issues,
      newTxns: newTxns,
      newTxnIds: newTxnIds,
      perSource: Map<TxnSource, int>.unmodifiable(perSource),
    );
    diagnostics.log(LogLevel.info, 'capture.applied', {
      'received': report.received,
      'stored': report.stored,
      'skipped': report.skipped,
      'drafts': report.drafts,
      'issues': report.issues,
      'newTxns': report.newTxns,
      'newTxnIds': report.newTxnIds,
    });
    return report;
  }

  String _rawIdOf(CapturedEvent event) => 'raw:${event.id}';

  Map<String, Set<String>> _deletedTxnsByCaptureHash() {
    final deleted = <String>{};
    for (final decision in session.evidence.decisions) {
      switch (decision) {
        case TxnDeleted():
          deleted.add(decision.txnId);
        case TxnRestored():
          deleted.remove(decision.txnId);
        default:
          break;
      }
    }
    final byHash = <String, Set<String>>{};
    for (final raw in session.evidence.raws.values) {
      final imageHash = raw.meta['imageSha256']?.trim() ?? '';
      if (imageHash.isEmpty) continue;
      final parsed = session.evidence.parsedByRaw[raw.id];
      if (parsed == null) continue;
      for (final draft in parsed.drafts) {
        final txnId = txnIdOf(raw.id, draft.rowIndex);
        if (deleted.contains(txnId)) {
          byHash.putIfAbsent(imageHash, () => {}).add(txnId);
        }
      }
    }
    return byHash;
  }

  Future<void> _restoreDeletedCaptureTxn(Set<String> txnIds) async {
    await session.run((tx) async {
      for (final txnId in txnIds) {
        tx.append(
          (id, now) => TxnRestored(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            txnId: txnId,
          ),
        );
      }
    });
    diagnostics.log(LogLevel.info, 'capture.deleted_capture_restored', {
      'count': txnIds.length,
    });
  }

  Future<void> _trace(String event, Map<String, Object?> fields) async {
    diagnostics.log(LogLevel.info, event, fields);
    try {
      await trace?.log(event, fields);
    } catch (_) {}
  }

  /// 收银台上「当前识别的账户」：按事件发生顺序重放付款方式观察，
  /// 取消清空、成功消费掉，避免把上一次的选择套到下一笔支付。
  Map<PaymentMethodPlatform, PaymentMethodObservation> _activePaymentMethods() {
    final active = <PaymentMethodPlatform, PaymentMethodObservation>{};
    final entries = session.evidence.parsedByRaw.values.toList()
      ..sort((a, b) {
        final aAt = session.evidence.raws[a.rawId]?.occurredAt ?? a.recordedAt;
        final bAt = session.evidence.raws[b.rawId]?.occurredAt ?? b.recordedAt;
        final byTime = aAt.compareTo(bAt);
        if (byTime != 0) return byTime;
        final byRecorded = a.recordedAt.compareTo(b.recordedAt);
        return byRecorded != 0 ? byRecorded : a.id.compareTo(b.id);
      });
    for (final parsed in entries) {
      final observation = parsed.paymentMethod;
      if (observation != null) active[observation.platform] = observation;
      final outcome = parsed.paymentOutcome;
      if (outcome != null) active.remove(outcome.platform);
    }
    return active;
  }

  /// 付款方式只在一次支付尝试内有效；超过这个窗口就不再补账户。
  static const _paymentMethodHintWindow = Duration(minutes: 30);

  CapturedEvent _eventWithPaymentMethodHint(
    CapturedEvent event,
    Map<PaymentMethodPlatform, PaymentMethodObservation> latest,
  ) {
    if (event.kind != CaptureKind.wechatPage &&
        event.kind != CaptureKind.alipayPage &&
        event.kind != CaptureKind.page) {
      return event;
    }
    final packageName = event.meta['package'] ?? '';
    final activity = event.meta['activity'] ?? '';
    for (final recognizer in defaultPaymentMethodRecognizers) {
      if (!recognizer.matches(packageName, activity)) continue;
      final observation = latest[recognizer.platform];
      if (observation == null) return event;
      if (observation.occurredAt.isAfter(event.occurredAt)) return event;
      if (event.occurredAt.difference(observation.occurredAt) >
          _paymentMethodHintWindow) {
        return event;
      }
      return CapturedEvent(
        id: event.id,
        kind: event.kind,
        payload: event.payload,
        occurredAt: event.occurredAt,
        meta: {
          ...event.meta,
          'paymentMethodHint': observation.method,
          'paymentMethodPlatform': observation.platform.name,
        },
      );
    }
    return event;
  }
}
