import 'draft.dart';
import 'ledger_view.dart';
import 'wechat_transfer.dart';

/// op 结构版本。语义只增不改。
const int opFormatVersion = 1;

enum OpKind {
  rawCaptured,
  parsed,
  fieldLocked,
  transferConfirmed,
  transferRejected,
  accountClaimed,
  accountMerged,
  txnDeleted,
  adjustmentAdded,
  borrowed,
  borrowRepaid,
  importBatchRecorded,
  txnAdded,
  transferAdded,
  txnTransferMarked,
  txnMergeConfirmed,
  txnMergeRejected,
  pathLinked,
  pathRejected,
  wechatTransferEvent,
  wechatTransferMatched,
  wechatTransferAccountAssigned,
  wechatTransferIgnored,
}

/// 证据层的一步。只追加，不可修改。
sealed class Op {
  const Op({
    required this.id,
    required this.deviceId,
    required this.recordedAt,
  });

  final String id;
  final String deviceId;
  final DateTime recordedAt;

  OpKind get kind;

  Map<String, Object?> fields();

  Map<String, Object?> toJson() => {
    'format': opFormatVersion,
    'kind': kind.name,
    'id': id,
    'deviceId': deviceId,
    'recordedAt': recordedAt.toIso8601String(),
    ...fields(),
  };

  static Op fromJson(Map<String, Object?> json) {
    if (json['format'] != opFormatVersion) {
      throw const FormatException('不支持的 op 格式版本');
    }
    final name = json['kind'];
    final kind = name is String ? OpKind.values.asNameMap()[name] : null;
    if (kind == null) throw const FormatException('未知的 op 类型');
    return switch (kind) {
      OpKind.rawCaptured => RawCaptured.fromJson(json),
      OpKind.parsed => Parsed.fromJson(json),
      OpKind.fieldLocked => FieldLocked.fromJson(json),
      OpKind.transferConfirmed => TransferConfirmed.fromJson(json),
      OpKind.transferRejected => TransferRejected.fromJson(json),
      OpKind.accountClaimed => AccountClaimed.fromJson(json),
      OpKind.accountMerged => AccountMerged.fromJson(json),
      OpKind.txnDeleted => TxnDeleted.fromJson(json),
      OpKind.adjustmentAdded => AdjustmentAdded.fromJson(json),
      OpKind.borrowed => Borrowed.fromJson(json),
      OpKind.borrowRepaid => BorrowRepaid.fromJson(json),
      OpKind.importBatchRecorded => ImportBatchRecorded.fromJson(json),
      OpKind.txnAdded => TxnAdded.fromJson(json),
      OpKind.transferAdded => TransferAdded.fromJson(json),
      OpKind.txnTransferMarked => TxnTransferMarked.fromJson(json),
      OpKind.txnMergeConfirmed => TxnMergeConfirmed.fromJson(json),
      OpKind.txnMergeRejected => TxnMergeRejected.fromJson(json),
      OpKind.pathLinked => PathLinked.fromJson(json),
      OpKind.pathRejected => PathRejected.fromJson(json),
      OpKind.wechatTransferEvent => WechatTransferEvent.fromJson(json),
      OpKind.wechatTransferMatched => WechatTransferMatched.fromJson(json),
      OpKind.wechatTransferAccountAssigned =>
        WechatTransferAccountAssigned.fromJson(json),
      OpKind.wechatTransferIgnored => WechatTransferIgnored.fromJson(json),
    };
  }
}

DateTime _time(Map<String, Object?> json, String key) =>
    DateTime.parse(json[key]! as String);

List<String> _strings(Object? raw) =>
    (raw as List<Object?>? ?? const []).cast<String>();

final class RawCaptured extends Op {
  const RawCaptured({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.source,
    required this.payload,
    required this.occurredAt,
    required this.meta,
  });

  final CaptureKind source;

  /// 原样文本，解析器升级后重放用。
  final String payload;
  final DateTime? occurredAt;
  final Map<String, String> meta;

  @override
  OpKind get kind => OpKind.rawCaptured;

  @override
  Map<String, Object?> fields() => {
    'source': source.name,
    'payload': payload,
    'occurredAt': occurredAt?.toIso8601String(),
    'meta': meta,
  };

  factory RawCaptured.fromJson(Map<String, Object?> json) => RawCaptured(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    source: CaptureKind.values.byName(json['source']! as String),
    payload: json['payload']! as String,
    occurredAt: json['occurredAt'] == null ? null : _time(json, 'occurredAt'),
    meta: (json['meta'] as Map<Object?, Object?>? ?? const {}).map(
      (k, v) => MapEntry(k! as String, v! as String),
    ),
  );
}

final class Parsed extends Op {
  const Parsed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.rawId,
    required this.parserVersion,
    required this.drafts,
    required this.issues,
  });

  final String rawId;
  final int parserVersion;
  final List<TxnDraft> drafts;
  final List<ParseIssue> issues;

  @override
  OpKind get kind => OpKind.parsed;

  @override
  Map<String, Object?> fields() => {
    'rawId': rawId,
    'parserVersion': parserVersion,
    'drafts': drafts.map((d) => d.toJson()).toList(),
    'issues': issues.map((i) => i.toJson()).toList(),
  };

  factory Parsed.fromJson(Map<String, Object?> json) => Parsed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    rawId: json['rawId']! as String,
    parserVersion: json['parserVersion']! as int,
    drafts: (json['drafts']! as List<Object?>)
        .map((d) => TxnDraft.fromJson(d! as Map<String, Object?>))
        .toList(),
    issues: (json['issues']! as List<Object?>)
        .map((i) => ParseIssue.fromJson(i! as Map<String, Object?>))
        .toList(),
  );
}

final class FieldLocked extends Op {
  const FieldLocked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
    required this.field,
    required this.value,
  });

  final String txnId;
  final String field;
  final Object? value;

  @override
  OpKind get kind => OpKind.fieldLocked;

  @override
  Map<String, Object?> fields() => {
    'txnId': txnId,
    'field': field,
    'value': value,
  };

  factory FieldLocked.fromJson(Map<String, Object?> json) => FieldLocked(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnId: json['txnId']! as String,
    field: json['field']! as String,
    value: json['value'],
  );
}

final class TransferConfirmed extends Op {
  const TransferConfirmed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.transferConfirmed;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TransferConfirmed.fromJson(Map<String, Object?> json) =>
      TransferConfirmed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
      );
}

final class TransferRejected extends Op {
  const TransferRejected({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.transferRejected;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TransferRejected.fromJson(Map<String, Object?> json) =>
      TransferRejected(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
      );
}

final class AccountClaimed extends Op {
  const AccountClaimed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountId,
    required this.name,
    required this.type,
    required this.openingBalanceCents,
  });

  final String accountId;
  final String name;
  final AccountType type;
  final int openingBalanceCents;

  @override
  OpKind get kind => OpKind.accountClaimed;

  @override
  Map<String, Object?> fields() => {
    'accountId': accountId,
    'name': name,
    'type': type.name,
    'openingBalanceCents': openingBalanceCents,
  };

  factory AccountClaimed.fromJson(Map<String, Object?> json) => AccountClaimed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    accountId: json['accountId']! as String,
    name: json['name']! as String,
    type: AccountType.values.byName(json['type']! as String),
    openingBalanceCents: json['openingBalanceCents']! as int,
  );
}

final class AccountMerged extends Op {
  const AccountMerged({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.fromAccountId,
    required this.intoAccountId,
  });

  final String fromAccountId;
  final String intoAccountId;

  @override
  OpKind get kind => OpKind.accountMerged;

  @override
  Map<String, Object?> fields() => {
    'fromAccountId': fromAccountId,
    'intoAccountId': intoAccountId,
  };

  factory AccountMerged.fromJson(Map<String, Object?> json) => AccountMerged(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    fromAccountId: json['fromAccountId']! as String,
    intoAccountId: json['intoAccountId']! as String,
  );
}

final class TxnDeleted extends Op {
  const TxnDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
  });

  final String txnId;

  @override
  OpKind get kind => OpKind.txnDeleted;

  @override
  Map<String, Object?> fields() => {'txnId': txnId};

  factory TxnDeleted.fromJson(Map<String, Object?> json) => TxnDeleted(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnId: json['txnId']! as String,
  );
}

final class AdjustmentAdded extends Op {
  const AdjustmentAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountId,
    required this.amountCents,
    required this.occurredAt,
    required this.note,
  });

  final String accountId;
  final int amountCents;
  final DateTime occurredAt;
  final String note;

  @override
  OpKind get kind => OpKind.adjustmentAdded;

  @override
  Map<String, Object?> fields() => {
    'accountId': accountId,
    'amountCents': amountCents,
    'occurredAt': occurredAt.toIso8601String(),
    'note': note,
  };

  factory AdjustmentAdded.fromJson(Map<String, Object?> json) =>
      AdjustmentAdded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        accountId: json['accountId']! as String,
        amountCents: json['amountCents']! as int,
        occurredAt: _time(json, 'occurredAt'),
        note: json['note']! as String,
      );
}

final class Borrowed extends Op {
  const Borrowed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.fromAccountId,
    required this.toAccountId,
    required this.amountCents,
    required this.dueAt,
    required this.reason,
  });

  /// 钱从哪个资金位置挪出来：这一侧记「待收回」。
  final String fromAccountId;

  /// 钱临时挪到哪个资金位置：这一侧记「待归还」。挪去花了就没有这一侧。
  final String? toAccountId;
  final int amountCents;

  /// 约定补回的日期。
  final DateTime dueAt;
  final String reason;

  @override
  OpKind get kind => OpKind.borrowed;

  @override
  Map<String, Object?> fields() => {
    'fromAccountId': fromAccountId,
    'toAccountId': toAccountId,
    'amountCents': amountCents,
    'dueAt': dueAt.toIso8601String(),
    'reason': reason,
  };

  factory Borrowed.fromJson(Map<String, Object?> json) => Borrowed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    fromAccountId: json['fromAccountId']! as String,
    toAccountId: json['toAccountId'] as String?,
    amountCents: json['amountCents']! as int,
    dueAt: _time(json, 'dueAt'),
    reason: json['reason']! as String,
  );
}

final class BorrowRepaid extends Op {
  const BorrowRepaid({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.borrowId,
    required this.amountCents,
  });

  /// 指向 `Borrowed` 的 op id。允许分次补回。
  final String borrowId;
  final int amountCents;

  @override
  OpKind get kind => OpKind.borrowRepaid;

  @override
  Map<String, Object?> fields() => {
    'borrowId': borrowId,
    'amountCents': amountCents,
  };

  factory BorrowRepaid.fromJson(Map<String, Object?> json) => BorrowRepaid(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    borrowId: json['borrowId']! as String,
    amountCents: json['amountCents']! as int,
  );
}

final class ImportBatchRecorded extends Op {
  const ImportBatchRecorded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.batchId,
    required this.source,
    required this.rangeStart,
    required this.rangeEnd,
    required this.rows,
    required this.newTxns,
    required this.merged,
    required this.issues,
    required this.rejectedReason,
  });

  final String batchId;
  final CaptureKind source;
  final DateTime rangeStart;
  final DateTime rangeEnd;
  final int rows;
  final int newTxns;
  final int merged;
  final int issues;
  final String? rejectedReason;

  @override
  OpKind get kind => OpKind.importBatchRecorded;

  @override
  Map<String, Object?> fields() => {
    'batchId': batchId,
    'source': source.name,
    'rangeStart': rangeStart.toIso8601String(),
    'rangeEnd': rangeEnd.toIso8601String(),
    'rows': rows,
    'newTxns': newTxns,
    'merged': merged,
    'issues': issues,
    'rejectedReason': rejectedReason,
  };

  factory ImportBatchRecorded.fromJson(Map<String, Object?> json) =>
      ImportBatchRecorded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        batchId: json['batchId']! as String,
        source: CaptureKind.values.byName(json['source']! as String),
        rangeStart: _time(json, 'rangeStart'),
        rangeEnd: _time(json, 'rangeEnd'),
        rows: json['rows']! as int,
        newTxns: json['newTxns']! as int,
        merged: json['merged']! as int,
        issues: json['issues']! as int,
        rejectedReason: json['rejectedReason'] as String?,
      );
}

/// 手动补记的一笔流水。账户只带账单里的写法，派生层负责归一与建号。
final class TxnAdded extends Op {
  const TxnAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountHint,
    required this.occurredAt,
    required this.amountCents,
    required this.direction,
    required this.flow,
    required this.counterparty,
    required this.description,
  });

  final String accountHint;
  final DateTime occurredAt;

  /// 恒为正数；方向由 [direction] 给出。
  final int amountCents;
  final Direction direction;

  /// 只允许 expense / income / excluded。
  final FlowKind flow;
  final String counterparty;
  final String description;

  @override
  OpKind get kind => OpKind.txnAdded;

  @override
  Map<String, Object?> fields() => {
    'accountHint': accountHint,
    'occurredAt': occurredAt.toIso8601String(),
    'amountCents': amountCents,
    'direction': direction.name,
    'flow': flow.name,
    'counterparty': counterparty,
    'description': description,
  };

  factory TxnAdded.fromJson(Map<String, Object?> json) => TxnAdded(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    accountHint: json['accountHint']! as String,
    occurredAt: _time(json, 'occurredAt'),
    amountCents: json['amountCents']! as int,
    direction: Direction.values.byName(json['direction']! as String),
    flow: FlowKind.values.byName(json['flow']! as String),
    counterparty: json['counterparty']! as String,
    description: json['description']! as String,
  );
}

/// 手动补记的一笔自己账户之间的资金转移。两条腿与补回义务都由派生层生成，
/// 证据里只留用户实际选的两个账户、金额与是否要补回。
final class TransferAdded extends Op {
  const TransferAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.fromAccountHint,
    required this.toAccountHint,
    required this.amountCents,
    required this.occurredAt,
    this.needsRepay = false,
  });

  final String fromAccountHint;
  final String toAccountHint;

  /// 恒为正数；方向由转出 / 转入决定。
  final int amountCents;
  final DateTime occurredAt;

  /// 转出方要补回：转出账户记待补入，转入账户记待补出。
  final bool needsRepay;

  @override
  OpKind get kind => OpKind.transferAdded;

  @override
  Map<String, Object?> fields() => {
    'fromAccountHint': fromAccountHint,
    'toAccountHint': toAccountHint,
    'amountCents': amountCents,
    'occurredAt': occurredAt.toIso8601String(),
    'needsRepay': needsRepay,
  };

  factory TransferAdded.fromJson(Map<String, Object?> json) => TransferAdded(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    fromAccountHint: json['fromAccountHint']! as String,
    toAccountHint: json['toAccountHint']! as String,
    amountCents: json['amountCents']! as int,
    occurredAt: _time(json, 'occurredAt'),
    needsRepay: json['needsRepay'] as bool? ?? false,
  );
}

/// 用户把已有的某一笔流水标成资金转移。这笔流水本身就是转移的一侧，
/// 另一侧与是否要补回由用户指定；派生层在对侧没有真实流水时补一条
/// 同组镜像腿，并保留原流水的单号等信息。
final class TxnTransferMarked extends Op {
  const TxnTransferMarked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
    this.fromAccountId,
    this.toAccountId,
    this.needsRepay = false,
  });

  final String txnId;

  /// 转出 / 转入账户。只标记状态、不设置补回时可以为空。
  final String? fromAccountId;
  final String? toAccountId;

  /// 转出方要补回：转出账户记待补入，转入账户记待补出。
  final bool needsRepay;

  @override
  OpKind get kind => OpKind.txnTransferMarked;

  @override
  Map<String, Object?> fields() => {
    'txnId': txnId,
    if (fromAccountId != null) 'fromAccountId': fromAccountId,
    if (toAccountId != null) 'toAccountId': toAccountId,
    'needsRepay': needsRepay,
  };

  factory TxnTransferMarked.fromJson(Map<String, Object?> json) =>
      TxnTransferMarked(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnId: json['txnId']! as String,
        fromAccountId: json['fromAccountId'] as String?,
        toAccountId: json['toAccountId'] as String?,
        needsRepay: json['needsRepay'] as bool? ?? false,
      );
}

/// 用户确认一组流水是同一笔。合并结果仍由派生层按字段显式程度算。
final class TxnMergeConfirmed extends Op {
  const TxnMergeConfirmed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
    this.keepTxnId,
  });

  final List<String> txnIds;

  /// 用户明确选择保留哪一笔。旧记录没有这个字段时按最早一条保留。
  final String? keepTxnId;

  @override
  OpKind get kind => OpKind.txnMergeConfirmed;

  @override
  Map<String, Object?> fields() => {
    'txnIds': txnIds,
    if (keepTxnId != null) 'keepTxnId': keepTxnId,
  };

  factory TxnMergeConfirmed.fromJson(Map<String, Object?> json) =>
      TxnMergeConfirmed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
        keepTxnId: json['keepTxnId'] as String?,
      );
}

/// 用户判定一组流水不是同一笔：各自保留，也不再提示疑似同一笔。
final class TxnMergeRejected extends Op {
  const TxnMergeRejected({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.txnMergeRejected;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TxnMergeRejected.fromJson(Map<String, Object?> json) =>
      TxnMergeRejected(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
      );
}

/// 用户确认几条流水属于同一次支付（订单 / 支付单 / 资金腿）。
final class PathLinked extends Op {
  const PathLinked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    this.orderTxnId,
    this.paymentTxnId,
    this.legTxnId,
  });

  final String? orderTxnId;
  final String? paymentTxnId;
  final String? legTxnId;

  @override
  OpKind get kind => OpKind.pathLinked;

  @override
  Map<String, Object?> fields() => {
    if (orderTxnId != null) 'orderTxnId': orderTxnId,
    if (paymentTxnId != null) 'paymentTxnId': paymentTxnId,
    if (legTxnId != null) 'legTxnId': legTxnId,
  };

  factory PathLinked.fromJson(Map<String, Object?> json) => PathLinked(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    orderTxnId: json['orderTxnId'] as String?,
    paymentTxnId: json['paymentTxnId'] as String?,
    legTxnId: json['legTxnId'] as String?,
  );
}

/// 微信转账页面/通知观察到的生命周期证据。转账身份由来源 raw 与转账时间
/// 决定；这里只存身份字段与状态，匹配在派生层实时计算。
final class WechatTransferEvent extends Op {
  const WechatTransferEvent({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.eventKind,
    required this.direction,
    required this.counterparty,
    required this.occurredAt,
    required this.sourceRawId,
    required this.parserVersion,
    this.amountCents,
    this.accountHint,
    this.accountInferred = false,
    this.timeInferred = false,
  });

  /// 与 `Op.kind` 同名会冲突，Dart 字段用 eventKind；JSON 键也是 eventKind。
  final WechatTransferEventKind eventKind;
  final WechatTransferDirection direction;

  /// 详情页可能只有状态没有金额。
  final int? amountCents;
  final String counterparty;

  /// 转账时间；意图页用观察时刻。
  final DateTime occurredAt;
  final String? accountHint;

  /// 账户来自裸「零钱」行，不是「付款方式」标签。
  final bool accountInferred;

  /// 支付成功页没有转账时间，先用观察时刻占位；详情页到达后校正。
  final bool timeInferred;

  /// 首次观察到这笔转账的原始记录 id，同时也是 transferId。
  final String sourceRawId;
  final int parserVersion;

  @override
  OpKind get kind => OpKind.wechatTransferEvent;

  @override
  Map<String, Object?> fields() => {
    'eventKind': eventKind.name,
    'direction': direction.name,
    if (amountCents != null) 'amountCents': amountCents,
    'counterparty': counterparty,
    'occurredAt': occurredAt.toIso8601String(),
    if (accountHint != null) 'accountHint': accountHint,
    'accountInferred': accountInferred,
    if (timeInferred) 'timeInferred': true,
    'sourceRawId': sourceRawId,
    'parserVersion': parserVersion,
  };

  factory WechatTransferEvent.fromJson(Map<String, Object?> json) =>
      WechatTransferEvent(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        eventKind: WechatTransferEventKind.values.byName(
          json['eventKind']! as String,
        ),
        direction: WechatTransferDirection.values.byName(
          json['direction']! as String,
        ),
        amountCents: json['amountCents'] as int?,
        counterparty: json['counterparty']! as String,
        occurredAt: _time(json, 'occurredAt'),
        accountHint: json['accountHint'] as String?,
        accountInferred: json['accountInferred'] as bool? ?? false,
        timeInferred: json['timeInferred'] as bool? ?? false,
        sourceRawId: json['sourceRawId']! as String,
        parserVersion: json['parserVersion']! as int,
      );
}

/// 用户把一条没有身份的状态事件指到某笔待确认转账。
final class WechatTransferMatched extends Op {
  const WechatTransferMatched({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.sourceRawId,
    required this.transferId,
  });

  final String sourceRawId;
  final String transferId;

  @override
  OpKind get kind => OpKind.wechatTransferMatched;

  @override
  Map<String, Object?> fields() => {
    'sourceRawId': sourceRawId,
    'transferId': transferId,
  };

  factory WechatTransferMatched.fromJson(Map<String, Object?> json) =>
      WechatTransferMatched(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        sourceRawId: json['sourceRawId']! as String,
        transferId: json['transferId']! as String,
      );
}

/// 用户给某笔转账指定出账账户（含未确认账户的补选）。
final class WechatTransferAccountAssigned extends Op {
  const WechatTransferAccountAssigned({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.transferId,
    required this.accountHint,
  });

  final String transferId;
  final String accountHint;

  @override
  OpKind get kind => OpKind.wechatTransferAccountAssigned;

  @override
  Map<String, Object?> fields() => {
    'transferId': transferId,
    'accountHint': accountHint,
  };

  factory WechatTransferAccountAssigned.fromJson(Map<String, Object?> json) =>
      WechatTransferAccountAssigned(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        transferId: json['transferId']! as String,
        accountHint: json['accountHint']! as String,
      );
}

/// 用户放弃一条无法匹配的状态事件。
final class WechatTransferIgnored extends Op {
  const WechatTransferIgnored({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.sourceRawId,
  });

  final String sourceRawId;

  @override
  OpKind get kind => OpKind.wechatTransferIgnored;

  @override
  Map<String, Object?> fields() => {'sourceRawId': sourceRawId};

  factory WechatTransferIgnored.fromJson(Map<String, Object?> json) =>
      WechatTransferIgnored(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        sourceRawId: json['sourceRawId']! as String,
      );
}

/// 用户判定这几条流水不是同一次支付：不再自动把它们配成路径。
final class PathRejected extends Op {
  const PathRejected({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.pathRejected;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory PathRejected.fromJson(Map<String, Object?> json) => PathRejected(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnIds: _strings(json['txnIds']),
  );
}
