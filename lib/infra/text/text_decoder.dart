import 'dart:convert';

import 'package:enough_convert/gbk.dart';

/// 账单 CSV 的编码不统一：微信是 UTF-8（可能带 BOM），支付宝是 GBK。
String decodeCsvBytes(List<int> bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3));
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return gbk.decode(bytes);
  }
}
