import 'telemetry.dart';

// 蓝牙参数配置协议（固件 `FreeRTOS_LORA_E77`，协议版本 1）
//
// 与 JSON 遥测共用同一条 USART1 透传通道，靠首字节分流：
// `{`（0x7B）是 JSON 遥测，`AA 55` 是上位机请求，`55 AA` 是设备响应或通知。
// 所有多字节整数为小端，数值参数固定 4 字节 uint32，字符串参数为 ASCII 原文。

/// 请求帧头。
const int configRequestSof1 = 0xAA;
const int configRequestSof2 = 0x55;

/// 响应帧头，正好与请求相反。
const int configResponseSof1 = 0x55;
const int configResponseSof2 = 0xAA;

const int configRead = 0x01;
const int configWrite = 0x02;
const int configReadAll = 0x03;
const int configWriteMany = 0x04;
const int configNotify = 0x05;

/// DATA 最多 224 字节，超过按帧负载错误丢弃。
const int maxConfigDataBytes = 224;

/// 数值参数固定 4 字节。
const int configNumberBytes = 4;

/// 实例字段的「当前通道」：0 = A，1 = B，2 = 当前通道。
///
/// 固件在「读全部」（0x03）与「写多个」（0x04）里对 0x10/0x11 固定按当前
/// 通道处理，单条读写才能指定 A 或 B。
const int configCurrentChannel = 2;

/// CRC-8/SMBUS：多项式 0x07，初值 0，不反转，不异或。
int crc8(List<int> data, [int start = 0, int? end]) {
  var crc = 0x00;
  final stop = end ?? data.length;
  for (var index = start; index < stop; index++) {
    crc ^= data[index] & 0xFF;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x07) & 0xFF : (crc << 1) & 0xFF;
    }
  }
  return crc;
}

const Map<int, String> configErrorText = {
  0x01: '未知命令',
  0x02: '参数不存在',
  0x03: '只读参数',
  0x04: '值非法',
  0x05: '参数之间冲突',
  0x06: '设备忙（正在发射或重配），稍后重试',
  0x07: '保存失败（Flash 写入失败）',
  0x08: '蓝牙模块配置失败',
  0x09: '帧负载错误',
};

class ConfigException implements Exception {
  const ConfigException(this.code, {this.param, this.detail});
  final int code;
  final int? param;
  final String? detail;

  String get message => configErrorText[code] ?? '未知错误';

  @override
  String toString() {
    final where = param == null ? '' : '，参数「${configParamName(param!)}」';
    final extra = detail == null ? '' : '：$detail';
    return '设备返回 0x${code.toRadixString(16).padLeft(2, '0')} $message$where$extra';
  }
}

class ConfigFrame {
  const ConfigFrame({
    required this.cmd,
    required this.param,
    required this.inst,
    this.data = const [],
  });

  final int cmd;
  final int param;
  final int inst;
  final List<int> data;

  bool get isResponse => cmd & 0x80 != 0;
  bool get isNotification => cmd == configNotify;

  /// 错误码只出现在响应帧，且 `LEN=1`、值为不可打印字节（0x01–0x09）。
  ///
  /// 0x20/0x21 允许 1 字节的可打印字符，所以用可打印性区分，不能只看长度。
  int? get errorCode {
    if (!isResponse || data.length != 1) return null;
    final value = data.first;
    return value < 0x20 || value > 0x7E ? value : null;
  }

  int? get numberValue =>
      data.length == configNumberBytes ? decodeU32(data) : null;

  String get text {
    final out = StringBuffer();
    for (final byte in data) {
      if (byte >= 0x20 && byte <= 0x7E) out.writeCharCode(byte);
    }
    return out.toString();
  }

  @override
  String toString() =>
      'cmd=0x${cmd.toRadixString(16)}, param=0x${param.toRadixString(16)}, '
      'inst=$inst, data=${hexBytes(data)}';
}

List<int> encodeU32(int value) => [
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];

int decodeU32(List<int> bytes) {
  if (bytes.length < configNumberBytes) {
    throw const FormatException('数值参数需要 4 字节');
  }
  return (bytes[0] & 0xFF) |
      ((bytes[1] & 0xFF) << 8) |
      ((bytes[2] & 0xFF) << 16) |
      ((bytes[3] & 0xFF) << 24);
}

/// 组请求帧：`AA 55 CMD PARAM INST LEN DATA CRC8`。
List<int> encodeConfigRequest({
  required int cmd,
  required int param,
  int inst = 0,
  List<int> data = const [],
}) {
  if (data.length > maxConfigDataBytes) {
    throw ArgumentError('DATA 最多 $maxConfigDataBytes 字节');
  }
  final frame = <int>[
    configRequestSof1,
    configRequestSof2,
    cmd & 0xFF,
    param & 0xFF,
    inst & 0xFF,
    data.length,
    ...data,
  ];
  frame.add(crc8(frame, 2));
  return frame;
}

/// 组响应帧，仅用于测试与回环验证。
List<int> encodeConfigResponse({
  required int cmd,
  required int param,
  int inst = 0,
  List<int> data = const [],
}) => _encodeFromDevice(
  cmd: (cmd | 0x80) & 0xFF,
  param: param,
  inst: inst,
  data: data,
);

/// 组参数变更通知帧（命令码固定 0x05，不加 0x80）。
List<int> encodeConfigNotification({
  required int param,
  int inst = 0,
  List<int> data = const [],
}) =>
    _encodeFromDevice(cmd: configNotify, param: param, inst: inst, data: data);

List<int> _encodeFromDevice({
  required int cmd,
  required int param,
  required int inst,
  required List<int> data,
}) {
  final frame = <int>[
    configResponseSof1,
    configResponseSof2,
    cmd & 0xFF,
    param & 0xFF,
    inst & 0xFF,
    data.length,
    ...data,
  ];
  frame.add(crc8(frame, 2));
  return frame;
}

/// ASCII 字符串参数编码，拒绝非可打印字符。
List<int> encodeAscii(String value) {
  final bytes = value.codeUnits;
  for (final byte in bytes) {
    if (byte < 0x20 || byte > 0x7E) {
      throw const FormatException('只能使用可打印 ASCII 字符（不含换行）');
    }
  }
  return bytes;
}

/// 极简说明文本，用于收发页日志里标出这一帧在做什么。
String describeConfigRequest(List<int> frame) {
  if (frame.length < 7) return '配置请求（不完整）';
  final cmd = frame[2];
  final param = frame[3];
  final inst = frame[4];
  final data = frame.sublist(6, frame.length - 1);
  final name = configParamName(param);
  final instance = inst == 1
      ? '（B 通道）'
      : inst == 2
      ? '（当前通道）'
      : '';
  switch (cmd) {
    case configRead:
      return '读参数 0x${param.toRadixString(16).padLeft(2, '0')} $name$instance';
    case configWrite:
      return '写参数 0x${param.toRadixString(16).padLeft(2, '0')} $name$instance = ${data.isEmpty ? '空' : hexBytes(data)}';
    case configReadAll:
      return '读全部参数';
    case configWriteMany:
      return '批量写参数（${data.isEmpty ? 0 : _countTlv(data)} 项）';
    default:
      return '命令 0x${cmd.toRadixString(16).padLeft(2, '0')}';
  }
}

int _countTlv(List<int> data) {
  var offset = 0;
  var count = 0;
  while (offset + 1 < data.length) {
    final length = data[offset + 1];
    offset += 2 + length;
    count++;
  }
  return count;
}

/// 极简说明文本，用于收发页日志里标出这一帧的结果。
String describeConfigResponse(ConfigFrame frame) {
  final name = configParamName(frame.param);
  final code = frame.errorCode;
  if (code != null) {
    return '错误 0x${code.toRadixString(16).padLeft(2, '0')} ${configErrorText[code] ?? ''}（$name）';
  }
  if (frame.isNotification) {
    return '参数变更 $name = ${describeConfigValue(frame.param, frame.data)}';
  }
  switch (frame.cmd) {
    case 0x81:
      return '读 $name = ${describeConfigValue(frame.param, frame.data)}';
    case 0x82:
      return '写 $name 成功';
    case 0x83:
      return '读全部参数（${_countTlv(frame.data)} 项）';
    case 0x84:
      return '批量写入成功';
    default:
      return '响应 0x${frame.cmd.toRadixString(16)}';
  }
}

String describeConfigValue(int param, List<int> data) {
  final definition = configParam(param);
  if (definition == null) return hexBytes(data);
  return definition.describe(data);
}

/// 参数编码类型。
enum ConfigKind { number, text }

class ConfigParam {
  const ConfigParam({
    required this.id,
    required this.name,
    required this.kind,
    this.readOnly = false,
    this.bothChannels = false,
    this.min,
    this.max,
    this.step,
    this.unit = '',
    this.options = const {},
    this.note = '',
    this.maxLength,
  });

  final int id;
  final String name;
  final ConfigKind kind;
  final bool readOnly;

  /// 对讲通道类参数支持 A/B/当前通道三个实例。
  final bool bothChannels;
  final int? min;
  final int? max;
  final int? step;
  final String unit;
  final Map<int, String> options;
  final String note;
  final int? maxLength;

  String get hex => '0x${id.toRadixString(16).padLeft(2, '0')}';

  /// 取值范围说明，直接显示给用户。
  String get rangeText {
    if (kind == ConfigKind.text) {
      return maxLength == null ? '字符串' : '1–$maxLength 字节可打印 ASCII';
    }
    final low = min ?? 0;
    final high = max == null ? '不限' : '$max';
    if (options.isNotEmpty) return options.keys.join(' / ');
    final stepText = step == null ? '' : '，$step 的倍数';
    return '$low–$high$unit$stepText';
  }

  String describe(List<int> data) {
    if (kind == ConfigKind.text) {
      if (id == 0x25 && data.isEmpty) return '未知';
      final text = String.fromCharCodes(
        data.where((b) => b >= 0x20 && b <= 0x7E),
      );
      return text.isEmpty ? '（空）' : text;
    }
    if (data.length != configNumberBytes) return hexBytes(data);
    final value = decodeU32(data);
    if (id == 0x24 && value == 0xFFFFFFFF) return '未知';
    if (options.isNotEmpty) return options[value] ?? '$value（未定义）';
    if (id == 0x11) {
      if (value == 0) return '无亚音';
      if (value <= 38) return 'CTCSS $value';
      if (value <= 120) return 'DCS $value';
      return '$value（未定义）';
    }
    return '$value$unit';
  }

  /// 本地快速校验；返回中文原因，null 表示通过。
  String? validate(int value, {int? period}) {
    if (readOnly) return '这是只读参数';
    if (min != null && value < min!) return '不能小于 ${min!}';
    if (max != null && value > max!) return '不能大于 ${max!}';
    if (step != null && value % step! != 0) return '必须是 ${step!} 的倍数';
    if (id == 0x02 && period != null && value > period) {
      return '偏移不能大于发送周期（$period ms）';
    }
    return null;
  }
}

const List<ConfigParam> configParams = [
  ConfigParam(
    id: 0x00,
    name: '协议版本',
    kind: ConfigKind.number,
    readOnly: true,
    note: '连接后先读它；当前固件为 1。',
  ),
  ConfigParam(
    id: 0x01,
    name: '普通发送周期',
    kind: ConfigKind.number,
    min: 500,
    max: 60000,
    step: 500,
    unit: ' ms',
    note: '每个周期最多发送一帧，默认 10000 ms。',
  ),
  ConfigParam(
    id: 0x02,
    name: '周期内发送偏移',
    kind: ConfigKind.number,
    min: 0,
    max: 60000,
    step: 500,
    unit: ' ms',
    note: '除以 500 得到固定槽号 0–119；不能大于发送周期。',
  ),
  ConfigParam(
    id: 0x03,
    name: '普通信道频率',
    kind: ConfigKind.number,
    min: 150000000,
    max: 960000000,
    unit: ' Hz',
    note: '普通频道通信使用的频率；同频道设备必须一致，默认 462000000 Hz。',
  ),
  ConfigParam(
    id: 0x04,
    name: '专用救援信道频率',
    kind: ConfigKind.number,
    min: 150000000,
    max: 960000000,
    unit: ' Hz',
    note: '仅专用频道 SOS 方案或救援接收机使用；普通频道模式不使用，默认 470000000 Hz。',
  ),
  ConfigParam(
    id: 0x05,
    name: 'SOS 方案',
    kind: ConfigKind.number,
    min: 0,
    max: 1,
    options: {0: '普通频道带标志', 1: '专用频道随机发'},
    note: '只选择方案，不会直接进入 SOS。',
  ),
  ConfigParam(
    id: 0x06,
    name: '角色',
    kind: ConfigKind.number,
    min: 0,
    max: 1,
    options: {0: '普通终端', 1: '专用救援接收机'},
    note: '救援接收机只听救援频率，不广播。',
  ),
  ConfigParam(
    id: 0x07,
    name: '专用 SOS 随机发送窗口',
    kind: ConfigKind.number,
    min: 500,
    max: 60000,
    unit: ' ms',
    note: '每个窗口最多随机发送一次，默认 10000 ms。',
  ),
  ConfigParam(
    id: 0x08,
    name: 'LoRa 带宽',
    kind: ConfigKind.number,
    readOnly: true,
    options: {0: '125 kHz', 1: '250 kHz', 2: '500 kHz'},
  ),
  ConfigParam(
    id: 0x09,
    name: '扩频因子 SF',
    kind: ConfigKind.number,
    readOnly: true,
    min: 5,
    max: 12,
  ),
  ConfigParam(
    id: 0x0A,
    name: '编码率',
    kind: ConfigKind.number,
    readOnly: true,
    options: {1: '4/5', 2: '4/6', 3: '4/7', 4: '4/8'},
  ),
  ConfigParam(
    id: 0x0B,
    name: '前导码长度',
    kind: ConfigKind.number,
    readOnly: true,
    min: 1,
    max: 65535,
    unit: ' 符号',
  ),
  ConfigParam(
    id: 0x0C,
    name: '当前收发频率',
    kind: ConfigKind.number,
    min: 150000000,
    max: 960000000,
    unit: ' Hz',
    note: '单频半双工，读写它就是读写当前模式对应的 0x03/0x04。',
  ),
  ConfigParam(
    id: 0x10,
    name: '信道号',
    kind: ConfigKind.number,
    bothChannels: true,
    min: 1,
    max: 22,
  ),
  ConfigParam(
    id: 0x11,
    name: '亚音索引',
    kind: ConfigKind.number,
    bothChannels: true,
    min: 0,
    max: 120,
    note: '0 = 无亚音，1–38 = CTCSS，39–120 = DCS。',
  ),
  ConfigParam(
    id: 0x12,
    name: '按键提示音',
    kind: ConfigKind.number,
    min: 0,
    max: 1,
    options: {0: '关', 1: '开'},
  ),
  ConfigParam(
    id: 0x13,
    name: '国家地区',
    kind: ConfigKind.number,
    readOnly: true,
    min: 0,
    max: 8,
    options: {
      0: '日本',
      1: '中国',
      2: 'TIW',
      3: 'PMR（欧洲 8 信道）',
      4: '澳大利亚',
      5: '俄罗斯',
      6: '韩国',
      7: 'FRS（北美）',
      8: 'EUP（欧洲 16 信道）',
    },
  ),
  ConfigParam(
    id: 0x14,
    name: '静噪开门阈值（高）',
    kind: ConfigKind.number,
    min: 1,
    max: 62,
    unit: ' 码',
    note: 'AT1846S 0x49 高门限码，范围 1–62，默认 8；数值越大越容易压制弱信号，不是 dBm。',
  ),
  ConfigParam(
    id: 0x15,
    name: '发射载波校准码',
    kind: ConfigKind.number,
    min: 0,
    max: 32767,
    unit: ' 码',
    note: '设备级 TX 校准值，默认 600（中性码）；不是 Hz，数值增大使设定载波上移。',
  ),
  ConfigParam(
    id: 0x16,
    name: '接收载波校准码',
    kind: ConfigKind.number,
    min: 0,
    max: 32767,
    unit: ' 码',
    note: '设备级 RX 校准值，默认 600（中性码）；不是 Hz，使用已知信号源和 SINAD/音质校准。',
  ),
  ConfigParam(
    id: 0x17,
    name: '发射语音 deviation 码',
    kind: ConfigKind.number,
    min: 25,
    max: 63,
    unit: ' 码',
    note: '默认 41，作用于全部对讲频道；不是 Hz/kHz。仅在综测仪测量发射频偏后调整，写入后下次 PTT 生效。',
  ),
  ConfigParam(
    id: 0x18,
    name: '静噪关门阈值（低）',
    kind: ConfigKind.number,
    min: 0,
    max: 61,
    unit: ' 码',
    note: 'AT1846S 0x49 低门限码，范围 0–61，默认 7；必须小于 0x14 开门高阈值。不是 dBm。',
  ),
  ConfigParam(
    id: 0x19,
    name: '发射 MIC 增益码',
    kind: ConfigKind.number,
    min: 0,
    max: 127,
    unit: ' 码',
    note: 'AT1846S 0x41[6:0]，默认 46（0x2E），不是 dB；仅影响本机发射语音，不会放大本机接收音量。',
  ),
  ConfigParam(
    id: 0x1A,
    name: '接收扬声器音量级',
    kind: ConfigKind.number,
    min: 0,
    max: 7,
    unit: ' 级',
    note: '默认 6；控制 AT1846S 接收音频输出的 8 档音量，不是 dB，也不提高射频灵敏度或信噪比。',
  ),
  ConfigParam(
    id: 0x20,
    name: '设备名',
    kind: ConfigKind.text,
    maxLength: 18,
    note: '写入后模块会复位，蓝牙断开，需要重新扫描连接。',
  ),
  ConfigParam(
    id: 0x21,
    name: '连接密码',
    kind: ConfigKind.text,
    maxLength: 6,
    note: '留空表示关闭认证并清除密码；写入后同样会断开蓝牙。',
  ),
  ConfigParam(
    id: 0x22,
    name: '蓝牙上报周期',
    kind: ConfigKind.number,
    min: 1,
    max: 86400000,
    unit: ' ms',
    note:
        '未定位时所有模式及定位后 PERIODIC 模式的 JSON 上报周期，默认 30000 ms；'
        '写入后立即生效并保存到独立键 bt_report，不复位蓝牙模块。',
  ),
  ConfigParam(
    id: 0x23,
    name: 'GNSS 串口通信',
    kind: ConfigKind.number,
    readOnly: true,
    min: 0,
    max: 1,
    options: {0: '未收到模组数据', 1: '通讯正常'},
    note: 'MCU 最近 3 秒内是否从 GNSS 模组串口收到原始字节；不依赖定位结果。',
  ),
  ConfigParam(
    id: 0x24,
    name: 'GNSS 定位卫星数',
    kind: ConfigKind.number,
    readOnly: true,
    min: 0,
    max: 255,
    unit: ' 颗',
    note: 'GGA 报文中参与本次定位解算的卫星数；星数数据过期或无效时显示“未知”。',
  ),
  ConfigParam(
    id: 0x25,
    name: 'GNSS UTC 时间',
    kind: ConfigKind.text,
    readOnly: true,
    maxLength: 23,
    note: 'UTC 日期时间，格式 YYYY-MM-DD HH:MM:SS.mmm；尚未授时则显示“未知”。',
  ),
  ConfigParam(
    id: 0x26,
    name: 'GNSS 定位状态',
    kind: ConfigKind.number,
    readOnly: true,
    min: 0,
    max: 3,
    options: {0: '未收到有效语句', 1: '搜索中', 2: '已定位', 3: '数据超时'},
    note: '按有效 NMEA 语句与最近定位数据的新鲜度判断；定位和 UTC 分别判定。',
  ),
];

final Map<int, ConfigParam> _configIndex = {
  for (final param in configParams) param.id: param,
};

ConfigParam? configParam(int id) => _configIndex[id];

String configParamName(int id) =>
    _configIndex[id]?.name ?? '0x${id.toRadixString(16).padLeft(2, '0')}';

/// 把收到的字节流分流成 JSON 遥测与配置帧。
///
/// 逐字节处理，三种状态互斥：JSON 帧内、配置帧内、空闲。空闲时的普通字节
/// （典型是 JSON 后面的 CRLF）仍然交给显示缓冲，保证收发页能原样看到报文。
class BleFrameRouter {
  BleFrameRouter({TelemetryDecoder? decoder})
    : _decoder = decoder ?? TelemetryDecoder();

  final TelemetryDecoder _decoder;
  final List<int> _frame = [];
  int _expected = 0;
  int _decoderDropped = 0;
  bool _sawSof1 = false;
  bool _inJson = false;

  int crcErrors = 0;
  int lengthErrors = 0;
  int frames = 0;

  /// JSON 侧因超长被丢弃的帧数，供收发页统计「解析异常」。
  int get jsonDrops => _decoder.droppedFrames;

  void reset() {
    _decoder.reset();
    _decoderDropped = 0;
    _frame.clear();
    _expected = 0;
    _sawSof1 = false;
    _inJson = false;
  }

  void add(
    List<int> bytes, {
    required void Function(List<int> bytes) onText,
    required void Function(String frame) onJson,
    required void Function(ConfigFrame frame, List<int> raw) onConfig,
  }) {
    for (final raw in bytes) {
      final byte = raw & 0xFF;
      if (_frame.isNotEmpty) {
        _frame.add(byte);
        if (_frame.length == 6) {
          final length = _frame[5];
          if (length > maxConfigDataBytes) {
            lengthErrors++;
            _frame.clear();
            _expected = 0;
            continue;
          }
          _expected = 6 + length + 1;
        }
        if (_frame.length >= _expected) {
          final completed = _complete();
          if (completed != null) {
            frames++;
            onConfig(completed.$1, completed.$2);
          }
        }
        continue;
      }
      if (_inJson) {
        onText([byte]);
        for (final text in _feedJson(byte)) {
          _inJson = false;
          onJson(text);
        }
        continue;
      }
      if (_sawSof1) {
        _sawSof1 = false;
        if (byte == configResponseSof2) {
          _frame
            ..clear()
            ..add(configResponseSof1)
            ..add(configResponseSof2);
          _expected = 6;
          continue;
        }
        onText([configResponseSof1]);
      }
      if (byte == configResponseSof1) {
        _sawSof1 = true;
        continue;
      }
      if (byte == 0x7B) {
        _inJson = true;
        onText([byte]);
        for (final text in _feedJson(byte)) {
          _inJson = false;
          onJson(text);
        }
        continue;
      }
      onText([byte]);
    }
  }

  Iterable<String> _feedJson(int byte) {
    final frames = _decoder.add([byte]).toList();
    if (_decoder.droppedFrames != _decoderDropped) {
      _decoderDropped = _decoder.droppedFrames;
      _inJson = false;
    }
    return frames;
  }

  (ConfigFrame, List<int>)? _complete() {
    final frame = List<int>.of(_frame);
    _frame.clear();
    _expected = 0;
    final end = frame.length - 1;
    if (crc8(frame, 2, end) != frame[end]) {
      crcErrors++;
      return null;
    }
    final parsed = ConfigFrame(
      cmd: frame[2],
      param: frame[3],
      inst: frame[4],
      data: frame.sublist(6, end),
    );
    return (parsed, frame);
  }
}
