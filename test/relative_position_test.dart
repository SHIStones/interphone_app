import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/telemetry.dart';

void main() {
  const originLatitude = 37.998940;
  const originLongitude = 114.483055;

  /// Longitude step that covers [metres] of ground at [latitude].
  double metresToLongitude(double metres, double latitude) =>
      metres /
      (6371008.8 * math.cos(latitude * math.pi / 180)) *
      180 /
      math.pi;

  test('one kilometre east reports +east, zero north and 90°', () {
    final target = originLongitude + metresToLongitude(1000, originLatitude);
    final offset = geoOffset(
      originLatitude,
      originLongitude,
      originLatitude,
      target,
    );
    expect(offset.east, closeTo(1000, 2));
    expect(offset.north.abs(), lessThan(1));
    expect(offset.bearing, closeTo(90, 0.5));
    expect(offset.compass, '东');
    expect(offset.eastText.startsWith('+'), isTrue);
  });

  test('one kilometre north reports +north and 0°', () {
    const step = 1000 / 6371008.8 * 180 / 3.141592653589793;
    final offset = geoOffset(
      originLatitude,
      originLongitude,
      originLatitude + step,
      originLongitude,
    );
    expect(offset.north, closeTo(1000, 2));
    expect(offset.east.abs(), lessThan(1));
    expect(offset.bearing, closeTo(0, 0.5));
    expect(offset.compass, '北');
  });

  test('offset is signed and reverses with the direction', () {
    const step = 1000 / 6371008.8 * 180 / 3.141592653589793;
    final toNorth = geoOffset(originLatitude, originLongitude, originLatitude + step, originLongitude);
    final backSouth = geoOffset(originLatitude + step, originLongitude, originLatitude, originLongitude);
    expect(toNorth.northText.startsWith('+'), isTrue);
    expect(backSouth.northText.startsWith('-'), isTrue);
    expect(backSouth.bearing, closeTo(180, 0.5));
    expect(backSouth.compass, '南');
  });

  test('southwest target reads 225° and 西南', () {
    const step = 1000 / 6371008.8 * 180 / 3.141592653589793;
    final offset = geoOffset(
      originLatitude,
      originLongitude,
      originLatitude - step,
      originLongitude - metresToLongitude(1000, originLatitude),
    );
    expect(offset.bearing, closeTo(225, 1));
    expect(offset.compass, '西南');
    expect(offset.eastText.startsWith('-'), isTrue);
    expect(offset.northText.startsWith('-'), isTrue);
  });

  test('coincident points have no bearing', () {
    final offset = geoOffset(
      originLatitude,
      originLongitude,
      originLatitude,
      originLongitude,
    );
    expect(offset.distance, 0);
    expect(offset.isCoincident, isTrue);
    expect(offset.compass, '—');
    expect(offset.bearingText, '—');
  });

  test('distance uses the same metres as the app-wide haversine', () {
    final offset = geoOffset(
      originLatitude,
      originLongitude,
      originLatitude + 0.0035,
      originLongitude + 0.0020,
    );
    final haversine = distanceMeters(
      originLatitude,
      originLongitude,
      originLatitude + 0.0035,
      originLongitude + 0.0020,
    );
    expect(offset.distance, closeTo(haversine, 0.002 * haversine));
  });

  test('compass sectors and distance formatting', () {
    expect(compassLabel(0), '北');
    expect(compassLabel(22.4), '北');
    expect(compassLabel(22.6), '东北');
    expect(compassLabel(90), '东');
    expect(compassLabel(315), '西北');
    expect(compassLabel(359.9), '北');
    expect(formatMeters(0), '0 m');
    expect(formatMeters(388.4), '388 m');
    expect(formatMeters(1234), '1.23 km');
    expect(signedMeters(-388.4), '-388 m');
    expect(signedMeters(0), '+0 m');
  });
}