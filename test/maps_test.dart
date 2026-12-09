import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mbtiles/mbtiles.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:interphone_app/domain/map_models.dart';
import 'package:interphone_app/services/map_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'GCJ transformation retains original coordinates and skips overseas',
    () {
      const point = LatLng(39.908823, 116.397470);
      final transformed = sourcePosition(point, true);
      expect(transformed.latitude, closeTo(39.910226, 0.00002));
      expect(transformed.longitude, closeTo(116.403714, 0.00002));
      expect(point.longitude, 116.397470);
      expect(sourcePosition(point, false), point);
      const overseas = LatLng(51.5, -0.1);
      expect(sourcePosition(overseas, true), overseas);
    },
  );
  test(
    'tile enumeration is bounded, consistent, and rejects oversized regions',
    () {
      expect(tileAt(const LatLng(0, 0), 1), (column: 1, row: 1));
      final tiles = regionTiles(const LatLng(38, 114.48), 5, 5, 12, 16);
      expect(tiles.toSet().length, tiles.length);
      expect(tiles.first.zoom, 12);
      expect(tiles.last.zoom, 16);
      expect(
        () => regionTiles(const LatLng(38, 114), 200, 200, 18, 20),
        throwsFormatException,
      );
    },
  );
  test('archive paths reject traversal, drive paths and links', () async {
    expect(safeArchivePath('source/12/2/3.png'), true);
    for (final path in [
      '../x.png',
      'a/../../x',
      '/root/file',
      'C:\\x',
      '..\\x',
    ]) {
      expect(safeArchivePath(path), false);
    }
    final folder = await Directory.systemTemp.createTemp('map-zip-test-');
    try {
      final archive = Archive()
        ..add(ArchiveFile('../escaped.png', 3, [1, 2, 3]));
      final zip = File('${folder.path}/unsafe.zip');
      await zip.writeAsBytes(ZipEncoder().encode(archive));
      await expectLater(
        extractMapZip(zip.path, '${folder.path}/output'),
        throwsFormatException,
      );
      expect(File('${folder.path}/escaped.png').existsSync(), false);
    } finally {
      await _deleteTemp(folder);
    }
  });
  test(
    'MBTiles import preserves TMS tiles and metadata across restart',
    () async {
      final folder = await Directory.systemTemp.createTemp('mbtiles-test-');
      try {
        final path = '${folder.path}/source.mbtiles';
        final database = sqlite3.open(path);
        database.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
        database.execute(
          'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB)',
        );
        database.execute(
          "INSERT INTO metadata VALUES ('name','测试地图'),('format','png')",
        );
        final pixel = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jF1sAAAAASUVORK5CYII=',
        );
        database.execute('INSERT INTO tiles VALUES (1,1,0,?)', [pixel]);
        database.close();
        final store = MapStore();
        await store.initialize(Directory('${folder.path}/managed'));
        await store.importMbtiles(path, gcj02: false);
        expect(store.error, null);
        expect(store.packs.single.done, 1);
        expect(store.offlineOnly, true);
        final mbtiles = MbTiles(path: store.packs.single.mbtilesFile!);
        expect(mbtiles.getTile(z: 1, x: 1, y: 0), pixel);
        mbtiles.close();
        final restored = MapStore();
        await restored.initialize(Directory('${folder.path}/managed'));
        expect(restored.selectedPack!.name, '测试地图');
        await restored.remove(restored.packs.single);
        expect(restored.packs, isEmpty);
        store.dispose();
        restored.dispose();
      } finally {
        await _deleteTemp(folder);
      }
    },
  );
  test('built-in basemaps can be used for personal area downloads', () async {
    final folder = await Directory.systemTemp.createTemp('map-policy-test-');
    final store = MapStore();
    await store.initialize(folder);
    expect(store.source.id, 'amap');
    expect(store.source.downloadable, true);
    final pack = store.createDownload(
      name: 'personal',
      center: const LatLng(38, 114),
      width: 1,
      height: 1,
      minimum: 12,
      maximum: 12,
    );
    expect(pack.total, greaterThan(0));
    expect(store.packs.single.name, 'personal');
    store.selectSource(
      const MapSource(
        id: 'custom-blank',
        name: '无地址图源',
        url: '',
        attribution: 'test',
      ),
    );
    expect(
      () => store.createDownload(
        name: 'invalid',
        center: const LatLng(38, 114),
        width: 1,
        height: 1,
        minimum: 12,
        maximum: 12,
      ),
      throwsStateError,
    );
    store.dispose();
    await _deleteTemp(folder);
  });
}

/// MapStore may still flush files right after dispose, so retry the cleanup
/// instead of failing the test on a transient "directory not empty".
Future<void> _deleteTemp(Directory folder) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      await folder.delete(recursive: true);
      return;
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }
}
