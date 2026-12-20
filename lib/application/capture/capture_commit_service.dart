import '../../core/money.dart';
import '../../domain/derive.dart' show txnIdOf;
import '../../domain/model/bill_password.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/bill_password_extract.dart';
import '../../domain/parser/csv_result.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/capture_trace.dart';
import '../../ports/diagnostics.dart';
import '../recognition/account_recognition_post_processor.dart';
import '../recognition/recognition_post_processor.dart';
import '../session/ledger_session.dart';
import '../usecases/bill_passwords.dart';
import 'capture_commit_gateway.dart';

/// 实时采集的唯一业务提交入口：负责去重、补全、证据写入和结果统计。
final class CaptureCommitService implements CaptureCommitGateway {
  CaptureCommitService({
    required this.session,
    required this.diagnostics,
    this.passwords,
    this.onNewPasswords,
    this.trace,
    this.postProcessors = const [AccountRecognitionPostProcessor()],
  });

  final LedgerSession session;
  final Diagnostics diagnostics;

  /// 关键识别节点同时写一份到 logcat；不传时只写诊断文件。
  final CaptureTrace? trace;

  /// 业务对象识别后处理器；组合根在账户模块关闭时显式传空列表。
  final List<RecognitionPostProcessor> postProcessors;

  /// 页面 / 通知里读到的解压码进这个密码本；不传时只采集流水。
  final BillPasswords? passwords;

  /// 新码入桶后触发；不需要回头试解时可以不传。
  final NewBillPasswords? onNewPasswords;

  @override
  Future<CaptureCommit> submit(CaptureSubmission submission) async {
    final perSource = <TxnSource, int>{};
    var manualReceived = 0;
    for (final capture in submission.captures) {
      perSource.update(capture.source, (value) => value + 1, ifAbsent: () => 1);
      if (capture.event.meta['manual'] == 'true') manualReceived++;
    }
    if (submission.captures.isEmpty) {
      return CaptureCommit(
        manualReceived: manualReceived,
        perSource: Map<TxnSource, int>.unmodifiable(perSource),
        storedBySource: const {},
        skippedBySource: const {},
      );
    }

    var skipped = 0;
    final skippedBySource = <TxnSource, int>{};
    final fresh = <RecognizedCapture>[];
    for (final item in submission.captures) {
      final event = item.event;
      final source = item.source;
      final rawId = _rawIdOf(event);
      if (session.evidence.raws.containsKey(rawId)) {
        skipped++;
        skippedBySource.update(source, (value) => value + 1, ifAbsent: () => 1);
        diagnostics.log(LogLevel.info, 'capture.event_skipped', {
          'eventId': event.id,
          'rawId': rawId,
          'reason': 'raw_exists',
        });
        continue;
      }

      await _rememberPasswords(event);
      // 手动识别（悬浮球 / 快捷指令）送来的是整页文字，只用来取码，
      // 不当成支付页解析，也不写进账本。
      if (event.meta['passwordPage'] == 'true') {
        diagnostics.log(LogLevel.debug, 'capture.password_page_skipped', {
          'eventId': event.id,
        });
        continue;
      }

      final base = item.result is CsvParseResult
          ? item.result as CsvParseResult
          : CsvParseResult(
              drafts: item.result.drafts,
              issues: item.result.issues,
              balanceCents: item.result.balanceCents,
              wechatTransfer: item.result.wechatTransfer,
              paymentMethod: item.result.paymentMethod,
              paymentOutcome: item.result.paymentOutcome,
            );
      final parsed = await runRecognitionPostProcessors(
        processors: postProcessors,
        context: RecognitionContext(
          event: event,
          parsed: base,
          accounts: session.view.accounts,
        ),
        diagnostics: diagnostics,
      );
      final paymentMethod = parsed.paymentMethod;
      if (paymentMethod != null) {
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
        final hint = event.meta['paymentMethodHint'];
        for (final draft in parsed.drafts) {
          if (draft.enrichmentOnly) continue;
          await _trace('capture.page_draft', {
            'eventId': event.id,
            'package': event.meta['package'],
            'activity': event.meta['activity'],
            'sourceHint': event.meta['sourceHint'],
            'activityHint': event.meta['activityHint'],
            'channel': draft.channel,
            'accountHint': draft.accountHint,
            'accountInferred': draft.accountInferred,
            'amountCents': draft.amountCents,
            'direction': draft.direction.name,
            'methodHint': hint,
          });
        }
      }

      if (parsed.issues.isNotEmpty) {
        // 页面被拒时把来源线索和判定原因一起记下，方便对照截图排查。
        diagnostics.log(LogLevel.info, 'capture.issue', {
          'eventId': event.id,
          'package': event.meta['package'],
          'sourceHint': event.meta['sourceHint'],
          'activityHint': event.meta['activityHint'],
          'issues': [
            for (final issue in parsed.issues)
              '${issue.field}: ${issue.message}',
          ],
        });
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
      fresh.add(
        RecognizedCapture(
          event: event,
          source: source,
          recognizerId: item.recognizerId,
          parserVersion: item.parserVersion,
          result: parsed,
        ),
      );
    }

    var stored = 0;
    var drafts = 0;
    var issues = 0;
    final newTxnIds = <String>[];
    final newReviewIds = <String>[];
    final mergedIntoExisting = <String>{};
    final storedBySource = <TxnSource, int>{};
    if (fresh.isNotEmpty) {
      final beforeIds = {for (final txn in session.view.txnsOf()) txn.id};
      await session.run((tx) async {
        for (final item in fresh) {
          final event = item.event;
          final parsed = item.result;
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
      final freshTxns =
          session.view
              .txnsOf()
              .where((txn) => !beforeIds.contains(txn.id))
              .toList()
            ..sort((a, b) {
              final byTime = b.occurredAt.compareTo(a.occurredAt);
              return byTime != 0 ? byTime : b.id.compareTo(a.id);
            });
      newTxnIds.addAll([for (final txn in freshTxns) txn.id]);
      newReviewIds.addAll([
        for (final txn in freshTxns)
          if (txn.needsReview && txn.isEffective) txn.id,
      ]);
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

      // 草稿没变成新流水、却被合并进本轮之前就存在的流水：账上已经记过
      // 同一笔（同一张页面反复截图、页面与账单各记一次）。结果里要点名
      // 并到了哪条，界面才不至于把「已记过」说成「截图未识别」。
      final afterIds = {for (final txn in session.view.txnsOf()) txn.id};
      final survivorOf = session.view.mergeSurvivorOf;
      String survivorOfId(String id) {
        var current = id;
        final seen = <String>{current};
        while (true) {
          final next = survivorOf[current];
          if (next == null || next == current || !seen.add(next)) break;
          current = next;
        }
        return current;
      }

      for (final item in fresh) {
        for (final draft in item.result.drafts) {
          if (draft.enrichmentOnly) continue;
          final draftId = txnIdOf(_rawIdOf(item.event), draft.rowIndex);
          if (afterIds.contains(draftId)) continue;
          final survivor = survivorOfId(draftId);
          if (survivor == draftId || !beforeIds.contains(survivor)) continue;
          if (mergedIntoExisting.add(survivor)) {
            diagnostics.log(LogLevel.info, 'capture.draft_merged', {
              'eventId': item.event.id,
              'draftTxnId': draftId,
              'mergedIntoTxnId': survivor,
            });
          }
        }
      }
    }

    final commit = CaptureCommit(
      received: submission.captures.length,
      stored: stored,
      skipped: skipped,
      drafts: drafts,
      issues: issues,
      newTxnIds: List.unmodifiable(newTxnIds),
      newReviewIds: List.unmodifiable(newReviewIds),
      mergedIntoExistingIds: List.unmodifiable(mergedIntoExisting),
      manualReceived: manualReceived,
      perSource: Map<TxnSource, int>.unmodifiable(perSource),
      storedBySource: Map<TxnSource, int>.unmodifiable(storedBySource),
      skippedBySource: Map<TxnSource, int>.unmodifiable(skippedBySource),
    );
    diagnostics.log(LogLevel.info, 'capture.applied', {
      'received': commit.received,
      'stored': commit.stored,
      'skipped': commit.skipped,
      'drafts': commit.drafts,
      'issues': commit.issues,
      'newTxns': commit.newTxns,
      'newTxnIds': commit.newTxnIds,
      'newReviewIds': commit.newReviewIds,
      'mergedIntoExisting': commit.mergedIntoExisting,
      'mergedIntoExistingIds': commit.mergedIntoExistingIds,
      'manualReceived': commit.manualReceived,
    });
    return commit;
  }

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

  String _rawIdOf(CapturedEvent event) => 'raw:${event.id}';

  Future<void> _trace(String event, Map<String, Object?> fields) async {
    diagnostics.log(LogLevel.info, event, fields);
    try {
      await trace?.log(event, fields);
    } catch (_) {}
  }
}
