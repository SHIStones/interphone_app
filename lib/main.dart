import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'services/app_state.dart';
import 'services/ble_link.dart';
import 'services/map_store.dart';
import 'services/track_store.dart';
import 'ui/home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final state = AppState(
    ReactiveBleLink(),
    autoReadLoraPeriod: true,
    trackStore: TrackStore.persistent('${support.path}/device_tracks.sqlite3'),
  );
  final maps = MapStore();
  await state.initialize();
  await maps.initialize(Directory('${support.path}/maps'));
  runApp(InterphoneApp(state: state, maps: maps));
}

class InterphoneApp extends StatefulWidget {
  const InterphoneApp({
    super.key,
    required this.state,
    required this.maps,
    this.renderTiles = true,
  });
  final AppState state;
  final MapStore maps;
  final bool renderTiles;
  @override
  State<InterphoneApp> createState() => _InterphoneAppState();
}

class _InterphoneAppState extends State<InterphoneApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(widget.state.ble.stopScan());
      widget.maps.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '同行对讲',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh'),
    supportedLocales: const [Locale('zh')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF496591),
        surface: const Color(0xFFF8F9FD),
      ),
      scaffoldBackgroundColor: const Color(0xFFF8F9FD),
      fontFamilyFallback: const [
        'Noto Sans CJK SC',
        'Microsoft YaHei',
        'PingFang SC',
      ],
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFB2C8F6),
        foregroundColor: Color(0xFF1D293D),
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontFamilyFallback: [
            'Noto Sans CJK SC',
            'Microsoft YaHei',
            'PingFang SC',
          ],
          fontSize: 22,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1D293D),
        ),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Color(0xFFF8F9FD),
        indicatorColor: Color(0xFFDDE7FC),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0xFFDFE4ED),
        thickness: 1,
      ),
    ),
    home: AppHome(
      state: widget.state,
      maps: widget.maps,
      renderTiles: widget.renderTiles,
    ),
  );
}
