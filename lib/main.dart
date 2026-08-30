import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'src/log/app_log.dart';
import 'src/state/recognition_controller.dart';
import 'src/ui/recognition_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Capture debugPrint output + framework/uncaught errors into AppLog so
  // the in-app settings log window shows what is actually happening.
  AppLog.installHooks();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const RslSignApp());
}

/// RSL Sign — Russian Sign Language gesture-to-text for quick offline
/// communication (deaf/hard-of-hearing users, e.g. a taxi driver showing
/// signs to a hearing passenger).
class RslSignApp extends StatelessWidget {
  const RslSignApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<RecognitionController>(
          create: (_) => RecognitionController(),
        ),
        ChangeNotifierProvider<AppLog>.value(value: AppLog.instance),
      ],
      child: MaterialApp(
        title: 'RSL Sign',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.teal,
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
        ),
        home: const RecognitionScreen(),
      ),
    );
  }
}
