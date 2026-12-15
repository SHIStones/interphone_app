import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/config_protocol.dart';

/// 一个参数的最新值，带到达时间与四字节原文。
class ConfigValue {
  const ConfigValue({required this.param, required this.bytes, required this.at});

  final int param;
  final List<int> bytes;
  final DateTime at;

  int? get number => bytes.length == configNumberBytes ? decodeU32(bytes) : null;

  String get text => String.fromCharCodes(
    bytes.where((byte) => byte >= 0x20 && byte <= 0x7E),
  );

  String get described => describeConfigValue(param, bytes);
}

class ConfigTimeoutException implements Exception {
  const ConfigTimeoutException(this.param, this.attempts);
  final int param;
  final int attempts;

  @override
  String toString() =>
      '设备没有应答「${configParamName(param)}」，已重发 ${attempts - 1} 次';
}

class ConfigOfflineException implements Exception {
  const ConfigOfflineException();
  @override
  String toString() => '请先连接蓝牙并启用收发通道';
}

/// 参数配置客户端：请求串行、按 300 ms 超时重发（设备名/密码 2000 ms），
/// 最多 3 次尝试；响应和通知都会更新本地参数缓存。
///
/// 与固件 `app_config_protocol.c` 的约定一致的地方：
/// - 设备一次只解析一帧请求，必须先收到上一条响应再发下一条，所以这里串行；
/// - 写 LoRa 参数时如果射频正在发射，设备回 `0x06` 设备忙——这不是错误，等
///   一个发射周期过去再发一次就行，所以对忙单独重试，不占用 3 次超时预算；
/// - 「读全部」「写多个」的错误响应里 PARAM 填的是出错的那一项，不是请求里的
///   0，所以这两条命令只按命令码匹配响应。
class ConfigClient extends ChangeNotifier {
  ConfigClient({
    required this.transport,
    this.readTimeout = const Duration(milliseconds: 300),
    this.identityTimeout = const Duration(seconds: 2),
    this.maxAttempts = 3,
    this.maxBusyRetries = 3,
    this.busyRetryDelay = const Duration(milliseconds: 250),
    this.onLog,
  });

  final Future<void> Function(List<int> bytes) transport;
  final Duration readTimeout;
  final Duration identityTimeout;
  final int maxAttempts;

  /// 设备回「忙」时最多再试几次，每次间隔 [busyRetryDelay]。
  final int maxBusyRetries;
  final Duration busyRetryDelay;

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

  Duration _timeoutFor(int param) =>
      param == 0x20 || param == 0x21 ? identityTimeout : readTimeout;

  bool get hasData => values.isNotEmpty;

  /// 缓存键带上实例：对讲 Channel A/B 用同一参数 ID 的两个实例。
  static int key(int param, int inst) => (inst << 8) | (param & 0xFF);

  ConfigValue? value(int param, {int inst = 0}) => values[key(param, inst)];

  int? number(int param, {int inst = 0}) => value(param, inst: inst)?.number;

  String? text(int param, {int inst = 0}) => value(param, inst: inst)?.text;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _chain.then((_) => action());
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
  }) => _serialize(() async {
    final frame = encodeConfigRequest(
      cmd: cmd,
      param: param,
      inst: inst,
      data: data,
    );
    Object? lastFailure;
    var attemptsLeft = maxAttempts;
    var attempts = 0;
    var busyRetries = 0;
    while (attemptsLeft > 0) {
      attempts++;
      requests++;
      final completer = Completer<ConfigFrame>();
      _pending = completer;
      _pendingCmd = cmd | 0x80;
      _pendingParam = param;
      try {
        await transport(frame);
      } catch (failure) {
        _clearPending();
        rethrow;
      }
      final ConfigFrame response;
      try {
        response = await completer.future.timeout(_timeoutFor(param));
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
      final isWrite = cmd == configWrite || cmd == configWriteMany;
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
    if (error == null && frame.cmd == 0x81 && frame.data.isNotEmpty) {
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
    final sameParam =
        _matchesByCmdOnly(frame.cmd) || frame.param == _pendingParam;
    if (!sameCmd || !sameParam) {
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
      final inst =
          configParam(id)?.bothChannels == true ? configCurrentChannel : 0;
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


  /// 写单个参数（0x02）。成功后把写入值放进缓存，界面不必再读一次。
  Future<void> write(int param, List<int> data, {int inst = 0}) async {
    await _request(cmd: configWrite, param: param, inst: inst, data: data);
    _apply(param, inst, data);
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
        throw ArgumentError(
          '${configParamName(id)}要按 A/B 通道单独写，批量写只作用于当前通道',
        );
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
    await _request(cmd: configWriteMany, param: 0, data: data);
    for (final id in sorted) {
      _apply(id, 0, entries[id]!);
    }
  }

  /// 断连、重连或切换通道时调用：丢弃缓存并让等待中的请求立刻失败。
  void reset({bool keepValues = false}) {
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
