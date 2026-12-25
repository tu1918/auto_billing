import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/replay_parses.dart';
import 'package:flowledger/application/usecases/retention.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/infra/mail/file_bill_inbox.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/store/file_store.dart';
import 'package:flowledger/infra/store/sqlite_event_store.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/ledger_store.dart';
import 'package:flowledger/ports/mailbox.dart';

final now = DateTime(2026, 12, 10, 12);

final class FixedClock implements Clock {
  FixedClock(this.at);

  final DateTime at;

  @override
  DateTime now() => at;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

RawCaptured rawOp({
  required String id,
  required DateTime at,
  required String payload,
}) => RawCaptured(
  id: id,
  deviceId: 'dev',
  recordedAt: at,
  source: CaptureKind.bankSms,
  payload: payload,
  occurredAt: at,
  meta: const {'sender': '95588'},
);

Parsed parsedOp({
  required String id,
  required String rawId,
  required DateTime at,
}) => Parsed(
  id: id,
  deviceId: 'dev',
  recordedAt: at,
  rawId: rawId,
  parserVersion: 1,
  drafts: [
    TxnDraft(
      accountHint: '招商银行储蓄卡',
      occurredAt: at,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: '矿泉水',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
    ),
  ],
  issues: const [],
);

Future<LedgerSession> sessionWith(LedgerStore store) async {
  final session = LedgerSession(
    store: store,
    clock: FixedClock(now),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  test('R-01 原文满 30 天只留哈希，解析结果与流水不变', () async {
    final dir = Directory.systemTemp.createTempSync('retention_raw');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FileStore(directory: dir);
    final old = now.subtract(const Duration(days: 40));
    const payload = '【招商银行】您账户1234于11月1日12:00支出12.00元';
    await store.append([
      rawOp(id: 'raw', at: old, payload: payload),
      parsedOp(id: 'parsed', rawId: 'raw', at: old),
    ], base: 0);
    final session = await sessionWith(store);
    expect(session.view.txnsOf(), hasLength(1));

    final inbox = MemoryBillInbox();
    final report = await RetentionUseCase(
      session: session,
      inbox: inbox,
      clock: () => now,
    )();

    expect(report.rawCapturesPurged, 1);
    final raw = session.evidence.raws['raw']!;
    expect(raw.purged, isTrue);
    expect(raw.payload, isEmpty);
    expect(raw.meta, isEmpty);
    expect(raw.payloadHash, sha256.convert(utf8.encode(payload)).toString());
    expect(session.view.txnsOf(), hasLength(1));

    // 落盘也要脱敏：原始正文不能再留在 op_log 里。
    final persisted = await store.readAll();
    final savedRaw = persisted.whereType<RawCaptured>().single;
    expect(savedRaw.payload, isEmpty);
    expect(savedRaw.meta, isEmpty);
    expect(savedRaw.payloadHash, raw.payloadHash);
    expect(
      File('${dir.path}/op_log.jsonl').readAsStringSync(),
      isNot(contains('账户1234')),
    );

    // 再跑一次不重复写墓碑。
    final again = await RetentionUseCase(
      session: session,
      inbox: inbox,
      clock: () => now,
    )();
    expect(again.rawCapturesPurged, 0);
    expect((await store.readAll()).whereType<RawPurged>(), hasLength(1));
  });

  test('R-01S SQLite 事件存储清理后只脱敏 payload，并保持事件数量与序号', () async {
    final dir = Directory.systemTemp.createTempSync('retention_sqlite');
    addTearDown(() => dir.deleteSync(recursive: true));
    final dbFile = File('${dir.path}/ledger.sqlite3');
    final store = SqliteEventStore(
      file: dbFile,
      legacyLogFile: File('${dir.path}/absent-op-log.jsonl'),
      clock: () => now,
    );
    addTearDown(store.close);
    final old = now.subtract(const Duration(days: 40));
    const payload = '【招商银行】您账户5678于11月1日12:00支出12.00元';
    await store.append([
      rawOp(id: 'raw', at: old, payload: payload),
      parsedOp(id: 'parsed', rawId: 'raw', at: old),
    ], base: 0);
    final session = await sessionWith(store);

    final report = await RetentionUseCase(
      session: session,
      inbox: MemoryBillInbox(),
      clock: () => now,
    )();

    expect(report.rawCapturesPurged, 1);
    expect(await store.version(), 3);
    final persisted = await store.readAll();
    expect(persisted.map((op) => op.id), ['raw', 'parsed', 'id-0']);
    final savedRaw = persisted.whereType<RawCaptured>().single;
    expect(savedRaw.payload, isEmpty);
    expect(savedRaw.meta, isEmpty);
    expect(
      savedRaw.payloadHash,
      sha256.convert(utf8.encode(payload)).toString(),
    );
    expect(session.view.txnsOf(), hasLength(1));

    final db = sqlite3.open(dbFile.path);
    addTearDown(db.dispose);
    expect(db.select('SELECT COUNT(*) AS n FROM events').single['n'], 3);
    expect(
      db
          .select("SELECT payload FROM events WHERE kind = 'rawCaptured'")
          .single['payload'],
      isNot(contains('账户5678')),
    );
    expect(
      db.select('SELECT COUNT(*) AS n FROM event_redactions').single['n'],
      1,
    );
  });

  test('R-02 未满 30 天的原文与未解析提示保持原样', () async {
    final dir = Directory.systemTemp.createTempSync('retention_fresh');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FileStore(directory: dir);
    final fresh = now.subtract(const Duration(days: 3));
    await store.append([
      rawOp(id: 'raw', at: fresh, payload: '新短信'),
      rawOp(id: 'pending', at: fresh, payload: '待解析'),
    ], base: 0);
    final session = await sessionWith(store);
    expect(
      session.view.pending.where(
        (item) => item.kind == PendingKind.unparsedRaw,
      ),
      hasLength(2),
    );

    final report = await RetentionUseCase(
      session: session,
      inbox: MemoryBillInbox(),
      clock: () => now,
    )();
    expect(report.rawCapturesPurged, 0);
    expect(session.evidence.raws['raw']!.payload, '新短信');
    expect(
      session.view.pending.where(
        (item) => item.kind == PendingKind.unparsedRaw,
      ),
      hasLength(2),
    );
  });

  test('R-03 清理后重放不再用空原文覆盖解析结果', () async {
    final dir = Directory.systemTemp.createTempSync('retention_replay');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = FileStore(directory: dir);
    final old = now.subtract(const Duration(days: 40));
    await store.append([
      rawOp(id: 'raw', at: old, payload: '原始短信'),
      parsedOp(id: 'parsed', rawId: 'raw', at: old),
    ], base: 0);
    final session = await sessionWith(store);
    await RetentionUseCase(
      session: session,
      inbox: MemoryBillInbox(),
      clock: () => now,
    )();

    var called = 0;
    final replayed = await ReplayParsedUseCase(
      session: session,
      parsers: {
        TxnSource.sms: ReplaySpec(
          version: 2,
          parse: (event) {
            called++;
            return const CsvParseResult();
          },
        ),
      },
    )();
    expect(replayed, 0);
    expect(called, 0);
    expect(session.view.txnsOf(), hasLength(1));
  });

  test('R-04 账单附件解析 7 天后删除，元数据与哈希保留', () async {
    final root = Directory.systemTemp.createTempSync('retention_bills');
    addTearDown(() => root.deleteSync(recursive: true));
    final inbox = FileBillInbox(directory: Directory('${root.path}/bills'));
    final oldBill = await inbox.save(
      attachment: MailAttachment(
        messageId: 'm1',
        subject: '账单',
        receivedAt: now,
        fileName: '旧账单.csv',
        bytes: const [1, 2, 3],
      ),
      source: BillSource.jdCsv,
      fetchedAt: now.subtract(const Duration(days: 20)),
    );
    final freshBill = await inbox.save(
      attachment: MailAttachment(
        messageId: 'm2',
        subject: '账单',
        receivedAt: now,
        fileName: '新账单.csv',
        bytes: const [4, 5, 6],
      ),
      source: BillSource.jdCsv,
      fetchedAt: now.subtract(const Duration(days: 2)),
    );
    await inbox.update(
      oldBill.copyWith(
        state: BillInboxState.parsed,
        parsedAt: now.subtract(const Duration(days: 10)),
      ),
    );
    await inbox.update(
      freshBill.copyWith(
        state: BillInboxState.parsed,
        parsedAt: now.subtract(const Duration(days: 1)),
      ),
    );

    final purged = await inbox.purgeParsedAttachments(
      before: now.subtract(const Duration(days: 7)),
    );
    expect(purged, 1);
    expect(await inbox.read(oldBill.id), isNull);
    expect(await inbox.read(freshBill.id), [4, 5, 6]);

    final reopened = FileBillInbox(directory: Directory('${root.path}/bills'));
    final bills = await reopened.list();
    final old = bills.firstWhere((bill) => bill.id == oldBill.id);
    expect(old.attachmentPurged, isTrue);
    expect(old.parsedAt, now.subtract(const Duration(days: 10)));
    expect(old.contentHash, oldBill.contentHash);
    final fresh = bills.firstWhere((bill) => bill.id == freshBill.id);
    expect(fresh.attachmentPurged, isFalse);
  });
}
