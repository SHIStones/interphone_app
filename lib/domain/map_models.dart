import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

class MapSource {
  const MapSource({
    required this.id,
    required this.name,
    required this.url,
    required this.attribution,
    this.gcj02 = false,
    this.maxZoom = 18,
    this.downloadable = false,
  });
  final String id;
  final String name;
  final String url;
  final String attribution;
  final bool gcj02;
  final int maxZoom;
  final bool downloadable;
  String tileUrl(int zoom, int column, int row) => url
      .replaceAll('{z}', '$zoom')
      .replaceAll('{x}', '$column')
      .replaceAll('{y}', '$row');
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'attribution': attribution,
    'gcj02': gcj02,
    'maxZoom': maxZoom,
    'downloadable': downloadable,
  };
  factory MapSource.fromJson(Map<String, dynamic> json) => MapSource(
    id: json['id'] as String,
    name: json['name'] as String,
    url: json['url'] as String,
    attribution: json['attribution'] as String,
    gcj02: json['gcj02'] as bool? ?? false,
    maxZoom: (json['maxZoom'] as int? ?? 18).clamp(0, 20),
    downloadable: json['downloadable'] as bool? ?? false,
  );
}

/// Tiananmen, Beijing. Used as the download centre before the phone has a fix.
const beijingCenter = LatLng(39.908722, 116.397499);

const defaultSources = [
  // The public OSM tile host is DNS-poisoned and unreachable on mainland
  // networks, which left the standard map blank. Amap serves the same XYZ
  // scheme in GCJ-02, so positions are converted by [sourcePosition].
  MapSource(
    id: 'amap',
    name: '标准地图',
    url:
        'https://webrd01.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}',
    attribution: '© 高德地图',
    gcj02: true,
    maxZoom: 18,
    // Personal use only: keep the area small and the request rate low.
    downloadable: true,
  ),
  MapSource(
    id: 'esri',
    name: '卫星影像',
    url: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?blankTile=false',
    attribution:
        'Tiles © Esri · Maxar · Earthstar Geographics · GIS User Community',
    maxZoom: 19,
    downloadable: true,
  ),
];

/// Rough mainland bounding box used by the GCJ-02 offset algorithms.
bool inGcj02Bounds(LatLng point) =>
    point.longitude >= 72.004 &&
    point.longitude <= 137.8347 &&
    point.latitude >= 0.8293 &&
    point.latitude <= 55.8271;

LatLng sourcePosition(LatLng point, bool gcj02) {
  final longitude = point.longitude;
  final latitude = point.latitude;
  if (!gcj02 || !inGcj02Bounds(point)) {
    return point;
  }
  final longitudeOffset = longitude - 105;
  final latitudeOffset = latitude - 35;
  var deltaLatitude =
      -100 +
      2 * longitudeOffset +
      3 * latitudeOffset +
      0.2 * latitudeOffset * latitudeOffset +
      0.1 * longitudeOffset * latitudeOffset +
      0.2 * math.sqrt(longitudeOffset.abs());
  deltaLatitude +=
      (20 * math.sin(6 * longitudeOffset * math.pi) +
          20 * math.sin(2 * longitudeOffset * math.pi)) *
      2 /
      3;
  deltaLatitude +=
      (20 * math.sin(latitudeOffset * math.pi) +
          40 * math.sin(latitudeOffset / 3 * math.pi)) *
      2 /
      3;
  deltaLatitude +=
      (160 * math.sin(latitudeOffset / 12 * math.pi) +
          320 * math.sin(latitudeOffset * math.pi / 30)) *
      2 /
      3;
  var deltaLongitude =
      300 +
      longitudeOffset +
      2 * latitudeOffset +
      0.1 * longitudeOffset * longitudeOffset +
      0.1 * longitudeOffset * latitudeOffset +
      0.1 * math.sqrt(longitudeOffset.abs());
  deltaLongitude +=
      (20 * math.sin(6 * longitudeOffset * math.pi) +
          20 * math.sin(2 * longitudeOffset * math.pi)) *
      2 /
      3;
  deltaLongitude +=
      (20 * math.sin(longitudeOffset * math.pi) +
          40 * math.sin(longitudeOffset / 3 * math.pi)) *
      2 /
      3;
  deltaLongitude +=
      (150 * math.sin(longitudeOffset / 12 * math.pi) +
          300 * math.sin(longitudeOffset / 30 * math.pi)) *
      2 /
      3;
  final radians = latitude / 180 * math.pi;
  final magic = 1 - 0.006693421622965943 * math.pow(math.sin(radians), 2);
  final root = math.sqrt(magic);
  return LatLng(
    latitude +
        deltaLatitude *
            180 /
            ((6378245 * (1 - 0.006693421622965943)) / (magic * root) * math.pi),
    longitude +
        deltaLongitude * 180 / (6378245 / root * math.cos(radians) * math.pi),
  );
}

/// Inverse of [sourcePosition]: a tile-source coordinate back to WGS84/GPS.
///
/// The GCJ-02 offset has no closed form, so a few fixed-point iterations are
/// enough to bring the round trip below a centimetre.
LatLng wgs84FromSourcePosition(LatLng point, bool gcj02) {
  if (!gcj02 || !inGcj02Bounds(point)) return point;
  var result = point;
  for (var step = 0; step < 6; step++) {
    final shifted = sourcePosition(result, true);
    final latitudeError = shifted.latitude - point.latitude;
    final longitudeError = shifted.longitude - point.longitude;
    if (latitudeError.abs() < 1e-9 && longitudeError.abs() < 1e-9) break;
    result = LatLng(
      result.latitude - latitudeError,
      result.longitude - longitudeError,
    );
  }
  return result;
}

/// Download centre in WGS84: the phone fix when available, else Tiananmen.
LatLng defaultDownloadCenter({double? latitude, double? longitude}) =>
    latitude == null || longitude == null
    ? beijingCenter
    : LatLng(latitude, longitude);

/// Bounding corners of a width x height (km) region around [center].
///
/// Returns `null` when the input is not usable, so the preview can simply skip
/// drawing the region instead of throwing while typing.
({LatLng northWest, LatLng southEast})? regionRect(
  LatLng center,
  double widthKm,
  double heightKm,
) {
  if (!center.latitude.isFinite ||
      !center.longitude.isFinite ||
      !widthKm.isFinite ||
      !heightKm.isFinite ||
      widthKm <= 0 ||
      heightKm <= 0 ||
      widthKm > 200 ||
      heightKm > 200 ||
      center.latitude.abs() > 80 ||
      center.longitude.abs() > 180) {
    return null;
  }
  final latitudeDelta = heightKm / 2 / 111.32;
  final longitudeDelta =
      widthKm / 2 / (111.32 * math.cos(center.latitude * math.pi / 180));
  final north = math.min(85.0, center.latitude + latitudeDelta);
  final south = math.max(-85.0, center.latitude - latitudeDelta);
  final west = math.max(-180.0, center.longitude - longitudeDelta);
  final east = math.min(180.0, center.longitude + longitudeDelta);
  return (northWest: LatLng(north, west), southEast: LatLng(south, east));
}

({int column, int row}) tileAt(LatLng point, int zoom) {
  final count = 1 << zoom;
  final latitude =
      point.latitude.clamp(-85.05112878, 85.05112878) * math.pi / 180;
  return (
    column: (((point.longitude + 180) / 360) * count).floor().clamp(
      0,
      count - 1,
    ),
    row:
        ((1 - math.log(math.tan(latitude) + 1 / math.cos(latitude)) / math.pi) /
                2 *
                count)
            .floor()
            .clamp(0, count - 1),
  );
}

List<({int zoom, int column, int row})> regionTiles(
  LatLng center,
  double widthKm,
  double heightKm,
  int minZoom,
  int maxZoom,
) {
  if (!center.latitude.isFinite ||
      !center.longitude.isFinite ||
      center.longitude.abs() > 180 ||
      !widthKm.isFinite ||
      !heightKm.isFinite ||
      minZoom < 0 ||
      maxZoom > 20 ||
      minZoom > maxZoom ||
      widthKm <= 0 ||
      heightKm <= 0 ||
      widthKm > 200 ||
      heightKm > 200 ||
      center.latitude.abs() > 80) {
    throw const FormatException(
      '请输入有限数值：范围大于 0 且不超过 200 公里，级别为 0～20，纬度 ±80°，经度 ±180°',
    );
  }
  final latitudeDelta = heightKm / 2 / 111.32;
  final longitudeDelta =
      widthKm / 2 / (111.32 * math.cos(center.latitude * math.pi / 180));
  if (center.longitude - longitudeDelta < -180 ||
      center.longitude + longitudeDelta > 180) {
    throw const FormatException('暂不支持跨越国际日期变更线的下载区域');
  }
  final result = <({int zoom, int column, int row})>[];
  for (var zoom = minZoom; zoom <= maxZoom; zoom++) {
    final topLeft = tileAt(
      LatLng(
        center.latitude + latitudeDelta,
        center.longitude - longitudeDelta,
      ),
      zoom,
    );
    final bottomRight = tileAt(
      LatLng(
        center.latitude - latitudeDelta,
        center.longitude + longitudeDelta,
      ),
      zoom,
    );
    final count =
        (bottomRight.column - topLeft.column + 1) *
        (bottomRight.row - topLeft.row + 1);
    if (result.length + count > 25000) {
      throw const FormatException('超过 25000 张，请缩小范围或降低级别');
    }
    for (var column = topLeft.column; column <= bottomRight.column; column++) {
      for (var row = topLeft.row; row <= bottomRight.row; row++) {
        result.add((zoom: zoom, column: column, row: row));
      }
    }
  }
  return result;
}

/// Center in the bounds' own datum; west > east crosses the antimeridian.
LatLng mapBoundsCenter({
  required double west,
  required double south,
  required double east,
  required double north,
}) {
  const limit = 85.05112878;
  if (![west, south, east, north].every((value) => value.isFinite) ||
      west.abs() > 180 ||
      east.abs() > 180 ||
      south < -limit ||
      north > limit ||
      south >= north ||
      west == east ||
      (west == 180 && east == -180)) {
    throw const FormatException(
      '地图范围无效：经度 ±180°，纬度 ±85.05112878°，南界须小于北界，范围不得为空',
    );
  }
  final unwrappedEast = west > east ? east + 360 : east;
  final longitude = ((west + unwrappedEast) / 2 + 180) % 360 - 180;
  return LatLng((south + north) / 2, longitude);
}
