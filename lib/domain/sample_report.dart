import 'dart:convert';
import 'dart:math' as math;

import 'telemetry.dart';

/// A CRLF-framed report in the same shape the firmware sends.
///
/// This is a fixture for the explicit “模拟接收” entry and for tests. Nothing
/// here is injected into the live UI on its own: the report only reaches
/// [AppState.receive] after the user taps the entry, and every simulated device
/// id starts with `FEED` so it can be removed again in one tap.
const simulatedIdPrefix = 'FEED';

String simulatedReportFrame({
  required double latitude,
  required double longitude,
  DateTime? at,
  bool sos = false,
}) {
  final now = at ?? DateTime.now();
  final time =
      '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')} '
      '${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}:'
      '${now.second.toString().padLeft(2, '0')}';

  Map<String, Object> entry(
    String suffix,
    double lat,
    double lon, {
    required int battery,
    required int rssi,
    required int snr,
    required int slot,
    bool alarm = false,
  }) => {
    'ID': '$simulatedIdPrefix$suffix',
    'Time': time,
    'lat': lat,
    'lon': lon,
    'battery': battery,
    'RSSI': rssi,
    'SNR': snr,
    'slot': slot,
    'sos': alarm ? 1 : 0,
    if (suffix == '0001') 'lora_tx': {'started': 1, 'done': 1, 'failed': 0},
  };

  final entries = <Map<String, Object>>[
    entry(
      '0001',
      latitude,
      longitude,
      battery: 92,
      rssi: -55,
      snr: 11,
      slot: 3,
    ),
    entry(
      '0002',
      latitude + 0.0035,
      longitude + 0.0020,
      battery: 76,
      rssi: -71,
      snr: 7,
      slot: 21,
    ),
    entry(
      '0003',
      latitude - 0.0025,
      longitude + 0.0042,
      battery: 43,
      rssi: -88,
      snr: 4,
      slot: 47,
    ),
    entry(
      '0004',
      latitude - 0.0040,
      longitude - 0.0035,
      battery: 18,
      rssi: -103,
      snr: 2,
      slot: 88,
    ),
    if (sos)
      entry(
        '0005',
        latitude + 0.0012,
        longitude + 0.0030,
        battery: 6,
        rssi: -96,
        snr: 3,
        slot: 61,
        alarm: true,
      ),
  ];
  return '${jsonEncode({'list': entries})}\r\n';
}

const simulatedTatanLatitude = 38.000807;
const simulatedTatanLongitude = 114.484182;

const _simulatedTatanRoute = [
  (37.9873, 114.4842),
  (37.9935, 114.4848),
  (38.0008, 114.4836),
  (38.0074, 114.4849),
  (38.0143, 114.4840),
];

const simulatedTatanRouteSteps = 180;

({double latitude, double longitude}) simulatedTatanRoutePosition(int step) {
  final cycleStep = step % (simulatedTatanRouteSteps * 2);
  final progress = cycleStep <= simulatedTatanRouteSteps
      ? cycleStep / simulatedTatanRouteSteps
      : (simulatedTatanRouteSteps * 2 - cycleStep) / simulatedTatanRouteSteps;
  final segmentPosition = progress * (_simulatedTatanRoute.length - 1);
  final segment = segmentPosition.floor().clamp(
    0,
    _simulatedTatanRoute.length - 2,
  );
  final segmentProgress = segmentPosition - segment;
  final start = _simulatedTatanRoute[segment];
  final end = _simulatedTatanRoute[segment + 1];
  return (
    latitude: start.$1 + (end.$1 - start.$1) * segmentProgress,
    longitude: start.$2 + (end.$2 - start.$2) * segmentProgress,
  );
}

String simulatedTatanPositionUpdateFrame({required int step, DateTime? at}) {
  final time = at ?? DateTime.now();
  final timeText =
      '${time.year.toString().padLeft(4, '0')}-'
      '${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')} '
      '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}:'
      '${time.second.toString().padLeft(2, '0')}';
  final origin = simulatedTatanRoutePosition(step);
  final longitudeMetersPerDegree =
      111320 * math.cos(origin.latitude * math.pi / 180);
  const deviceOffsets = [(0.0, 0.0), (15.0, -10.0), (-12.0, 12.0), (4.0, 22.0)];
  const battery = [98, 84, 72, 61];
  const slots = [0, 26, 53, 89];
  final entries = <Map<String, Object>>[];

  for (var device = 0; device < deviceOffsets.length; device++) {
    final latitude = origin.latitude + deviceOffsets[device].$1 / 111320;
    final longitude =
        origin.longitude + deviceOffsets[device].$2 / longitudeMetersPerDegree;
    entries.add({
      'ID': '$simulatedIdPrefix${(device + 1).toString().padLeft(4, '0')}',
      'Time': timeText,
      'lat': device == 0 ? 0.0 : latitude,
      'lon': device == 0 ? 0.0 : longitude,
      'battery': battery[device],
      'RSSI': device == 0 ? 0 : -52 - device * 9,
      'SNR': device == 0 ? 0 : 12 - device * 2,
      'slot': slots[device],
      'sos': 0,
      if (device == 0)
        'lora_tx': {'started': step + 1, 'done': step + 1, 'failed': 0},
      if (device > 0) 'timestamp': time.millisecond,
    });
  }
  return '${jsonEncode({'list': entries})}\r\n';
}

List<DeviceRecord> simulatedTatanTrackRecords({
  DateTime? now,
  int periodMilliseconds = 10000,
  Duration duration = const Duration(hours: 1),
}) {
  final end = now ?? DateTime.now();
  final interval = periodMilliseconds.clamp(500, 86400000);
  final steps = (duration.inMilliseconds / interval).floor();
  const northOffsets = [0.0, 58.0, -42.0, 36.0, -64.0, 12.0, 72.0];
  const eastOffsets = [0.0, -46.0, 38.0, 78.0, -25.0, 52.0, -68.0];
  const deviceOffsets = [
    [0.0, 0.0],
    [52.0, -38.0],
    [-46.0, 55.0],
    [74.0, 62.0],
  ];
  const battery = [98, 84, 72, 61];
  const slot = [0, 26, 53, 89];
  final longitudeMetersPerDegree =
      111320 * math.cos(simulatedTatanLatitude * math.pi / 180);
  final generated = <DeviceRecord>[];

  for (var step = 0; step <= steps; step++) {
    final at = end.subtract(Duration(milliseconds: (steps - step) * interval));
    final progress = steps == 0 ? 0.0 : step / steps;
    final segmentPosition = progress * (northOffsets.length - 1);
    final segment = segmentPosition.floor().clamp(0, northOffsets.length - 2);
    final segmentProgress = segmentPosition - segment;
    final north =
        northOffsets[segment] +
        (northOffsets[segment + 1] - northOffsets[segment]) * segmentProgress;
    final east =
        eastOffsets[segment] +
        (eastOffsets[segment + 1] - eastOffsets[segment]) * segmentProgress;
    final time = at.toLocal();
    final timeText =
        '${time.year.toString().padLeft(4, '0')}-'
        '${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}:'
        '${time.second.toString().padLeft(2, '0')}';
    for (var device = 0; device < deviceOffsets.length; device++) {
      final deviceNorth = north + deviceOffsets[device][0];
      final deviceEast = east + deviceOffsets[device][1];
      generated.add(
        DeviceRecord.fromJson({
          'ID': '$simulatedIdPrefix${(device + 1).toString().padLeft(4, '0')}',
          'Time': timeText,
          'lat': simulatedTatanLatitude + deviceNorth / 111320,
          'lon':
              simulatedTatanLongitude + deviceEast / longitudeMetersPerDegree,
          'battery': battery[device],
          'RSSI': -52 - device * 9,
          'SNR': 12 - device * 2,
          'slot': slot[device],
          'sos': 0,
          'timestamp': time.second * 1000 + time.millisecond,
          if (device == 0)
            'lora_tx': {'started': step + 1, 'done': step + 1, 'failed': 0},
        }, at),
      );
    }
  }
  return generated;
}
