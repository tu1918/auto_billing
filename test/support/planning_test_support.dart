import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/projection_store.dart';

final class PlanningTestClock implements Clock {
  PlanningTestClock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class PlanningTestIdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<(LedgerSession, PlanningTestClock)> planningSession({
  DateTime? now,
  DerivationConfig config = const DerivationConfig(),
  ProjectionStore? projectionStore,
}) async {
  final clock = PlanningTestClock(now ?? DateTime(2026, 11, 22, 12));
  final session = LedgerSession(
    store: MemoryStore(),
    clock: clock,
    idGen: PlanningTestIdGen(),
    deviceId: 'test',
    config: config,
    projectionStore: projectionStore,
  );
  await session.load();
  return (session, clock);
}

Future<(LedgerSession, PlanningTestClock)> planningSessionWithExpense(
  int amountCents,
) async {
  final (session, clock) = await planningSession();
  await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: amountCents,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: DateTime(2026, 12, 5),
    counterparty: '房东',
    description: '房租',
  );
  await PlanningUseCase(session: session).addFutureFlow(
    kind: PlanKind.expense,
    title: '房租',
    amountCents: 500000,
    expectedAt: DateTime(2026, 12, 5),
    counterparty: '房东',
  );
  return (session, clock);
}
