import 'package:flutter_test/flutter_test.dart';
import 'package:interphone_app/domain/telemetry.dart';
import 'package:interphone_app/services/app_state.dart';

import 'support/fake_ble.dart';

DeviceRecord record(
  String id, {
  int rssi = -80,
  int slot = 0,
  int ageSeconds = 0,
  bool sos = false,
  DateTime? at,
}) => DeviceRecord(
  id: id,
  time: '2026-12-09 17:00:00.000',
  latitude: 38,
  longitude: 114,
  battery: 60,
  rssi: rssi,
  snr: 5,
  slot: slot,
  sos: sos,
  receivedAt: (at ?? DateTime.now()).subtract(Duration(seconds: ageSeconds)),
);

void main() {
  final base = DateTime.now();

  test('presence follows the detection period and cycle count', () {
    expect(
      record('A0000001', ageSeconds: 30, at: base).presenceAt(
        base,
        periodSeconds: 60,
        cycles: 3,
      ),
      Presence.fresh,
    );
    expect(
      record('A0000001', ageSeconds: 61, at: base).presenceAt(
        base,
        periodSeconds: 60,
        cycles: 3,
      ),
      Presence.delayed,
    );
    expect(
      record('A0000001', ageSeconds: 181, at: base).presenceAt(
        base,
        periodSeconds: 60,
        cycles: 3,
      ),
      Presence.offline,
    );
    // A tighter period flags the same gap sooner.
    expect(
      record('A0000001', ageSeconds: 61, at: base).presenceAt(
        base,
        periodSeconds: 20,
        cycles: 2,
      ),
      Presence.offline,
    );
    expect(Presence.fresh.label, '最近收到');
    expect(Presence.delayed.label, '延迟');
    expect(Presence.offline.label, '离线');
  });

  test('device list sorts by signal or slot, SOS always first', () {
    final state = AppState(FakeBle(), ticking: false);
    state.records['A0000001'] = record('A0000001', rssi: -95, slot: 9);
    state.records['B0000002'] = record('B0000002', rssi: -60, slot: 4);
    state.records['C0000003'] = record('C0000003', rssi: -110, slot: 2);
    state.records['D0000004'] = record('D0000004', rssi: -120, slot: 7, sos: true);

    expect(state.devices.first.id, 'D0000004', reason: 'SOS is pinned on top');

    state.deviceSort = DeviceSort.rssi;
    expect(
      state.devices.map((item) => item.id).toList(),
      ['D0000004', 'B0000002', 'A0000001', 'C0000003'],
    );

    state.deviceSort = DeviceSort.slot;
    expect(
      state.devices.map((item) => item.id).toList(),
      ['D0000004', 'C0000003', 'B0000002', 'A0000001'],
    );

    state.deviceSort = DeviceSort.recent;
    expect(state.devices.first.id, 'D0000004');
    state.dispose();
  });

  test('deleted devices keep their report and count until restored', () async {
    final state = AppState(FakeBle(), ticking: false);
    state.records['FEED0002'] = record('FEED0002', rssi: -71);
    state.packets['FEED0002'] = 7;
    state.aliases['FEED0002'] = '队长';

    await state.remove('FEED0002');
    expect(state.records, isEmpty);
    expect(state.deleted.single.record.id, 'FEED0002');
    expect(state.deleted.single.name, '队长');
    expect(state.deleted.single.packets, 7);

    await state.restore('FEED0002');
    expect(state.records.containsKey('FEED0002'), true);
    expect(state.packetsOf('FEED0002'), 7);
    expect(state.aliases['FEED0002'], '队长');
    expect(state.deleted, isEmpty);

    await state.remove('FEED0002');
    expect(state.deleted, hasLength(1));
    await state.purgeDeleted();
    expect(state.deleted, isEmpty);
    expect(state.records, isEmpty);
    state.dispose();
  });

  test('received frames bump the per-device count', () {
    final state = AppState(FakeBle(), ticking: false);
    state.receive(
      '{"list":[{"ID":"FEED0001","Time":"2026-12-09 17:00:00","lat":38.0,'
              '"lon":114.0,"RSSI":0,"SNR":0,"slot":3,"battery":90,"sos":0}]}\r\n'
          .codeUnits,
    );
    state.receive(
      '{"list":[{"ID":"FEED0001","Time":"2026-12-09 17:00:01","lat":38.0,'
              '"lon":114.0,"RSSI":0,"SNR":0,"slot":3,"battery":90,"sos":0}]}\r\n'
          .codeUnits,
    );
    expect(state.packetsOf('FEED0001'), 2);
    expect(state.stateOf(state.records['FEED0001']!), isNot('离线'));
    state.dispose();
  });
}