import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'app/app.dart';
import 'ui/widgets/glass_effect.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (packageLiquidGlass) {
    await LiquidGlassWidgets.initialize();
  }
  runApp(
    packageLiquidGlass
        ? LiquidGlassWidgets.wrap(
            brightnessResolver: Theme.maybeBrightnessOf,
            child: const FlowLedgerApp(),
          )
        : const FlowLedgerApp(),
  );
}
