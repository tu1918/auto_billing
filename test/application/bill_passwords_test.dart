import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/infra/store/file_bill_password_store.dart';
import 'package:flowledger/ports/bill_password_store.dart';

final t0 = DateTime(2026, 11, 15, 9);

final class FixedClock implements Clock {
  FixedClock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();
  int saveCount = 0;

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async {
    book = next;
    saveCount++;
  }
}

void main() {
  test('记下的码落盘，并按平台分桶读取', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));

    await passwords.remember(BillPasswordPlatform.alipay, ['123456']);
    await passwords.remember(BillPasswordPlatform.wechat, ['654321']);

    expect(store.saveCount, 2);
    expect(passwords.candidatesFor(BillPasswordPlatform.alipay), ['123456']);
    expect(passwords.candidatesFor(BillPasswordPlatform.wechat), ['654321']);
  });

  test('没有有效码时不写盘', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));

    await passwords.remember(BillPasswordPlatform.alipay, ['', '12']);

    expect(store.saveCount, 0);
  });

  test('绑定用过的码后，同一个包优先试它', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));
    await passwords.remember(BillPasswordPlatform.alipay, ['111111', '222222']);

    await passwords.bind(archiveKey: 'alipay:bill.zip:100', code: '111111');

    expect(
      passwords.candidatesFor(
        BillPasswordPlatform.alipay,
        archiveKey: 'alipay:bill.zip:100',
      ),
      ['111111', '222222'],
    );
  });

  test('绑定过的码不在桶里时也不会漏掉', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));

    await passwords.bind(archiveKey: 'alipay:bill.zip:100', code: '999999');

    expect(
      passwords.candidatesFor(
        BillPasswordPlatform.alipay,
        archiveKey: 'alipay:bill.zip:100',
      ),
      ['999999'],
    );
  });

  test('手动添加的码进对应的桶', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));

    await passwords.add(BillPasswordPlatform.jd, '888888');

    expect(passwords.candidatesFor(BillPasswordPlatform.jd), ['888888']);
    expect(store.book.codesFor(BillPasswordPlatform.jd), ['888888']);
  });

  test('手动改码会落盘并同步绑定', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));
    await passwords.remember(BillPasswordPlatform.alipay, ['111111']);
    await passwords.bind(archiveKey: 'alipay:a.zip:1', code: '111111');

    await passwords.rename(
      BillPasswordPlatform.alipay,
      from: '111111',
      to: '222222',
    );

    expect(passwords.candidatesFor(BillPasswordPlatform.alipay), ['222222']);
    expect(store.book.boundCode('alipay:a.zip:1'), '222222');
  });

  test('手动删码只动桶，不影响其他平台', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));
    await passwords.remember(BillPasswordPlatform.alipay, ['111111']);
    await passwords.remember(BillPasswordPlatform.wechat, ['111111']);

    await passwords.remove(BillPasswordPlatform.alipay, '111111');

    expect(store.book.codesFor(BillPasswordPlatform.alipay), isEmpty);
    expect(store.book.codesFor(BillPasswordPlatform.wechat), ['111111']);
  });

  test('记码时一并保存申请时间，已使用的码能被认出来', () async {
    final store = MemoryBillPasswordStore();
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));
    final requestedAt = t0.subtract(const Duration(days: 7));

    await passwords.remember(
      BillPasswordPlatform.wechat,
      ['123456'],
      requestedAt: requestedAt,
    );
    await passwords.bind(archiveKey: 'wechat:a.zip:1', code: '123456');

    final item = store.book.passwords.single;
    expect(item.requestedAt, requestedAt);
    expect(passwords.isUsed('123456'), isTrue);
    expect(passwords.isUsed('999999'), isFalse);
  });

  test('启动时读回之前存的码', () async {
    final store = MemoryBillPasswordStore()
      ..book = BillPasswordBook.empty().withCodes(
        BillPasswordPlatform.alipay,
        ['123456'],
        at: t0,
      );
    final passwords = BillPasswords(store: store, clock: FixedClock(t0));

    await passwords.load();

    expect(passwords.candidatesFor(BillPasswordPlatform.alipay), ['123456']);
  });

  test('文件存放在应用私有目录，读回与写入一致', () async {
    final dir = await Directory.systemTemp.createTemp('bill_passwords_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = FileBillPasswordStore(directory: dir);

    expect((await store.load()).passwords, isEmpty);

    final book = BillPasswordBook.empty()
        .withCodes(BillPasswordPlatform.alipay, ['123456'], at: t0)
        .withBinding('alipay:a.zip:1', '123456');
    await store.save(book);

    final restored = await store.load();
    expect(restored.codesFor(BillPasswordPlatform.alipay), ['123456']);
    expect(restored.boundCode('alipay:a.zip:1'), '123456');
  });
}
