import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mbtiles/mbtiles.dart';
import 'package:path/path.dart' as paths;
import 'package:sqlite3/sqlite3.dart';

import '../domain/map_models.dart';

class OfflinePack {
  OfflinePack({
    required this.id,
    required this.name,
    required this.directory,
    required this.source,
    required this.center,
    this.minZoom = 12,
    this.maxZoom = 16,
    this.widthKm = 5,
    this.heightKm = 5,
    this.total = 0,
    this.done = 0,
    this.failed = 0,
    this.state = '待下载',
    this.imported = false,
    this.mbtilesFile,
  });
  final String id;
  String name;
  final String directory;
  final MapSource source;
  final LatLng center;
  final int minZoom;
  final int maxZoom;
  final double widthKm;
  final double heightKm;
  int total;
  int done;
  int failed;
  String state;
  final bool imported;
  final String? mbtilesFile;
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'directory': directory,
    'source': source.toJson(),
    'lat': center.latitude,
    'lon': center.longitude,
    'minZoom': minZoom,
    'maxZoom': maxZoom,
    'widthKm': widthKm,
    'heightKm': heightKm,
    'total': total,
    'done': done,
    'failed': failed,
    'state': state,
    'imported': imported,
    'mbtilesFile': mbtilesFile,
  };
  factory OfflinePack.fromJson(Map<String, dynamic> json) => OfflinePack(
    id: json['id'] as String,
    name: json['name'] as String,
    directory: json['directory'] as String,
    source: MapSource.fromJson(
      Map<String, dynamic>.from(json['source'] as Map),
    ),
    center: LatLng(
      (json['lat'] as num).toDouble(),
      (json['lon'] as num).toDouble(),
    ),
    minZoom: json['minZoom'] as int,
    maxZoom: json['maxZoom'] as int,
    widthKm: (json['widthKm'] as num).toDouble(),
    heightKm: (json['heightKm'] as num).toDouble(),
    total: json['total'] as int,
    done: json['done'] as int,
    failed: json['failed'] as int,
    state: json['state'] == '下载中' ? '已暂停' : json['state'] as String,
    imported: json['imported'] as bool,
    mbtilesFile: json['mbtilesFile'] as String?,
  );
}

Future<bool> validTile(File file) async {
  if (!await file.exists()) return false;
  final size = await file.length();
  if (size == 0 || size > 8 * 1024 * 1024) return false;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await file.readAsBytes(),
    );
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width > 2048 || descriptor.height > 2048) return false;
      codec = await descriptor.instantiateCodec(
        targetWidth: 16,
        targetHeight: 16,
      );
      final frame = await codec.getNextFrame();
      frame.image.dispose();
      return true;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  } catch (_) {
    return false;
  }
}

bool safeArchivePath(String name) {
  final normalized = name.replaceAll('\\', '/');
  return !normalized.startsWith('/') &&
      !normalized.contains(':') &&
      !normalized.contains('\u0000') &&
      !normalized.split('/').any((part) => part == '..');
}

Future<void> extractMapZip(String zipPath, String outputPath) async {
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    var bytes = 0;
    var count = 0;
    final paths = <String>{};
    for (final entry in archive) {
      if (!safeArchivePath(entry.name) || entry.isSymbolicLink) {
        throw const FormatException('压缩包包含不安全路径');
      }
      if (!entry.isFile) continue;
      if (!entry.name.endsWith('.png') &&
          !entry.name.endsWith('manifest.json')) {
        continue;
      }
      bytes += entry.size;
      count++;
      if (entry.size > 8 * 1024 * 1024 ||
          bytes > 1024 * 1024 * 1024 ||
          count > 30000) {
        throw const FormatException('地图包超过单图 8 MB、总计 1 GB 或 30000 文件限制');
      }
      final relative = entry.name.replaceAll('\\', '/');
      if (!paths.add(relative.toLowerCase())) {
        throw const FormatException('地图包包含重复文件路径');
      }
      final destination = File('$outputPath/$relative');
      await destination.parent.create(recursive: true);
      final output = OutputFileStream(destination.path);
      try {
        entry.writeContent(output);
      } finally {
        await output.close();
      }
    }
  } finally {
    await input.close();
  }
}

Map<String, Object> inspectMbtiles(String path) {
  final database = sqlite3.open(path, mode: OpenMode.readOnly);
  MbTiles? renderer;
  try {
    final metadata = {
      for (final row in database.select('SELECT name, value FROM metadata'))
        row['name'].toString(): row['value'].toString(),
    };
    if (!['png', 'jpg', 'jpeg', 'webp'].contains(metadata['format'])) {
      throw const FormatException('需要栅格图片 MBTiles，暂不支持矢量地图');
    }
    if (metadata['scheme'] != null && metadata['scheme'] != 'tms') {
      throw const FormatException('需要使用 TMS 行号的标准 MBTiles');
    }
    // Supplying gzip avoids metadata parsing inside the constructor: if
    // parsing fails below we still own an instance whose connection can close.
    renderer = MbTiles(path: path, gzip: false);
    final rendererMetadata = renderer.getMetadata();
    final summary = database
        .select(
          'SELECT MIN(zoom_level) AS low, MAX(zoom_level) AS high, COUNT(*) AS count, MAX(length(tile_data)) AS largest FROM tiles',
        )
        .single;
    final count = summary['count'] as int;
    if (count == 0 ||
        (summary['low'] as int) < 0 ||
        (summary['high'] as int) > 20 ||
        (summary['largest'] as int) > 8 * 1024 * 1024) {
      throw const FormatException('地图瓦片级别、数量或图片大小无效');
    }
    if (database
        .select(
          'SELECT 1 FROM tiles WHERE '
          'typeof(zoom_level) != \'integer\' OR '
          'typeof(tile_column) != \'integer\' OR '
          'typeof(tile_row) != \'integer\' OR '
          'tile_column < 0 OR tile_column >= (1 << zoom_level) OR '
          'tile_row < 0 OR tile_row >= (1 << zoom_level) OR '
          'typeof(tile_data) != \'blob\' OR length(tile_data) = 0 LIMIT 1',
        )
        .isNotEmpty) {
      throw const FormatException('地图包包含无效瓦片编号或图片数据');
    }
    final sample = database
        .select('SELECT zoom_level, tile_column, tile_row FROM tiles LIMIT 1')
        .single;
    renderer.getTile(
      z: sample['zoom_level'] as int,
      x: sample['tile_column'] as int,
      y: sample['tile_row'] as int,
    );
    final zoom = summary['high'] as int;
    final bounds = database.select(
      'SELECT MIN(tile_column) AS west, MAX(tile_column) AS east, MIN(tile_row) AS south, MAX(tile_row) AS north FROM tiles WHERE zoom_level = ?',
      [zoom],
    ).single;
    final tileCount = 1 << zoom;
    final centerColumn =
        ((bounds['west'] as int) + (bounds['east'] as int) + 1) / 2;
    final centerRow =
        tileCount -
        ((bounds['south'] as int) + (bounds['north'] as int) + 1) / 2;
    final mercator = math.pi * (1 - 2 * centerRow / tileCount);
    return {
      'name': rendererMetadata.name,
      'attribution': metadata['attribution'] ?? '本地地图包',
      'minZoom': summary['low'] as int,
      'maxZoom': zoom,
      'count': count,
      'lon': centerColumn / tileCount * 360 - 180,
      'lat':
          math.atan((math.exp(mercator) - math.exp(-mercator)) / 2) *
          180 /
          math.pi,
    };
  } finally {
    renderer?.close();
    database.close();
  }
}

class MapStore extends ChangeNotifier {
  MapStore({http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? http.Client.new;
  final http.Client Function() _clientFactory;
  final List<MapSource> sources = [...defaultSources];
  final List<OfflinePack> packs = [];
  MapSource source = defaultSources.first;
  OfflinePack? selectedPack;
  bool offlineOnly = false;
  // Last online basemap, restored when “仅离线” is turned back off.
  MapSource _online = defaultSources.first;
  bool importing = false;
  String? error;
  OfflinePack? active;
  Directory? root;
  bool _pause = false;
  bool _disposed = false;
  http.Client? _downloadClient;
  Completer<void>? _pauseSignal;
  Future<void> _saveQueue = Future.value();

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    pause();
    super.dispose();
  }

  Future<void> _waitOrPause(Duration duration) async {
    if (_pause) return;
    final elapsed = Completer<void>();
    final timer = Timer(duration, elapsed.complete);
    try {
      await Future.any([elapsed.future, _pauseSignal!.future]);
    } finally {
      timer.cancel();
    }
  }

  Future<void> initialize(Directory directory) async {
    root = directory;
    await directory.create(recursive: true);
    final saved = File('${directory.path}/index.json');
    if (await saved.exists()) {
      try {
        final data = jsonDecode(await saved.readAsString()) as Map;
        sources.addAll(
          (data['sources'] as List).map(
            (item) =>
                MapSource.fromJson(Map<String, dynamic>.from(item as Map)),
          ),
        );
        packs.addAll(
          (data['packs'] as List).map(
            (item) =>
                OfflinePack.fromJson(Map<String, dynamic>.from(item as Map)),
          ),
        );
        source =
            sources.where((item) => item.id == data['source']).firstOrNull ??
            sources.first;
        selectedPack = packs
            .where((item) => item.id == data['pack'])
            .firstOrNull;
        offlineOnly = data['offline'] == true;
        if (selectedPack != null) source = selectedPack!.source;
        // A pack left selected while online would keep serving MBTiles.
        if (!offlineOnly) selectedPack = null;
        if (source.url.isNotEmpty) _online = source;
      } catch (_) {
        error = '地图索引读取失败，原地图文件保留';
      }
    }
    notifyListeners();
  }

  Future<void> save() {
    if (root == null) return Future.value();
    final content = jsonEncode({
      'sources': sources
          .where(
            (item) => !defaultSources.any((builtin) => builtin.id == item.id),
          )
          .map((item) => item.toJson())
          .toList(),
      'packs': packs.map((pack) => pack.toJson()).toList(),
      'source': source.id,
      'pack': selectedPack?.id,
      'offline': offlineOnly,
    });
    final operation = _saveQueue.then((_) async {
      final temporary = File('${root!.path}/index.tmp');
      await temporary.writeAsString(content, flush: true);
      await temporary.rename('${root!.path}/index.json');
    });
    _saveQueue = operation.catchError((Object failure) {
      error = '保存地图任务失败：$failure';
      notifyListeners();
    });
    return _saveQueue;
  }

  void selectSource(MapSource value) {
    source = value;
    selectedPack = null;
    offlineOnly = false;
    if (value.url.isNotEmpty) _online = value;
    unawaited(save());
    notifyListeners();
  }

  void selectPack(OfflinePack value) {
    selectedPack = value;
    source = value.source;
    offlineOnly = true;
    unawaited(save());
    notifyListeners();
  }

  void setOffline(bool value) {
    offlineOnly = value;
    if (!value) {
      // Back online: drop the pack so its MBTiles stops serving tiles, and fall
      // back to the last online basemap when the pack source has no URL.
      selectedPack = null;
      if (source.url.isEmpty) source = _online;
    }
    unawaited(save());
    notifyListeners();
  }

  void addSource(MapSource value) {
    sources.add(value);
    selectSource(value);
  }

  String? tilePath(int zoom, int column, int row) {
    final pack = selectedPack;
    if (pack == null) return null;
    final path = '${pack.directory}/$zoom/$column/$row.png';
    return File(path).existsSync() ? path : null;
  }

  Future<void> importMbtiles(String path, {required bool gcj02}) async {
    if (_disposed || root == null || importing) return;
    importing = true;
    error = null;
    notifyListeners();
    final id = 'mbtiles-${DateTime.now().microsecondsSinceEpoch}';
    final destination = Directory('${root!.path}/imports/$id');
    try {
      final input = File(path);
      if (await input.length() > 2 * 1024 * 1024 * 1024) {
        throw const FormatException('地图包超过 2 GB');
      }
      await destination.create(recursive: true);
      final localFile = await input.copy('${destination.path}/map.mbtiles');
      final info = await Isolate.run(() => inspectMbtiles(localFile.path));
      if (_disposed) throw StateError('地图存储已关闭');
      final importedSource = MapSource(
        id: id,
        name: info['name'] as String,
        url: '',
        gcj02: gcj02,
        attribution: info['attribution'] as String,
        maxZoom: info['maxZoom'] as int,
      );
      final pack = OfflinePack(
        id: id,
        name: importedSource.name,
        directory: destination.path,
        source: importedSource,
        center: LatLng(info['lat'] as double, info['lon'] as double),
        minZoom: info['minZoom'] as int,
        maxZoom: info['maxZoom'] as int,
        total: info['count'] as int,
        done: info['count'] as int,
        state: '已导入',
        imported: true,
        mbtilesFile: localFile.path,
      );
      packs.add(pack);
      selectPack(pack);
      await save();
    } catch (failure) {
      error = '导入失败：$failure';
      if (!packs.any((pack) => pack.id == id) && await destination.exists()) {
        await destination.delete(recursive: true);
      }
    } finally {
      importing = false;
      notifyListeners();
    }
  }

  Future<void> importZip(String path) async {
    if (_disposed || root == null || importing) return;
    importing = true;
    error = null;
    notifyListeners();
    final batchId = DateTime.now().microsecondsSinceEpoch.toString();
    final destination = Directory('${root!.path}/imports/$batchId');
    try {
      await destination.create(recursive: true);
      await Isolate.run(() => extractMapZip(path, destination.path));
      final found = <String, OfflinePack>{};
      await for (final entry in destination.list(
        recursive: true,
        followLinks: false,
      )) {
        if (_disposed) throw StateError('地图存储已关闭');
        if (entry is! File ||
            !entry.path.replaceAll('\\', '/').endsWith('/manifest.json')) {
          continue;
        }
        final manifest = jsonDecode(await entry.readAsString()) as Map;
        if (manifest['version'] != 1 ||
            manifest['tile_scheme'] != 'XYZ' ||
            manifest['tile_format'] != 'png') {
          throw const FormatException('只支持版本 1 的 XYZ PNG 地图清单');
        }
        final reference = manifest['coordinate_reference'].toString();
        if (!reference.startsWith('WGS84') && reference != 'GCJ-02') {
          throw const FormatException('未知的地图坐标体系');
        }
        if (entry.parent.parent.path.split(Platform.pathSeparator).last !=
            'jobs') {
          throw const FormatException('清单应位于图源/jobs/任务/manifest.json');
        }
        final tileRoot = entry.parent.parent.parent;
        final bounds = manifest['bounds'] as Map;
        final center = mapBoundsCenter(
          west: (bounds['west'] as num).toDouble(),
          south: (bounds['south'] as num).toDouble(),
          east: (bounds['east'] as num).toDouble(),
          north: (bounds['north'] as num).toDouble(),
        );
        if (found.containsKey(tileRoot.path)) continue;
        var tiles = 0;
        var minimum = 20;
        var maximum = 0;
        await for (final imageFile in tileRoot.list(
          recursive: true,
          followLinks: false,
        )) {
          if (_disposed) throw StateError('地图存储已关闭');
          if (imageFile is! File) continue;
          final relative = imageFile.path
              .substring(tileRoot.path.length + 1)
              .replaceAll('\\', '/');
          final match = RegExp(r'^(\d+)/(\d+)/(\d+)\.png$')
              .firstMatch(relative);
          if (match == null) continue;
          final zoom = int.parse(match[1]!);
          if (zoom > 20 ||
              int.parse(match[2]!) >= 1 << zoom ||
              int.parse(match[3]!) >= 1 << zoom ||
              !await validTile(imageFile)) {
            throw const FormatException('地图包包含损坏图片或无效瓦片编号');
          }
          tiles++;
          minimum = zoom < minimum ? zoom : minimum;
          maximum = zoom > maximum ? zoom : maximum;
        }
        if (tiles == 0) throw const FormatException('地图包未找到可用 PNG 瓦片');
        final importedSource = MapSource(
          id: 'import-$batchId-${found.length}',
          name: manifest['source_name'].toString(),
          url: '',
          attribution: manifest['attribution']?.toString() ?? '导入地图',
          gcj02: reference == 'GCJ-02',
          maxZoom: maximum,
        );
        found[tileRoot.path] = OfflinePack(
          id: importedSource.id,
          name: manifest['address']?.toString().trim().isNotEmpty == true
              ? manifest['address'].toString()
              : importedSource.name,
          directory: tileRoot.path,
          source: importedSource,
          center: center,
          minZoom: minimum,
          maxZoom: maximum,
          total: tiles,
          done: tiles,
          state: '已导入',
          imported: true,
        );
      }
      if (found.isEmpty) {
        throw const FormatException('请导入包含图源目录、PNG 和 jobs 任务清单的 ZIP');
      }
      if (_disposed) throw StateError('地图存储已关闭');
      packs.addAll(found.values);
      selectPack(found.values.first);
      await save();
    } catch (failure) {
      error = '导入失败：$failure';
      if (!packs.any((pack) => pack.directory.startsWith(destination.path)) &&
          await destination.exists()) {
        await destination.delete(recursive: true);
      }
    } finally {
      importing = false;
      notifyListeners();
    }
  }

  OfflinePack createDownload({
    required String name,
    required LatLng center,
    required double width,
    required double height,
    required int minimum,
    required int maximum,
  }) {
    if (_disposed) throw StateError('地图存储已关闭');
    if (root == null) throw StateError('地图存储尚未就绪');
    if (!source.downloadable || source.url.isEmpty) {
      throw StateError('此图源不支持区域下载，请添加允许离线下载的图源');
    }
    final host = Uri.parse(
      source.url
          .replaceAll('{z}', '0')
          .replaceAll('{x}', '0')
          .replaceAll('{y}', '0'),
    ).host;
    if (host == 'tile.openstreetmap.org' ||
        host.endsWith('.tile.openstreetmap.org')) {
      throw StateError('公共 OSM 服务不提供区域下载');
    }
    if (maximum > source.maxZoom) {
      throw FormatException('此图源最高支持 ${source.maxZoom} 级');
    }
    final tiles = regionTiles(center, width, height, minimum, maximum);
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final pack = OfflinePack(
      id: id,
      name: name,
      directory: '${root!.path}/downloads/$id',
      source: source,
      center: center,
      minZoom: minimum,
      maxZoom: maximum,
      widthKm: width,
      heightKm: height,
      total: tiles.length,
    );
    packs.add(pack);
    unawaited(save());
    notifyListeners();
    return pack;
  }

  void pause() {
    _pause = true;
    final signal = _pauseSignal;
    if (signal != null && !signal.isCompleted) signal.complete();
    _downloadClient?.close();
  }

  Future<void> download(OfflinePack pack) async {
    if (_disposed || active != null || pack.imported) return;
    active = pack;
    _pause = false;
    _pauseSignal = Completer<void>();
    error = null;
    pack.state = '下载中';
    pack.done = 0;
    pack.failed = 0;
    notifyListeners();
    await save();
    final client = _clientFactory();
    _downloadClient = client;
    try {
      for (final tile in regionTiles(
        pack.center,
        pack.widthKm,
        pack.heightKm,
        pack.minZoom,
        pack.maxZoom,
      )) {
        if (_pause) break;
        final file = File(
          '${pack.directory}/${tile.zoom}/${tile.column}/${tile.row}.png',
        );
        if (await validTile(file)) {
          pack.done++;
        } else {
          var success = false;
          for (var attempt = 0; attempt < 3 && !_pause; attempt++) {
            try {
              final uri = Uri.parse(
                pack.source.tileUrl(tile.zoom, tile.column, tile.row),
              );
              final request = http.Request('GET', uri)
                ..headers['User-Agent'] = 'InterphoneApp/0.1';
              final response = await client
                  .send(request)
                  .timeout(const Duration(seconds: 15));
              if (response.statusCode == 429 || response.statusCode >= 500) {
                final delay =
                    (int.tryParse(response.headers['retry-after'] ?? '') ??
                            (attempt + 1) * 2)
                        .clamp(1, 60);
                await response.stream.drain<void>().timeout(
                  const Duration(seconds: 5),
                );
                await _waitOrPause(Duration(seconds: delay));
                continue;
              }
              if (response.statusCode != 200) {
                await response.stream.drain<void>().timeout(
                  const Duration(seconds: 5),
                );
                break;
              }
              await file.parent.create(recursive: true);
              final temporary = File('${file.path}.part');
              final sink = temporary.openWrite();
              var length = 0;
              try {
                await for (final chunk in response.stream.timeout(
                  const Duration(seconds: 15),
                )) {
                  length += chunk.length;
                  if (length > 8 * 1024 * 1024) {
                    throw const FormatException('瓦片超过 8 MB');
                  }
                  sink.add(chunk);
                }
                await sink.flush();
              } finally {
                await sink.close();
              }
              if (!await validTile(temporary)) {
                await temporary.delete();
                break;
              }
              if (await file.exists()) await file.delete();
              await temporary.rename(file.path);
              success = true;
              break;
            } on FileSystemException {
              rethrow;
            } catch (_) {
              await _waitOrPause(Duration(seconds: attempt + 1));
            } finally {
              final temporary = File('${file.path}.part');
              if (await temporary.exists()) await temporary.delete();
            }
          }
          if (success) {
            pack.done++;
          } else if (!_pause) {
            pack.failed++;
          }
          await _waitOrPause(const Duration(milliseconds: 200));
        }
        if ((pack.done + pack.failed) % 10 == 0) await save();
        notifyListeners();
      }
      pack.state = _pause
          ? '已暂停'
          : pack.failed == 0
          ? '已完成'
          : '部分失败';
    } catch (failure) {
      pack.state = '已暂停';
      if (!_pause) error = '下载停止：$failure';
    } finally {
      client.close();
      _downloadClient = null;
      await save();
      active = null;
      _pauseSignal = null;
      notifyListeners();
    }
  }

  Future<void> remove(OfflinePack pack) async {
    if (active == pack) throw StateError('请先暂停并等待当前下载停止');
    final directory = Directory(pack.directory);
    if (!paths.isWithin(
      paths.normalize(root!.absolute.path),
      paths.normalize(directory.absolute.path),
    )) {
      throw StateError('地图目录超出应用存储');
    }
    if (await directory.exists()) await directory.delete(recursive: true);
    packs.remove(pack);
    if (selectedPack == pack) {
      selectedPack = null;
      source = sources.first;
      offlineOnly = false;
    }
    await save();
    notifyListeners();
  }
}
