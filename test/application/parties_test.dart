import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/parties.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/party.dart';
import 'package:flowledger/infra/store/memory_store.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWithExpense() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await session.run((tx) async {
    tx.append(
      (opId, now) => Parsed(
        id: opId,
        deviceId: tx.deviceId,
        recordedAt: now,
        rawId: 'raw-expense',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: DateTime(2026, 11, 9, 12),
            amountCents: 10000,
            direction: Direction.outflow,
            counterparty: '某酒店',
            description: '差旅住宿',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 1,
          ),
        ],
        issues: const [],
      ),
    );
  });
  return session;
}

void main() {
  test('待收对象新增、改名、停用都经 op 派生', () async {
    final session = await sessionWithExpense();
    final parties = PartyUseCase(session: session);

    final id = await parties.add('示例公司', note: '差旅报销');
    expect(session.view.parties.byName('示例公司')?.note, '差旅报销');
    expect(() => parties.add('示例公司'), throwsA(isA<ArgumentError>()));

    await parties.rename(partyId: id, name: '示例集团');
    expect(session.view.parties.byName('示例公司'), isNull);
    expect(session.view.parties.byName('示例集团')?.id, id);

    await parties.setArchived(partyId: id, archived: true);
    expect(session.view.parties.selectable, isEmpty);
    expect(session.view.parties.byId(id)?.archived, isTrue);

    await parties.setArchived(partyId: id, archived: false);
    expect(session.view.parties.selectable.single.name, '示例集团');
  });

  test('标记垫付存名称字符串，之后改对象名不回写历史', () async {
    final session = await sessionWithExpense();
    final parties = PartyUseCase(session: session);
    final advances = AdvanceUseCase(session: session);

    final partyId = await parties.add('示例公司');
    final txnId = session.view.txnsOf().single.id;
    await advances.markReimbursable(txnId: txnId, externalParty: '示例公司');
    expect(session.view.borrows.single.externalParty, '示例公司');

    await parties.rename(partyId: partyId, name: '示例集团');
    expect(session.view.borrows.single.externalParty, '示例公司');
    expect(session.view.parties.byName('示例集团')?.id, partyId);
  });

  test('待收与待还对象分开登记，同名可以各有一个', () async {
    final session = await sessionWithExpense();
    final parties = PartyUseCase(session: session);

    final receivableId = await parties.add('示例公司');
    final payableId = await parties.add('示例公司', kind: PartyKind.payable);
    expect(payableId, isNot(receivableId));
    expect(
      session.view.parties.byName('示例公司', kind: PartyKind.receivable)?.id,
      receivableId,
    );
    expect(
      session.view.parties.byName('示例公司', kind: PartyKind.payable)?.id,
      payableId,
    );
    expect(
      session.view.parties.selectableOf(PartyKind.receivable).single.id,
      receivableId,
    );
    expect(
      session.view.parties.selectableOf(PartyKind.payable).single.id,
      payableId,
    );
    expect(
      () => parties.add('示例公司', kind: PartyKind.payable),
      throwsA(isA<ArgumentError>()),
    );
  });
}
