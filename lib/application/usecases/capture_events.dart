import '../../domain/model/bill_password.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/payment_method.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/payment_method_recognizers.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/capture_trace.dart';
import '../../ports/diagnostics.dart';
import '../capture/capture_commit_gateway.dart';
import '../recognition/capture_recognizer.dart';
import '../capture/capture_commit_service.dart';
import '../capture/watcher_registry.dart';
import '../recognition/account_recognition_post_processor.dart';
import '../recognition/recognition_post_processor.dart';
import '../recognition/recognition_registry.dart';
import '../capture/watcher_parsers.dart';
import '../session/ledger_session.dart';
import 'bill_passwords.dart';
import 'ui_prefs.dart';

final class CaptureEventsUseCase {
  CaptureEventsUseCase({
    required this.session,
    required this.registry,
    required this.diagnostics,
    RecognitionRegistry? recognizers,
    CaptureCommitGateway? commitGateway,
    this.passwords,
    this.onNewPasswords,
    this.postProcessors = const [AccountRecognitionPostProcessor()],
    this.uiPrefs,
    this.trace,
  }) : recognizers =
           recognizers ??
           RecognitionRegistry(
             registry.all
                 .map(
                   (watcher) => LegacyCaptureRecognizer(
                     id: watcher.source.name,
                     version: () => watcher.parserVersion,
                     kinds: _watcherKinds(watcher.source),
                     parse: watcher.parser,
                   ),
                 )
                 .toList(),
           ),
       commitGateway =
           commitGateway ??
           CaptureCommitService(
             session: session,
             diagnostics: diagnostics,
             passwords: passwords,
             onNewPasswords: onNewPasswords,
             trace: trace,
             postProcessors: postProcessors,
             uiPrefs: uiPrefs,
           );

  final LedgerSession session;
  final WatcherRegistry registry;
  final Diagnostics diagnostics;
  final RecognitionRegistry recognizers;
  final CaptureCommitGateway commitGateway;

  /// 页面 / 通知里读到的解压码进这个密码本；不传时只采集流水。
  final BillPasswords? passwords;

  /// 新码入桶后触发；不需要回头试解时可以不传。
  final NewBillPasswords? onNewPasswords;

  /// 业务对象识别后处理器；组合根在账户模块关闭时显式传空列表。
  final List<RecognitionPostProcessor> postProcessors;

  /// 用户对删除截图后续识别的偏好；未注入时保持旧行为。
  final UiPrefsUseCase? uiPrefs;

  /// 关键识别节点同时写一份到 logcat；不传时只写诊断文件。
  final CaptureTrace? trace;

  /// 付款方式只在一次支付尝试内有效；超过这个窗口就不再补账户。
  static const _paymentMethodHintWindow = Duration(minutes: 30);

  static Set<CaptureKind> _watcherKinds(TxnSource source) => switch (source) {
    TxnSource.notify => const {
      CaptureKind.wechatNotify,
      CaptureKind.alipayNotify,
    },
    TxnSource.sms => const {CaptureKind.bankSms},
    TxnSource.page => const {
      CaptureKind.wechatPage,
      CaptureKind.alipayPage,
      CaptureKind.page,
      CaptureKind.paymentMethod,
    },
    _ => const {},
  };

  Future<CaptureCommit> call() async {
    final batches = await registry.drainAll();
    final perSource = <TxnSource, int>{
      for (final watcher in registry.all) watcher.source: 0,
    };
    for (final batch in batches) {
      perSource[batch.watcher.source] =
          (perSource[batch.watcher.source] ?? 0) + batch.events.length;
    }
    if (batches.isEmpty) {
      return CaptureCommit(
        perSource: Map<TxnSource, int>.unmodifiable(perSource),
      );
    }

    final received = batches.fold(0, (sum, batch) => sum + batch.events.length);
    diagnostics.log(LogLevel.info, 'capture.drained', {
      'count': received,
      'sources': [for (final batch in batches) batch.watcher.source.name],
    });

    final paymentMethods = _activePaymentMethods();
    final captures = <RecognizedCapture>[];
    for (final batch in batches) {
      final source = batch.watcher.source;
      for (final event in batch.events) {
        final hinted = _eventWithPaymentMethodHint(event, paymentMethods);
        RecognizedEvent recognized;
        try {
          recognized = await recognizers.recognize(
            RecognitionRequest(event: hinted),
          );
        } catch (error, stack) {
          diagnostics.log(LogLevel.error, 'capture.watcher_failed', {
            'source': source.name,
            'phase': 'recognize',
            'id': event.id,
            'payload': event.payload,
            'error': '$error',
            'stack': '$stack',
          });
          recognized = RecognizedEvent(
            recognizerId: 'failed',
            parserVersion: batch.watcher.parserVersion,
            result: CsvParseResult(
              issues: [
                ParseIssue(rowIndex: 0, field: '采集', message: '解析异常：$error'),
              ],
            ),
          );
        }
        final paymentMethod = recognized.result.paymentMethod;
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
        final paymentOutcome = recognized.result.paymentOutcome;
        if (paymentOutcome != null) {
          paymentMethods.remove(paymentOutcome.platform);
          await _trace('capture.payment_outcome', {
            'platform': paymentOutcome.platform.name,
            'outcome': paymentOutcome.outcome.name,
            'eventId': event.id,
          });
        }
        captures.add(
          RecognizedCapture(
            event: hinted,
            source: source,
            recognizerId: recognized.recognizerId,
            parserVersion: recognized.parserVersion,
            result: recognized.result,
          ),
        );
      }
    }

    final commit = await commitGateway.submit(CaptureSubmission(captures));
    for (final watcher in registry.all) {
      final source = watcher.source;
      diagnostics.log(LogLevel.info, 'capture.watcher_drained', {
        'source': source.name,
        'received': perSource[source] ?? 0,
        'stored': commit.storedBySource[source] ?? 0,
        'skipped': commit.skippedBySource[source] ?? 0,
      });
    }
    await registry.ackAll(batches);
    return CaptureCommit(
      received: commit.received,
      stored: commit.stored,
      skipped: commit.skipped,
      drafts: commit.drafts,
      issues: commit.issues,
      newTxnIds: commit.newTxnIds,
      perSource: Map<TxnSource, int>.unmodifiable(perSource),
      storedBySource: commit.storedBySource,
      skippedBySource: commit.skippedBySource,
    );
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

  Future<void> _trace(String event, Map<String, Object?> fields) async {
    diagnostics.log(LogLevel.info, event, fields);
    try {
      await trace?.log(event, fields);
    } catch (_) {}
  }
}
