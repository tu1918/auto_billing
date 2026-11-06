import 'dart:io';

import '../application/session/ledger_session.dart';
import '../application/usecases/import_bill.dart';
import '../core/clock.dart';
import '../core/money.dart';
import '../infra/store/memory_store.dart';
import '../infra/text/text_decoder.dart';

const _usage = '用法：\n'
    '  ledger import <文件> --source wechat|alipay --start yyyy-MM-dd --end yyyy-MM-dd [--first-run]\n'
    '  ledger summary';

LedgerSession? _session;

LedgerSession get _ledger => _session ??= LedgerSession(
      store: MemoryStore(),
      clock: const SystemClock(),
      idGen: UuidV7IdGen(),
      deviceId: 'cli',
    );

Future<String> runCli(List<String> args) async {
  if (args.isEmpty) return _usage;
  return switch (args.first) {
    'import' => _import(args.skip(1).toList()),
    'summary' => _summary(),
    _ => _usage,
  };
}

Future<String> _import(List<String> args) async {
  if (args.isEmpty) return _usage;
  final path = args.first;
  final flags = <String, String>{};
  for (var i = 1; i < args.length; i++) {
    final token = args[i];
    if (!token.startsWith('--')) continue;
    final key = token.substring(2);
    if (key == 'first-run') {
      flags[key] = 'true';
    } else if (i + 1 < args.length) {
      flags[key] = args[++i];
    }
  }

  final source = switch (flags['source']) {
    'wechat' => BillSource.wechatCsv,
    'alipay' => BillSource.alipayCsv,
    _ => null,
  };
  if (source == null) return _usage;

  final start = DateTime.tryParse(flags['start'] ?? '');
  final end = DateTime.tryParse(flags['end'] ?? '');
  if (start == null || end == null) return _usage;
  if (start.isAfter(end)) return '起始日期晚于结束日期';

  final file = File(path);
  if (!file.existsSync()) return '找不到文件：$path';

  final report = await ImportBillUseCase(
    session: _ledger,
    decode: decodeCsvBytes,
    firstRun: flags['first-run'] == 'true',
  )(
    bytes: file.readAsBytesSync(),
    fileName: file.uri.pathSegments.last,
    source: source,
    rangeStart: start,
    rangeEnd: end,
  );

  final lines = <String>[
    '批次 ${report.batchId}',
    '数据行 ${report.rows}｜新增 ${report.newTxns}｜合并 ${report.merged}｜坏行 ${report.issues}',
  ];

  if (report.rejected) {
    lines.add('整批被拒：${report.rejectionReason}');
  }
  if (report.formatUnverified) {
    lines.add('注意：解析规则尚未与真实导出样本核对，列名可能有偏差');
  }
  for (final issue in report.issueList) {
    lines.add('  第 ${issue.rowIndex} 行 ${issue.field}：${issue.message}');
  }

  final diagnostics = report.diagnostics;
  final target = flags['diagnostics'];
  if (target == null) {
    if (diagnostics != null) {
      lines.add(
        '有 ${report.issues} 行没进来。诊断包已生成：--diagnostics -（预览）或 --diagnostics <文件>',
      );
    }
  } else if (diagnostics == null) {
    lines.add('本次没有可导出的诊断包（没有解析失败）');
  } else if (target == '-') {
    lines.add(diagnostics.toPrettyJson());
  } else {
    File(target).writeAsStringSync(diagnostics.toPrettyJson());
    lines.add('诊断包已写入：$target');
  }

  return lines.join('\n');
}

String _summary() {
  final view = _ledger.view;
  if (view.txns.isEmpty) {
    return '还没有流水（M2 接入持久化之前，CLI 的账本只在单次进程内存在）';
  }

  final latest = view.txns.last.occurredAt;
  final month = DateTime(latest.year, latest.month);
  final label = '${month.year}年${month.month}月';

  return '${label}｜支出 ${Money(view.expenseCents(month))}｜收入 ${Money(view.incomeCents(month))}\n'
      '账户 ${view.accounts.length} 个｜流水 ${view.txns.length} 笔｜待处理 ${view.pending.length} 项｜缺口 ${view.gaps.length} 处';
}
