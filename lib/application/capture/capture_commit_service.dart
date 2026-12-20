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
import '../usecases/ui_prefs.dart';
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
    this.uiPrefs,
  });

  final LedgerSession session;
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

    final deletedTxnsByCaptureHash = _deletedTxnsByCaptureHash();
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
          session.view.txnsOf().where((txn) => !beforeIds.contains(txn.id)).toList()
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
    }

    final commit = CaptureCommit(
      received: submission.captures.length,
      stored: stored,
      skipped: skipped,
      drafts: drafts,
      issues: issues,
      newTxnIds: List.unmodifiable(newTxnIds),
      newReviewIds: List.unmodifiable(newReviewIds),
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
}
