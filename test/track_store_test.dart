import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/device_tracks.dart';
import 'package:interphone_app/domain/sample_report.dart';
import 'package:interphone_app/domain/telemetry.dart';
import 'package:interphone_app/services/track_store.dart';

void main() {
  DeviceRecord report(
    DateTime receivedAt, {
    double latitude = 38.0,
    double longitude = 114.48,
  }) => DeviceRecord.fromJson({
    'ID': 'AABBCCDD',
    'Time': '2026-12-17 12:00:00',
    'lat': latitude,
    'lon': longitude,
    'battery': 100,
    'RSSI': -60,
    'SNR': 8,
    'slot': 1,
    'sos': 0,
  }, receivedAt);

  test(
    'counts rolling windows by device cycle and preserves lifetime baseline',
    () {
      final store = TrackStore.inMemory();
      final now = DateTime(2026, 12, 17, 12);
      store.seedLegacyCount('AABBCCDD', 20);
      store.addReports([
        report(now.subtract(const Duration(seconds: 10))),
        report(now.subtract(const Duration(seconds: 20)), latitude: 38.0001),
        report(now.subtract(const Duration(minutes: 2))),
      ]);
      store.seedLegacyCount('AABBCCDD', 999);

      final stats = store.receptionStats(
        'AABBCCDD',
        now: now,
        periodMilliseconds: 10000,
      );
      expect(stats.total, 23);
      expect(stats.lastMinute, 2);
      expect(stats.lastHour, 3);
      expect(stats.expectedPerMinute, 6);
      expect(stats.expectedPerHour, 360);
      expect(stats.successPerMinute, closeTo(100 / 3, 0.01));
      expect(stats.successPerHour, closeTo(100 / 120, 0.01));
      store.dispose();
    },
  );

  test(
    'route search groups points by day and deleting a route keeps counts',
    () {
      final store = TrackStore.inMemory();
      final now = DateTime(2026, 12, 17, 12);
      store.addReports([
        report(now.subtract(const Duration(seconds: 20))),
        report(now.subtract(const Duration(seconds: 10)), latitude: 38.001),
        report(now.subtract(const Duration(days: 1))),
        report(now, latitude: 0, longitude: 0),
      ]);

      final tracks = store.searchTracks(
        'AABBCCDD',
        from: now.subtract(const Duration(minutes: 1)),
        to: now,
      );
      expect(tracks, hasLength(1));
      expect(tracks.single.points, hasLength(2));
      expect(tracks.single.distanceMeters, greaterThan(100));

      store.deleteTrack(tracks.single);
      expect(
        store.searchTracks(
          'AABBCCDD',
          from: now.subtract(const Duration(minutes: 1)),
          to: now,
        ),
        isEmpty,
      );
      expect(
        store
            .receptionStats('AABBCCDD', now: now, periodMilliseconds: 10000)
            .total,
        4,
      );
      store.dispose();
    },
  );

  test('Tatan simulation makes four device tracks across the last hour', () {
    final now = DateTime(2026, 12, 17, 12);
    final reports = simulatedTatanTrackRecords(now: now);

    expect(reports, hasLength(4 * 361));
    expect(reports.first.id, 'FEED0001');
    expect(reports.first.receivedAt, now.subtract(const Duration(hours: 1)));
    expect(reports.last.receivedAt, now);
    expect(reports.map((record) => record.id).toSet(), {
      'FEED0001',
      'FEED0002',
      'FEED0003',
      'FEED0004',
    });
    expect(reports.every((record) => record.latitude > 37.99), isTrue);
    expect(reports.every((record) => record.latitude < 38.01), isTrue);
    expect(reports.every((record) => record.longitude > 114.47), isTrue);
    expect(reports.every((record) => record.longitude < 114.50), isTrue);
  });

  test('live Tatan updates follow an approximately three-kilometre route', () {
    final start = simulatedTatanRoutePosition(0);
    final turnaround = simulatedTatanRoutePosition(simulatedTatanRouteSteps);
    final distance = distanceMeters(
      start.latitude,
      start.longitude,
      turnaround.latitude,
      turnaround.longitude,
    );
    expect(distance, closeTo(3000, 40));

    final first = TelemetryDecoder.parse(
      simulatedTatanPositionUpdateFrame(
        step: 0,
        at: DateTime(2026, 12, 18, 10),
      ),
      DateTime(2026, 12, 18, 10),
    );
    final next = TelemetryDecoder.parse(
      simulatedTatanPositionUpdateFrame(
        step: 1,
        at: DateTime(2026, 12, 18, 10, 0, 1),
      ),
      DateTime(2026, 12, 18, 10, 0, 1),
    );
    expect(first, hasLength(4));
    expect(first.first.id, 'FEED0001');
    expect(first.first.transmissions, isNotNull);
    expect(first.skip(1).map((record) => record.id), [
      'FEED0002',
      'FEED0003',
      'FEED0004',
    ]);
    expect(first[1].latitude, inInclusiveRange(37.98, 38.02));
    expect(first[1].longitude, inInclusiveRange(114.47, 114.50));
    expect(next[1].latitude, isNot(first[1].latitude));
    expect(next[1].longitude, isNot(first[1].longitude));
    expect(first[1].latitude, isNot(inInclusiveRange(39.8, 40.0)));
  });

  test(
    'minute success rate is unavailable for a period of one minute or more',
    () {
      final stats = DeviceReceptionStatsCalculator.calculate(
        receivedAt: [DateTime(2026, 12, 17, 11, 59, 30)],
        total: 1,
        now: DateTime(2026, 12, 17, 12),
        periodMilliseconds: 60000,
      );
      expect(stats.lastMinute, 1);
      expect(stats.successPerMinute, isNull);
      expect(stats.expectedPerHour, 60);
    },
  );
}
