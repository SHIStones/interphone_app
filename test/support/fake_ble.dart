import 'dart:async';

import 'package:interphone_app/services/ble_link.dart';

class FakeBle extends BleLink {
  final List<List<int>> writes = [];
  bool failWrites = false;
  @override
  Future<void> startScan() async {
    scanning = true;
    devices = [
      const NearbyDevice('AA:BB:CC:DD:EE:01', '0762421C_talkie', -48),
      const NearbyDevice('AA:00', '', -80),
    ];
    notifyListeners();
  }

  @override
  Future<void> stopScan() async {
    scanning = false;
    notifyListeners();
  }

  @override
  Future<void> connect(NearbyDevice device) async {
    scanning = false;
    connected = true;
    ready = true;
    deviceName = device.name;
    deviceId = device.id;
    status = '已连接';
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    connected = false;
    ready = false;
    notifyListeners();
  }

  @override
  Future<void> write(List<int> bytes) async {
    if (!ready || failWrites) throw StateError('写入失败');
    writes.add(List<int>.of(bytes));
  }

  @override
  void dispose() {
    unawaited(incoming.close());
    super.dispose();
  }
}

Map<String, dynamic> fixtureRecord({
  String id = '0762421C',
  double latitude = 37.998940,
  double longitude = 114.483055,
  int battery = 100,
  bool sos = false,
}) => {
  'ID': id,
  'Time': '2026-12-09 14:20:30.000',
  'lat': latitude,
  'lon': longitude,
  'RSSI': -82,
  'SNR': -12,
  'slot': 1,
  'battery': battery,
  'sos': sos ? 1 : 0,
};
