import 'package:latlong2/latlong.dart';

class DeviceTrackPoint {
  const DeviceTrackPoint({
    required this.receivedAt,
    required this.latitude,
    required this.longitude,
  });

  final DateTime receivedAt;
  final double latitude;
  final double longitude;

  LatLng get position => LatLng(latitude, longitude);
}

class DeviceTrack {
  const DeviceTrack({
    required this.deviceId,
    required this.day,
    required this.points,
    required this.distanceMeters,
  });

  final String deviceId;
  final DateTime day;
  final List<DeviceTrackPoint> points;
  final double distanceMeters;

  DateTime get startedAt => points.first.receivedAt;
  DateTime get endedAt => points.last.receivedAt;
  DateTime get deleteFrom => startedAt;
  DateTime get deleteTo => endedAt;
}

class DeviceReceptionStats {
  const DeviceReceptionStats({
    required this.total,
    required this.lastMinute,
    required this.lastHour,
    required this.periodMilliseconds,
  });

  final int total;
  final int lastMinute;
  final int lastHour;
  final int? periodMilliseconds;

  int? get expectedPerMinute {
    final period = periodMilliseconds;
    if (period == null ||
        period <= 0 ||
        period >= Duration.millisecondsPerMinute) {
      return null;
    }
    return Duration.millisecondsPerMinute ~/ period;
  }

  int? get expectedPerHour {
    final period = periodMilliseconds;
    if (period == null ||
        period <= 0 ||
        period > Duration.millisecondsPerHour) {
      return null;
    }
    return Duration.millisecondsPerHour ~/ period;
  }

  double? _successRate(int received, int? expected) {
    if (expected == null || expected <= 0) return null;
    return (received / expected * 100).clamp(0, 100).toDouble();
  }

  double? get successPerMinute => _successRate(lastMinute, expectedPerMinute);

  double? get successPerHour => _successRate(lastHour, expectedPerHour);
}

class DeviceReceptionStatsCalculator {
  const DeviceReceptionStatsCalculator._();

  static DeviceReceptionStats calculate({
    required Iterable<DateTime> receivedAt,
    required int total,
    required DateTime now,
    required int? periodMilliseconds,
  }) {
    final minuteStart = now.subtract(const Duration(minutes: 1));
    final hourStart = now.subtract(const Duration(hours: 1));
    var lastMinute = 0;
    var lastHour = 0;
    for (final at in receivedAt) {
      if (at.isAfter(minuteStart) && !at.isAfter(now)) lastMinute++;
      if (at.isAfter(hourStart) && !at.isAfter(now)) lastHour++;
    }
    return DeviceReceptionStats(
      total: total,
      lastMinute: lastMinute,
      lastHour: lastHour,
      periodMilliseconds: periodMilliseconds,
    );
  }
}
