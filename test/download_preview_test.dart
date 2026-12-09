import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/map_models.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/map_store.dart';
import 'package:interphone_app/ui/download_preview_page.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_ble.dart';

class PreviewLocationState extends AppState {
  PreviewLocationState() : super(FakeBle(), ticking: false);
  int locationRequests = 0;
  @override
  Future<void> locate() async {
    locationRequests++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('GCJ-02 tiles convert back to WGS84 for taps and typed input', () {
    const point = LatLng(38.02, 114.5);
    final shifted = sourcePosition(point, true);
    expect(shifted.latitude, isNot(closeTo(point.latitude, 1e-9)));
    final back = wgs84FromSourcePosition(shifted, true);
    expect(back.latitude, closeTo(point.latitude, 1e-7));
    expect(back.longitude, closeTo(point.longitude, 1e-7));
    const overseas = LatLng(51.5, -0.1);
    expect(wgs84FromSourcePosition(overseas, true), overseas);
    expect(wgs84FromSourcePosition(point, false), point);
  });

  test('download centre defaults to Tiananmen until the phone has a fix', () {
    expect(defaultDownloadCenter(), beijingCenter);
    expect(beijingCenter.latitude, closeTo(39.908722, 1e-6));
    expect(beijingCenter.longitude, closeTo(116.397499, 1e-6));
    expect(defaultDownloadCenter(latitude: 38.02), beijingCenter);
    expect(
      defaultDownloadCenter(latitude: 38.02, longitude: 114.5),
      const LatLng(38.02, 114.5),
    );
  });

  test('preview region rectangle matches the downloaded area', () {
    final rect = regionRect(const LatLng(38, 114), 10, 4)!;
    expect(rect.northWest.latitude, greaterThan(rect.southEast.latitude));
    expect(rect.northWest.longitude, lessThan(rect.southEast.longitude));
    expect(
      rect.northWest.latitude - rect.southEast.latitude,
      closeTo(4 / 111.32, 1e-9),
    );
    expect(regionRect(const LatLng(38, 114), 0, 4), null);
    expect(regionRect(const LatLng(38, 114), 500, 4), null);
  });

  testWidgets('preview starts at the phone fix and follows a map tap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = PreviewLocationState()
      ..phoneLatitude = 38.02
      ..phoneLongitude = 114.5;
    final maps = MapStore();
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadPreviewPage(
          maps: maps,
          state: state,
          renderTiles: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('手机定位'), findsOneWidget);
    expect(state.locationRequests, 0);
    final map = tester.widget<FlutterMap>(
      find.byKey(const Key('download-preview-map')),
    );
    final controller = map.mapController!;
    expect(
      controller.camera.center,
      sourcePosition(const LatLng(38.02, 114.5), true),
    );

    await tester.tap(find.byKey(const Key('download-settings-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('下载配置'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('download-center-latitude')),
          )
          .controller!
          .text,
      '38.020000',
    );

    map.options.onTap!(
      const TapPosition(Offset.zero, Offset.zero),
      const LatLng(38.026, 114.506),
    );
    await tester.pumpAndSettle();
    final expected = wgs84FromSourcePosition(const LatLng(38.026, 114.506), true);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('download-center-latitude')),
          )
          .controller!
          .text,
      expected.latitude.toStringAsFixed(6),
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('download-center-longitude')),
          )
          .controller!
          .text,
      expected.longitude.toStringAsFixed(6),
    );
    expect(find.byKey(const Key('download-point-marker')), findsOneWidget);
    expect(find.textContaining('· 地图选点'), findsOneWidget);

    await tester.ensureVisible(find.text('估算容量'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('估算容量'));
    await tester.pumpAndSettle();
    expect(find.textContaining('张 · 约'), findsOneWidget);
    // Built-in basemaps are downloadable on this personal build.
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), null);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });

  testWidgets('preview falls back to Tiananmen and switching basemaps keeps it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = PreviewLocationState();
    final maps = MapStore();
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadPreviewPage(
          maps: maps,
          state: state,
          renderTiles: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(state.locationRequests, 1);
    expect(find.textContaining('北京天安门'), findsWidgets);
    final controller = tester
        .widget<FlutterMap>(find.byKey(const Key('download-preview-map')))
        .mapController!;
    expect(controller.camera.center, sourcePosition(beijingCenter, true));

    await tester.tap(find.byKey(const Key('preview-source-esri')));
    await tester.pumpAndSettle();
    expect(controller.camera.center, beijingCenter);
    final marker = tester
        .widget<MarkerLayer>(find.byType(MarkerLayer))
        .markers
        .single;
    expect(marker.point, beijingCenter);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('download-center-latitude')),
          )
          .controller!
          .text,
      beijingCenter.latitude.toStringAsFixed(6),
    );
    expect(tester.takeException(), null);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    maps.dispose();
  });
}
