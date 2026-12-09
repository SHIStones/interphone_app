import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:interphone_app/domain/map_models.dart';
import 'package:interphone_app/services/map_store.dart';
import 'package:latlong2/latlong.dart';
import 'package:sqlite3/sqlite3.dart';

Future<List<int>> tileImage() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xff638baf), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(16, 16);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('downloads pause, retry, persist and resume without fetching valid tiles again', () async {
    final folder = await Directory.systemTemp.createTemp('offline-download-');
    final png = await tileImage();
    final requests = <String, int>{};
    final store = MapStore(
      clientFactory: () => MockClient((request) async {
        final key = request.url.path;
        requests[key] = (requests[key] ?? 0) + 1;
        if (requests.length == 1 && requests[key] == 1) {
          return http.Response('', 429, headers: {'retry-after': '1'});
        }
        return http.Response.bytes(png, 200);
      }),
    );
    try {
      await store.initialize(folder);
      store.addSource(
        const MapSource(
          id: 'test',
          name: '测试',
          url: 'https://maps.example/{z}/{x}/{y}.png',
          attribution: 'fixture',
          maxZoom: 2,
          downloadable: true,
        ),
      );
      final pack = store.createDownload(
        name: '区域',
        center: const LatLng(0, 0),
        width: 2,
        height: 2,
        minimum: 1,
        maximum: 1,
      );
      expect(pack.total, 4);
      void pauseAfterFirst() {
        if (pack.done == 1 && store.active != null) store.pause();
      }

      store.addListener(pauseAfterFirst);
      await store.download(pack);
      expect(pack.state, '已暂停');
      expect(pack.done, 1);
      expect(requests.values.single, 2);
      store.removeListener(pauseAfterFirst);
      final firstPath = requests.keys.single;
      await store.download(pack);
      expect(pack.state, '已完成');
      expect(pack.done, 4);
      expect(pack.failed, 0);
      expect(requests[firstPath], 2);
      store.selectPack(pack);
      await store.save();
      final restored = MapStore();
      await restored.initialize(folder);
      expect(restored.selectedPack!.done, 4);
      expect(restored.tilePath(1, 0, 0), isNotNull);
      await restored.remove(restored.packs.single);
      expect(restored.offlineOnly, false);
      expect(restored.source.id, 'amap');
      restored.dispose();
    } finally {
      await store.save();
      store.dispose();
      await folder.delete(recursive: true);
    }
  });

  test('downloads reject invalid images and allow later repair', () async {
    final folder = await Directory.systemTemp.createTemp('offline-repair-');
    final png = await tileImage();
    var valid = false;
    final store = MapStore(
      clientFactory: () => MockClient(
        (_) async => http.Response.bytes(valid ? png : [1, 2, 3], 200),
      ),
    );
    try {
      await store.initialize(folder);
      store.addSource(
        const MapSource(
          id: 'test',
          name: '测试',
          url: 'https://maps.example/{z}/{x}/{y}.png',
          attribution: 'fixture',
          downloadable: true,
        ),
      );
      final pack = store.createDownload(
        name: '修复',
        center: const LatLng(30, 110),
        width: 1,
        height: 1,
        minimum: 1,
        maximum: 1,
      );
      await store.download(pack);
      expect(pack.done, 0);
      expect(pack.failed, 1);
      expect(pack.state, '部分失败');
      valid = true;
      await store.download(pack);
      expect(pack.done, 1);
      expect(pack.failed, 0);
    } finally {
      await store.save();
      store.dispose();
      await folder.delete(recursive: true);
    }
  });

  test(
    'imports downloader ZIP with dateline bounds and decodable tiles',
    () async {
      final folder = await Directory.systemTemp.createTemp('offline-zip-');
      final png = await tileImage();
      final manifest = utf8.encode(
        jsonEncode({
          'version': 1,
          'tile_scheme': 'XYZ',
          'tile_format': 'png',
          'coordinate_reference': 'WGS84',
          'source_name': '测试底图',
          'bounds': {'west': 179, 'east': -179, 'south': -1, 'north': 1},
        }),
      );
      final archive = Archive()
        ..add(ArchiveFile('source/1/1/1.png', png.length, png))
        ..add(
          ArchiveFile(
            'source/jobs/job/manifest.json',
            manifest.length,
            manifest,
          ),
        );
      final input = File('${folder.path}/map.zip');
      await input.writeAsBytes(ZipEncoder().encode(archive));
      final store = MapStore();
      try {
        await store.initialize(Directory('${folder.path}/managed'));
        await store.importZip(input.path);
        expect(store.error, null);
        expect(store.packs.single.center.longitude.abs(), 180);
        expect(store.packs.single.done, 1);
        expect(await validTile(File(store.tilePath(1, 1, 1)!)), true);
        await store.remove(store.packs.single);
        expect(store.offlineOnly, false);
      } finally {
        store.dispose();
        await folder.delete(recursive: true);
      }
    },
  );

  test(
    'invalid MBTiles renderer metadata is rejected before activation',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'offline-invalid-db-',
      );
      final path = '${folder.path}/bad.mbtiles';
      final db = sqlite3.open(path);
      db.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
      db.execute("INSERT INTO metadata VALUES ('format','png')");
      db.execute(
        'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB)',
      );
      db.execute('INSERT INTO tiles VALUES (1,1,1,?)', [await tileImage()]);
      db.close();
      final store = MapStore();
      try {
        await store.initialize(Directory('${folder.path}/managed'));
        await store.importMbtiles(path, gcj02: false);
        expect(store.error, isNotNull);
        expect(store.packs, isEmpty);
        expect(store.selectedPack, null);
      } finally {
        store.dispose();
        await folder.delete(recursive: true);
      }
    },
  );

  test('finite map range and dateline validation', () {
    expect(
      () => regionTiles(const LatLng(30, 110), double.nan, 2, 1, 2),
      throwsFormatException,
    );
    expect(
      () => mapBoundsCenter(west: -181, east: 120, south: 0, north: 10),
      throwsFormatException,
    );
    expect(
      mapBoundsCenter(
        west: 179,
        east: -179,
        south: -1,
        north: 1,
      ).longitude.abs(),
      180,
    );
  });

  final reference = Platform.environment['REFERENCE_MBTILES'];
  test(
    'reference project MBTiles opens through production importer',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'offline-reference-',
      );
      final store = MapStore();
      try {
        await store.initialize(folder);
        await store.importMbtiles(reference!, gcj02: false);
        expect(store.error, null);
        expect(store.packs.single.done, 6428);
        expect(store.packs.single.minZoom, 3);
        expect(store.packs.single.maxZoom, 18);
        await store.remove(store.packs.single);
      } finally {
        store.dispose();
        await folder.delete(recursive: true);
      }
    },
    skip: reference == null
        ? 'Set REFERENCE_MBTILES to validate the user reference database.'
        : false,
  );
}
