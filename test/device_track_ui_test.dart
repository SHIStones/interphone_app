import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';
import 'package:interphone_app/domain/map_models.dart';
import 'package:interphone_app/domain/telemetry.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/map_store.dart';
import 'package:interphone_app/ui/home.dart';

import 'support/fake_ble.dart';

void main() {
  testWidgets('explicit simulator injects and clears Tatan device tracks', (
    tester,
  ) async {
    final state = AppState(FakeBle(), ticking: false);
    final maps = MapStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfilePage(state: state, maps: maps),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('simulate-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('simulate-tatan-tracks')));
    await tester.pumpAndSettle();

    expect(state.records.keys.toSet(), {
      'FEED0001',
      'FEED0002',
      'FEED0003',
      'FEED0004',
    });
    expect(state.records['FEED0001']!.latitude, closeTo(38.000807, 0.001));
    expect(state.records['FEED0001']!.longitude, closeTo(114.484182, 0.001));
    final stats = state.receptionStatsOf('FEED0001');
    expect(stats.total, 361);
    expect(stats.lastMinute, 6);
    expect(stats.successPerMinute, 100);
    final tracks = state.trackStore.searchTracks(
      'FEED0001',
      from: DateTime.now().subtract(const Duration(hours: 2)),
      to: DateTime.now(),
    );
    expect(
      tracks.fold<int>(0, (count, track) => count + track.points.length),
      361,
    );

    await tester.tap(find.byKey(const Key('simulate-entry')));
    await tester.pumpAndSettle();
    final clearSimulation = find.text('清除模拟设备');
    await tester.ensureVisible(clearSimulation);
    await tester.tap(clearSimulation);
    await tester.pumpAndSettle();
    expect(state.records, isEmpty);
    expect(state.receptionStatsOf('FEED0001').total, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });

  testWidgets('restored local gateway is not shown as LoRa reception', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(FakeBle(), ticking: false);
    final maps = MapStore();
    final gateway = DeviceRecord.fromJson({
      'ID': 'AABBCCDD',
      'Time': '2026-12-18 12:00:00',
      'lat': 0,
      'lon': 0,
      'battery': 100,
      'RSSI': 0,
      'SNR': 0,
      'slot': 1,
      'sos': 0,
      'lora_tx': {'started': 6, 'done': 6, 'failed': 0},
    }, DateTime(2026, 12, 18, 12));
    state.records[gateway.id] = gateway;
    state.packets[gateway.id] = 6;
    expect(state.localId, isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeviceRow(device: gateway, state: state, onTap: () {}),
        ),
      ),
    );
    expect(find.textContaining('自身 BLE 上报不计入 LoRa 收到数'), findsOneWidget);
    expect(find.text('收到 1 次'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: DeviceDetails(
          state: state,
          maps: maps,
          id: gateway.id,
          renderTiles: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('LoRa 接收统计'), findsOneWidget);
    expect(find.textContaining('本机网关的 BLE 周期状态上报不是 LoRa 接收记录'), findsOneWidget);
    expect(find.text('累计收到'), findsNothing);
    expect(find.textContaining('1 分钟成功率'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });

  testWidgets(
    'Tatan position mode records tracks and restores phone position',
    (tester) async {
      tester.view.physicalSize = const Size(440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState(FakeBle(), ticking: false)
        ..phoneLatitude = 37.5
        ..phoneLongitude = 114.5
        ..phonePositionAt = DateTime(2026, 12, 18, 9);
      final maps = MapStore();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfilePage(state: state, maps: maps),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('simulate-entry')));
      await tester.pumpAndSettle();
      final interval = find.byKey(const Key('simulate-position-interval'));
      await tester.ensureVisible(interval);
      await tester.enterText(interval, '1');
      final phoneSwitch = find.byKey(const Key('simulate-phone-position'));
      await tester.ensureVisible(phoneSwitch);
      await tester.tap(phoneSwitch);
      await tester.pumpAndSettle();
      final toggle = find.byKey(const Key('simulate-position-toggle'));
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();

      final firstPosition = state.records['FEED0002']!;
      expect(firstPosition.latitude, inInclusiveRange(37.98, 38.02));
      expect(firstPosition.longitude, inInclusiveRange(114.47, 114.50));
      expect(state.phonePositionSimulated, isTrue);
      expect(state.phoneLatitude, closeTo(37.9873, 0.001));

      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('正在运行：已更新 2 次'), findsOneWidget);
      expect(
        state.records['FEED0002']!.latitude,
        isNot(firstPosition.latitude),
      );
      expect(state.phoneLatitude, isNot(firstPosition.latitude));
      expect(
        state.trackStore
            .searchTracks(
              'FEED0002',
              from: DateTime.now().subtract(const Duration(minutes: 1)),
              to: DateTime.now().add(const Duration(seconds: 1)),
            )
            .single
            .points,
        hasLength(2),
      );

      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(state.phonePositionSimulated, isFalse);
      expect(state.phoneLatitude, 37.5);
      expect(state.phoneLongitude, 114.5);
      expect(
        state.records.keys,
        containsAll(['FEED0001', 'FEED0003', 'FEED0004']),
      );

      Navigator.of(tester.element(find.byKey(const Key('simulate-entry'))))
          .pop();
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
    },
  );

  testWidgets('searches, draws and confirms deletion of device history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final state = AppState(FakeBle(), ticking: false)
      ..loraPeriodMilliseconds = 10000;
    final maps = MapStore();
    DeviceRecord point(int secondsAgo, double latitude, double longitude) =>
        DeviceRecord.fromJson({
          'ID': 'AABBCCDD',
          'Time': '2026-12-17 12:00:00',
          'lat': latitude,
          'lon': longitude,
          'battery': 100,
          'RSSI': -60,
          'SNR': 8,
          'slot': 1,
          'sos': 0,
        }, now.subtract(Duration(seconds: secondsAgo)));
    final gateway = DeviceRecord.fromJson({
      'ID': '11223344',
      'Time': '2026-12-17 12:00:00',
      'lat': 0,
      'lon': 0,
      'battery': 100,
      'RSSI': 0,
      'SNR': 0,
      'slot': 0,
      'sos': 0,
    }, now);
    state.injectSimulatedReports([
      gateway,
      point(30, 38.0001, 114.4841),
      point(20, 38.0008, 114.4848),
      point(10, 38.0014, 114.4856),
    ]);
    final storedTrack = state.trackStore
        .searchTracks(
          'AABBCCDD',
          from: DateTime(now.year, now.month, now.day),
          to: now,
        )
        .single;
    final secondPoint = storedTrack.points[1];
    final secondPointTime =
        '${secondPoint.receivedAt.year.toString().padLeft(4, '0')}-'
        '${secondPoint.receivedAt.month.toString().padLeft(2, '0')}-'
        '${secondPoint.receivedAt.day.toString().padLeft(2, '0')} '
        '${secondPoint.receivedAt.hour.toString().padLeft(2, '0')}:'
        '${secondPoint.receivedAt.minute.toString().padLeft(2, '0')}:'
        '${secondPoint.receivedAt.second.toString().padLeft(2, '0')}';

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: DeviceDetails(
          state: state,
          maps: maps,
          id: 'AABBCCDD',
          renderTiles: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('LoRa 接收统计'), findsOneWidget);
    expect(find.text('累计收到'), findsOneWidget);
    expect(find.text('近 1 分钟'), findsOneWidget);
    expect(find.text('近 1 小时'), findsOneWidget);
    expect(find.textContaining('1 分钟成功率  50.0%'), findsOneWidget);
    await tester.tap(find.byKey(const Key('device-track-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-start-time')));
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text('确定'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('track-results')), findsOneWidget);
    expect(find.byKey(const Key('track-point-row-1-1')), findsOneWidget);
    expect(find.byKey(const Key('track-point-row-1-2')), findsOneWidget);
    expect(find.text('点位 1'), findsOneWidget);
    expect(find.textContaining(secondPointTime), findsOneWidget);
    expect(find.byType(PolylineLayer), findsNothing);
    await tester.tap(find.byKey(const Key('track-show-all-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('selected-track-summary')), findsOneWidget);
    expect(find.byType(PolylineLayer), findsOneWidget);
    final mapMarkers = tester
        .widget<MarkerLayer>(find.byType(MarkerLayer))
        .markers
        .map((marker) => marker.key);
    expect(
      mapMarkers,
      containsAll(const [
        ValueKey<String>('track-point-marker-1'),
        ValueKey<String>('track-point-marker-2'),
        ValueKey<String>('track-point-marker-3'),
      ]),
    );
    expect(find.byKey(const Key('track-point-label-1')), findsOneWidget);
    expect(find.text('开始'), findsOneWidget);
    expect(find.text('结束'), findsOneWidget);

    await tester.tap(find.byKey(const Key('device-track-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-point-row-1-2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('已定位到点位 2'), findsOneWidget);
    expect(
      tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera
          .center,
      sourcePosition(secondPoint.position, maps.source.gcj02),
    );
    expect(
      tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera
          .zoom,
      20,
    );
    expect(
      find.byKey(const Key('selected-track-point-marker')),
      findsOneWidget,
    );
    expect(find.text('点位 2'), findsWidgets);

    await tester.tap(find.byKey(const Key('device-track-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-show-all-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('selected-track-point-marker')), findsNothing);
    expect(
      tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera
          .zoom,
      lessThan(20),
    );

    await tester.tap(find.byKey(const Key('device-track-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('track-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除这段轨迹'));
    await tester.pumpAndSettle();
    expect(find.text('删除这段轨迹？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 点'), findsWidgets);

    await tester.tap(find.byTooltip('删除这段轨迹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除轨迹'));
    await tester.pumpAndSettle();
    expect(find.text('所选时间内没有有效轨迹点'), findsOneWidget);
    expect(find.byType(PolylineLayer), findsNothing);
    expect(state.receptionStatsOf('AABBCCDD').total, 3);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });
}
