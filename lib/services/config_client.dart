import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/config_protocol.dart';

/// 一个参数的最新值，带到达时间与四字节原文。
class ConfigValue {
  const ConfigValue({
    required this.param,
    required this.bytes,
    required this.at,
  });

  final int param;
  final List<int> bytes;
  final DateTime at;

  int? get number =>
      bytes.length == configNumberBytes ? decodeU32(bytes) : null;

  String get text =>
      String.fromCharCodes(bytes.where((byte) => byte >= 0x20 && byte <= 0x7E));

  String get described => describeConfigValue(param, bytes);
}

class ConfigTimeoutException implements Exception {
  const ConfigTimeoutException(this.param, this.attempts);
  final int param;
  final int attempts;

  @override
  String toString() =>
      '设备没有应答「${configParamName(param)}」，已重发 ${attempts - 1} 次'
      '（对讲机长时间不应答时，重新上电再试）';
}

class ConfigOfflineException implements Exception {
  const ConfigOfflineException();
  @override
  String toString() => '请先连接蓝牙并启用收发通道';
}

/// 参数配置客户端：请求串行、按 300 ms 超时重发（写入 2500 ms，设备名/密码
/// 3000 ms），读最多 3 次、写最多 2 次；响应和通知都会更新本地参数缓存。
///
/// 与固件 `app_config_protocol.c` 的约定一致的地方：
/// - 设备一次只解析一帧请求，必须先收到上一条响应再发下一条，所以这里串行；
/// - 写参数要落 Flash 再`bsp_config_save`，部分机器（固件实测 07621BE2）单次
///   提交超过 1 秒才回响应，所以写命令的超时预算远大于读命令，且少重发一次，
///   避免同一份写入被重复提交；
/// - 写 LoRa 参数时如果射频正在发射，设备回 `0x06` 设备忙——这不是错误，等
///   一个发射周期过去再发一次就行，所以对忙单独重试，不占用超时次数；
/// - 「读全部」「写多个」的错误响应里 PARAM 填的是出错的那一项，不是请求里的
///   0，所以这两条命令只按命令码匹配响应。
class ConfigClient extends ChangeNotifier {
  ConfigClient({
    required this.transport,
    this.readTimeout = const Duration(milliseconds: 300),
    this.writeTimeout = const Duration(milliseconds: 2500),
    this.identityTimeout = const Duration(seconds: 3),
    this.maxAttempts = 3,
    this.maxWriteAttempts = 2,
    this.maxBusyRetries = 3,
    this.busyRetryDelay = const Duration(milliseconds: 250),
    this.resyncDelay = const Duration(milliseconds: 300),
    this.writeSettleDelay = const Duration(milliseconds: 350),
    this.probeBeforeWrite = true,
    this.onLog,
  });

  final Future<void> Function(List<int> bytes) transport;
  final Duration readTimeout;

  /// 写命令的超时：设备要先写 Flash 再回帧，慢的机器要 1 秒以上。
  final Duration writeTimeout;
  final Duration identityTimeout;
  final int maxAttempts;
  final int maxWriteAttempts;

  /// 设备回「忙」时最多再试几次，每次间隔 [busyRetryDelay]。
  final int maxBusyRetries;
  final Duration busyRetryDelay;

  /// 等待固件丢弃超时半帧的静默时间；不能用有效命令做重同步。
  final Duration resyncDelay;

  /// 每条写命令之间的间隔：设备刚写完 Flash 时串口字节会被丢掉。
  final Duration writeSettleDelay;

  /// 写参数前是否先探一次在线状态（测试里可关）。
  final bool probeBeforeWrite;

  /// 触发过几次重同步，方便在状态栏上看到设备「卡住又被拉回来」。
  int resyncs = 0;

  /// 便于把请求/响应写进收发页日志。
  final void Function(String direction, String text)? onLog;

  final Map<int, ConfigValue> values = {};
  int? protocolVersion;
  int requests = 0;
  int timeouts = 0;
  int errorResponses = 0;
  int busyResponses = 0;
  int unsolicitedFrames = 0;
  String status = '';

  Future<void> _chain = Future<void>.value();
  Completer<ConfigFrame>? _pending;
  int? _pendingCmd;
  int? _pendingParam;
  int? _pendingInst;

  /// 断连或通道切换时递增，阻止旧连接排队中的读写请求继续执行。
  int _session = 0;
  int get session => _session;

  void _checkSession(int expected) {
    if (expected != _session) throw const ConfigOfflineException();
  }

  static bool _isWriteCmd(int cmd) =>
      cmd == configWrite || cmd == configWriteMany;

  Duration _timeoutFor(int param, int cmd) {
    if (param == 0x20 || param == 0x21) return identityTimeout;
    return _isWriteCmd(cmd) ? writeTimeout : readTimeout;
  }

  int _attemptsFor(int cmd) =>
      _isWriteCmd(cmd) ? maxWriteAttempts : maxAttempts;

  /// 等待固件接收解析器的半帧空闲超时，不向设备发送额外命令。
  Future<void> _resync() async {
    if (resyncDelay > Duration.zero) {
      await Future<void>.delayed(resyncDelay);
    }
  }

  bool get hasData => values.isNotEmpty;

  /// 缓存键带上实例：对讲 Channel A/B 用同一参数 ID 的两个实例。
  static int key(int param, int inst) => (inst << 8) | (param & 0xFF);

  ConfigValue? value(int param, {int inst = 0}) => values[key(param, inst)];

  int? number(int param, {int inst = 0}) => value(param, inst: inst)?.number;

  String? text(int param, {int inst = 0}) => value(param, inst: inst)?.text;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final expected = _session;
    final next = _chain.then((_) {
      _checkSession(expected);
      return action();
    });
    _chain = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// 整表命令的响应不按 PARAM 匹配：设备的错误帧会把 PARAM 填成出错项。
  static bool _matchesByCmdOnly(int? cmd) => cmd == 0x83 || cmd == 0x84;

  Future<ConfigFrame> _request({
    required int cmd,
    required int param,
    int inst = 0,
    List<int> data = const [],
    int? attemptsCap,
    Duration? timeoutCap,
    bool resyncOnFailure = true,
  }) => _serialize(() async {
    final expected = _session;
    final frame = encodeConfigRequest(
      cmd: cmd,
      param: param,
      inst: inst,
      data: data,
    );
    Object? lastFailure;
    var attemptsLeft = attemptsCap ?? _attemptsFor(cmd);
    final timeout = timeoutCap ?? _timeoutFor(param, cmd);
    var attempts = 0;
    var busyRetries = 0;
    var resynced = false;
    while (true) {
      _checkSession(expected);
      if (attemptsLeft <= 0) {
        if (resynced || !resyncOnFailure) break;
        resynced = true;
        resyncs++;
        await _resync();
        attemptsLeft = 1;
        continue;
      }
      attempts++;
      requests++;
      final completer = Completer<ConfigFrame>();
      _pending = completer;
      _pendingCmd = cmd | 0x80;
      _pendingParam = param;
      _pendingInst = inst;
      try {
        await transport(frame);
      } catch (failure) {
        _clearPending();
        rethrow;
      }
      final ConfigFrame response;
      try {
        response = await completer.future.timeout(timeout);
      } on TimeoutException {
        _clearPending();
        timeouts++;
        attemptsLeft--;
        lastFailure = ConfigTimeoutException(param, attempts);
        continue;
      }
      _clearPending();
      final code = response.errorCode;
      if (code == null) return response;
      final isWrite = _isWriteCmd(cmd);
      if (code == 0x06 && isWrite && busyRetries < maxBusyRetries) {
        // 正在发射，等一个短窗口再发；这次不算超时次数。
        busyRetries++;
        busyResponses++;
        await Future<void>.delayed(busyRetryDelay);
        continue;
      }
      errorResponses++;
      throw ConfigException(code, param: _failingParam(response, param));
    }
    throw lastFailure ?? ConfigTimeoutException(param, attempts);
  });

  /// 错误响应对应的参数：整表命令用设备回报的出错项，其余用请求参数。
  int? _failingParam(ConfigFrame frame, int requested) {
    if (_matchesByCmdOnly(frame.cmd) && configParam(frame.param) != null) {
      return frame.param;
    }
    return requested;
  }

  void _clearPending() {
    _pending = null;
    _pendingCmd = null;
    _pendingParam = null;
    _pendingInst = null;
  }

  /// 处理一帧来自设备的数据；返回是否被当作响应/通知消化掉。
  bool handleFrame(ConfigFrame frame) {
    final error = frame.errorCode;
    if (frame.isNotification) {
      _apply(frame.param, frame.inst, frame.data);
      unsolicitedFrames++;
      notifyListeners();
      return true;
    }
    if (!frame.isResponse) return false;
    if (error == null && frame.cmd == 0x81) {
      final definition = configParam(frame.param);
      if (definition?.kind == ConfigKind.number && frame.numberValue == null) {
        unsolicitedFrames++;
        return true;
      }
      _apply(frame.param, frame.inst, frame.data);
      if (frame.param == 0x00) protocolVersion = frame.numberValue;
      notifyListeners();
    } else if (error == null && frame.cmd == 0x83) {
      final count = _applyAll(frame.data);
      status = '已读取 $count 项参数';
      notifyListeners();
    }
    final pending = _pending;
    if (pending == null || pending.isCompleted) {
      unsolicitedFrames++;
      return true;
    }
    final sameCmd = frame.cmd == _pendingCmd;
    final sameTarget =
        _matchesByCmdOnly(frame.cmd) ||
        (frame.param == _pendingParam && frame.inst == _pendingInst);
    if (!sameCmd || !sameTarget) {
      unsolicitedFrames++;
      return true;
    }
    pending.complete(frame);
    return true;
  }

  void _apply(int param, int inst, List<int> data) {
    if (configParam(param) == null) return;
    values[key(param, inst)] = ConfigValue(
      param: param,
      bytes: List<int>.of(data),
      at: DateTime.now(),
    );
  }

  int _applyAll(List<int> tlv) {
    var offset = 0;
    var count = 0;
    while (offset + 1 < tlv.length) {
      final id = tlv[offset];
      final length = tlv[offset + 1];
      if (offset + 2 + length > tlv.length) break;
      final value = tlv.sublist(offset + 2, offset + 2 + length);
      // 读全部不带实例字段，固件对 0x10/0x11 按当前通道回复。
      final inst = configParam(id)?.bothChannels == true
          ? configCurrentChannel
          : 0;
      _apply(id, inst, value);
      if (id == 0x00 && value.length == configNumberBytes) {
        protocolVersion = decodeU32(value);
      }
      offset += 2 + length;
      count++;
    }
    return count;
  }

  /// 读协议版本（0x00），连接后应先调用。
  Future<int?> readVersion() async {
    final response = await _request(cmd: configRead, param: 0x00);
    protocolVersion = response.numberValue;
    return protocolVersion;
  }

  Future<ConfigValue?> read(int param, {int inst = 0}) async {
    await _request(cmd: configRead, param: param, inst: inst);
    return value(param, inst: inst);
  }

  /// 读全部参数（0x03），一次拿回整张参数表。
  Future<void> readAll() async {
    await _request(cmd: configReadAll, param: 0);
  }

  /// 写命令前等待上一条 Flash 保存收尾；版本未知时才探测设备。
  ///
  /// 一次写入要擦写 Flash，期间串口来字节会被丢掉，设备的解析器可能停在半帧
  /// 上；固件会在空闲超时后清除半帧。每次写入前重复探测会徒增 BLE 流量，
  /// 因此只在本次连接尚未读取到协议版本时探测一次。
  Future<void> _prepareWrite() async {
    if (!probeBeforeWrite) return;
    final expected = _session;
    if (writeSettleDelay > Duration.zero) {
      await Future<void>.delayed(writeSettleDelay);
    }
    _checkSession(expected);
    if (protocolVersion != null) return;
    for (var attempt = 0; attempt < 2; attempt++) {
      _checkSession(expected);
      try {
        await _request(
          cmd: configRead,
          param: 0x00,
          attemptsCap: 1,
          timeoutCap: readTimeout,
          resyncOnFailure: false,
        );
        return;
      } on ConfigTimeoutException {
        if (attempt == 1) rethrow;
        resyncs++;
        await _resync();
      }
    }
  }

  /// 写单个参数（0x02）。成功后把写入值放进缓存，界面不必再读一次。
  ///
  /// 有的机器写完 Flash 很久才回帧，超时之后其实脚本已经落盘。这种情况用
  /// 一次读回确认：值一致就当写入成功，[status] 说明「设备未回执」，界面
  /// 不会把已经生效的写入报成失败。
  Future<void> write(int param, List<int> data, {int inst = 0}) async {
    final expected = _session;
    await _prepareWrite();
    _checkSession(expected);
    try {
      await _request(cmd: configWrite, param: param, inst: inst, data: data);
    } on ConfigTimeoutException {
      if (!await _confirm(param, inst, data)) rethrow;
      status = '写入已生效（设备未回执，按读回确认）';
      notifyListeners();
      return;
    }
    _apply(param, inst, data);
    status = '';
  }

  /// 写超时后读回该参数，与待写入的值比对。
  Future<bool> _confirm(int param, int inst, List<int> data) async {
    try {
      await _request(
        cmd: configRead,
        param: param,
        inst: inst,
        attemptsCap: 1,
        timeoutCap: writeTimeout,
      );
    } catch (_) {
      return false;
    }
    final value = this.value(param, inst: inst);
    return value != null && listEquals(value.bytes, data);
  }

  Future<void> writeNumber(int param, int value, {int inst = 0}) =>
      write(param, encodeU32(value), inst: inst);

  Future<void> writeText(int param, String value) =>
      write(param, encodeAscii(value));

  /// 批量写（0x04）：设备先校验全部条目再统一生效，适合周期+偏移这类
  /// 互相约束的参数，也可以一次写完设备名和密码（只复位一次模块）。
  ///
  /// 固件对批量写里的 0x10/0x11 固定按当前通道处理，无法指定 A/B，所以
  /// 通道参数只能走单条写入。
  Future<void> writeMany(Map<int, List<int>> entries) async {
    if (entries.isEmpty) return;
    final data = <int>[];
    final sorted = entries.keys.toList()..sort();
    for (final id in sorted) {
      if (configParam(id)?.bothChannels == true) {
        throw ArgumentError('${configParamName(id)}要按 A/B 通道单独写，批量写只作用于当前通道');
      }
      final value = entries[id]!;
      if (value.length > maxConfigDataBytes) {
        throw ArgumentError('参数 ${configParamName(id)} 过长');
      }
      data
        ..add(id)
        ..add(value.length)
        ..addAll(value);
    }
    final expected = _session;
    await _prepareWrite();
    _checkSession(expected);
    try {
      await _request(cmd: configWriteMany, param: 0, data: data);
    } on ConfigTimeoutException {
      if (!await _confirmAll(entries)) rethrow;
      status = '写入已生效（设备未回执，按读回确认）';
      notifyListeners();
      return;
    }
    for (final id in sorted) {
      _apply(id, 0, entries[id]!);
    }
    status = '';
  }

  /// 批量写超时后整表读回一次，逐项比对。
  Future<bool> _confirmAll(Map<int, List<int>> entries) async {
    try {
      await _request(
        cmd: configReadAll,
        param: 0,
        attemptsCap: 1,
        timeoutCap: writeTimeout,
      );
    } catch (_) {
      return false;
    }
    for (final entry in entries.entries) {
      final value = values[key(entry.key, 0)];
      if (value == null || !listEquals(value.bytes, entry.value)) return false;
    }
    return true;
  }

  /// 断连、重连或切换通道时调用：丢弃缓存并让等待中的请求立刻失败。
  void reset({bool keepValues = false}) {
    _session++;
    final pending = _pending;
    _clearPending();
    if (pending != null && !pending.isCompleted) {
      pending.completeError(const ConfigOfflineException());
    }
    if (!keepValues) {
      values.clear();
      protocolVersion = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    reset();
    super.dispose();
  }
}
