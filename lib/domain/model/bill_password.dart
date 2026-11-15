/// 解压码按平台分桶的密码本。
///
/// 平台不会给「码属于哪份账单」的对应关系，所以只做两件事：每个平台一个桶
/// （同码去重、超出上限淘汰最旧的），以及「用过的码 ↔ 压缩包」的绑定。
enum BillPasswordPlatform { alipay, wechat, jd, meituan, douyin, pouch, other }

String billPasswordPlatformLabel(BillPasswordPlatform platform) =>
    switch (platform) {
      BillPasswordPlatform.alipay => '支付宝',
      BillPasswordPlatform.wechat => '微信',
      BillPasswordPlatform.jd => '京东',
      BillPasswordPlatform.meituan => '美团',
      BillPasswordPlatform.douyin => '抖音',
      BillPasswordPlatform.pouch => '小荷包',
      BillPasswordPlatform.other => '其他',
    };

final class BillPassword {
  const BillPassword({
    required this.code,
    required this.platform,
    required this.capturedAt,
    this.requestedAt,
  });

  final String code;
  final BillPasswordPlatform platform;

  /// 读到这个码的时间。
  final DateTime capturedAt;

  /// 页面 / 通知里写的「申请时间」；没读到或没识别出来时为空，
  /// 界面上退回显示 [capturedAt]。
  final DateTime? requestedAt;

  /// 申请时间优先，读不到时退回记录时间。
  DateTime get shownAt => requestedAt ?? capturedAt;

  Map<String, Object?> toJson() => {
    'code': code,
    'platform': platform.name,
    'capturedAt': capturedAt.toIso8601String(),
    if (requestedAt != null) 'requestedAt': requestedAt!.toIso8601String(),
  };

  static BillPassword? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final code = json['code'];
    final platform = json['platform'];
    final capturedAt = json['capturedAt'];
    if (code is! String || code.isEmpty) return null;
    if (platform is! String) return null;
    final at = capturedAt is String ? DateTime.tryParse(capturedAt) : null;
    if (at == null) return null;
    final kind = BillPasswordPlatform.values.asNameMap()[platform];
    if (kind == null) return null;
    final requested = json['requestedAt'];
    return BillPassword(
      code: code,
      platform: kind,
      capturedAt: at,
      requestedAt: requested is String ? DateTime.tryParse(requested) : null,
    );
  }
}

/// 不可变密码本：每次变更返回新实例，方便界面和采集侧共用同一份快照。
final class BillPasswordBook {
  BillPasswordBook({
    List<BillPassword> passwords = const [],
    Map<String, String> bindings = const {},
    this.maxPerPlatform = 20,
  }) : passwords = List.unmodifiable(passwords),
       bindings = Map.unmodifiable(bindings);

  factory BillPasswordBook.empty({int maxPerPlatform = 20}) =>
      BillPasswordBook(maxPerPlatform: maxPerPlatform);

  final List<BillPassword> passwords;

  /// `压缩包键 → 用过的码`。键里带平台、文件名与体积，包被换掉就不会误用旧码。
  final Map<String, String> bindings;

  final int maxPerPlatform;

  /// 该平台可试的码，最近的在前。
  List<String> codesFor(BillPasswordPlatform platform) => [
    for (final item in _sorted(platform)) item.code,
  ];

  /// 不分平台时依次可试的码：最近的在前，同一个码只留一次。
  List<String> get allCodes {
    final seen = <String>{};
    return [
      for (final item
          in [...passwords]..sort((a, b) {
            final byTime = b.capturedAt.compareTo(a.capturedAt);
            return byTime != 0 ? byTime : a.code.compareTo(b.code);
          }))
        if (seen.add(item.code)) item.code,
    ];
  }

  List<BillPassword> _sorted(BillPasswordPlatform platform) =>
      passwords.where((item) => item.platform == platform).toList()
        ..sort((a, b) {
          final byTime = b.capturedAt.compareTo(a.capturedAt);
          return byTime != 0 ? byTime : a.code.compareTo(b.code);
        });

  /// 记下一批码：同平台同码只留一条并刷新时间，每个平台只保留最新的
  /// [maxPerPlatform] 条。
  BillPasswordBook withCodes(
    BillPasswordPlatform platform,
    Iterable<String> codes, {
    required DateTime at,
    DateTime? requestedAt,
  }) {
    final next = [...passwords];
    for (final raw in codes) {
      final code = raw.trim();
      if (code.length < 4) continue;
      next.removeWhere(
        (item) => item.platform == platform && item.code == code,
      );
      next.add(
        BillPassword(
          platform: platform,
          code: code,
          capturedAt: at,
          requestedAt: requestedAt,
        ),
      );
    }

    final kept = <BillPassword>[];
    for (final kind in BillPasswordPlatform.values) {
      kept.addAll(_sortedOf(next, kind).take(maxPerPlatform));
    }
    return BillPasswordBook(
      passwords: kept,
      bindings: bindings,
      maxPerPlatform: maxPerPlatform,
    );
  }

  List<BillPassword> _sortedOf(
    List<BillPassword> source,
    BillPasswordPlatform platform,
  ) => source.where((item) => item.platform == platform).toList()
    ..sort((a, b) {
      final byTime = b.capturedAt.compareTo(a.capturedAt);
      return byTime != 0 ? byTime : a.code.compareTo(b.code);
    });

  String? boundCode(String archiveKey) => bindings[archiveKey];

  /// 这个码有没有打开过压缩包；界面上用来标「已使用」。
  bool isUsed(String code) => bindings.containsValue(code);

  /// 手改时用：同一个码改名，绑定表里指向它的记录一起改。
  /// 目标码已经在桶里时合并成一条，保留较新的时间。
  BillPasswordBook rename(
    BillPasswordPlatform platform, {
    required String from,
    required String to,
  }) {
    final code = to.trim();
    if (code.length < 4 || code == from) return this;
    final existing = passwords
        .where((item) => item.platform == platform && item.code == from)
        .firstOrNull;
    if (existing == null) return this;

    // 目标码已经在桶里时合并成一条，取较新的记录时间。
    final target = passwords
        .where((item) => item.platform == platform && item.code == code)
        .firstOrNull;
    final merged = BillPassword(
      platform: platform,
      code: code,
      capturedAt:
          target != null && target.capturedAt.isAfter(existing.capturedAt)
          ? target.capturedAt
          : existing.capturedAt,
      requestedAt: target?.requestedAt ?? existing.requestedAt,
    );
    final next = [
      for (final item in passwords)
        if (item.platform != platform ||
            (item.code != from && item.code != code))
          item,
      merged,
    ];
    return BillPasswordBook(
      passwords: next,
      bindings: {
        for (final entry in bindings.entries)
          entry.key: entry.value == from ? code : entry.value,
      },
      maxPerPlatform: maxPerPlatform,
    );
  }

  /// 手删时用：只从该平台的桶里移除，绑定保留（那个码确实打开过包）。
  BillPasswordBook remove(BillPasswordPlatform platform, String code) =>
      BillPasswordBook(
        passwords: [
          for (final item in passwords)
            if (item.platform != platform || item.code != code) item,
        ],
        bindings: bindings,
        maxPerPlatform: maxPerPlatform,
      );

  BillPasswordBook withBinding(String archiveKey, String code) =>
      BillPasswordBook(
        passwords: passwords,
        bindings: {...bindings, archiveKey: code},
        maxPerPlatform: maxPerPlatform,
      );

  Map<String, Object?> toJson() => {
    'passwords': [for (final item in passwords) item.toJson()],
    'bindings': bindings,
  };

  /// 坏数据一律当空：密码本是可重建的缓存，不值得因为一行坏 JSON 让导入失败。
  static BillPasswordBook fromJson(Object? json) {
    if (json is! Map) return BillPasswordBook.empty();
    final passwords = <BillPassword>[];
    final rawPasswords = json['passwords'];
    if (rawPasswords is List) {
      for (final item in rawPasswords) {
        final parsed = BillPassword.tryFromJson(item);
        if (parsed != null) passwords.add(parsed);
      }
    }
    final bindings = <String, String>{};
    final rawBindings = json['bindings'];
    if (rawBindings is Map) {
      for (final entry in rawBindings.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String &&
            key.isNotEmpty &&
            value is String &&
            value.isNotEmpty) {
          bindings[key] = value;
        }
      }
    }
    return BillPasswordBook(passwords: passwords, bindings: bindings);
  }
}
