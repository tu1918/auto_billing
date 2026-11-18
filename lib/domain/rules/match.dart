import '../model/draft.dart';
import '../model/ledger_view.dart';
import '../model/time_window.dart';

final class TxnGroup {
  const TxnGroup({
    required this.members,
    required this.ambiguous,
    this.strongKey,
  });

  final List<Txn> members;
  final bool ambiguous;
  final String? strongKey;
}

int _byTimeThenId(Txn a, Txn b) {
  final byTime = a.occurredAt.compareTo(b.occurredAt);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// 合并只看匹配键，不看来源：通知、短信、页面、账单互为证据，没有谁
/// 更权威。
///
/// 强键：`externalId` 相同的流水必定同一组，不受时间窗限制。同一单号
/// 的成员金额、方向、账户不一致时整组标为 [TxnGroup.ambiguous]。
/// 弱键：同账户、同金额、同方向，且与组内锚点（最早一条）的时间差
/// 不超过 [window]。无单号的流水可以并进任意组。
/// 单号只在同一份账单里可比：支付宝主账单与它的小荷包明细会用不同
/// 单号记录同一笔，京东/美团订单与微信/支付宝账单也会用不同单号记录
/// 同一次付款；只有这些来源组合允许跨单号按弱键合并，其他组合单号不同
/// 就各自成组。
///
/// 同一个非空单号在组内出现两次、且账户金额方向都一致，就是同一笔付了
/// 一次却被读了两遍（结果页被重复读取、无障碍服务重绑后重新上报），
/// 按合并处理。只有没有共享单号的组里同一来源出现两次，才说明是两笔
/// 真实的同额交易，标为 [TxnGroup.ambiguous]，不能自动合并。
// 流水的真实时间是一个区间：账单是点，成功页 / 通知是单边区间。
// 两笔的时间区间重叠才可能是同一笔；任一方没有区间（手记、补录兜底）
// 时退回旧的宽窗口。见 TimeWindow.compatible。

List<TxnGroup> groupTxns(
  List<Txn> txns, {
  required Duration window,
  Set<String> explicitTimeIds = const {},
}) {
  final ordered = [...txns]..sort(_byTimeThenId);

  final buckets = <_Bucket>[];
  final byKey = <String, _Bucket>{};

  for (final txn in ordered) {
    final key = txn.externalId;
    var target = key == null || key.isEmpty ? null : byKey[key];
    if (target == null) {
      target = _firstMatch(buckets, txn, window, explicitTimeIds);
      if (target == null) {
        final created = _Bucket();
        buckets.add(created);
        target = created;
      }
    }
    target.members.add(txn);
    if (key != null && key.isNotEmpty) {
      target.keys.add(key);
      byKey.putIfAbsent(key, () => target!);
    }
  }

  final groups = <TxnGroup>[];
  for (final bucket in buckets) {
    final members = bucket.members..sort(_byTimeThenId);
    groups.add(
      TxnGroup(
        members: members,
        ambiguous:
            _hasKeyConflict(members) ||
            (!_sharesExternalId(members) && _hasDuplicateSource(members)),
        strongKey: bucket.keys.length == 1 ? bucket.keys.single : null,
      ),
    );
  }
  groups.sort((a, b) => _byTimeThenId(a.members.first, b.members.first));
  return groups;
}

final class _Bucket {
  final List<Txn> members = [];
  final Set<String> keys = {};

  /// members 按时间顺序追加，第一条永远最早。
  Txn get anchor => members.first;
}

_Bucket? _firstMatch(
  List<_Bucket> buckets,
  Txn txn,
  Duration window,
  Set<String> explicitTimeIds,
) {
  final keyed = txn.externalId?.isNotEmpty ?? false;
  for (final bucket in buckets) {
    final anchor = bucket.anchor;
    if (!_accountCompatible(txn, bucket)) continue;
    if (txn.amountCents != anchor.amountCents) continue;
    if (txn.direction != anchor.direction) continue;
    if (!_timeCompatible(txn, bucket, window, explicitTimeIds)) continue;
    if (keyed && bucket.keys.isNotEmpty && !_isBillDetailPair(txn, bucket)) {
      continue;
    }
    return bucket;
  }
  return null;
}

/// 两笔的时间区间重叠才可能是同一笔。区间之间按成员两两比较：一维区间
/// 两两相交就一定有公共交集，链式传递不会把相隔很远的成员连起来。
///
/// 任一方没有区间（手记、补录兜底）时退回旧的宽窗口；微信转账收款页写
/// 的是「转账时间」、账单记「收款时间」，两者相差几秒是正常的，也走宽窗。
bool _timeCompatible(
  Txn txn,
  _Bucket bucket,
  Duration window,
  Set<String> explicitTimeIds,
) {
  final own = _windowOf(txn, explicitTimeIds);
  final delta = txn.occurredAt
      .difference(bucket.anchor.occurredAt)
      .abs();
  if (own == null) return delta <= window;

  var compared = false;
  for (final member in bucket.members) {
    final other = _windowOf(member, explicitTimeIds);
    if (other == null) continue;
    compared = true;
    if (own.compatible(other)) continue;
    if (_isTransferReceiptPage(txn) || _isTransferReceiptPage(member)) {
      return delta <= window;
    }
    return false;
  }
  return compared || delta <= window;
}

/// 流水的置信时间区间。旧数据与单测只给了显式标记时，按单点处理。
TimeWindow? _windowOf(Txn txn, Set<String> explicitTimeIds) =>
    txn.timeWindow ??
    (explicitTimeIds.contains(txn.id)
        ? TimeWindow.point(txn.occurredAt)
        : null);

/// 微信转账收款页写的是「转账时间」，账单记的是「收款时间」，两者相差几秒
/// 是正常的；这条页面不参与区间紧键，仍按合并窗匹配。
bool _isTransferReceiptPage(Txn txn) =>
    txn.sources.contains(TxnSource.page) &&
    txn.direction == Direction.inflow &&
    txn.description.trim() == '微信转账';

/// 推断出来的账户只是临时占位：通知没写支付方式、页面没读到扣款账户时会
/// 先落在默认账户上。它不能挡住合并，但显式账户之间仍必须一致，避免把
/// 同一时刻不同卡的两笔同额消费并成一组。账单给出显式账户后，合并结果
/// 以显式账户为准（见 [mergeTxns]）。
bool _accountCompatible(Txn txn, _Bucket bucket) {
  if (txn.accountInferred) return true;
  for (final member in bucket.members) {
    if (member.accountInferred) continue;
    if (member.accountId != txn.accountId) return false;
  }
  return true;
}

/// 账单与它的明细用不同单号记录同一笔，只有这些来源组合可以跨单号合并。
bool _isBillDetailPair(Txn txn, _Bucket bucket) {
  for (final member in bucket.members) {
    for (final left in txn.sources) {
      for (final right in member.sources) {
        if (_isBillDetailSources(left, right)) return true;
        // 页面 / 通知与账单是同一笔支付的两份记录时，单号天然不同；
        // 平台或渠道对不上就说明不是同一次支付。
        if (_isCaptureBillSources(left, right) &&
            _platformsOverlap(txn, member) &&
            _channelsCompatible(txn, member)) {
          return true;
        }
      }
    }
  }
  return false;
}

/// 两边用不同单号记录同一笔钱的来源组合：账单 + 小荷包明细（一笔钱的两侧），
/// 平台订单 + 支付渠道账单（订单与付款）。只有这些组合允许跨单号合并，且
/// 仍要同账户、同额、同向、在合并窗内。
bool _isBillDetailSources(TxnSource left, TxnSource right) =>
    (left == TxnSource.csv && right == TxnSource.pouch) ||
    (right == TxnSource.csv && left == TxnSource.pouch) ||
    (left == TxnSource.csv && right == TxnSource.marketplace) ||
    (right == TxnSource.csv && left == TxnSource.marketplace);

/// 页面 / 通知与账单之间的跨单号组合。页面与通知之间也会互相补证据。
bool _isCaptureBillSources(TxnSource left, TxnSource right) =>
    (_isCaptureSource(left) && right == TxnSource.csv) ||
    (left == TxnSource.csv && _isCaptureSource(right)) ||
    (left == TxnSource.page && right == TxnSource.notify) ||
    (left == TxnSource.notify && right == TxnSource.page);

bool _isCaptureSource(TxnSource source) =>
    source == TxnSource.page || source == TxnSource.notify;

/// 至少一边没标平台时无法判断，放行；两边都标了就必须有交集。
bool _platformsOverlap(Txn left, Txn right) {
  if (left.platforms.isEmpty || right.platforms.isEmpty) return true;
  return left.platforms.any(right.platforms.contains);
}

/// 渠道只在两边都写清楚时比较：微信页面与微信账单必须是同一渠道。
bool _channelsCompatible(Txn left, Txn right) {
  final a = left.channel?.trim() ?? '';
  final b = right.channel?.trim() ?? '';
  if (a.isEmpty || b.isEmpty) return true;
  return a == b;
}

/// 同一单号的成员必须账户、金额、方向一致；不一致说明证据互相矛盾。
bool _hasKeyConflict(List<Txn> members) {
  final firstByKey = <String, Txn>{};
  for (final member in members) {
    final key = member.externalId;
    if (key == null || key.isEmpty) continue;
    final first = firstByKey[key];
    if (first == null) {
      firstByKey[key] = member;
      continue;
    }
    if (member.accountId != first.accountId ||
        member.amountCents != first.amountCents ||
        member.direction != first.direction) {
      return true;
    }
  }
  return false;
}

/// 至少两条流水带同一个非空单号：同一单号就是同一笔付了一次。
bool _sharesExternalId(List<Txn> members) {
  final seen = <String>{};
  for (final member in members) {
    final key = member.externalId;
    if (key == null || key.isEmpty) continue;
    if (!seen.add(key)) return true;
  }
  return false;
}

/// 页面来源在同一分钟内重复读到同额同账户，是结果页与详情页先后上报
/// 同一次支付，不算两笔真实交易。通知/短信仍然保守：同一分钟内两条
/// 同额通知可能是两笔真实支付。相隔几分钟的页面读取也交给用户确认。
const _captureSources = {TxnSource.page};

bool _hasDuplicateSource(List<Txn> members) {
  final counts = <TxnSource, int>{};
  for (final member in members) {
    for (final source in member.sources) {
      counts[source] = (counts[source] ?? 0) + 1;
    }
  }
  final duplicated = counts.entries.where((entry) => entry.value > 1);
  if (duplicated.isEmpty) return false;
  if (duplicated.every((entry) => _captureSources.contains(entry.key))) {
    final times = [for (final member in members) member.occurredAt]..sort();
    if (times.last.difference(times.first) <= const Duration(seconds: 60)) {
      return false;
    }
  }
  return true;
}
