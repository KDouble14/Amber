import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'ui/about_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerAmberLicense();
  runApp(const ProviderScope(child: AmberApp()));
}
