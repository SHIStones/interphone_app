import 'dart:convert';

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
  };

  final entries = <Map<String, Object>>[
    entry('0001', latitude, longitude, battery: 92, rssi: -55, snr: 11, slot: 3),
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

/// A second frame with moved positions, to show an update on the map.
String simulatedUpdateFrame({
  required double latitude,
  required double longitude,
  DateTime? at,
}) {
  final now = at ?? DateTime.now();
  final time =
      '${now.year}-${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')} '
      '${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}:'
      '${now.second.toString().padLeft(2, '0')}';
  final entries = [
    {
      'ID': '${simulatedIdPrefix}0002',
      'Time': time,
      'lat': latitude + 0.0048,
      'lon': longitude + 0.0031,
      'battery': 74,
      'RSSI': -68,
      'SNR': 8,
      'slot': 21,
      'sos': 0,
    },
    {
      'ID': '${simulatedIdPrefix}0003',
      'Time': time,
      'lat': latitude - 0.0018,
      'lon': longitude + 0.0055,
      'battery': 41,
      'RSSI': -85,
      'SNR': 5,
      'slot': 47,
      'sos': 0,
    },
  ];
  return '${jsonEncode({'list': entries})}\r\n';
}