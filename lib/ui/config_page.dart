import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../domain/config_protocol.dart';
import '../services/app_state.dart';
import '../services/config_client.dart';

class _ProposedConfigValue {
  const _ProposedConfigValue({
    required this.param,
    required this.bytes,
    this.inst = 0,
  });

  final int param;
  final int inst;
  final List<int> bytes;
}

class _ConfigValueChange {
  const _ConfigValueChange({
    required this.param,
    required this.inst,
    required this.before,
    required this.after,
  });

  final int param;
  final int inst;
  final List<int> before;
  final List<int> after;
}

enum _ConfigResult { completed, unchanged, cancelled }

/// 设备参数：读写固件 `bluetooth_param_protocol` 定义的参数表。
///
/// 请求一律走 `AppState.config`，与收发页共用同一条蓝牙透传；写入成功后
/// 设备立即保存生效，设备名/密码会触发模块复位并断开蓝牙。
class DeviceConfigPage extends StatefulWidget {
  const DeviceConfigPage({super.key, required this.state});
  final AppState state;
  @override
  State<DeviceConfigPage> createState() => _DeviceConfigPageState();
}

class _DeviceConfigPageState extends State<DeviceConfigPage> {
  late final TextEditingController period;
  late final TextEditingController offset;
  late final TextEditingController freq;
  late final TextEditingController rescueFreq;
  late final TextEditingController rescueWindow;
  late final TextEditingController channelA;
  late final TextEditingController toneA;
  late final TextEditingController channelB;
  late final TextEditingController toneB;
  late final TextEditingController squelch;
  late final TextEditingController squelchLow;
  late final TextEditingController txFreqOffset;
  late final TextEditingController rxFreqOffset;
  late final TextEditingController txDeviation;
  late final TextEditingController micGain;
  late final TextEditingController rxVolume;
  late final TextEditingController name;
  late final TextEditingController password;
  late final TextEditingController reportPeriod;

  int sosPlan = 0;
  int role = 0;
  bool beep = true;
  bool busy = false;
  bool dirty = false;
  String? message;
  bool messageIsError = false;

  ConfigClient get client => widget.state.config;

  @override
  void initState() {
    super.initState();
    period = _controller(0x01);
    offset = _controller(0x02);
    freq = _controller(0x03);
    rescueFreq = _controller(0x04);
    rescueWindow = _controller(0x07);
    channelA = _controller(0x10, inst: 0);
    toneA = _controller(0x11, inst: 0);
    channelB = _controller(0x10, inst: 1);
    toneB = _controller(0x11, inst: 1);
    squelch = _controller(0x14);
    squelchLow = _controller(0x18);
    txFreqOffset = _controller(0x15);
    rxFreqOffset = _controller(0x16);
    txDeviation = _controller(0x17);
    micGain = _controller(0x19);
    rxVolume = _controller(0x1A);
    name = _controller(0x20);
    password = _controller(0x21);
    reportPeriod = _controller(0x22);
    for (final controller in [
      period,
      offset,
      freq,
      rescueFreq,
      rescueWindow,
      channelA,
      toneA,
      channelB,
      toneB,
      squelch,
      squelchLow,
      txFreqOffset,
      rxFreqOffset,
      txDeviation,
      micGain,
      rxVolume,
      name,
      password,
      reportPeriod,
    ]) {
      controller.addListener(_markDirty);
    }
    client.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  TextEditingController _controller(int param, {int inst = 0}) {
    final value = client.value(param, inst: inst);
    if (value == null) return TextEditingController();
    return TextEditingController(text: _rawText(value));
  }

  String _rawText(ConfigValue value) =>
      configParam(value.param)?.kind == ConfigKind.text
      ? value.text
      : value.number?.toString() ?? '';

  void _markDirty() => dirty = true;

  void _sync() {
    if (!mounted || busy) return;
    if (dirty) return;
    setState(_fillFromCache);
  }

  void _fillFromCache() {
    void number(int id, TextEditingController controller, {int inst = 0}) {
      final value = client.value(id, inst: inst)?.number;
      if (value == null) return;
      final text = '$value';
      if (controller.text != text) controller.text = text;
    }

    void text(int id, TextEditingController controller) {
      final value = client.value(id);
      if (value == null) return;
      final raw = value.described == '（空）' ? '' : value.text;
      if (controller.text != raw) controller.text = raw;
    }

    number(0x01, period);
    number(0x02, offset);
    number(0x03, freq);
    number(0x04, rescueFreq);
    number(0x07, rescueWindow);
    number(0x10, channelA, inst: 0);
    number(0x11, toneA, inst: 0);
    number(0x10, channelB, inst: 1);
    number(0x11, toneB, inst: 1);
    number(0x14, squelch);
    number(0x18, squelchLow);
    number(0x15, txFreqOffset);
    number(0x16, rxFreqOffset);
    number(0x17, txDeviation);
    number(0x19, micGain);
    number(0x1A, rxVolume);
    text(0x20, name);
    text(0x21, password);
    number(0x22, reportPeriod);
    sosPlan = client.number(0x05) ?? sosPlan;
    role = client.number(0x06) ?? role;
    beep = (client.number(0x12) ?? (beep ? 1 : 0)) == 1;
    dirty = false;
  }

  @override
  void dispose() {
    client.removeListener(_sync);
    for (final controller in [
      period,
      offset,
      freq,
      rescueFreq,
      rescueWindow,
      channelA,
      toneA,
      channelB,
      toneB,
      squelch,
      squelchLow,
      txFreqOffset,
      rxFreqOffset,
      txDeviation,
      micGain,
      rxVolume,
      name,
      password,
      reportPeriod,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<bool> _run(
    String label,
    Future<_ConfigResult> Function() action, {
    bool writing = false,
  }) async {
    if (busy) return false;
    setState(() {
      busy = true;
      message = null;
    });
    String? failure;
    var result = _ConfigResult.cancelled;
    try {
      result = await action();
    } on ConfigException catch (exception) {
      failure = exception.toString();
    } on ConfigTimeoutException catch (exception) {
      failure = '$exception';
    } on ConfigOfflineException catch (exception) {
      failure = '$exception';
    } on FormatException catch (exception) {
      failure = exception.message.toString();
    } catch (exception) {
      failure = '操作失败：$exception';
    }
    if (!mounted) return false;
    setState(() {
      busy = false;
      messageIsError = failure != null;
      message =
          failure ??
          switch (result) {
            _ConfigResult.completed =>
              '$label完成${client.status.isEmpty ? '' : '：${client.status}'}',
            _ConfigResult.unchanged => '参数没有变化，未发送写入',
            _ConfigResult.cancelled => '已取消，未写入',
          };
      if (!writing && result == _ConfigResult.completed) _fillFromCache();
    });
    if (writing && result != _ConfigResult.completed) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message!)));
    }
    return result == _ConfigResult.completed;
  }

  /// 统一写入流程：本地校验后逐项读取原值，只预览和发送实际变化项；
  /// 每次异步读取与用户确认后都会检查蓝牙连接会话，避免写入到重连后的设备。
  Future<bool> _runWrite(
    String label,
    List<_ProposedConfigValue> Function() collect, {
    String? note,
  }) => _run(label, () async {
    final proposed = collect();
    final session = client.session;
    final deviceId = widget.state.ble.deviceId;
    final valuesBefore = <int, List<int>>{};
    void checkSession() {
      if (!mounted ||
          !widget.state.ble.ready ||
          widget.state.ble.deviceId != deviceId ||
          client.session != session) {
        throw const FormatException('蓝牙连接已变化，请重新读取设备参数后再写入');
      }
    }

    FocusScope.of(context).unfocus();
    final changes = <_ConfigValueChange>[];
    for (final item in proposed) {
      if (!mounted) return _ConfigResult.cancelled;
      checkSession();
      final current = await client.read(item.param, inst: item.inst);
      if (current == null) {
        throw FormatException(
          '无法读取「${_changeName(item.param, item.inst)}」原值，未发送写入',
        );
      }
      valuesBefore[item.param] = current.bytes;
      if (listEquals(current.bytes, item.bytes)) continue;
      changes.add(
        _ConfigValueChange(
          param: item.param,
          inst: item.inst,
          before: current.bytes,
          after: item.bytes,
        ),
      );
    }
    if (changes.any((change) => change.param == 0x14 || change.param == 0x18)) {
      for (final item in proposed.where(
        (item) => item.param == 0x14 || item.param == 0x18,
      )) {
        if (changes.any((change) => change.param == item.param)) continue;
        final before = valuesBefore[item.param];
        if (before == null) {
          throw const FormatException('无法读取静噪高低阈值原值，未发送写入');
        }
        changes.add(
          _ConfigValueChange(
            param: item.param,
            inst: item.inst,
            before: before,
            after: item.bytes,
          ),
        );
      }
    }
    if (!mounted) return _ConfigResult.cancelled;
    checkSession();
    if (changes.isEmpty) return _ConfigResult.unchanged;
    if (!await _confirmChanges('确认$label', changes, note: note) || !mounted) {
      return _ConfigResult.cancelled;
    }
    final batch = <int, List<int>>{};
    for (final change in changes) {
      checkSession();
      if (configParam(change.param)!.bothChannels ||
          change.param == 0x15 ||
          change.param == 0x16 ||
          change.param == 0x17 ||
          change.param == 0x19 ||
          change.param == 0x22) {
        await client.write(change.param, change.after, inst: change.inst);
      } else {
        batch[change.param] = change.after;
      }
    }
    if (batch.isNotEmpty) {
      checkSession();
      await client.writeMany(batch);
    }
    return _ConfigResult.completed;
  }, writing: true);

  Future<bool> _confirmChanges(
    String title,
    List<_ConfigValueChange> changes, {
    String? note,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          title: Text(title),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.58,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < changes.length; index++) ...[
                    if (index > 0) const Divider(height: 20),
                    _changePreview(changes[index]),
                  ],
                  if (note != null) ...[
                    const SizedBox(height: 12),
                    Text(note, style: const TextStyle(fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('确认写入（${changes.length} 项）'),
            ),
          ],
        ),
      ) ??
      false;

  Widget _changePreview(_ConfigValueChange change) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _changeName(change.param, change.inst),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('原值', style: TextStyle(fontSize: 12)),
                  Text(_changeValue(change.param, change.before)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(
                Icons.arrow_forward_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('修改后', style: TextStyle(fontSize: 12)),
                  Text(
                    _changeValue(change.param, change.after, modified: true),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _changeName(int param, int inst) {
    final name = configParamName(param);
    if (param == 0x10 || param == 0x11) {
      return '$name（${inst == 0
          ? 'A'
          : inst == 1
          ? 'B'
          : '当前'} 通道）';
    }
    return name;
  }

  String _changeValue(int param, List<int> bytes, {bool modified = false}) {
    if (param == 0x21) {
      if (bytes.isEmpty) return '未设置（关闭认证）';
      return '••••••（${modified ? '新密码' : '原密码'}，${bytes.length} 字节）';
    }
    final value = describeConfigValue(param, bytes);
    if (param == 0x03 || param == 0x04 || param == 0x0C) {
      if (bytes.length == configNumberBytes) {
        return '$value\n${_hz(decodeU32(bytes).toString())}';
      }
    }
    return value;
  }

  Future<void> _load() async {
    if (!widget.state.ble.ready) {
      setState(() {
        messageIsError = true;
        message = '请先在蓝牙页连接设备并启用收发通道';
      });
      return;
    }
    dirty = false;
    await _run('读取全部参数', () async {
      await client.readAll();
      if (client.protocolVersion == null) {
        await client.readVersion();
      }
      return _ConfigResult.completed;
    });
  }

  /// 读全部只回当前通道的信道号/亚音，A、B 两个通道要单独读。
  Future<void> _readChannels() async {
    if (!widget.state.ble.ready) {
      setState(() {
        messageIsError = true;
        message = '请先在蓝牙页连接设备并启用收发通道';
      });
      return;
    }
    await _run('读取 A/B 通道', () async {
      for (final inst in const [0, 1]) {
        await client.read(0x10, inst: inst);
        await client.read(0x11, inst: inst);
      }
      return _ConfigResult.completed;
    });
  }

  Future<void> _readGnss() async {
    if (!widget.state.ble.ready) {
      setState(() {
        messageIsError = true;
        message = '请先在蓝牙页连接设备并启用收发通道';
      });
      return;
    }
    await _run('读取 GNSS 状态', () async {
      for (final param in const [0x23, 0x24, 0x25, 0x26]) {
        await client.read(param);
      }
      return _ConfigResult.completed;
    });
  }

  /// 校验一个数值输入框；不合法时抛中文说明。
  void _put(
    List<_ProposedConfigValue> into,
    int id,
    TextEditingController controller, {
    int? period,
    int inst = 0,
  }) {
    final param = configParam(id);
    if (param == null) return;
    final text = controller.text.trim();
    if (text.isEmpty) return;
    final value = int.tryParse(text);
    if (value == null) throw FormatException('「${param.name}」要填整数');
    final reason = param.validate(value, period: period);
    if (reason != null) throw FormatException('「${param.name}」$reason');
    into.add(
      _ProposedConfigValue(param: id, inst: inst, bytes: encodeU32(value)),
    );
  }

  Future<void> _writeLoRa() async {
    await _runWrite('写入 LoRa 参数', () {
      final periodValue = int.tryParse(period.text.trim());
      final entries = <_ProposedConfigValue>[];
      _put(entries, 0x01, period);
      _put(entries, 0x02, offset, period: periodValue);
      _put(entries, 0x03, freq);
      _put(entries, 0x04, rescueFreq);
      _put(entries, 0x07, rescueWindow);
      entries.add(_ProposedConfigValue(param: 0x05, bytes: encodeU32(sosPlan)));
      entries.add(_ProposedConfigValue(param: 0x06, bytes: encodeU32(role)));
      return entries;
    });
  }

  Future<void> _writeVoice() async {
    await _runWrite('写入对讲参数', () {
      final proposed = <_ProposedConfigValue>[];
      _put(proposed, 0x10, channelA);
      _put(proposed, 0x11, toneA);
      _put(proposed, 0x10, channelB, inst: 1);
      _put(proposed, 0x11, toneB, inst: 1);
      proposed.add(
        _ProposedConfigValue(param: 0x12, bytes: encodeU32(beep ? 1 : 0)),
      );
      _put(proposed, 0x14, squelch);
      _put(proposed, 0x18, squelchLow);
      final high = int.tryParse(squelch.text.trim());
      final low = int.tryParse(squelchLow.text.trim());
      if (high == null || low == null) {
        throw const FormatException('请先读取并填写静噪高、低阈值');
      }
      if (low >= high) {
        throw const FormatException('静噪关门低阈值必须小于开门高阈值');
      }
      _put(proposed, 0x15, txFreqOffset);
      _put(proposed, 0x16, rxFreqOffset);
      _put(proposed, 0x17, txDeviation);
      _put(proposed, 0x19, micGain);
      _put(proposed, 0x1A, rxVolume);
      return proposed;
    });
  }

  /// 0x22 蓝牙上报周期：只改 MCU 侧的 JSON 上报定时，保存到独立键 bt_report，
  /// 不复位蓝牙模块、不断开连接，写完即可直接观察上报间隔变化。
  Future<void> _writeReportPeriod() async {
    final param = configParam(0x22)!;
    final text = reportPeriod.text.trim();
    final value = int.tryParse(text);
    if (value == null) {
      setState(() {
        messageIsError = true;
        message = text.isEmpty
            ? '「${param.name}」不能为空（1–86400000 ms）'
            : '「${param.name}」要填整数';
      });
      return;
    }
    final reason = param.validate(value);
    if (reason != null) {
      setState(() {
        messageIsError = true;
        message = '「${param.name}」$reason';
      });
      return;
    }
    await _runWrite(
      '写入蓝牙上报周期',
      () => [_ProposedConfigValue(param: 0x22, bytes: encodeU32(value))],
    );
  }

  Future<void> _writeBluetooth() async {
    final value = name.text.trim();
    if (value.isEmpty) {
      setState(() {
        messageIsError = true;
        message = '设备名不能为空（1–18 字节可打印 ASCII）';
      });
      return;
    }
    if (value.length > 18) {
      setState(() {
        messageIsError = true;
        message = '设备名最多 18 个字符';
      });
      return;
    }
    if (password.text.length > 6) {
      setState(() {
        messageIsError = true;
        message = '连接密码最多 6 个字符，留空表示关闭认证';
      });
      return;
    }
    final nameChanged = value != (client.text(0x20) ?? '');
    final passwordChanged = password.text.trim() != (client.text(0x21) ?? '');
    if (!nameChanged && !passwordChanged) {
      setState(() {
        messageIsError = false;
        message = '设备名和密码都没有改动，未发送';
      });
      return;
    }
    final written = await _runWrite(
      '写入蓝牙身份',
      () => [
        if (nameChanged)
          _ProposedConfigValue(param: 0x20, bytes: encodeAscii(value)),
        if (passwordChanged)
          _ProposedConfigValue(
            param: 0x21,
            bytes: encodeAscii(password.text.trim()),
          ),
      ],
      note: '设备应答后会复位蓝牙模块并断开当前连接。',
    );
    if (mounted && written) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已写入，模块即将复位，蓝牙会断开，请重新扫描连接')));
    }
  }

  String _hz(String text) {
    final value = int.tryParse(text.trim());
    if (value == null) return '';
    final decimals = value % 1000 == 0 ? 3 : 6;
    return '${(value / 1000000).toStringAsFixed(decimals)} MHz';
  }

  /// 把毫秒周期换算成秒显示在输入框下方，避免把 30000 看成 30000 秒。
  String _seconds(String text) {
    final value = int.tryParse(text.trim());
    if (value == null || value < 1000) return '';
    if (value % 1000 == 0) return '${value ~/ 1000} 秒';
    return '${(value / 1000).toStringAsFixed(1)} 秒';
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.state, client]),
    builder: (context, _) {
      final connected = widget.state.ble.connected;
      final ready = widget.state.ble.ready;
      return Scaffold(
        appBar: AppBar(
          title: const Text('设备参数'),
          actions: [
            IconButton(
              key: const Key('config-read-all'),
              tooltip: '读取全部参数',
              onPressed: busy ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: ListView(
          key: const Key('config-page'),
          padding: const EdgeInsets.all(18),
          children: [
            _statusBlock(connected, ready),
            const SizedBox(height: 18),
            _section(
              title: 'LoRa 参数',
              note: '周期决定多久发一帧，偏移决定帧在周期里的固定槽号；频率必须同频道一致。',
              children: [
                _numberField(
                  'config-period',
                  period,
                  0x01,
                  '毫秒（ms）',
                  '500–60000，500 的倍数，默认 10000',
                ),
                _numberField(
                  'config-offset',
                  offset,
                  0x02,
                  '毫秒（ms）',
                  '500 的倍数且不大于周期；除以 500 即槽号',
                ),
                _numberField(
                  'config-freq',
                  freq,
                  0x03,
                  '普通信道频率（Hz）',
                  '用于日常通信和普通频道 SOS，同组设备须一致。\n'
                      '范围 150–960 MHz，默认 462 MHz',
                ),
                _numberField(
                  'config-rescue-freq',
                  rescueFreq,
                  0x04,
                  '专用救援信道频率（Hz）',
                  '仅用于 SOS「专用频道随机发」和专用救援接收机。\n'
                      '范围 150–960 MHz，默认 470 MHz',
                ),
                DropdownButtonFormField<int>(
                  key: const Key('config-sos'),
                  initialValue: sosPlan,
                  decoration: const InputDecoration(labelText: 'SOS 方案'),
                  items: [
                    for (final entry in configParam(0x05)!.options.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    dirty = true;
                    setState(() => sosPlan = value);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  key: const Key('config-role'),
                  initialValue: role,
                  decoration: const InputDecoration(labelText: '角色'),
                  items: [
                    for (final entry in configParam(0x06)!.options.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    dirty = true;
                    setState(() => role = value);
                  },
                ),
                const SizedBox(height: 12),
                _numberField(
                  'config-rescue-window',
                  rescueWindow,
                  0x07,
                  '毫秒（ms）',
                  '500–60000，默认 10000',
                ),
                const SizedBox(height: 16),
                _readOnlyRow('config-ro-bandwidth', 0x08),
                _readOnlyRow('config-ro-sf', 0x09),
                _readOnlyRow('config-ro-cr', 0x0A),
                _readOnlyRow('config-ro-preamble', 0x0B),
                _readOnlyRow('config-ro-current-freq', 0x0C),
                const SizedBox(height: 8),
                const Text(
                  '带宽、扩频因子、编码率与前导码由固件编译期决定，只读；'
                  '当前收发频率随模式在普通/救援频率之间切换。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  key: const Key('config-write-lora'),
                  onPressed: busy ? null : _writeLoRa,
                  child: const Text('写入 LoRa 参数（批量、整体校验）'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _section(
              title: '对讲参数',
              note:
                  'A/B 两个通道各自写入（单条写入才能指定通道），其余参数作用于当前通道。'
                  '读全部只回当前通道的信道号与亚音，A/B 要单独读。',
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _numberField(
                        'config-channel-a',
                        channelA,
                        0x10,
                        'A 通道信道号',
                        '1–22',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _numberField(
                        'config-tone-a',
                        toneA,
                        0x11,
                        'A 通道亚音索引',
                        '0–120',
                        dense: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _numberField(
                        'config-channel-b',
                        channelB,
                        0x10,
                        'B 通道信道号',
                        '1–22',
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _numberField(
                        'config-tone-b',
                        toneB,
                        0x11,
                        'B 通道亚音索引',
                        '0–120',
                        dense: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  '亚音：0 = 无，1–38 = CTCSS，39–120 = DCS。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
                ),
                const SizedBox(height: 6),
                _currentChannelRow(),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('config-read-channels'),
                    onPressed: busy ? null : _readChannels,
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: const Text('读取 A/B 通道'),
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const Key('config-beep'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('按键提示音'),
                  value: beep,
                  onChanged: (value) {
                    dirty = true;
                    setState(() => beep = value);
                  },
                ),
                _numberField(
                  'config-squelch',
                  squelch,
                  0x14,
                  '静噪开门阈值（高）',
                  '1–62，默认 8',
                  helper: 'AT1846S 0x49 高门限寄存器码，不是 dBm。数值调高会减少噪声误开，但更容易压掉弱信号；建议每次调 1–2 并试听。',
                  helperMaxLines: 5,
                ),
                _numberField(
                  'config-squelch-low',
                  squelchLow,
                  0x18,
                  '静噪关门阈值（低）',
                  '0–61 码，默认 7；必须小于高阈值',
                  helper: 'AT1846S 0x49 低门限寄存器码，不是 dBm。与高阈值配对形成迟滞，减小临界信号开关抖动；两项会一起写入。',
                  helperMaxLines: 4,
                ),
                _numberField(
                  'config-rx-volume',
                  rxVolume,
                  0x1A,
                  '接收扬声器音量级',
                  '0–7 级，默认 6',
                  helper: '控制接收音频输出的 8 档音量，不是 dB；提高音量只会同时放大语音和底噪，不会提升射频灵敏度或信噪比。建议从 6 起每次调 1 档试听。',
                  helperMaxLines: 4,
                ),
                _numberField(
                  'config-tx-freq-offset',
                  txFreqOffset,
                  0x15,
                  '发射载波校准码',
                  '0–32767 码，默认 600（中性码）',
                  helper: '这是设备级内部码，不是 Hz；用于校正发射载波，改动后保存并在下次发射时使用。',
                  helperMaxLines: 3,
                ),
                _numberField(
                  'config-rx-freq-offset',
                  rxFreqOffset,
                  0x16,
                  '接收载波校准码',
                  '0–32767 码，默认 600（中性码）',
                  helper: '这是设备级内部码，不是 Hz；用已知频率信号源，以 SINAD/音质最佳校准。',
                  helperMaxLines: 3,
                ),
                _numberField(
                  'config-tx-deviation',
                  txDeviation,
                  0x17,
                  '发射语音 deviation 码',
                  '25–63 码，默认 41',
                  helper:
                      '不是 Hz/kHz；作用于全部对讲频道。用综测仪测量 1 kHz 调制后再调整，写入后下次 PTT 生效。',
                  helperMaxLines: 3,
                ),
                _numberField(
                  'config-mic-gain',
                  micGain,
                  0x19,
                  '发射 MIC 增益码',
                  '0–127 码，默认 46（0x2E）',
                  helper: 'AT1846S 0x41[6:0] 原始码，不是 dB；只影响本机发射语音，不会放大接收音量。逐步调整并检查失真/过调。',
                  helperMaxLines: 4,
                ),
                const SizedBox(height: 8),
                _readOnlyRow('config-ro-region', 0x13),
                const SizedBox(height: 14),
                FilledButton(
                  key: const Key('config-write-voice'),
                  onPressed: busy ? null : _writeVoice,
                  child: const Text('写入对讲参数'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _section(
              title: '蓝牙上报周期',
              note:
                  '未定位时所有模式、定位后 PERIODIC 模式下，设备经蓝牙上报 JSON 的间隔。'
                  '写入后立即生效并保存到独立键 bt_report，不修改蓝牙模块、不断开连接。',
              children: [
                _numberField(
                  'config-report-period',
                  reportPeriod,
                  0x22,
                  '上报周期（毫秒）',
                  '1–86400000，默认 30000',
                  helper: _seconds(reportPeriod.text),
                ),
                const SizedBox(height: 4),
                FilledButton.tonal(
                  key: const Key('config-write-report-period'),
                  onPressed: busy ? null : _writeReportPeriod,
                  child: const Text('写入上报周期'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _section(
              title: '蓝牙身份',
              note: '8 位设备编号 + _talkie，可打印 ASCII，不含换行。写入后模块复位并断开蓝牙。',
              children: [
                TextField(
                  key: const Key('config-name'),
                  controller: name,
                  maxLength: 18,
                  decoration: const InputDecoration(
                    labelText: '设备名（1–18 字节）',
                    helperText: '同时写入广播名与 GATT 设备名，两者保持一致',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('config-password'),
                  controller: password,
                  obscureText: true,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: '连接密码（0–6 字节）',
                    helperText: '留空表示关闭认证并清除密码',
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.tonal(
                  key: const Key('config-write-bt'),
                  onPressed: busy ? null : _writeBluetooth,
                  child: const Text('写入蓝牙身份（会断开连接）'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _section(
              title: 'GNSS 状态',
              note:
                  '通讯正常表示 MCU 最近 3 秒内收到模组原始数据；卫星数为参与定位解算的 GGA 卫星数。'
                  'UTC 时间按 UTC 显示；定位与授时状态分别判断。使用本节刷新仅读取 GNSS 状态，不重读其他参数。',
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('config-read-gnss'),
                    onPressed: busy ? null : _readGnss,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('刷新 GNSS 状态'),
                  ),
                ),
                _readOnlyRow('config-ro-gnss-communication', 0x23),
                _readOnlyRow('config-ro-gnss-satellites', 0x24),
                _readOnlyRow('config-ro-gnss-utc', 0x25),
                _readOnlyRow('config-ro-gnss-fix', 0x26),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              '协议版本 ${client.protocolVersion?.toString() ?? '—'}　'
              '已读取 ${client.values.length} 项　'
              '超时 ${client.timeouts} 次　错误 ${client.errorResponses} 次',
              style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
            ),
            const SizedBox(height: 30),
          ],
        ),
      );
    },
  );

  Widget _statusBlock(bool connected, bool ready) {
    final color = messageIsError
        ? const Color(0xFFBA3445)
        : const Color(0xFF318079);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFDDE7FC),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            connected
                ? '已连接 ${widget.state.ble.deviceName}${ready ? ' · 通道已启用' : ' · 通道未就绪'}'
                : '未连接蓝牙设备',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            message ?? (ready ? '点右上角刷新可读取设备全部参数' : '连接设备并启用收发通道后才能读写参数'),
            key: const Key('config-status'),
            style: TextStyle(
              fontSize: 13,
              color: message == null ? const Color(0xFF1D293D) : color,
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(minHeight: 3),
            ),
        ],
      ),
    );
  }

  Widget _section({
    required String title,
    required String note,
    required List<Widget> children,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: 4),
      Text(
        note,
        style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
      ),
      const SizedBox(height: 12),
      ...children,
    ],
  );

  Widget _numberField(
    String key,
    TextEditingController controller,
    int param,
    String label,
    String range, {
    String? helper,
    int? helperMaxLines,
    bool dense = false,
  }) {
    final isFrequency = param == 0x03 || param == 0x04;
    final hint = helper == null || helper.isEmpty ? range : '$range · $helper';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: Key(key),
        controller: controller,
        keyboardType: TextInputType.number,
        onChanged: isFrequency || helper != null
            ? (_) => setState(() {})
            : null,
        decoration: InputDecoration(
          labelText: label,
          suffixText: isFrequency ? _hz(controller.text) : null,
          helperText: hint,
          helperMaxLines: helperMaxLines ?? (isFrequency ? 5 : 2),
          isDense: dense,
        ),
      ),
    );
  }

  Widget _readOnlyRow(String key, int param) {
    final value = client.value(param);
    return _labelValue(
      key: key,
      label: configParam(param)!.name,
      value: value == null ? '—' : value.described,
    );
  }

  /// 读全部时设备按「当前通道」回复 0x10/0x11，这里单独显示一组。
  Widget _currentChannelRow() {
    final channel = client.value(0x10, inst: configCurrentChannel);
    final tone = client.value(0x11, inst: configCurrentChannel);
    final value = channel == null && tone == null
        ? '—'
        : '信道 ${channel?.described ?? '—'} · 亚音 ${tone?.described ?? '—'}';
    return _labelValue(
      key: 'config-ro-active-channel',
      label: '当前通道',
      value: value,
    );
  }

  Widget _labelValue({
    required String key,
    required String label,
    required String value,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      key: Key(key),
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: Color(0xFF69788E)),
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
