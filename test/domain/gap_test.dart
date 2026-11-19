import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);
final rawId = 'raw:batch:wechat:2026-11-03..2026-11-05';

TxnDraft draft({
  required DateTime at,
  int amount = 1000,
  String account = '零钱',
  int row = 0,
}) =>
    TxnDraft(
      accountHint: account,
      occurredAt: at,
      amountCents: amount,
      direction: Direction.outflow,
      counterparty: '',
      description: '矿泉水',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: row,
    );

Op batch({
  required DateTime start,
  required DateTime end,
  String? rejected,
}) =>
    ImportBatchRecorded(
      id: 'batch-op',
      deviceId: 'dev',
      recordedAt: t0,
      batchId: 'batch',
      source: CaptureKind.csvWechat,
      rangeStart: start,
      rangeEnd: end,
      rows: 3,
      newTxns: 3,
      merged: 0,
      issues: 0,
      rejectedReason: rejected,
    );

void main() {
  test('G-01 未解析的原文进入待处理', () {
    final view = derive(fold([
      RawCaptured(
        id: 'r1',
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.bankSms,
        payload: '【招商银行】…',
        occurredAt: t0,
        meta: const {},
      ),
    ]));
    expect(
      view.pending.where((p) => p.kind == PendingKind.unparsedRaw),
      hasLength(1),
    );
  });

  test('G-02 余额与短信不一致产出 balanceMismatch', () {
    final view = derive(fold([
      RawCaptured(
        id: rawId,
        deviceId: 'dev',
        recordedAt: t0,
        source: CaptureKind.bankSms,
        payload: '【招商银行】…',
        occurredAt: t0,
        meta: const {'balance': '90.00'},
      ),
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: rawId,
        parserVersion: 1,
        drafts: [
          draft(
            at: t0,
            amount: 10000,
            account: '招商银行储蓄卡(1234)',
          ).withDirection(Direction.inflow),
        ],
        issues: const [],
      ),
    ]));
    expect(view.gaps.single.kind, GapKind.balanceMismatch);
  });

  test('G-03 覆盖区间内整天无流水产出 noData', () {
    final view = derive(fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: rawId,
        parserVersion: 1,
        drafts: [
          draft(at: DateTime(2026, 11, 3, 9), row: 0),
          draft(at: DateTime(2026, 11, 5, 9), row: 1),
        ],
        issues: const [],
      ),
      batch(
        start: DateTime(2026, 11, 3),
        end: DateTime(2026, 11, 5),
      ),
    ]));
    final noData = view.gaps.where((g) => g.kind == GapKind.noData).toList();
    expect(noData, hasLength(1));
    expect(noData.single.day, DateTime(2026, 11, 4));
  });

  test('G-04 有流水的日子不报缺口', () {
    final view = derive(fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: rawId,
        parserVersion: 1,
        drafts: [
          draft(at: DateTime(2026, 11, 3, 9), row: 0),
          draft(at: DateTime(2026, 11, 4, 9), row: 1),
          draft(at: DateTime(2026, 11, 5, 9), row: 2),
        ],
        issues: const [],
      ),
      batch(
        start: DateTime(2026, 11, 3),
        end: DateTime(2026, 11, 5),
      ),
    ]));
    expect(view.gaps.where((g) => g.kind == GapKind.noData), isEmpty);
  });

  test('G-05 初始化导入进行中不报整天无流水', () {
    final view = derive(
      fold([
        Parsed(
          id: 'p1',
          deviceId: 'dev',
          recordedAt: t0,
          rawId: rawId,
          parserVersion: 1,
          drafts: [
            draft(at: DateTime(2026, 11, 3, 9), row: 0),
            draft(at: DateTime(2026, 11, 5, 9), row: 1),
          ],
          issues: const [],
        ),
        batch(
          start: DateTime(2026, 11, 3),
          end: DateTime(2026, 11, 5),
        ),
      ]),
      const DerivationConfig(historyImportInProgress: true),
    );
    expect(view.gaps.where((g) => g.kind == GapKind.noData), isEmpty);
    expect(
      view.reconciliationTodos.where(
        (item) => item.kind == ReconciliationTodoKind.gap,
      ),
      isEmpty,
    );
  });
}

extension on TxnDraft {
  TxnDraft withDirection(Direction direction) => TxnDraft(
        accountHint: accountHint,
        occurredAt: occurredAt,
        amountCents: amountCents,
        direction: direction,
        counterparty: counterparty,
        description: description,
        externalId: externalId,
        status: status,
        flowHint: flowHint,
        rowIndex: rowIndex,
      );
}
