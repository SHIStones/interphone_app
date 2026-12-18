import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:interphone_app/domain/map_models.dart';
import 'package:interphone_app/domain/telemetry.dart';
import 'package:interphone_app/main.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/map_store.dart';
import 'package:interphone_app/ui/home.dart';
import 'package:interphone_app/ui/map_view.dart';
import 'package:interphone_app/ui/deleted_page.dart';

import 'support/fake_ble.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (font.existsSync()) {
      for (final family in ['Ahem', 'Roboto', 'Microsoft YaHei', 'monospace']) {
        await (FontLoader(family)..addFont(
              Future.value(ByteData.sublistView(font.readAsBytesSync())),
            ))
            .load();
      }
    }
    final icons = File(
      'F:/MobileDev/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (icons.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(icons.readAsBytesSync())),
          ))
          .load();
    }
  });
  testWidgets(
    'empty-device offline map opens at usable zoom with accessible controls',
    (tester) async {
      final state = MapLocationState();
      final maps = MapStore();
      maps.selectPack(
        OfflinePack(
          id: 'preview',
          name: 'test',
          directory: 'unused',
          source: defaultSources.first,
          center: const LatLng(38, 114),
          minZoom: 3,
          maxZoom: 18,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceMap(state: state, maps: maps, renderTiles: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.options.initialZoom, 14);
      expect(find.text('暂无对讲机位置，点击定位按钮查看我的位置'), findsOneWidget);
      await tester.tap(find.byTooltip('放大地图'));
      await tester.pumpAndSettle();
      expect(map.mapController!.camera.zoom, 15);
      await tester.tap(find.byTooltip('缩小地图'));
      await tester.pumpAndSettle();
      expect(map.mapController!.camera.zoom, 14);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
    },
  );
  for (final offline in [false, true]) {
    testWidgets(
      'phone marker and camera use the acquired position, offline=$offline',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final state = MapLocationState()
          ..phoneLatitude = 38.02
          ..phoneLongitude = 114.5;
        final maps = MapStore();
        if (offline) {
          maps.selectPack(
            OfflinePack(
              id: 'other-region',
              name: 'test',
              directory: 'unused',
              source: const MapSource(
                id: 'gcj-test',
                name: '测试离线包',
                url: '',
                attribution: 'test',
                gcj02: true,
              ),
              center: const LatLng(31, 121),
              minZoom: 3,
              maxZoom: 18,
            ),
          );
        }
        await tester.pumpWidget(
          MaterialApp(
            home: AllDevicesMapPage(
              state: state,
              maps: maps,
              renderTiles: false,
              onDeviceTap: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final expected = sourcePosition(
          const LatLng(38.02, 114.5),
          maps.source.gcj02,
        );
        final controller = tester
            .widget<FlutterMap>(find.byType(FlutterMap))
            .mapController!;
        final marker = tester
            .widget<MarkerLayer>(find.byType(MarkerLayer))
            .markers
            .single;
        expect(marker.key, const Key('phone-position-marker'));
        expect(marker.point, expected);
        expect(controller.camera.center, expected);
        expect(find.text('我的位置'), findsOneWidget);
        final markerFinder = find.byKey(const Key('phone-position-marker'));
        final iconFinder = find.descendant(
          of: markerFinder,
          matching: find.byIcon(Icons.my_location),
        );
        expect(
          tester.getCenter(iconFinder).dx,
          closeTo(tester.getCenter(find.byType(FlutterMap)).dx, 0.1),
        );
        expect(
          tester.getCenter(iconFinder).dy,
          closeTo(tester.getCenter(find.byType(FlutterMap)).dy, 0.1),
        );
        expect(find.textContaining('暂无'), findsNothing);
        expect(find.textContaining('手机已定位'), findsOneWidget);
        expect(state.records, isEmpty);
        expect(state.phoneLatitude, 38.02);
        expect(state.phoneLongitude, 114.5);

        controller.move(const LatLng(32, 116), 8);
        state.onLocate = () async {
          state.phoneLatitude = 38.03;
          state.notifyListeners();
        };
        await tester.tap(find.byTooltip('回到我的位置'));
        await tester.pumpAndSettle();
        expect(state.locationRequests, 1);
        expect(
          controller.camera.center,
          sourcePosition(const LatLng(38.03, 114.5), maps.source.gcj02),
        );
        expect(controller.camera.zoom, 15);
        expect(tester.takeException(), null);
        await tester.pumpWidget(const SizedBox());
        state.dispose();
        maps.dispose();
      },
    );
  }
  testWidgets('simulate entry injects a report and clears it again', (
    tester,
  ) async {
    final state = MapLocationState()
      ..phoneLatitude = 38.02
      ..phoneLongitude = 114.5;
    final maps = MapStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfilePage(state: state, maps: maps),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(state.records, isEmpty);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final simulatorEntry = find.byKey(const Key('simulate-entry'));
    await tester.ensureVisible(simulatorEntry);
    await tester.tap(simulatorEntry);
    await tester.pumpAndSettle();
    expect(find.text('模拟接收（自用调试）'), findsOneWidget);
    await tester.tap(find.text('模拟 4 台设备上报'));
    await tester.pumpAndSettle();
    // Let the confirmation SnackBar go away so it cannot cover the tile.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(state.records, hasLength(4));
    expect(state.localId, 'FEED0001');
    expect(state.records['FEED0002']!.latitude, closeTo(38.004307, 1e-6));
    expect(
      state.terminal.where((entry) => entry.direction == 'RX'),
      isNotEmpty,
    );

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final simulatorEntryAgain = find.byKey(const Key('simulate-entry'));
    await tester.ensureVisible(simulatorEntryAgain);
    await tester.tap(simulatorEntryAgain);
    await tester.pumpAndSettle();
    final clearSimulation = find.text('清除模拟设备');
    await tester.ensureVisible(clearSimulation);
    await tester.tap(clearSimulation);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(state.records, isEmpty);
    expect(tester.takeException(), null);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });
  testWidgets('offline switch swaps the source list for local packs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = MapLocationState()
      ..phoneLatitude = 38.02
      ..phoneLongitude = 114.5;
    final maps = MapStore();
    OfflinePack pack(String id, String name, LatLng center) => OfflinePack(
      id: id,
      name: name,
      directory: 'unused-$id',
      source: MapSource(id: 'src-$id', name: name, url: '', attribution: 't'),
      center: center,
    );
    maps.packs.addAll([
      pack('pack-a', '石家庄离线包', const LatLng(38.02, 114.5)),
      pack('pack-b', '上海离线包', const LatLng(31.2, 121.5)),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: AllDevicesMapPage(
          state: state,
          maps: maps,
          renderTiles: false,
          onDeviceTap: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('标准地图'), findsOneWidget);
    expect(find.byKey(const Key('offline-pack-dropdown')), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(maps.offlineOnly, true);
    expect(maps.selectedPack!.id, 'pack-a');
    expect(find.byKey(const Key('offline-pack-dropdown')), findsOneWidget);
    expect(find.text('石家庄离线包'), findsOneWidget);

    await tester.tap(find.byKey(const Key('offline-pack-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('上海离线包').last);
    await tester.pumpAndSettle();
    expect(maps.selectedPack!.id, 'pack-b');
    expect(maps.source.id, 'src-pack-b');

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(maps.offlineOnly, false);
    expect(maps.selectedPack, null);
    expect(find.byKey(const Key('offline-pack-dropdown')), findsNothing);
    expect(tester.takeException(), null);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });
  testWidgets(
    'location arriving after opening the map updates marker and camera',
    (tester) async {
      final state = MapLocationState();
      final maps = MapStore();
      final ready = Completer<void>();
      state.onLocate = () async {
        state.locating = true;
        state.notifyListeners();
        await ready.future;
        state.phoneLatitude = 38.02;
        state.phoneLongitude = 114.5;
        state.locating = false;
        state.notifyListeners();
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceMap(state: state, maps: maps, renderTiles: false),
          ),
        ),
      );
      await tester.pump();
      expect(state.locationRequests, 1);
      expect(find.text('正在获取手机位置…'), findsOneWidget);
      ready.complete();
      await tester.pumpAndSettle();
      final controller = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(
        controller.camera.center,
        sourcePosition(const LatLng(38.02, 114.5), maps.source.gcj02),
      );
      expect(find.text('我的位置'), findsOneWidget);
      controller.move(const LatLng(35, 115), 10);
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(controller.camera.center, const LatLng(35, 115));
      expect(state.locationRequests, 1);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
    },
  );
  testWidgets(
    'all-position fit includes phone but device details keep device focus',
    (tester) async {
      final state = MapLocationState()
        ..phoneLatitude = 38.5
        ..phoneLongitude = 115;
      final maps = MapStore();
      state.receive(
        utf8.encode(
          jsonEncode({
            'list': [fixtureRecord()],
          }),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceMap(state: state, maps: maps, renderTiles: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var controller = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers,
        hasLength(2),
      );
      expect(
        controller.camera.visibleBounds.contains(const LatLng(38.5, 115)),
        true,
      );
      expect(
        controller.camera.visibleBounds.contains(
          const LatLng(37.998940, 114.483055),
        ),
        true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceMap(
              key: const Key('detail'),
              state: state,
              maps: maps,
              deviceId: '0762421C',
              renderTiles: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(
        controller.camera.center,
        sourcePosition(const LatLng(37.998940, 114.483055), maps.source.gcj02),
      );
      expect(state.records, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
    },
  );
  testWidgets(
    'device details, all markers, scan-connect, right swipe and send on narrow screen',
    (tester) async {
      debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = true);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final ble = FakeBle();
      final state = AppState(ble, ticking: false);
      final maps = MapStore();
      final boundaryKey = GlobalKey();
      state.receive(
        utf8.encode(
          '${jsonEncode({
            'list': [fixtureRecord(), fixtureRecord(id: '07624DB3', latitude: 38.01, sos: true)],
          })}\r\n',
        ),
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: InterphoneApp(state: state, maps: maps, renderTiles: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      await tester.tap(find.text('0762421C').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('设备编号'), findsOneWidget);
      expect(find.byType(DeviceMap), findsOneWidget);
      await capture(tester, boundaryKey, 'device-details');
      await tester.tap(find.byIcon(Icons.arrow_back).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('all-devices-map')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<MarkerLayer>(find.byType(MarkerLayer)).markers.length,
        2,
      );
      await tester.tap(find.byIcon(Icons.arrow_back).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.bluetooth).last);
      await tester.pumpAndSettle();
      await capture(tester, boundaryKey, 'bluetooth');
      await tester.tap(find.text('扫描开关'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(ble.scanning, true);
      expect(find.text('0762421C_talkie'), findsOneWidget);
      expect(find.text('无名称设备'), findsNothing);
      await tester.tap(find.text('0762421C_talkie'));
      await tester.pumpAndSettle();
      expect(ble.ready, true);
      await tester.drag(find.byType(PageView), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('terminal-input')).hitTestable(),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const Key('terminal-input')), 'AT');
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(ble.writes.single, utf8.encode('AT\r\n'));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await capture(tester, boundaryKey, 'terminal');
      expect(tester.takeException(), null);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
      await tester.pump(const Duration(seconds: 2));
    },
  );
  testWidgets(
    'large text layout stays within width and creates reference preview',
    (tester) async {
      debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = true);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = AppState(FakeBle(), ticking: false);
      final maps = MapStore();
      state.receive(
        utf8.encode(
          '${jsonEncode({
            'list': [fixtureRecord(), fixtureRecord(id: '07624DB3')],
          })}\r\n',
        ),
      );
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: InterphoneApp(state: state, maps: maps, renderTiles: false),
        ),
      );
      await tester.pumpAndSettle();
      await capture(tester, boundaryKey, 'devices');
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      await tester.tap(find.byIcon(Icons.bluetooth).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      await tester.drag(find.byType(PageView), const Offset(330, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), null);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
      await tester.pump(const Duration(seconds: 2));
    },
  );
  testWidgets('device details show east, north, distance and bearing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = AppState(FakeBle(), ticking: false);
    final maps = MapStore();
    // Phone 0.0035° north of the device, i.e. the device sits to the south.
    state
      ..phoneLatitude = 38.002440
      ..phoneLongitude = 114.483055;
    state.receive(
      utf8.encode(
        '${jsonEncode({
          'list': [fixtureRecord(latitude: 37.998940, longitude: 114.483055)],
        })}\r\n',
      ),
    );
    await tester.pumpWidget(
      InterphoneApp(state: state, maps: maps, renderTiles: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('0762421C').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('device-relative-block')), findsOneWidget);
    expect(find.textContaining('我相对设备'), findsOneWidget);
    expect(find.textContaining('东 +0 m · 北 +389 m'), findsOneWidget);
    expect(find.text('直线距离'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('device-relative-block')),
        matching: find.text('389 m'),
      ),
      findsOneWidget,
    );
    expect(find.text('设备方位'), findsOneWidget);
    expect(find.text('南 180°（从我看向设备）'), findsOneWidget);

    // Without a phone fix the block must explain itself instead of showing numbers.
    final withoutFix = AppState(FakeBle(), ticking: false);
    withoutFix.receive(
      utf8.encode(
        '${jsonEncode({
          'list': [fixtureRecord(latitude: 37.998940, longitude: 114.483055)],
        })}\r\n',
      ),
    );
    await tester.pumpWidget(
      InterphoneApp(state: withoutFix, maps: maps, renderTiles: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('0762421C').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('我相对设备'), findsNothing);
    expect(find.textContaining('手机尚未定位'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    withoutFix.dispose();
    state.dispose();
    maps.dispose();
    await tester.pump(const Duration(seconds: 2));
  });
  testWidgets(
    'offline devices grey out, delete on long press and come back from 删除记录',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = AppState(FakeBle(), ticking: false)
        ..detectSeconds = 60
        ..offlineCycles = 2;
      final maps = MapStore();
      state.receive(
        utf8.encode(
          '${jsonEncode({
            'list': [fixtureRecord()],
          })}\r\n',
        ),
      );
      // A device that stopped reporting more than two periods ago.
      state.records['07624DB9'] = DeviceRecord(
        id: '07624DB9',
        time: '2026-12-09 16:00:00.000',
        latitude: 38.002,
        longitude: 114.486,
        battery: 40,
        rssi: -88,
        snr: 4,
        slot: 5,
        sos: false,
        receivedAt: DateTime.now().subtract(const Duration(seconds: 200)),
      );
      await tester.pumpWidget(
        InterphoneApp(state: state, maps: maps, renderTiles: false),
      );
      await tester.pumpAndSettle();

      final staleRow = find.byKey(const Key('device-row-07624DB9'));
      expect(staleRow, findsOneWidget);
      expect(
        find.descendant(of: staleRow, matching: find.text('离线')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: staleRow, matching: find.byType(Opacity)),
        findsWidgets,
        reason: 'offline rows are dimmed and desaturated',
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('device-row-0762421C')),
          matching: find.byType(Opacity),
        ),
        findsNothing,
        reason: 'fresh devices keep full contrast',
      );

      await tester.longPress(staleRow);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('delete-device-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const Key('delete-device-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('device-row-07624DB9')), findsNothing);
      expect(state.deleted.single.record.id, '07624DB9');

      await tester.tap(find.byIcon(Icons.person_outline).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deleted-entry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deleted-07624DB9')), findsOneWidget);
      await tester.tap(find.byKey(const Key('restore-07624DB9')));
      await tester.pumpAndSettle();
      expect(state.records.containsKey('07624DB9'), true);
      expect(state.deleted, isEmpty);

      // Every map preview carries the east/south/west/north compass.
      Navigator.of(tester.element(find.byType(DeletedDevicesPage))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.dns_outlined).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('device-row-0762421C')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map-compass')), findsOneWidget);
      for (final label in ['北', '东', '南', '西']) {
        expect(
          find.descendant(
            of: find.byKey(const Key('map-compass')),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }

      await tester.pumpWidget(const SizedBox());
      state.dispose();
      maps.dispose();
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

class MapLocationState extends AppState {
  MapLocationState() : super(FakeBle(), ticking: false);
  int locationRequests = 0;
  Future<void> Function()? onLocate;
  @override
  Future<void> locate() async {
    locationRequests++;
    await onLocate?.call();
  }
}

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  if (Platform.environment['CAPTURE_UI'] != '1') return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final picture = await boundary.toImage(pixelRatio: 2);
    final data = await picture.toByteData(format: ui.ImageByteFormat.png);
    final file = File('docs/previews/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    picture.dispose();
  });
}
