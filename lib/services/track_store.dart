import 'package:sqlite3/sqlite3.dart';

import '../domain/device_tracks.dart';
import '../domain/telemetry.dart';

class TrackStore {
  TrackStore.inMemory() : _database = sqlite3.openInMemory() {
    _createSchema();
  }

  TrackStore.persistent(String path) : _database = sqlite3.open(path) {
    _createSchema();
  }

  final Database _database;
  bool _disposed = false;

  void _createSchema() {
    _database.execute('''
      CREATE TABLE IF NOT EXISTS device_reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        device_id TEXT NOT NULL,
        received_at_us INTEGER NOT NULL,
        device_time TEXT NOT NULL,
        latitude REAL,
        longitude REAL,
        battery INTEGER NOT NULL,
        rssi INTEGER NOT NULL,
        snr INTEGER NOT NULL,
        slot INTEGER NOT NULL,
        sos INTEGER NOT NULL,
        simulated INTEGER NOT NULL DEFAULT 0,
        UNIQUE(device_id, received_at_us)
      )
    ''');
    _database.execute('''
      CREATE INDEX IF NOT EXISTS idx_device_reports_time
      ON device_reports(device_id, received_at_us)
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS device_legacy_counts (
        device_id TEXT PRIMARY KEY,
        count INTEGER NOT NULL
      )
    ''');
  }

  void seedLegacyCount(String deviceId, int count) {
    if (_disposed || count <= 0) return;
    _database.execute(
      '''
      INSERT OR IGNORE INTO device_legacy_counts(device_id, count)
      SELECT ?, ? WHERE NOT EXISTS (
        SELECT 1 FROM device_reports WHERE device_id = ?
      )
      ''',
      [deviceId, count, deviceId],
    );
  }

  void addReports(Iterable<DeviceRecord> reports, {bool simulated = false}) {
    if (_disposed) return;
    final batch = reports.toList(growable: false);
    if (batch.isEmpty) return;
    final statement = _database.prepare('''
      INSERT OR IGNORE INTO device_reports(
        device_id, received_at_us, device_time, latitude, longitude,
        battery, rssi, snr, slot, sos, simulated
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    _database.execute('BEGIN IMMEDIATE');
    try {
      for (final report in batch) {
        statement.execute([
          report.id,
          report.receivedAt.toUtc().microsecondsSinceEpoch,
          report.time,
          report.hasPosition ? report.latitude : null,
          report.hasPosition ? report.longitude : null,
          report.battery,
          report.rssi,
          report.snr,
          report.slot,
          report.sos ? 1 : 0,
          simulated ? 1 : 0,
        ]);
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
    }
  }

  DeviceReceptionStats receptionStats(
    String deviceId, {
    required DateTime now,
    required int? periodMilliseconds,
  }) {
    if (_disposed) {
      return DeviceReceptionStats(
        total: 0,
        lastMinute: 0,
        lastHour: 0,
        periodMilliseconds: periodMilliseconds,
      );
    }
    final nowUs = now.toUtc().microsecondsSinceEpoch;
    final row = _database
        .select(
          '''
          SELECT
            COALESCE(MAX(legacy.count), 0) + COUNT(reports.id) AS total,
            COALESCE(SUM(CASE WHEN reports.received_at_us > ? AND reports.received_at_us <= ? THEN 1 ELSE 0 END), 0) AS minute_count,
            COALESCE(SUM(CASE WHEN reports.received_at_us > ? AND reports.received_at_us <= ? THEN 1 ELSE 0 END), 0) AS hour_count
          FROM device_legacy_counts AS legacy
          LEFT JOIN device_reports AS reports ON reports.device_id = legacy.device_id
          WHERE legacy.device_id = ?
          GROUP BY legacy.device_id
          UNION ALL
          SELECT
            COUNT(reports.id) AS total,
            COALESCE(SUM(CASE WHEN reports.received_at_us > ? AND reports.received_at_us <= ? THEN 1 ELSE 0 END), 0) AS minute_count,
            COALESCE(SUM(CASE WHEN reports.received_at_us > ? AND reports.received_at_us <= ? THEN 1 ELSE 0 END), 0) AS hour_count
          FROM device_reports AS reports
          WHERE reports.device_id = ? AND NOT EXISTS (
            SELECT 1 FROM device_legacy_counts WHERE device_id = ?
          )
          LIMIT 1
          ''',
          [
            nowUs - Duration.microsecondsPerMinute,
            nowUs,
            nowUs - Duration.microsecondsPerHour,
            nowUs,
            deviceId,
            nowUs - Duration.microsecondsPerMinute,
            nowUs,
            nowUs - Duration.microsecondsPerHour,
            nowUs,
            deviceId,
            deviceId,
          ],
        )
        .first;
    return DeviceReceptionStats(
      total: row['total'] as int,
      lastMinute: row['minute_count'] as int,
      lastHour: row['hour_count'] as int,
      periodMilliseconds: periodMilliseconds,
    );
  }

  List<DeviceTrack> searchTracks(
    String deviceId, {
    required DateTime from,
    required DateTime to,
  }) {
    if (_disposed || from.isAfter(to)) return const [];
    final rows = _database.select(
      '''
      SELECT received_at_us, latitude, longitude
      FROM device_reports
      WHERE device_id = ? AND latitude IS NOT NULL AND longitude IS NOT NULL
        AND received_at_us >= ? AND received_at_us <= ?
      ORDER BY received_at_us ASC
      ''',
      [
        deviceId,
        from.toUtc().microsecondsSinceEpoch,
        to.toUtc().microsecondsSinceEpoch,
      ],
    );
    final byDay = <DateTime, List<DeviceTrackPoint>>{};
    for (final row in rows) {
      final at = DateTime.fromMicrosecondsSinceEpoch(
        row['received_at_us'] as int,
      );
      final day = DateTime(at.year, at.month, at.day);
      byDay
          .putIfAbsent(day, () => [])
          .add(
            DeviceTrackPoint(
              receivedAt: at,
              latitude: row['latitude'] as double,
              longitude: row['longitude'] as double,
            ),
          );
    }
    return [
      for (final entry in byDay.entries)
        DeviceTrack(
          deviceId: deviceId,
          day: entry.key,
          points: List.unmodifiable(entry.value),
          distanceMeters: _distance(entry.value),
        ),
    ];
  }

  double _distance(List<DeviceTrackPoint> points) {
    var distance = 0.0;
    for (var index = 1; index < points.length; index++) {
      distance += distanceMeters(
        points[index - 1].latitude,
        points[index - 1].longitude,
        points[index].latitude,
        points[index].longitude,
      );
    }
    return distance;
  }

  void deleteTrack(DeviceTrack track) {
    if (_disposed) return;
    _database.execute(
      '''
      UPDATE device_reports SET latitude = NULL, longitude = NULL
      WHERE device_id = ? AND received_at_us >= ? AND received_at_us <= ?
        AND latitude IS NOT NULL AND longitude IS NOT NULL
      ''',
      [
        track.deviceId,
        track.deleteFrom.toUtc().microsecondsSinceEpoch,
        track.deleteTo.toUtc().microsecondsSinceEpoch,
      ],
    );
  }

  void deleteDevices(Iterable<String> deviceIds) {
    if (_disposed) return;
    final statement = _database.prepare(
      'DELETE FROM device_reports WHERE device_id = ?',
    );
    final counts = _database.prepare(
      'DELETE FROM device_legacy_counts WHERE device_id = ?',
    );
    _database.execute('BEGIN IMMEDIATE');
    try {
      for (final id in deviceIds) {
        statement.execute([id]);
        counts.execute([id]);
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
      counts.close();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _database.close();
  }
}
