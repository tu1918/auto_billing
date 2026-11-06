import 'dart:io';

import 'package:flowledger/app/cli.dart';

Future<void> main(List<String> args) async {
  final output = await runCli(args);
  stdout.writeln(output);
  if (output.startsWith('用法：')) exitCode = 64;
}
