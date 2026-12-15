import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'data/sync_key.dart';
import 'firebase_options.dart';
import 'home_widget/background.dart';
import 'screens/home_screen.dart';
import 'screens/sync_key_screen.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  final key = await SyncKey.load();
  runApp(TaskflowApp(syncKey: key));
  // Keeps the Android home screen widget fresh while the app is closed.
  scheduleWidgetRefresh().catchError(
    (Object e) => debugPrint('Could not schedule widget refresh: $e'),
  );
}

class TaskflowApp extends StatefulWidget {
  const TaskflowApp({super.key, this.syncKey});

  /// This device's saved sync key; null until it's been set up.
  final String? syncKey;

  @override
  State<TaskflowApp> createState() => _TaskflowAppState();
}

class _TaskflowAppState extends State<TaskflowApp> {
  late String? _key = widget.syncKey;

  @override
  Widget build(BuildContext context) {
    final key = _key;
    return MaterialApp(
      title: 'Taskflow',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      builder: compactSnackBars,
      home: key == null
          ? SyncKeySetupScreen(onConnected: (k) => setState(() => _key = k))
          : HomeScreen(
              key: ValueKey(key),
              uid: key,
              onSwitchKey: () => setState(() => _key = null),
            ),
    );
  }
}
