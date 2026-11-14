import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';

void main() {
  test('忽略与恢复只改本地偏好，幂等且可重复恢复', () async {
    final store = MemoryAccountPrefsStore();
    final prefs = AccountPrefsUseCase(store: store);

    expect(await prefs.loadIgnored(), isEmpty);

    expect(await prefs.setIgnored('acct:抖音余额', ignored: true), {
      'acct:抖音余额',
    });
    expect(await prefs.setIgnored('acct:抖音零钱', ignored: true), {
      'acct:抖音余额',
      'acct:抖音零钱',
    });
    expect(await prefs.setIgnored('acct:抖音余额', ignored: true), {
      'acct:抖音余额',
      'acct:抖音零钱',
    });

    expect(await prefs.setIgnored('acct:抖音余额', ignored: false), {
      'acct:抖音零钱',
    });
    expect(await prefs.setIgnored('acct:不存在', ignored: false), {
      'acct:抖音零钱',
    });
  });
}
