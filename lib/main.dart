import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'data/library_store.dart';
import 'data/release_update.dart';
import 'platform/native_bridge.dart';
import 'ui/shell.dart';
import 'ui/common.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!NativeBridge.isWindows) {
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
  runApp(const Bootstrap());
}

class Bootstrap extends StatefulWidget {
  const Bootstrap({super.key});
  @override
  State<Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<Bootstrap> {
  late Future<AppState> future;
  AppState? _state;
  @override
  void initState() {
    super.initState();
    future = load();
  }

  Future<AppState> load() async {
    MediaKit.ensureInitialized();
    await _loadInstalledVersion();
    final state = AppState(
      await SharedPreferences.getInstance(),
      await LibraryStore.open(),
    );
    _state = state;
    await state.restoreSession();
    await state.updater.initialize();
    unawaited(state.updater.checkOnLaunch());
    return state;
  }
  @override
  void dispose() {
    _state?.dispose();
    super.dispose();
  }

  Future<void> _loadInstalledVersion() async {
    if (NativeBridge.isWindows) return;
    try {
      final info = await NativeBridge.appVersion();
      final name = info?['versionName'];
      final rawCode = info?['versionCode'];
      final code = rawCode is int ? rawCode : int.tryParse('$rawCode');
      if (name is String && code != null) {
        final installed = ReleaseVersion.fromNameAndBuild(name, code);
        if (installed != null) ReleaseVersion.current = installed;
      }
    } on PlatformException {
      // Keep the platform's compiled fallback if package metadata is absent.
    } on MissingPluginException {
      // Non-Android hosts do not provide the platform channel.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AppState>(
    future: future,
    builder: (context, s) {
      if (s.hasData) return QingyingApp(state: s.data!);
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: s.hasError
              ? EmptyView(
                  title: '启动未完成',
                  description: readableError(s.error!),
                  action: FilledButton(
                    onPressed: () => setState(() => future = load()),
                    child: const Text('重试'),
                  ),
                )
              : const Center(child: CircularProgressIndicator()),
        ),
      );
    },
  );
}

class QingyingApp extends StatelessWidget {
  final AppState state;
  const QingyingApp({super.key, required this.state});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) => AppScope(
      state: state,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: '清影',
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: state.dark ? ThemeMode.dark : ThemeMode.light,
        navigatorObservers: [routeObserver],
        home: const HomeShell(),
      ),
    ),
  );
}
