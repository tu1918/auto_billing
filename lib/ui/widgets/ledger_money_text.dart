import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../theme/ledger_theme.dart';

final class LedgerMoneyText extends StatelessWidget {
  const LedgerMoneyText(
    this.cents, {
    super.key,
    this.prefix = '¥ ',
    this.obscured = false,
    this.size,
    this.color,
    this.weight = FontWeight.w700,
    this.textAlign,
  });

  final int cents;
  final String prefix;
  final bool obscured;
  final double? size;
  final Color? color;
  final FontWeight weight;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    return Text(
      obscured ? '$prefix••••••' : '$prefix${Money(cents)}',
      textAlign: textAlign,
      style: ledgerMoneyStyle(
        context,
        size: size,
        color: color,
        weight: weight,
      ),
    );
  }
}
