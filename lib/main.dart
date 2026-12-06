import 'package:flutter/material.dart';

import 'import/layers.dart';
import 'screens/map_screen.dart';
import 'services/db.dart';
import 'services/settings.dart';
import 'services/storage.dart';

const brandOrange = Color(0xFFF26A1B);
const brandDark = Color(0xFF3A2414);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Storage.init();
  await AppSettings.I.init();
  await LayerStore.load();
  await Db.db;
  Db.project = AppSettings.I.activeProject ?? 0;
  runApp(const SurveyApp());
}

class SurveyApp extends StatelessWidget {
  const SurveyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: brandOrange,
      primary: brandOrange,
    );
    return MaterialApp(
      title: 'Survey Kang Heri',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: brandOrange,
          foregroundColor: Colors.white,
        ),
      ),
      home: const MapScreen(),
    );
  }
}
