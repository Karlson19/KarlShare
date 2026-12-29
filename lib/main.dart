import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/ks.dart';
import 'design/off.dart';
import 'screens/opening.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Onest',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  if (off('app')) return runApp(const ColoredBox(color: Color(0xFFABBDF4)));
  runApp(
    Opening<Ks>(
      start: Ks.start,
      app: KarlShareApp.new,
      hurry: (ks) => ks.calledFor,
    ),
  );
}
