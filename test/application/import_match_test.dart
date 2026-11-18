import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/import_match.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/time_window.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

TxnDraft draft({
  required int amount,
  DateTime? at,
  Direction direction = Direction.outflow,
  String account = '零钱',
  bool accountInferred = false,
  String? channel = 'wechat',
}) => TxnDraft(
  accountHint: account,
  occurredAt: at ?? t0,
  amountCents: amount,
  direction: direction,
  counterparty: '便利店',
  description: '矿泉水',
  externalId: 'TXN-1',
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: 1,
  timeExplicit: true,
  accountInferred: accountInferred,
  channel: channel,
);

Txn txn({
  required String id,
  required int amount,
  DateTime? at,
  Direction direction = Direction.outflow,
  TxnSource source = TxnSource.page,
  String account = '零钱',
  bool accountInferred = false,
  bool accountLocked = false,
  String? channel = 'wechat',
  String? rawId,
  TimeWindow? timeWindow,
}) => Txn(
  id: id,
  accountId: 'acct:$account',
  occurredAt: at ?? t0,
  timeWindow: timeWindow,
  amountCents: amount,
  direction: direction,
  counterparty: '便利店',
  description: '页面',
  externalId: null,
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: {source},
  platforms: const {},
  groupId: null,
  rawId: rawId ?? 'raw:$id',
  rowIndex: 0,
  accountInferred: accountInferred,
  accountLocked: accountLocked,
  channel: channel,
);

void main() {
  test('M-01 页面同额同向且在紧窗内，自动绑定', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200, at: t0),
      txns: [txn(id: 'p1', amount: 1200, at: t0.add(const Duration(seconds: 40)))],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.autoBound);
    expect(match.keep?.id, 'p1');
    expect(match.calibrateTime, isFalse);
  });

  test('M-02 同额有多个候选时进待对账', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [
        txn(id: 'p1', amount: 1200, at: t0),
        txn(id: 'p2', amount: 1200, at: t0.add(const Duration(minutes: 1))),
      ],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.pending);
  });

  test('M-03 页面时间偏晚但账户可信且唯一，绑定并校时', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [txn(id: 'p1', amount: 1200, at: t0.add(const Duration(minutes: 5)))],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.autoBound);
    expect(match.keep?.id, 'p1');
    expect(match.calibrateTime, isTrue);
  });

  test('M-04 页面时间偏晚且账户是推断，进待对账', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [
        txn(
          id: 'p1',
          amount: 1200,
          at: t0.add(const Duration(minutes: 5)),
          accountInferred: true,
          timeWindow: TimeWindow(
            t0.add(const Duration(minutes: 5)).subtract(captureLag),
            t0.add(const Duration(minutes: 5)),
          ),
        ),
      ],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.pending);
  });

  test('M-05 两边显式账户不同，进待对账', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200, account: '零钱'),
      txns: [txn(id: 'p1', amount: 1200, account: '招商银行')],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.pending);
  });

  test('M-06 两边渠道冲突，进待对账', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200, channel: 'wechat'),
      txns: [txn(id: 'p1', amount: 1200, channel: 'alipay')],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.pending);
  });

  test('M-07 没有同额同向候选，判为明确新增', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [txn(id: 'p1', amount: 1300)],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.fresh);
  });

  test('M-08 同额候选全部来自账单，进待对账', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [txn(id: 'c1', amount: 1200, source: TxnSource.csv)],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.pending);
  });

  test('M-09 手记时间偏晚一天内且唯一，自动绑定', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [
        txn(
          id: 'm1',
          amount: 1200,
          source: TxnSource.manual,
          at: t0.add(const Duration(hours: 20)),
        ),
      ],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.autoBound);
    expect(match.keep?.id, 'm1');
  });

  test('M-10 同额但两份时间都是点且相隔十天，判为新增', () {
    final at = t0.add(const Duration(days: 10));
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [
        txn(id: 'p1', amount: 1200, at: at, timeWindow: TimeWindow.point(at)),
      ],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.fresh);
  });

  test('M-11 同一原文里的旧流水不作为候选', () {
    final match = matchImportDraft(
      draft: draft(amount: 1200),
      txns: [txn(id: 'txn:raw:bill:1', amount: 1200, rawId: 'raw:bill')],
      rawId: 'raw:bill',
      mergeWindow: const Duration(minutes: 10),
    );

    expect(match.kind, ImportMatchKind.fresh);
  });
}
