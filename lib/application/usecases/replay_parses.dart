import '../../domain/derive.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/parser/csv_result.dart';
import '../../ports/billing_watcher.dart';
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
  const ReplayParsedUseCase({required this.session, required this.parsers});

  final LedgerSession session;
  final Map<TxnSource, ReplaySpec> parsers;

  Future<int> call() async {
    final stale = <({RawCaptured raw, ReplaySpec spec})>[];
    for (final raw in session.evidence.raws.values) {
      // 微信转账 raw 由状态机与显式重放用例负责；页面重放会把它写成
      // 0 drafts，覆盖旧 JSON 转出 draft，让历史支出凭空消失。
      if (_wechatTransferRaw(raw)) continue;
      final spec = parsers[sourceOf(raw.source)];
      if (spec == null) continue;
      final parsed = session.evidence.parsedByRaw[raw.id];
      if (parsed != null && parsed.parserVersion >= spec.version) continue;
      stale.add((raw: raw, spec: spec));
    }
    if (stale.isEmpty) return 0;
    stale.sort((a, b) => a.raw.id.compareTo(b.raw.id));

    await session.run((tx) async {
      for (final item in stale) {
        final raw = item.raw;
        final result = _parse(item.spec, raw);
        tx.append(
          (id, now) => Parsed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            rawId: raw.id,
            parserVersion: item.spec.version,
            drafts: result.drafts,
            issues: result.issues,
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

  CsvParseResult _parse(ReplaySpec spec, RawCaptured raw) {
    try {
      return spec.parse(
        CapturedEvent(
          id: raw.id,
          kind: raw.source,
          payload: raw.payload,
          occurredAt: raw.occurredAt ?? raw.recordedAt,
          meta: raw.meta,
        ),
      );
    } catch (error) {
      return CsvParseResult(
        issues: [
          ParseIssue(rowIndex: 0, field: '重放', message: '重新解析失败：$error'),
        ],
      );
    }
  }
}
