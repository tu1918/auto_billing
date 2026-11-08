import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/app/app.dart';
import 'package:flowledger/app/bootstrap.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_unpacker.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/mailbox.dart';
import 'package:flowledger/ports/secure_store.dart';

final class FixedClock implements Clock {
  @override
  DateTime now() => DateTime(2026, 11, 8, 12);
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class MemorySecureStore implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

final class FakeDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics');
}

final class FakeMailbox implements MailboxSource {
  @override
  Future<void> verify(MailboxAccount account) async {}

  @override
  Future<List<MailAttachment>> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async =>
      const [];
}

final class FakeUnpacker implements BillUnpacker {
  @override
  Future<List<UnpackedBill>> unpack(
    List<int> bytes, {
    String? fileName,
    String? password,
  }) async =>
      const [];
}

Future<BootData> testBootData() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'test',
  );
  await session.load();
  return BootData(
    session: session,
    dataDirectory: Directory('/tmp/ledger'),
    diagnostics: FakeDiagnostics(),
    mailSettings: MailSettingsUseCase(store: MemorySecureStore()),
    mailImport: ImportFromMailboxUseCase(
      mailbox: FakeMailbox(),
      unpacker: FakeUnpacker(),
      session: session,
      decode: decodeCsvBytes,
    ),
    claimAccount: ClaimAccountUseCase(session: session),
  );
}

void main() {
  testWidgets('首页的两个入口都能压入对应页面', (tester) async {
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('导入账单'));
    await tester.pumpAndSettle();
    expect(find.text('导入账单'), findsOneWidget);
    expect(find.text('邮箱配置'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('账户认领'));
    await tester.pumpAndSettle();
    expect(find.text('账户认领'), findsOneWidget);
  });
}
