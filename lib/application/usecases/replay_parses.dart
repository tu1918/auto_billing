import '../../domain/derive.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../ports/billing_watcher.dart';
import '../capture/watcher_parsers.dart';
import '../recognition/capture_recognizer.dart';
import '../recognition/recognition_registry.dart';
import '../session/ledger_session.dart';

/// 一个来源当前的解析器与版本号。
final class ReplaySpec {
  const ReplaySpec({required this.version, required this.parse});

  final int version;
  final CsvParseResult Function(CapturedEvent event) parse;
}

/// 解析器升级后，把旧版本解析过的采集事件按当前规则重新解析一遍。
///
/// 结果以新的 `Parsed` 写回证据层；`Evidence.apply` 只保留 parserVersion
/// 最高的那一份，所以旧流水会被替换而不是叠加。没有版本变化时不写任何 op。
final class ReplayParsedUseCase {
  ReplayParsedUseCase({
    required this.session,
    required Map<TxnSource, ReplaySpec> parsers,
  }) : _registry = RecognitionRegistry([
         for (final MapEntry(key: source, value: spec) in parsers.entries)
           LegacyCaptureRecognizer(
             id: source.name,
             version: () => spec.version,
             kinds: _kindsOf(source),
             parse: spec.parse,
           ),
       ]);

  final LedgerSession session;
  final RecognitionRegistry _registry;

  Future<int> call() async {
    final touched = _touchedTxnIds(session.evidence.decisions);
    final stale = <({RawCaptured raw, RecognizedEvent recognized})>[];
    for (final raw in session.evidence.raws.values) {
      // 到期清理后原文已不在本机，重放只会把解析结果覆盖成空。
      if (raw.purged) continue;
      final recognized = await _registry.recognize(
        RecognitionRequest(
          event: CapturedEvent(
            id: raw.id,
            kind: raw.source,
            payload: raw.payload,
            occurredAt: raw.occurredAt ?? raw.recordedAt,
            meta: raw.meta,
          ),
        ),
      );
      if (recognized.recognizerId == 'unavailable') continue;
      final parsed = session.evidence.parsedByRaw[raw.id];
      if (parsed != null && parsed.parserVersion >= recognized.parserVersion) {
        continue;
      }
      if (_wechatTransferRaw(raw)) {
        // 出账页由状态机负责，页面重放只会得到 0 drafts，覆盖旧 JSON 转出
        // draft 会让历史支出凭空消失；收款页能直接产出收入草稿，这类必须
        // 重放，否则修复前的转账时间会一直冻在账本里。
        //
        // 只补「用采集时刻占位」且用户没动过的页面：已经读到显式时间的
        // 页面重放会改变分组，让旧的删除 / 合并决定落到别的流水上。
        if (_hasExplicitTime(parsed) || _isTouched(touched, raw, parsed)) {
          continue;
        }
        if (recognized.result.drafts.isEmpty) continue;
        stale.add((raw: raw, recognized: recognized));
      } else {
        stale.add((raw: raw, recognized: recognized));
      }
    }
    if (stale.isEmpty) return 0;
    stale.sort((a, b) => a.raw.id.compareTo(b.raw.id));

    await session.run((tx) async {
      for (final item in stale) {
        tx.append(
          (id, now) => Parsed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            rawId: item.raw.id,
            parserVersion: item.recognized.parserVersion,
            drafts: item.recognized.result.drafts,
            issues: item.recognized.result.issues,
          ),
        );
      }
    });

    return stale.length;
  }

  bool _wechatTransferRaw(RawCaptured raw) =>
      raw.source == CaptureKind.wechatPage &&
      raw.meta['package'] == 'com.tencent.mm' &&
      (raw.meta['activity'] ?? '').contains('.remittance.');

  bool _hasExplicitTime(Parsed? parsed) =>
      parsed != null && parsed.drafts.any((draft) => draft.timeExplicit);

  bool _isTouched(Set<String> touched, RawCaptured raw, Parsed? parsed) {
    if (parsed == null) return false;
    return parsed.drafts.any(
      (draft) => touched.contains(txnIdOf(raw.id, draft.rowIndex)),
    );
  }

  /// 用户动过的流水（删除、改字段、合并、标记、关联路径）不能靠重放改变
  /// 分组，否则原来的决定会落到别的流水上。
  Set<String> _touchedTxnIds(List<Op> decisions) {
    final ids = <String>{};
    for (final decision in decisions) {
      switch (decision) {
        case TxnDeleted(:final txnId) ||
            FieldLocked(:final txnId) ||
            TxnTransferMarked(:final txnId):
          ids.add(txnId);
        case TxnMergeConfirmed(:final txnIds) ||
            TxnMergeRejected(:final txnIds) ||
            PathRejected(:final txnIds):
          ids.addAll(txnIds);
        case PathLinked(
          :final orderTxnId,
          :final paymentTxnId,
          :final legTxnId,
        ):
          for (final id in [orderTxnId, paymentTxnId, legTxnId]) {
            if (id != null) ids.add(id);
          }
        default:
          break;
      }
    }
    return ids;
  }

  static Set<CaptureKind> _kindsOf(TxnSource source) => switch (source) {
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
}
