import '../../core/clock.dart';
import '../../domain/model/bill_password.dart';
import '../../ports/bill_password_store.dart';

/// 解压码的读写入口：采集侧记码，导入侧按「先绑定后分桶」的顺序取候选码。
final class BillPasswords {
  BillPasswords({
    required this.store,
    required this.clock,
    BillPasswordBook? initial,
  }) : _book = initial ?? BillPasswordBook.empty();

  final BillPasswordStore store;
  final Clock clock;
  BillPasswordBook _book;

  BillPasswordBook get book => _book;

  Future<void> load() async {
    _book = await store.load();
  }

  /// 记下采集到的码：同码只留一条，每个平台保留最近的一批。
  Future<BillPasswordBook> remember(
    BillPasswordPlatform platform,
    Iterable<String> codes, {
    DateTime? at,
    DateTime? requestedAt,
  }) async {
    final cleaned = [
      for (final code in codes)
        if (code.trim().length >= 4) code.trim(),
    ];
    if (cleaned.isEmpty) return _book;

    final next = _book.withCodes(
      platform,
      cleaned,
      at: at ?? clock.now(),
      requestedAt: requestedAt,
    );
    _book = next;
    await store.save(next);
    return next;
  }

  /// 手填的码：不知道申请时间，只记记录时间。
  Future<BillPasswordBook> add(BillPasswordPlatform platform, String code) =>
      remember(platform, [code]);

  Future<void> rename(
    BillPasswordPlatform platform, {
    required String from,
    required String to,
  }) async {
    final next = _book.rename(platform, from: from, to: to);
    if (identical(next, _book)) return;
    _book = next;
    await store.save(next);
  }

  Future<void> remove(BillPasswordPlatform platform, String code) async {
    final next = _book.remove(platform, code);
    _book = next;
    await store.save(next);
  }

  /// 这个码有没有打开过压缩包；界面上用来标「已使用」。
  bool isUsed(String code) => _book.isUsed(code);

  /// 记下「这个码打开了这个包」，下次同一个包先试它。
  Future<void> bind({required String archiveKey, required String code}) async {
    if (code.isEmpty || _book.boundCode(archiveKey) == code) return;
    final next = _book.withBinding(archiveKey, code);
    _book = next;
    await store.save(next);
  }

  /// 解压时要依次试的码：绑定过的第一个，然后是该平台桶里最新的。
  List<String> candidatesFor(
    BillPasswordPlatform platform, {
    String? archiveKey,
  }) {
    final candidates = <String>[];
    final bound = archiveKey == null ? null : _book.boundCode(archiveKey);
    if (bound != null && bound.isNotEmpty) candidates.add(bound);
    for (final code in _book.codesFor(platform)) {
      if (!candidates.contains(code)) candidates.add(code);
    }
    return candidates;
  }
}
