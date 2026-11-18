import '../../domain/accounts.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';

enum ImportMatchKind {
  /// 同额同向且候选唯一，可以直接绑定到已有流水。
  autoBound,

  /// 有同额同向候选，但无法唯一确定；留给人工对账。
  pending,

  /// 没有任何同额同向候选，判为明确新增。
  fresh,
}

final class ImportDraftMatch {
  const ImportDraftMatch(
    this.kind, {
    this.keep,
    this.calibrateTime = false,
  });

  final ImportMatchKind kind;

  /// [ImportMatchKind.autoBound] 时保留的已有流水。
  final Txn? keep;

  /// 绑定跨越了紧窗，需要用账单时间校准已有流水的时间。
  final bool calibrateTime;

  static const fresh = ImportDraftMatch(ImportMatchKind.fresh);
  static const pending = ImportDraftMatch(ImportMatchKind.pending);
}

/// 账单来源的流水不参与自动绑定：两张账单用不同单号记录同一次付款时，
/// 交给人工判断层级关系，避免自动吞掉另一张账单的独立证据。
const _billSources = {
  TxnSource.csv,
  TxnSource.pouch,
  TxnSource.marketplace,
};

const _pageTightWindow = Duration(seconds: 60);
const _manualTightWindow = Duration(hours: 24);
const _wideWindow = Duration(days: 7);

ImportDraftMatch matchImportDraft({
  required TxnDraft draft,
  required List<Txn> txns,
  required String rawId,
  required Duration mergeWindow,
}) {
  final sameMoney = [
    for (final txn in txns)
      if (txn.rawId != rawId &&
          txn.amountCents == draft.amountCents &&
          txn.direction == draft.direction)
        txn,
  ];
  if (sameMoney.isEmpty) return ImportDraftMatch.fresh;

  final compatible = [
    for (final txn in sameMoney)
      if (_compatible(draft, txn)) txn,
  ];
  final bindable = [
    for (final txn in compatible)
      if (!_isBillOnly(txn)) txn,
  ];

  // 候选必须唯一：既没有别的同额流水，也没有别的可绑定流水。
  if (sameMoney.length == 1 && bindable.length == 1) {
    final candidate = bindable.single;
    final delta = draft.occurredAt.difference(candidate.occurredAt).abs();
    if (delta <= _tightWindow(candidate, mergeWindow)) {
      return ImportDraftMatch(
        ImportMatchKind.autoBound,
        keep: candidate,
      );
    }
    if (_accountTrusted(draft, candidate) && delta <= _wideWindow) {
      return ImportDraftMatch(
        ImportMatchKind.autoBound,
        keep: candidate,
        calibrateTime: true,
      );
    }
  }
  return ImportDraftMatch.pending;
}

bool _isBillOnly(Txn txn) =>
    txn.sources.isNotEmpty && txn.sources.every(_billSources.contains);

bool _compatible(TxnDraft draft, Txn txn) {
  if (!draft.accountInferred &&
      !txn.accountInferred &&
      canonicalAccountHint(draft.accountHint) !=
          canonicalAccountHint(_txnAccountHint(txn))) {
    return false;
  }
  final draftChannel = draft.channel?.trim() ?? '';
  final txnChannel = txn.channel?.trim() ?? '';
  if (draftChannel.isNotEmpty &&
      txnChannel.isNotEmpty &&
      draftChannel != txnChannel) {
    return false;
  }
  return true;
}

bool _accountTrusted(TxnDraft draft, Txn txn) =>
    !draft.accountInferred && (!txn.accountInferred || txn.accountLocked);

Duration _tightWindow(Txn txn, Duration mergeWindow) {
  if (txn.sources.contains(TxnSource.manual)) return _manualTightWindow;
  if (txn.sources.contains(TxnSource.page) &&
      !txn.sources.contains(TxnSource.notify) &&
      !txn.sources.contains(TxnSource.sms)) {
    return _pageTightWindow;
  }
  return mergeWindow;
}

String _txnAccountHint(Txn txn) => txn.accountId.startsWith('acct:')
    ? txn.accountId.substring('acct:'.length)
    : txn.accountId;
