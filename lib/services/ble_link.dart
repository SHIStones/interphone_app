import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

import '../domain/ble_channels.dart';

class NearbyDevice {
  const NearbyDevice(this.id, this.name, this.rssi);
  final String id;
  final String name;
  final int rssi;
}

abstract class BleLink extends ChangeNotifier {
  bool scanning = false;
  bool connecting = false;
  bool connected = false;
  bool ready = false;
  bool sending = false;
  String? deviceId;
  String deviceName = '';
  String status = '未连接';
  String? error;
  List<NearbyDevice> devices = [];
  final incoming = StreamController<List<int>>.broadcast(sync: true);

  // Defaults preserve compatibility with AppState and existing test transports.
  List<BleGattService> get discoveredServices => const [];
  BleChannelSelection? get activeChannels => null;
  bool get discoveringChannels => false;
  bool get selectingChannels => false;
  Future<void> selectChannels({
    required BleGattService service,
    required BleGattCharacteristic notify,
    required BleGattCharacteristic write,
  }) async => throw UnsupportedError('此连接不支持手动选择通道');
  Future<void> rediscoverChannels() async {}
  Future<void> startScan();
  Future<void> stopScan();
  Future<void> connect(NearbyDevice device);
  Future<void> disconnect();
  Future<void> write(List<int> bytes);
}

class ReactiveBleLink extends BleLink {
  final FlutterReactiveBle _ble;
  StreamSubscription<DiscoveredDevice>? _scan;
  StreamSubscription<ConnectionStateUpdate>? _connection;
  StreamSubscription<List<int>>? _notifications;
  StreamSubscription<BleStatus>? _adapter;
  Characteristic? _writer;
  bool _writeWithResponse = true;
  int _mtu = 23;
  int _generation = 0;
  int _channelGeneration = 0;
  int _scanGeneration = 0;
  bool _disposed = false;
  Future<void> _cleanup = Future<void>.value();
  Future<void> _scanCleanup = Future<void>.value();
  List<BleGattService> _services = const [];
  final Map<BleGattCharacteristic, Characteristic> _characteristics = {};
  BleChannelSelection? _activeChannels;
  bool _discovering = false;
  bool _selecting = false;
  String serviceUuid = ch9141ServiceUuid;
  String notifyUuid = ch9141NotifyUuid;
  String writeUuid = ch9141WriteUuid;

  @override
  List<BleGattService> get discoveredServices => _services;
  @override
  BleChannelSelection? get activeChannels => _activeChannels;
  @override
  bool get discoveringChannels => _discovering;
  @override
  bool get selectingChannels => _selecting;

  ReactiveBleLink({FlutterReactiveBle? ble})
    : _ble = ble ?? FlutterReactiveBle() {
    _adapter = _ble.statusStream.listen((value) {
      if (_disposed) return;
      if (value != BleStatus.ready && value != BleStatus.unknown) {
        error = switch (value) {
          BleStatus.poweredOff => '请在手机系统中打开蓝牙',
          BleStatus.unauthorized => '蓝牙权限未授予，请检查系统设置',
          BleStatus.locationServicesDisabled => '此手机扫描蓝牙需要开启系统定位服务',
          _ => '当前设备的蓝牙不可用',
        };
        unawaited(stopScan());
        if (connected || connecting) unawaited(disconnect());
      }
      _changed();
    });
  }

  bool _current(int token) => !_disposed && token == _generation;
  bool _currentChannel(int token, int channelToken) =>
      _current(token) && connected && channelToken == _channelGeneration;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _permissions() async {
    if (Platform.isAndroid) {
      final sdk =
          await const MethodChannel('interphone/platform')
              .invokeMethod<int>('sdkInt') ??
          31;
      final permissions = sdk >= 31
          ? [Permission.bluetoothScan, Permission.bluetoothConnect]
          : [Permission.locationWhenInUse];
      final grants = await permissions.request();
      if (grants.values.any((value) => !value.isGranted)) {
        throw StateError('请允许附近设备权限；旧版安卓还需要定位权限');
      }
    }
    if (_ble.status != BleStatus.ready) {
      await _ble.statusStream
          .firstWhere((value) => value == BleStatus.ready)
          .timeout(
            const Duration(seconds: 8),
            onTimeout: () => throw StateError('请开启手机蓝牙和所需权限'),
          );
    }
  }

  @override
  Future<void> startScan() async {
    if (_disposed || scanning) return;
    final token = ++_scanGeneration;
    scanning = true;
    error = null;
    _changed();
    try {
      await _scanCleanup;
      if (token != _scanGeneration || _disposed) return;
      await _permissions();
      if (token != _scanGeneration || _disposed) return;
      devices = [];
      final scan = _ble
          .scanForDevices(withServices: [], scanMode: ScanMode.lowLatency)
          .listen(
            (result) {
              if (token != _scanGeneration || _disposed) return;
              devices.removeWhere((device) => device.id == result.id);
              devices.add(NearbyDevice(result.id, result.name, result.rssi));
              devices.sort(
                (first, second) => second.rssi.compareTo(first.rssi),
              );
              _changed();
            },
            onError: (Object failure) {
              if (token != _scanGeneration || _disposed) return;
              error = '扫描失败：$failure';
              unawaited(stopScan());
            },
            onDone: () {
              if (token == _scanGeneration && !_disposed) unawaited(stopScan());
            },
          );
      if (token != _scanGeneration || _disposed) {
        await scan.cancel();
      } else {
        _scan = scan;
      }
    } catch (failure) {
      if (token == _scanGeneration && !_disposed) {
        error = '$failure';
        scanning = false;
        _changed();
      }
    }
  }

  @override
  Future<void> stopScan() async {
    final token = ++_scanGeneration;
    final oldScan = _scan;
    _scan = null;
    scanning = false;
    final cleanup = _scanCleanup.then((_) => oldScan?.cancel());
    _scanCleanup = cleanup.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _changed();
    try {
      await cleanup;
    } catch (failure) {
      if (token == _scanGeneration && !_disposed) {
        error = '停止扫描失败：$failure';
        _changed();
      }
    }
  }

  // Captured subscriptions and a shared barrier prevent old teardown from
  // cancelling a new connection or a newly selected notification subscription.
  Future<void> _queueCleanup({
    StreamSubscription<List<int>>? notifications,
    StreamSubscription<ConnectionStateUpdate>? connection,
  }) {
    final cleanup = _cleanup.then((_) async {
      try {
        await notifications?.cancel();
      } finally {
        await connection?.cancel();
      }
    });
    _cleanup = cleanup.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return cleanup;
  }

  Future<void> _detachConnection() {
    final notifications = _notifications;
    final connection = _connection;
    _notifications = null;
    _connection = null;
    return _queueCleanup(notifications: notifications, connection: connection);
  }

  void _resetChannels() {
    ++_channelGeneration;
    _writer = null;
    _activeChannels = null;
    _services = const [];
    _characteristics.clear();
    ready = false;
    sending = false;
    _discovering = false;
    _selecting = false;
    _mtu = 23;
  }

  @override
  Future<void> connect(NearbyDevice device) async {
    if (_disposed) return;
    // Reserve intent BEFORE any await so cancellation during teardown wins.
    final token = ++_generation;
    _resetChannels();
    connected = false;
    connecting = true;
    deviceId = device.id;
    deviceName = device.name.isEmpty ? device.id : device.name;
    status = '正在连接';
    error = null;
    final cleanup = _detachConnection();
    _changed();
    try {
      await Future.wait([cleanup, stopScan()]);
      if (!_current(token)) return;
      await _permissions();
      if (!_current(token)) return;
      final connection = _ble
          .connectToDevice(
            id: device.id,
            connectionTimeout: const Duration(seconds: 12),
          )
          .listen(
            (update) {
              if (!_current(token)) return;
              if (update.connectionState == DeviceConnectionState.connected) {
                if (connected) return;
                connected = true;
                connecting = false;
                unawaited(_setup(device.id, token));
              } else if (update.connectionState ==
                  DeviceConnectionState.disconnected) {
                if (update.failure != null) error = '${update.failure}';
                unawaited(_disconnectWithStatus('连接已断开'));
              }
            },
            onError: (Object failure) {
              if (!_current(token)) return;
              error = '连接失败：$failure';
              unawaited(_disconnectWithStatus('连接失败'));
            },
            onDone: () {
              if (_current(token)) unawaited(_disconnectWithStatus('连接已断开'));
            },
          );
      if (!_current(token)) {
        await _queueCleanup(connection: connection);
      } else {
        _connection = connection;
      }
    } catch (failure) {
      if (_current(token)) {
        error = '连接失败：$failure';
        await _disconnectWithStatus('连接失败');
      }
    }
  }

  Future<void> _setup(String id, int token) async {
    if (!_current(token) || !connected) return;
    _discovering = true;
    status = '正在发现收发通道';
    error = null;
    _changed();
    try {
      await _ble.discoverAllServices(id).timeout(const Duration(seconds: 12));
      if (!_current(token)) return;
      final services = await _ble
          .getDiscoveredServices(id)
          .timeout(const Duration(seconds: 12));
      if (!_current(token)) return;
      final found = <BleGattService>[];
      final handles = <BleGattCharacteristic, Characteristic>{};
      for (final service in services) {
        final characteristics = <BleGattCharacteristic>[];
        for (final characteristic in service.characteristics) {
          final entry = BleGattCharacteristic(
            uuid: characteristic.id.toString(),
            notifiable: characteristic.isNotifiable,
            indicatable: characteristic.isIndicatable,
            writeWithResponse: characteristic.isWritableWithResponse,
            writeWithoutResponse: characteristic.isWritableWithoutResponse,
          );
          characteristics.add(entry);
          handles[entry] = characteristic;
        }
        found.add(
          BleGattService(
            uuid: service.id.toString(),
            characteristics: characteristics,
          ),
        );
      }
      var mtu = 23;
      try {
        // iOS returns its negotiated MTU; size negotiation affects Android only.
        mtu = await _ble
            .requestMtu(deviceId: id, mtu: 247)
            .timeout(const Duration(seconds: 4));
      } catch (_) {
        mtu = 23;
      }
      if (!_current(token)) return;
      _mtu = mtu.clamp(23, 247);
      _services = List.unmodifiable(found);
      _characteristics.addAll(handles);
      _discovering = false;
      final selection = selectAutomaticBleChannels(
        _services,
        serviceUuid: serviceUuid,
        notifyUuid: notifyUuid,
        writeUuid: writeUuid,
      );
      if (selection == null) {
        status = '已连接 · 请选择收发通道';
        error = '未找到唯一且可用的配置或旧版通道，请在下方手动选择。';
        _changed();
      } else {
        await _applyChannels(selection, token);
      }
    } catch (failure) {
      if (_current(token)) {
        _discovering = false;
        _selecting = false;
        ready = false;
        _writer = null;
        status = '已连接 · 通道未就绪';
        error = '通道设置失败：$failure';
        _changed();
      }
    }
  }

  @override
  Future<void> rediscoverChannels() async {
    if (!connected ||
        _disposed ||
        _discovering ||
        _selecting ||
        sending ||
        ready) {
      return;
    }
    _resetChannels();
    await _setup(deviceId!, _generation);
  }

  @override
  Future<void> selectChannels({
    required BleGattService service,
    required BleGattCharacteristic notify,
    required BleGattCharacteristic write,
  }) async {
    if (_disposed || !connected || _discovering || _selecting || sending) {
      throw StateError('请等待连接、通道发现或当前发送完成后再选择');
    }
    final selection = selectManualBleChannels(
      _services,
      service: service,
      notify: notify,
      write: write,
    );
    await _applyChannels(selection, _generation);
  }

  Future<void> _applyChannels(BleChannelSelection selection, int token) async {
    selectManualBleChannels(
      _services,
      service: selection.service,
      notify: selection.notify,
      write: selection.write,
    );
    final notify = _characteristics[selection.notify]!;
    final writer = _characteristics[selection.write]!;
    final channelToken = ++_channelGeneration;
    _selecting = true;
    ready = false;
    _writer = null;
    _activeChannels = null;
    error = null;
    status = '正在启用收发通道';
    final oldNotifications = _notifications;
    _notifications = null;
    final cleanup = _queueCleanup(notifications: oldNotifications);
    _changed();
    try {
      await cleanup;
      if (!_currentChannel(token, channelToken)) return;
      final notifications = notify.subscribe().listen(
        (bytes) {
          if (_currentChannel(token, channelToken)) incoming.add(bytes);
        },
        onError: (Object failure) =>
            _channelFailed(token, channelToken, '接收通道异常：$failure'),
        onDone: () => _channelFailed(token, channelToken, '接收通道已关闭，请重新选择通道'),
      );
      if (!_currentChannel(token, channelToken)) {
        await _queueCleanup(notifications: notifications);
        return;
      }
      _notifications = notifications;
      _writer = writer;
      _writeWithResponse = selection.write.writeWithResponse;
      _activeChannels = selection;
      _selecting = false;
      ready = true;
      status = switch (selection.source) {
        BleChannelSource.configured => '已连接 · 配置通道已启用',
        BleChannelSource.legacy => '已连接 · 旧版兼容通道已启用',
        BleChannelSource.manual => '已连接 · 手动通道已启用',
      };
      _changed();
    } catch (failure) {
      _channelFailed(token, channelToken, '通道启用失败：$failure');
    }
  }

  void _channelFailed(int token, int channelToken, String message) {
    if (!_currentChannel(token, channelToken)) return;
    ++_channelGeneration;
    ready = false;
    _selecting = false;
    _writer = null;
    _activeChannels = null;
    status = '已连接 · 请选择收发通道';
    error = message;
    final notifications = _notifications;
    _notifications = null;
    unawaited(
      _queueCleanup(notifications: notifications).catchError((Object _) {}),
    );
    _changed();
  }

  @override
  Future<void> disconnect() => _disconnectWithStatus('未连接');

  Future<void> _disconnectWithStatus(String message) async {
    final token = ++_generation;
    _resetChannels();
    connected = false;
    connecting = false;
    status = message;
    final cleanup = _detachConnection();
    _changed();
    try {
      await cleanup;
    } catch (failure) {
      if (_current(token)) {
        error = '清理蓝牙连接失败：$failure';
        _changed();
      }
    }
  }

  @override
  Future<void> write(List<int> bytes) async {
    final writer = _writer;
    if (_disposed || !connected || !ready || writer == null) {
      throw StateError('请先连接并选择可收发的蓝牙通道');
    }
    if (sending) throw StateError('上一条数据仍在发送');
    if (bytes.isEmpty || bytes.length > 8192) {
      throw StateError('单次发送应为 1～8192 字节');
    }
    final token = _generation;
    final channelToken = _channelGeneration;
    final withResponse = _writeWithResponse;
    final payload = List<int>.of(bytes);
    final chunkSize = math.min(_mtu - 3, 244).clamp(20, 244);
    sending = true;
    _changed();
    void checkConnection() {
      if (!_currentChannel(token, channelToken) || !ready) {
        throw StateError('连接或通道已改变，数据可能只发送了一部分');
      }
    }

    try {
      for (var offset = 0; offset < payload.length; offset += chunkSize) {
        checkConnection();
        final chunk = payload.sublist(
          offset,
          math.min(payload.length, offset + chunkSize),
        );
        await writer
            .write(chunk, withResponse: withResponse)
            .timeout(const Duration(seconds: 8));
        checkConnection();
        if (!withResponse) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          checkConnection();
        }
      }
    } finally {
      // A stale write must not clear a new session's sending flag.
      if (_current(token) && (identical(_writer, writer) || _writer == null)) {
        sending = false;
        _changed();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stopScan());
    unawaited(disconnect());
    unawaited(_adapter?.cancel());
    unawaited(incoming.close());
    super.dispose();
  }
}
