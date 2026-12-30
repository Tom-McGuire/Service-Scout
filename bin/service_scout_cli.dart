import 'dart:io';

import 'package:service_scout/cli/service_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = ServiceScoutCliRunner();
  runner.installSignalHandlers();
  try {
    exitCode = await runner.run(args);
  } finally {
    await runner.disposeSignalHandlers();
  }
}
