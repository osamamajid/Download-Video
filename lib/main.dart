import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'providers/download_provider.dart';
import 'providers/settings_provider.dart';
import 'screens/app_shell.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VideoDownloaderApp());
}

class VideoDownloaderApp extends StatelessWidget {
  const VideoDownloaderApp({super.key, this.settings, this.downloads});

  /// Tests pass their own providers; the app makes its own.
  final SettingsProvider? settings;
  final DownloadProvider Function(String serverUrl)? downloads;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsProvider>(create: (_) => settings ?? SettingsProvider()),
        ChangeNotifierProxyProvider<SettingsProvider, DownloadProvider>(
          create: (ctx) {
            final url = ctx.read<SettingsProvider>().serverUrl;
            return downloads?.call(url) ?? DownloadProvider(serverUrl: url);
          },
          update: (_, s, d) {
            d!.notificationsEnabled = s.notifications;
            // Not during build: changing the server refreshes and notifies.
            if (s.loaded && s.serverUrl != d.serverUrl) Future.microtask(() => d.setServerUrl(s.serverUrl));
            return d;
          },
        ),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, s, _) => MaterialApp(
          title: 'تحميل الفيديوهات',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(s.palette),
          darkTheme: AppTheme.dark(s.palette),
          themeMode: s.themeMode,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const AppShell(),
        ),
      ),
    );
  }
}
