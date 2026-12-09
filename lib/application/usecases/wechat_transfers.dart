import '../../domain/model/op.dart';
import '../session/ledger_session.dart';

/// 用户给某笔微信转账指定出账账户。待确认期间可以随时补选；
/// 补齐后派生层按当前状态入账。
final class AssignWechatTransferAccountUseCase {
  const AssignWechatTransferAccountUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required String transferId,
    required String accountHint,
  }) async {
    final id = transferId.trim();
    final hint = accountHint.trim();
    if (id.isEmpty || hint.isEmpty) throw ArgumentError('转账或账户信息不完整');
    await session.run((tx) async {
      tx.append(
        (opId, now) => WechatTransferAccountAssigned(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          transferId: id,
          accountHint: hint,
        ),
      );
    });
  }
}

/// 用户把一条没有身份的状态事件指到某笔待确认转账。手动指认优先于自动匹配。
final class MatchWechatTransferUseCase {
  const MatchWechatTransferUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required String sourceRawId,
    required String transferId,
  }) async {
    final rawId = sourceRawId.trim();
    final target = transferId.trim();
    if (rawId.isEmpty || target.isEmpty) throw ArgumentError('匹配信息不完整');
    await session.run((tx) async {
      tx.append(
        (opId, now) => WechatTransferMatched(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          sourceRawId: rawId,
          transferId: target,
        ),
      );
    });
  }
}

/// 用户放弃一条无法匹配的状态事件，避免它长期挂在收件箱。
final class IgnoreWechatTransferUseCase {
  const IgnoreWechatTransferUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({required String sourceRawId}) async {
    final rawId = sourceRawId.trim();
    if (rawId.isEmpty) throw ArgumentError('缺少事件来源');
    await session.run((tx) async {
      tx.append(
        (opId, now) => WechatTransferIgnored(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          sourceRawId: rawId,
        ),
      );
    });
  }
}

/// 用户把一组未匹配通知补记成了普通流水，之后不再显示这组通知。
final class HandleWechatTransferUseCase {
  const HandleWechatTransferUseCase({required this.session});

  final LedgerSession session;

  Future<void> call({
    required List<String> sourceRawIds,
    required String txnId,
  }) async {
    final raws = {
      for (final rawId in sourceRawIds)
        if (rawId.trim().isNotEmpty) rawId,
    };
    final txn = txnId.trim();
    if (raws.isEmpty || txn.isEmpty) {
      throw ArgumentError('处理关联信息不完整');
    }
    await session.run((tx) async {
      tx.append(
        (opId, now) => WechatTransferHandled(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          sourceRawIds: raws.toList(),
          txnId: txn,
        ),
      );
    });
  }
}
