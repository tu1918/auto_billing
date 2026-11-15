import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_password_feedback.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/ports/bill_password_notifier.dart';

final class RecordingBillPasswordNotifier implements BillPasswordNotifier {
  final notices = <({String title, String body})>[];
  bool result = true;

  @override
  Future<bool> notify({required String title, required String body}) async {
    notices.add((title: title, body: body));
    return result;
  }
}

void main() {
  test('通知里包含识别到的码、导入的包与匹配的历史包', () async {
    final notifier = RecordingBillPasswordNotifier();
    final posted = await BillPasswordFeedback(notifier: notifier).notify(
      platform: BillPasswordPlatform.alipay,
      codes: ['AB12CD', '345678'],
      unpack: const BillAutoUnpackReport(
        imported: [
          BillAutoUnpackItem(fileName: '支付宝交易明细.zip', newTxns: 3, merged: 1),
        ],
      ),
      matched: const BillArchiveRecoveryReport(files: ['历史支付宝账单.zip']),
    );

    expect(posted, isTrue);
    expect(notifier.notices.single.title, '识别到 2 个解压码');
    final body = notifier.notices.single.body;
    expect(body, contains('AB12CD、345678'));
    expect(body, contains('支付宝交易明细.zip'));
    expect(body, contains('新增 3 笔，合并 1 笔'));
    expect(body, contains('历史支付宝账单.zip'));
  });

  test('自动解压关闭时只说明进了哪个桶', () async {
    final notifier = RecordingBillPasswordNotifier();

    await BillPasswordFeedback(notifier: notifier).notify(
      platform: BillPasswordPlatform.wechat,
      codes: ['035826'],
      autoUnpack: false,
    );

    final body = notifier.notices.single.body;
    expect(notifier.notices.single.title, '识别到 1 个解压码');
    expect(body, contains('035826'));
    expect(body, contains('自动解压已关闭'));
    expect(body, contains('微信解压码桶'));
  });

  test('没有可导入或匹配的包时说明原因', () async {
    final notifier = RecordingBillPasswordNotifier();

    await BillPasswordFeedback(notifier: notifier)
        .notify(platform: BillPasswordPlatform.alipay, codes: ['AB12CD']);

    expect(notifier.notices.single.body, contains('暂无可导入或匹配的压缩包'));
  });

  test('通知实现失败时照常返回 false', () async {
    final notifier = RecordingBillPasswordNotifier()..result = false;

    final posted = await BillPasswordFeedback(notifier: notifier)
        .notify(platform: BillPasswordPlatform.other, codes: ['123456']);

    expect(posted, isFalse);
  });
}
