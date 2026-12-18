import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/config_protocol.dart';
import '../domain/device_tracks.dart';
import '../domain/telemetry.dart';
import 'ble_link.dart';
import 'config_client.dart';
import 'track_store.dart';

class TerminalEntry {
  const TerminalEntry(
    this.direction,
    this.bytes,
    this.time, {
    this.message,
    this.decodedText,
  });
  final String direction;
  final List<int> bytes;
  final DateTime time;
  final String? message;
  final String? decodedText;
  String get text => decodedText ?? utf8.decode(bytes, allowMalformed: true);
}

/// Order of the device list. Safety first: SOS is always pinned on top.
enum DeviceSort {
  recent('最近收到'),
  rssi('信号强度'),
  slot('槽号');

  const DeviceSort(this.label);
  final String label;

  static DeviceSort byName(String? value) => DeviceSort.values.firstWhere(
    (item) => item.name == value,
    orElse: () => DeviceSort.recent,
  );
}

/// A device the user deleted; kept so it can be restored from 我的 → 删除记录.
class DeletedDevice {
  const DeletedDevice({
    required this.record,
    required this.name,
    required this.deletedAt,
    this.packets = 0,
  });
  final DeviceRecord record;
  final String name;
  final DateTime deletedAt;
  final int packets;

  Map<String, dynamic> toJson() => {
    'record': record.toJson(),
    'name': name,
    'deleted_at': deletedAt.toIso8601String(),
    'packets': packets,
  };

  factory DeletedDevice.fromJson(Map<String, dynamic> json) {
    final record = Map<String, dynamic>.from(json['record'] as Map);
    return DeletedDevice(
      record: DeviceRecord.fromJson(
        record,
        DateTime.parse(record['received_at'] as String),
      ),
      name: (json['name'] ?? record['ID']).toString(),
      deletedAt: DateTime.parse(json['deleted_at'] as String),
      packets: (json['packets'] as num?)?.toInt() ?? 0,
    );
  }
}

class AppState extends ChangeNotifier {
  /// [configPacing] 打开时，写参数前会等设备 Flash 收尾并探一次在线状态；
  /// 界面测试里可以关掉，让帧序固定。
  AppState(
    this.ble, {
    bool ticking = true,
    bool configPacing = true,
    this._autoReadLoraPeriod = false,
    TrackStore? trackStore,
  }) : trackStore = trackStore ?? TrackStore.inMemory() {
    ble.addListener(_linkChanged);
    _incoming = ble.incoming.stream.listen(receive);
    config = ConfigClient(
      transport: _transportConfig,
      probeBeforeWrite: configPacing,
      writeSettleDelay: configPacing
          ? const Duration(milliseconds: 350)
          : Duration.zero,
    );
    config.addListener(_syncLoraPeriod);
    if (ticking) {
      _ticker = Timer.periodic(
        const Duration(seconds: 10),
        (_) => notifyListeners(),
      );
    }
  }
  final BleLink ble;
  final TrackStore trackStore;
  final bool _autoReadLoraPeriod;
  final Map<String, DeviceRecord> records = {};
  final List<TerminalEntry> terminal = [];

  /// 字节流分流：`{` 开头是 JSON 遥测，`55 AA` 开头是参数协议帧。
  final BleFrameRouter router = BleFrameRouter();

  /// 参数配置客户端，读写都走同一条蓝牙透传。
  late final ConfigClient config;

  final StringBuffer _rxText = StringBuffer();
  late ByteConversionSink _rxUtf8 = _newUtf8Sink();
  bool _disposed = false;
  final Map<String, String> aliases = {};
  StreamSubscription<List<int>>? _incoming;
  Timer? _ticker;
  Timer? _saveTimer;
  SharedPreferences? _preferences;
  String? localId;
  bool _wasConnected = false;
  bool _wasReady = false;
  bool hideUnnamed = true;
  String filter = '';

  /// Expected report interval. A device that misses one period is 延迟; after
  /// [offlineCycles] periods it is treated as 离线 and drawn greyed out.
  int detectSeconds = 60;
  int offlineCycles = 3;
  DeviceSort deviceSort = DeviceSort.recent;
  int? loraPeriodMilliseconds;
  bool loraPeriodLoading = false;
  bool _loraPeriodReadPending = false;
  final Map<String, int> _simulatedLoraPeriods = {};

  /// How many frames each device id has been seen in, this install.
  final Map<String, int> packets = {};

  /// Deleted devices, newest first; restorable from 我的 → 删除记录.
  final List<DeletedDevice> deleted = [];
  int receivedBytes = 0;
  int sentBytes = 0;
  int invalidReports = 0;

  /// 参数协议统计：成功解析的帧数、CRC/长度错误、应答超时。
  int configFrames = 0;
  int configErrors = 0;
  int _configRouterErrors = 0;

  /// Bytes that arrive within this window are shown as a single RX entry,
  /// the way SSCOM joins a serial packet. 0 disables the join.
  int rxJoinMs = 50;
  final List<int> _rxPending = [];
  final StringBuffer _rxPendingText = StringBuffer();
  DateTime? _rxPendingAt;
  Timer? _rxTimer;
  double? phoneLatitude;
  double? phoneLongitude;
  DateTime? phonePositionAt;
  bool phonePositionSimulated = false;
  bool locating = false;
  String? locationError;

  ByteConversionSink _newUtf8Sink() =>
      const Utf8Decoder(allowMalformed: true)
          .startChunkedConversion(StringConversionSink.fromStringSink(_rxText));

  void _resetReceiveStream() {
    flushRx();
    router.reset();
    config.reset();
    _rxUtf8.close();
    _rxText.clear();
    _rxUtf8 = _newUtf8Sink();
  }

  /// Writes the buffered RX bytes out as one log entry right away.
  void flushRx() {
    _rxTimer?.cancel();
    _rxTimer = null;
    if (_rxPending.isEmpty) return;
    final bytes = List<int>.of(_rxPending);
    final text = _rxPendingText.toString();
    final at = _rxPendingAt ?? DateTime.now();
    _rxPending.clear();
    _rxPendingText.clear();
    _rxPendingAt = null;
    terminal.add(TerminalEntry('RX', bytes, at, decodedText: text));
    if (terminal.length > 400) terminal.removeRange(0, terminal.length - 400);
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  List<DeviceRecord> get devices {
    final sorted = records.values.toList();
    sorted.sort((first, second) {
      if (first.sos != second.sos) return first.sos ? -1 : 1;
      if (deviceSort == DeviceSort.rssi) {
        final bySignal = second.rssi.compareTo(first.rssi);
        if (bySignal != 0) return bySignal;
      } else if (deviceSort == DeviceSort.slot) {
        final bySlot = first.slot.compareTo(second.slot);
        if (bySlot != 0) return bySlot;
      }
      return second.receivedAt.compareTo(first.receivedAt);
    });
    return sorted;
  }

  List<NearbyDevice> get nearby => ble.devices
      .where(
        (device) =>
            (!hideUnnamed || device.name.trim().isNotEmpty) &&
            ('${device.name} ${device.id}').toLowerCase().contains(
              filter.toLowerCase(),
            ),
      )
      .toList();
  String nameOf(DeviceRecord device) => aliases[device.id] ?? device.id;
  bool isLocalGateway(DeviceRecord device) =>
      device.id == localId || device.transmissions != null;
  int packetsOf(String id) => packets[id] ?? 0;
  Presence presenceOf(DeviceRecord device) => device.presenceAt(
    DateTime.now(),
    periodSeconds: detectSeconds,
    cycles: offlineCycles,
  );
  String stateOf(DeviceRecord device) =>
      isLocalGateway(device) && !ble.connected
      ? '蓝牙已断开'
      : presenceOf(device).label;
  String distanceTo(DeviceRecord device) {
    if (!device.hasPosition ||
        phoneLatitude == null ||
        phoneLongitude == null) {
      return '—';
    }
    final distance = distanceMeters(
      phoneLatitude!,
      phoneLongitude!,
      device.latitude,
      device.longitude,
    );
    return distance < 1000
        ? '${distance.round()} m'
        : '${(distance / 1000).toStringAsFixed(2)} km';
  }

  Future<void> initialize() async {
    _preferences = await SharedPreferences.getInstance();
    hideUnnamed = _preferences!.getBool('hide_unnamed') ?? true;
    // Older builds stored the same idea as “最近收到的有效期”.
    detectSeconds =
        (_preferences!.getInt('detect_seconds') ??
                _preferences!.getInt('freshness_seconds') ??
                60)
            .clamp(5, 3600);
    offlineCycles = (_preferences!.getInt('offline_cycles') ?? 3).clamp(2, 20);
    deviceSort = DeviceSort.byName(_preferences!.getString('device_sort'));
    rxJoinMs = (_preferences!.getInt('rx_join_ms') ?? 50).clamp(0, 1000);
    final savedLoraPeriod = _preferences!.getInt('lora_period_ms');
    if (savedLoraPeriod != null &&
        savedLoraPeriod >= 500 &&
        savedLoraPeriod <= 60000) {
      loraPeriodMilliseconds = savedLoraPeriod;
    }
    try {
      final savedAliases =
          jsonDecode(_preferences!.getString('aliases') ?? '{}') as Map;
      aliases.addAll(
        savedAliases.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        ),
      );
      final saved =
          jsonDecode(_preferences!.getString('records') ?? '[]') as List;
      for (final item in saved) {
        try {
          final record = DeviceRecord.fromJson(
            Map<String, dynamic>.from(item as Map),
            DateTime.parse(item['received_at'] as String),
          );
          records[record.id] = record;
        } catch (_) {
          continue;
        }
      }
      final counts = jsonDecode(_preferences!.getString('packets') ?? '{}');
      if (counts is Map) {
        counts.forEach((key, value) {
          if (value is num) packets[key.toString()] = value.toInt();
        });
      }
      for (final entry in packets.entries) {
        trackStore.seedLegacyCount(entry.key, entry.value);
      }
      final removed =
          jsonDecode(_preferences!.getString('deleted') ?? '[]') as List;
      for (final item in removed) {
        try {
          deleted.add(DeletedDevice.fromJson(Map<String, dynamic>.from(item)));
        } catch (_) {
          continue;
        }
      }
      if (ble is ReactiveBleLink) {
        final link = ble as ReactiveBleLink;
        link.serviceUuid =
            _preferences!.getString('service_uuid') ?? link.serviceUuid;
        link.notifyUuid =
            _preferences!.getString('notify_uuid') ?? link.notifyUuid;
        link.writeUuid =
            _preferences!.getString('write_uuid') ?? link.writeUuid;
      }
    } catch (_) {}
    _syncLoraPeriod();
    notifyListeners();
  }

  void _syncLoraPeriod() {
    final value = config.number(0x01);
    if (value == null || value < 500 || value > 60000) return;
    if (loraPeriodMilliseconds == value) return;
    loraPeriodMilliseconds = value;
    unawaited(_preferences?.setInt('lora_period_ms', value));
    notifyListeners();
  }

  Future<void> refreshLoraPeriod({bool force = false}) async {
    if (_disposed || !ble.ready || _loraPeriodReadPending) return;
    if (!force && loraPeriodMilliseconds != null) return;
    _loraPeriodReadPending = true;
    loraPeriodLoading = true;
    notifyListeners();
    try {
      await config.read(0x01);
    } catch (_) {
      if (!_disposed) _syncLoraPeriod();
    } finally {
      _loraPeriodReadPending = false;
      loraPeriodLoading = false;
      notifyListeners();
    }
  }

  DeviceReceptionStats receptionStatsOf(String id, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final period = loraPeriodForDevice(id);
    final stored = trackStore.receptionStats(
      id,
      now: current,
      periodMilliseconds: period,
    );
    return DeviceReceptionStats(
      total: stored.total > packetsOf(id) ? stored.total : packetsOf(id),
      lastMinute: stored.lastMinute,
      lastHour: stored.lastHour,
      periodMilliseconds: period,
    );
  }

  int? loraPeriodForDevice(String id) =>
      _simulatedLoraPeriods[id] ?? loraPeriodMilliseconds;

  void _linkChanged() {
    final becameReady = ble.ready && !_wasReady;
    if (_wasReady && !ble.ready) _resetReceiveStream();
    if (!ble.connected && _wasConnected) _resetReceiveStream();
    if (ble.connected && !_wasConnected) {
      _resetReceiveStream();
      localId = null;
    }
    _wasConnected = ble.connected;
    _wasReady = ble.ready;
    if (becameReady && _autoReadLoraPeriod) {
      unawaited(refreshLoraPeriod(force: true));
    }
    notifyListeners();
  }

  /// 收到一段蓝牙字节：先按首字节分流，JSON 走遥测解析，`55 AA` 走参数协议。
  ///
  /// 显示缓冲只收 JSON 与帧外字节，二进制参数帧单独记成一条带说明的 RX，
  /// 这样「接收合并超时」不会把两种报文搅在一起。
  void receive(List<int> bytes) {
    if (_disposed) return;
    receivedBytes += bytes.length;
    final now = DateTime.now();
    router.add(
      bytes,
      onText: (chunk) {
        _rxUtf8.add(chunk);
        _rxPending.addAll(chunk);
        _rxPendingText.write(_rxText.toString());
        _rxText.clear();
      },
      onJson: _handleJson,
      onConfig: _handleConfig,
    );
    if (_rxPending.isNotEmpty) {
      _rxPendingAt ??= now;
      if (rxJoinMs <= 0) {
        flushRx();
      } else {
        _rxTimer?.cancel();
        _rxTimer = Timer(Duration(milliseconds: rxJoinMs), () {
          flushRx();
          notifyListeners();
        });
      }
    }
    final broken = router.crcErrors + router.lengthErrors;
    if (broken != _configRouterErrors) {
      final delta = broken - _configRouterErrors;
      _configRouterErrors = broken;
      configErrors += delta;
      _log(
        TerminalEntry(
          '错误',
          const [],
          now,
          message: '参数帧校验失败 $delta 次（CRC 或长度不对，已按协议丢弃）',
        ),
      );
    }
    notifyListeners();
  }

  void _handleJson(String frame) {
    if (!frame.trimLeft().startsWith('{')) return;
    try {
      _acceptReports(TelemetryDecoder.parse(frame, DateTime.now()));
    } on FormatException {
      invalidReports++;
    }
  }

  void injectSimulatedReports(
    List<DeviceRecord> reports, {
    int? periodMilliseconds,
  }) {
    if (_disposed || reports.isEmpty) return;
    if (periodMilliseconds != null &&
        periodMilliseconds >= 500 &&
        periodMilliseconds <= 86400000) {
      for (final id in reports.map((report) => report.id).toSet()) {
        _simulatedLoraPeriods[id] = periodMilliseconds;
      }
    }
    _acceptReports(reports, simulated: true);
    _log(
      TerminalEntry(
        'RX',
        const [],
        DateTime.now(),
        decodedText: '[模拟] 注入 ${reports.length} 条设备轨迹记录',
      ),
    );
    notifyListeners();
  }

  void _acceptReports(
    List<DeviceRecord> incomingRecords, {
    bool simulated = false,
  }) {
    if (incomingRecords.isEmpty) return;
    localId = incomingRecords.first.id;
    for (final record in incomingRecords) {
      records[record.id] = record;
      packets[record.id] = (packets[record.id] ?? 0) + 1;
    }
    try {
      trackStore.addReports(incomingRecords, simulated: simulated);
    } catch (failure) {
      _log(
        TerminalEntry(
          '错误',
          const [],
          DateTime.now(),
          message: '保存轨迹记录失败：$failure',
        ),
      );
    }
    if (records.length > 512) {
      final oldest = records.values.toList()
        ..sort(
          (first, second) => first.receivedAt.compareTo(second.receivedAt),
        );
      for (final record in oldest.take(records.length - 512)) {
        records.remove(record.id);
      }
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(seconds: 1),
      () => unawaited(_saveRecords()),
    );
  }

  void _handleConfig(ConfigFrame frame, List<int> raw) {
    flushRx();
    configFrames++;
    config.handleFrame(frame);
    _log(
      TerminalEntry(
        'RX',
        raw,
        DateTime.now(),
        decodedText: '[配置] ${describeConfigResponse(frame)}',
      ),
    );
  }

  /// 参数请求的发送通道：真实写入蓝牙，并把请求记进收发页日志。
  Future<void> _transportConfig(List<int> bytes) async {
    flushRx();
    try {
      await ble.write(bytes);
      sentBytes += bytes.length;
      _log(
        TerminalEntry(
          'TX',
          bytes,
          DateTime.now(),
          decodedText: '[配置] ${describeConfigRequest(bytes)}',
        ),
      );
    } finally {
      notifyListeners();
    }
  }

  void _log(TerminalEntry entry) {
    terminal.add(entry);
    if (terminal.length > 400) terminal.removeRange(0, terminal.length - 400);
  }

  Future<void> send(
    String input, {
    required bool hex,
    required String ending,
  }) async {
    final bytes = encodeTerminal(input, hex: hex, ending: ending);
    try {
      flushRx();
      await ble.write(bytes);
      sentBytes += bytes.length;
      _log(TerminalEntry('TX', bytes, DateTime.now()));
    } catch (failure) {
      _log(TerminalEntry('错误', const [], DateTime.now(), message: '$failure'));
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  void clearTerminal() {
    _rxTimer?.cancel();
    _rxTimer = null;
    _rxPending.clear();
    _rxPendingText.clear();
    _rxPendingAt = null;
    terminal.clear();
    receivedBytes = 0;
    sentBytes = 0;
    notifyListeners();
  }

  /// [milliseconds] 0 shows every notification separately; 1–1000 joins the
  /// bytes that arrive within that window into one RX entry.
  Future<void> setRxJoinMs(int milliseconds) async {
    rxJoinMs = milliseconds.clamp(0, 1000);
    flushRx();
    await _preferences?.setInt('rx_join_ms', rxJoinMs);
    notifyListeners();
  }

  void setFilter(String value) {
    filter = value;
    notifyListeners();
  }

  void setHideUnnamed(bool value) {
    hideUnnamed = value;
    unawaited(_preferences?.setBool('hide_unnamed', value));
    notifyListeners();
  }

  /// Drops records that match [test] and persists the change.
  ///
  /// Used by the explicit “模拟接收” entry to undo simulated devices; the live
  /// UI never removes records by itself.
  Future<void> forget(bool Function(DeviceRecord record) test) async {
    final removed = records.values
        .where(test)
        .map((record) => record.id)
        .toList();
    if (removed.isEmpty) return;
    for (final id in removed) {
      records.remove(id);
      packets.remove(id);
      _simulatedLoraPeriods.remove(id);
      if (localId == id) localId = null;
    }
    trackStore.deleteDevices(removed);
    notifyListeners();
    await _saveRecords();
  }

  /// Moves a device out of the live list into 删除记录, keeping its last report
  /// (and therefore its last position) so it can be restored later.
  Future<void> remove(String id) async {
    final record = records.remove(id);
    if (record == null) return;
    deleted.insert(
      0,
      DeletedDevice(
        record: record,
        name: nameOf(record),
        deletedAt: DateTime.now(),
        packets: packetsOf(id),
      ),
    );
    if (deleted.length > 50) deleted.removeRange(50, deleted.length);
    if (localId == id) localId = null;
    notifyListeners();
    await _saveRecords();
    await _saveDeleted();
  }

  /// Puts a deleted device (name, last report and count) back in the live list.
  Future<void> restore(String id) async {
    final index = deleted.indexWhere((item) => item.record.id == id);
    if (index < 0) return;
    final item = deleted.removeAt(index);
    records[id] = item.record;
    packets[id] = item.packets;
    if (item.name.isNotEmpty && item.name != id) aliases[id] = item.name;
    notifyListeners();
    await _saveRecords();
    await _saveDeleted();
    await _preferences?.setString('aliases', jsonEncode(aliases));
  }

  /// Empties 删除记录 for good; the confirmation happens in the UI.
  Future<void> purgeDeleted() async {
    if (deleted.isEmpty) return;
    deleted.clear();
    notifyListeners();
    await _saveDeleted();
  }

  Future<void> _saveDeleted() async {
    try {
      await _preferences?.setString(
        'deleted',
        jsonEncode(deleted.map((item) => item.toJson()).toList()),
      );
    } catch (failure) {
      _log(
        TerminalEntry(
          '错误',
          const [],
          DateTime.now(),
          message: '保存删除记录失败：$failure',
        ),
      );
      notifyListeners();
    }
  }

  Future<void> rename(String id, String value) async {
    if (value.trim().isEmpty) {
      aliases.remove(id);
    } else {
      aliases[id] = value.trim();
    }
    await _preferences?.setString('aliases', jsonEncode(aliases));
    notifyListeners();
  }

  Future<void> saveSettings({
    required int detect,
    required int cycles,
    required DeviceSort sort,
    required String service,
    required String notify,
    required String write,
  }) async {
    detectSeconds = detect.clamp(5, 3600);
    offlineCycles = cycles.clamp(2, 20);
    deviceSort = sort;
    await _preferences?.setInt('detect_seconds', detectSeconds);
    await _preferences?.setInt('offline_cycles', offlineCycles);
    await _preferences?.setString('device_sort', deviceSort.name);
    if (ble is ReactiveBleLink) {
      await ble.disconnect();
      final link = ble as ReactiveBleLink;
      link.serviceUuid = service;
      link.notifyUuid = notify;
      link.writeUuid = write;
      await _preferences?.setString('service_uuid', service);
      await _preferences?.setString('notify_uuid', notify);
      await _preferences?.setString('write_uuid', write);
    }
    notifyListeners();
  }

  Future<void> _saveRecords() async {
    try {
      await _preferences?.setString(
        'records',
        jsonEncode(records.values.map((record) => record.toJson()).toList()),
      );
      await _preferences?.setString('packets', jsonEncode(packets));
    } catch (failure) {
      _log(
        TerminalEntry(
          '错误',
          const [],
          DateTime.now(),
          message: '保存设备记录失败：$failure',
        ),
      );
      notifyListeners();
    }
  }

  Future<void> locate() async {
    if (locating) return;
    locating = true;
    locationError = null;
    notifyListeners();
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('请开启手机定位服务');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('请在系统设置中允许使用定位');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      phoneLatitude = position.latitude;
      phoneLongitude = position.longitude;
      phonePositionAt = position.timestamp;
      phonePositionSimulated = false;
    } catch (failure) {
      locationError = '$failure';
    } finally {
      locating = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _rxUtf8.close();
    _ticker?.cancel();
    _saveTimer?.cancel();
    _rxTimer?.cancel();
    _rxTimer = null;
    _rxPending.clear();
    _rxPendingText.clear();
    _rxPendingAt = null;
    unawaited(_incoming?.cancel());
    config.removeListener(_syncLoraPeriod);
    config.dispose();
    trackStore.dispose();
    ble.removeListener(_linkChanged);
    ble.dispose();
    super.dispose();
  }
}
