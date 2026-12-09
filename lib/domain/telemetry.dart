import 'dart:convert';
import 'dart:math' as math;

/// Liveness of a device derived from how long ago it was last heard.
enum Presence {
  /// Heard within the configured detection period.
  fresh,

  /// One or more periods missed, but not yet counted as offline.
  delayed,

  /// [cycles] periods passed without a report: shown greyed out as offline.
  offline,
}

extension PresenceLabel on Presence {
  String get label => switch (this) {
    Presence.fresh => '最近收到',
    Presence.delayed => '延迟',
    Presence.offline => '离线',
  };
}

class DeviceRecord {
  const DeviceRecord({
    required this.id,
    required this.time,
    required this.latitude,
    required this.longitude,
    required this.battery,
    required this.rssi,
    required this.snr,
    required this.slot,
    required this.sos,
    required this.receivedAt,
    this.timestamp,
    this.transmissions,
  });

  final String id;
  final String time;
  final double latitude;
  final double longitude;
  final int battery;
  final int rssi;
  final int snr;
  final int slot;
  final bool sos;
  final DateTime receivedAt;
  final int? timestamp;
  final Map<String, int>? transmissions;

  bool get hasPosition => latitude != 0 || longitude != 0;
  bool isFresh(DateTime now, {int seconds = 150}) =>
      now.difference(receivedAt).inSeconds >= 0 &&
      now.difference(receivedAt).inSeconds < seconds;

  /// How long ago this device was heard, in whole seconds (never negative).
  int ageSeconds(DateTime now) {
    final age = now.difference(receivedAt).inSeconds;
    return age < 0 ? 0 : age;
  }

  /// Classifies the last report against the detection period.
  ///
  /// One missing period is [Presence.delayed]; once [cycles] periods pass with
  /// nothing received the device counts as [Presence.offline], while the record
  /// and its last known position are kept.
  Presence presenceAt(
    DateTime now, {
    int periodSeconds = 60,
    int cycles = 3,
  }) {
    final age = ageSeconds(now);
    if (age <= periodSeconds) return Presence.fresh;
    if (age > periodSeconds * cycles) return Presence.offline;
    return Presence.delayed;
  }

  factory DeviceRecord.fromJson(
    Map<String, dynamic> json,
    DateTime receivedAt,
  ) {
    final id = json['ID'];
    if (id is! String || !RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(id)) {
      throw const FormatException('设备编号无效');
    }
    double coordinate(String key, double limit) {
      final value = json[key];
      if (value is! num || !value.isFinite || value.abs() > limit) {
        throw FormatException('$key 坐标无效');
      }
      return value.toDouble();
    }

    int integer(String key, int minimum, int maximum) {
      final value = json[key];
      if (value is! int || value < minimum || value > maximum) {
        throw FormatException('$key 超出允许范围');
      }
      return value;
    }

    final time = json['Time'];
    if (time is! String || time.length > 40) {
      throw const FormatException('时间字段无效');
    }
    Map<String, int>? transmissions;
    if (json['lora_tx'] case final Map values) {
      transmissions = {};
      for (final key in ['started', 'done', 'failed']) {
        final value = values[key];
        if (value is! int || value < 0) throw const FormatException('发射统计无效');
        transmissions[key] = value;
      }
    }
    return DeviceRecord(
      id: id.toUpperCase(),
      time: time,
      latitude: coordinate('lat', 90),
      longitude: coordinate('lon', 180),
      battery: integer('battery', 0, 100),
      rssi: integer('RSSI', -200, 50),
      snr: integer('SNR', -100, 100),
      slot: integer('slot', 0, 119),
      sos: integer('sos', 0, 1) == 1,
      receivedAt: receivedAt,
      timestamp: json.containsKey('timestamp')
          ? integer('timestamp', 0, 59999)
          : null,
      transmissions: transmissions,
    );
  }

  Map<String, dynamic> toJson() => {
    'ID': id,
    'Time': time,
    'lat': latitude,
    'lon': longitude,
    'battery': battery,
    'RSSI': rssi,
    'SNR': snr,
    'slot': slot,
    'sos': sos ? 1 : 0,
    'received_at': receivedAt.toIso8601String(),
    if (timestamp != null) 'timestamp': timestamp,
    if (transmissions != null) 'lora_tx': transmissions,
  };
}

class TelemetryDecoder {
  static const maxFrameBytes = 16384;
  final List<int> _pending = [];
  int _depth = 0;
  bool _inString = false;
  bool _escaped = false;
  int droppedFrames = 0;

  Iterable<String> add(List<int> bytes) sync* {
    for (final byte in bytes) {
      if (_depth == 0 && byte != 123) continue;
      _pending.add(byte);
      if (_pending.length > maxFrameBytes) {
        reset();
        droppedFrames++;
        continue;
      }
      if (_inString) {
        if (_escaped) {
          _escaped = false;
        } else if (byte == 92) {
          _escaped = true;
        } else if (byte == 34) {
          _inString = false;
        }
      } else if (byte == 34) {
        _inString = true;
      } else if (byte == 123) {
        _depth++;
      } else if (byte == 125) {
        _depth--;
        if (_depth == 0) {
          final frame = List<int>.of(_pending);
          reset();
          try {
            yield utf8.decode(frame);
          } on FormatException {
            droppedFrames++;
          }
        }
      }
    }
  }

  void reset() {
    _pending.clear();
    _depth = 0;
    _inString = false;
    _escaped = false;
  }

  static List<DeviceRecord> parse(String frame, DateTime now) {
    final decoded = jsonDecode(frame);
    if (decoded is! Map || decoded['list'] is! List) {
      throw const FormatException('不是设备上报 JSON');
    }
    final entries = decoded['list'] as List;
    if (entries.isEmpty || entries.length > 256) {
      throw const FormatException('设备列表长度无效');
    }
    return entries.map((entry) {
      if (entry is! Map<String, dynamic>) throw const FormatException('设备记录无效');
      return DeviceRecord.fromJson(entry, now);
    }).toList();
  }
}

List<int> encodeTerminal(
  String input, {
  required bool hex,
  String ending = '',
}) {
  if (!hex) return utf8.encode('$input$ending');
  final compact = input.replaceAll(RegExp(r'\s+'), '');
  if (compact.isEmpty ||
      compact.length.isOdd ||
      !RegExp(r'^[0-9a-fA-F]+$').hasMatch(compact)) {
    throw const FormatException('HEX 请输入成对的十六进制字节，例如 01 A0 FF');
  }
  return [
    for (var offset = 0; offset < compact.length; offset += 2)
      int.parse(compact.substring(offset, offset + 2), radix: 16),
  ];
}

String hexBytes(List<int> bytes) => bytes
    .map((value) => value.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join(' ');

double distanceMeters(
  double latitude,
  double longitude,
  double otherLatitude,
  double otherLongitude,
) {
  const radians = math.pi / 180;
  final deltaLat = (otherLatitude - latitude) * radians;
  final deltaLon = (otherLongitude - longitude) * radians;
  final haversine =
      math.pow(math.sin(deltaLat / 2), 2) +
      math.cos(latitude * radians) *
          math.cos(otherLatitude * radians) *
          math.pow(math.sin(deltaLon / 2), 2);
  return 6371008.8 * 2 * math.asin(math.sqrt(haversine.clamp(0, 1)));
}

/// Offset from one WGS84 point to another on the local tangent plane.
///
/// [east] and [north] are metres with the usual signs (east/north positive),
/// [bearing] is degrees clockwise from north (the direction you look from the
/// origin towards [GeoOffset]'s target). Over the few kilometres this app
/// deals with, the tangent-plane approximation is well under a metre off.
class GeoOffset {
  const GeoOffset({
    required this.east,
    required this.north,
    required this.distance,
    required this.bearing,
  });

  final double east;
  final double north;
  final double distance;
  final double bearing;

  /// Below this the two points are treated as the same spot, where a bearing
  /// has no meaning.
  static const coincidentMeters = 0.5;

  bool get isCoincident => distance < coincidentMeters;

  String get compass => isCoincident ? '—' : compassLabel(bearing);

  /// `+388 m` / `-388 m`: sign is kept so the side is unambiguous.
  String get eastText => signedMeters(east);

  String get northText => signedMeters(north);

  /// `221°` next to [compass]; `—` when the two points coincide.
  String get bearingText => isCoincident
      ? '—'
      : '${bearing.round().toString().padLeft(3, '0')}°';
}

GeoOffset geoOffset(
  double latitude,
  double longitude,
  double otherLatitude,
  double otherLongitude,
) {
  const radians = math.pi / 180;
  const earthRadius = 6371008.8;
  final middleLatitude = (latitude + otherLatitude) / 2 * radians;
  final east =
      (otherLongitude - longitude) * radians * earthRadius *
      math.cos(middleLatitude);
  final north = (otherLatitude - latitude) * radians * earthRadius;
  final distance = math.sqrt(east * east + north * north);
  var bearing = math.atan2(east, north) / radians;
  if (bearing < 0) bearing += 360;
  return GeoOffset(
    east: east,
    north: north,
    distance: distance,
    bearing: bearing,
  );
}

const _compassPoints = ['北', '东北', '东', '东南', '南', '西南', '西', '西北'];

/// Eight-point compass name for a 0–360° bearing.
String compassLabel(double bearing) {
  final index = ((bearing % 360) / 45).round() % 8;
  return _compassPoints[index];
}

/// `+388 m` keeps the sign; the magnitude switches to km past one kilometre.
String signedMeters(double metres) {
  final sign = metres < 0 ? '-' : '+';
  return '$sign${formatMeters(metres.abs())}';
}

String formatMeters(double metres) => metres < 1000
    ? '${metres.round()} m'
    : '${(metres / 1000).toStringAsFixed(2)} km';
