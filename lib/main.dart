import 'dart:async';

import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/unity_ads_service.dart';
import 'theme/app_theme.dart';

void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = FlutterError.presentError;
      // Unity Ads: fail-soft, startup block nahi karta. Placeholder
      // IDs par no-op hai (lib/config/ads_config.dart dekhen).
      unawaited(UnityAdsService.init());
      runApp(const NigraanNewspaperStudioApp());
    },
    (error, stack) {
      // Last-resort guard: an async failure must not kill the app.
      debugPrint('Unhandled async error: $error');
    },
  );
}

class NigraanNewspaperStudioApp extends StatelessWidget {
  const NigraanNewspaperStudioApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nigraan Newspaper Studio',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: const HomeScreen(),
    );
  }
}
