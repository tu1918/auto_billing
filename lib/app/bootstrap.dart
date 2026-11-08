import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../application/session/ledger_session.dart';
import '../core/clock.dart';
import '../infra/diag/file_diagnostics.dart';
import '../infra/store/file_store.dart';
import '../ports/diagnostics.dart';

/// 启动时装配好的依赖。界面只读取这里暴露的数据。
final class BootData {
  const BootData({
    required this.session,
    required this.opCount,
    required this.dataDirectory,
    required this.diagnostics,
  });

  final LedgerSession session;
  final int opCount;
  final Directory dataDirectory;
  final Diagnostics diagnostics;
}

Future<BootData> bootstrap() async {
  final support = await getApplicationSupportDirectory();
  final ledgerDirectory = Directory(
    '${support.path}${Platform.pathSeparator}ledger',
  );
  await ledgerDirectory.create(recursive: true);

  final diagnostics = FileDiagnostics(
    directory: Directory(
      '${support.path}${Platform.pathSeparator}diagnostics',
    ),
  );

  try {
    diagnostics.log(LogLevel.info, 'app_start');
    final store = FileStore(directory: ledgerDirectory);
    final session = LedgerSession(
      store: store,
      clock: const SystemClock(),
      idGen: UuidV7IdGen(),
      deviceId: await _deviceId(ledgerDirectory),
    );
    await session.load();
    final opCount = await store.version();
    diagnostics.log(LogLevel.info, 'ledger_loaded', {'ops': opCount});
    return BootData(
      session: session,
      opCount: opCount,
      dataDirectory: ledgerDirectory,
      diagnostics: diagnostics,
    );
  } catch (error, stack) {
    diagnostics.log(LogLevel.error, 'boot_failed', {
      'error': '$error',
      'stack': '$stack',
    });
    rethrow;
  }
}

/// 每次安装生成一次，落盘后随数据目录一起走。
Future<String> _deviceId(Directory directory) async {
  final file = File('${directory.path}${Platform.pathSeparator}device_id');
  if (await file.exists()) {
    final saved = (await file.readAsString()).trim();
    if (saved.isNotEmpty) return saved;
  }
  final random = Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  await file.writeAsString(id, flush: true);
  return id;
}
