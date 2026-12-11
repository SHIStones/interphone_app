import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/sample_report.dart';
import 'package:interphone_app/domain/telemetry.dart';
import 'package:interphone_app/services/app_state.dart';
import 'package:interphone_app/services/ble_link.dart';

import 'support/fake_ble.dart';

void main() {
  test('pretty JSON and terminal UTF8 survive notification boundaries', () {
    final frame = const JsonEncoder.withIndent('  ').convert({
      'list': [fixtureRecord()],
    });
    expect(TelemetryDecoder().add(utf8.encode(frame)).single, frame);
    final state = AppState(FakeBle(), ticking: false);
    // 逐字节场景关掉合并，直接看每个通知的文本。
    state.setRxJoinMs(0);
    final bytes = utf8.encode('中文🙂测试\r\n');
    for (final byte in bytes) {
      state.receive([byte]);
    }
    expect(state.terminal.map((entry) => entry.text).join(), '中文🙂测试\r\n');
    expect(state.terminal.expand((entry) => entry.bytes), bytes);
    state.dispose();
  });
  test('reassembles every possible split including UTF8 and nested JSON', () {
    final frame = jsonEncode({
      'list': [
        fixtureRecord()..['extra'] = '测试{内容}\\"',
        fixtureRecord(id: '07624DB3'),
      ],
      'nested': {'value': 2},
    });
    final bytes = utf8.encode('$frame\r\n');
    for (var split = 1; split < bytes.length; split++) {
      final decoder = TelemetryDecoder();
      final frames = [
        ...decoder.add(bytes.sublist(0, split)),
        ...decoder.add(bytes.sublist(split)),
      ];
      expect(frames, [frame]);
      expect(TelemetryDecoder.parse(frames.single, DateTime.now()).length, 2);
    }
  });
  test(
    'accepts adjacent complete objects without CRLF like reference parser',
    () {
      final frame = jsonEncode({
        'list': [fixtureRecord()],
      });
      expect(TelemetryDecoder().add(utf8.encode('text$frame$frame')).toList(), [
        frame,
        frame,
      ]);
    },
  );
  test('drops oversized frame and resets partial bytes after disconnect', () {
    final decoder = TelemetryDecoder();
    decoder.add(utf8.encode('{${'a' * 20000}\r\n')).toList();
    expect(decoder.droppedFrames, 1);
    decoder.add(utf8.encode('{"list":')).toList();
    decoder.reset();
    final frame = jsonEncode({
      'list': [fixtureRecord()],
    });
    expect(decoder.add(utf8.encode(frame)).toList(), [frame]);
  });
  test(
    'validates coordinates and metadata, handles no fix without hiding equator',
    () {
      final now = DateTime.now();
      expect(
        DeviceRecord.fromJson(
          fixtureRecord(latitude: 0, longitude: 0),
          now,
        ).hasPosition,
        false,
      );
      expect(
        DeviceRecord.fromJson(
          fixtureRecord(latitude: 0, longitude: 30),
          now,
        ).hasPosition,
        true,
      );
      for (final value in [
        fixtureRecord(latitude: 91),
        fixtureRecord(battery: 101),
        fixtureRecord()..['slot'] = 120,
        fixtureRecord()..['timestamp'] = 60000,
      ]) {
        expect(() => DeviceRecord.fromJson(value, now), throwsFormatException);
      }
    },
  );
  test('future and old timestamps cannot appear freshly received', () {
    final now = DateTime.now();
    final record = DeviceRecord.fromJson(fixtureRecord(), now);
    expect(record.isFresh(now.add(const Duration(seconds: 149))), true);
    expect(record.isFresh(now.add(const Duration(seconds: 150))), false);
    expect(record.isFresh(now.subtract(const Duration(seconds: 1))), false);
  });
  test('HEX validates pairs and text preserves Chinese and CRLF', () {
    expect(encodeTerminal('01 aA\nff', hex: true, ending: '\r\n'), [
      1,
      170,
      255,
    ]);
    expect(
      utf8.decode(encodeTerminal('测试', hex: false, ending: '\r\n')),
      '测试\r\n',
    );
    expect(() => encodeTerminal('1 Z0', hex: true), throwsFormatException);
  });
  test(
    'receive merges peers and local identity; sending does not fake reception',
    () async {
      final ble = FakeBle();
      final state = AppState(ble, ticking: false);
      await ble.connect(const NearbyDevice('one', 'one_talkie', -50));
      state.receive(
        utf8.encode(
          '${jsonEncode({
            'list': [fixtureRecord(), fixtureRecord(id: '07624DB3')],
          })}\r\n',
        ),
      );
      state.receive(
        utf8.encode(
          '${jsonEncode({
            'list': [fixtureRecord(battery: 80)],
          })}\r\n',
        ),
      );
      expect(state.localId, '0762421C');
      expect(state.records.length, 2);
      expect(state.records['0762421C']!.battery, 80);
      await state.send('hello', hex: false, ending: '\r\n');
      expect(ble.writes.single, utf8.encode('hello\r\n'));
      expect(state.terminal.last.direction, 'TX');
      expect(state.records.length, 2);
      ble.failWrites = true;
      await expectLater(
        state.send('oops', hex: false, ending: ''),
        throwsStateError,
      );
      expect(state.terminal.last.direction, '错误');
      expect(state.sentBytes, 7);
      await ble.disconnect();
      expect(state.stateOf(state.records[state.localId]!), '蓝牙已断开');
      state.dispose();
    },
  );
  test('sample report fixture parses into four devices with positions', () {
    final records = TelemetryDecoder.parse(
      simulatedReportFrame(
        latitude: 38.02,
        longitude: 114.5,
        at: DateTime(2026, 12, 9, 17, 5, 12),
        sos: true,
      ),
      DateTime(2026, 12, 9, 17, 5, 13),
    );
    expect(records, hasLength(5));
    expect(records.first.id, 'FEED0001');
    expect(records.first.time, '2026-12-09 17:05:12');
    expect(records.first.hasPosition, true);
    expect(records.every((record) => record.id.startsWith('FEED')), true);
    expect(records.last.sos, true);
    expect(records.last.latitude, closeTo(38.0212, 1e-9));
  });

  test(
    'distance is geodesic and requires known phone and device positions',
    () {
      expect(distanceMeters(0, 0, 0, 1), closeTo(111195, 5));
      final state = AppState(FakeBle(), ticking: false);
      expect(
        state.distanceTo(
          DeviceRecord.fromJson(fixtureRecord(), DateTime.now()),
        ),
        '—',
      );
      state.dispose();
    },
  );
}
