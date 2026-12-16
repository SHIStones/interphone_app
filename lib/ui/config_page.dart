import 'package:material_ui/material_ui.dart';

import '../domain/config_protocol.dart';
import '../services/app_state.dart';
import '../services/config_client.dart';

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

  String _rawText(ConfigValue value) => value.number?.toString() ?? value.text;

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
      name,
      password,
      reportPeriod,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    var error = false;
    String? failure;
    try {
      await action();
    } on ConfigException catch (exception) {
      error = true;
      failure = exception.toString();
    } on ConfigTimeoutException catch (exception) {
      error = true;
      failure = '$exception';
    } on ConfigOfflineException catch (exception) {
      error = true;
      failure = '$exception';
    } on FormatException catch (exception) {
      error = true;
      failure = exception.message.toString();
    } catch (exception) {
      error = true;
      failure = '操作失败：$exception';
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      messageIsError = error;
      message = error ? failure : '$label完成${client.status.isEmpty ? '' : '：${client.status}'}';
      if (!error) _fillFromCache();
    });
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
    });
  }

  /// 校验一个数值输入框；不合法时抛中文说明。
  void _put(
    Map<int, List<int>> into,
    int id,
    TextEditingController controller, {
    int? period,
  }) {
    final param = configParam(id);
    if (param == null) return;
    final text = controller.text.trim();
    if (text.isEmpty) return;
    final value = int.tryParse(text);
    if (value == null) throw FormatException('「${param.name}」要填整数');
    final reason = param.validate(value, period: period);
    if (reason != null) throw FormatException('「${param.name}」$reason');
    into[id] = encodeU32(value);
  }

  Future<void> _writeLoRa() async {
    await _run('写入 LoRa 参数', () async {
      final periodValue = int.tryParse(period.text.trim());
      final entries = <int, List<int>>{};
      _put(entries, 0x01, period);
      _put(entries, 0x02, offset, period: periodValue);
      _put(entries, 0x03, freq);
      _put(entries, 0x04, rescueFreq);
      _put(entries, 0x07, rescueWindow);
      entries[0x05] = encodeU32(sosPlan);
      entries[0x06] = encodeU32(role);
      await client.writeMany(entries);
    });
  }

  Future<void> _writeVoice() async {
    await _run('写入对讲参数', () async {
      Future<void> one(int id, TextEditingController controller, int inst) async {
        final text = controller.text.trim();
        if (text.isEmpty) return;
        final param = configParam(id)!;
        final value = int.tryParse(text);
        if (value == null) throw FormatException('「${param.name}」要填整数');
        final reason = param.validate(value);
        if (reason != null) throw FormatException('「${param.name}」$reason');
        await client.writeNumber(id, value, inst: inst);
      }

      await one(0x10, channelA, 0);
      await one(0x11, toneA, 0);
      await one(0x10, channelB, 1);
      await one(0x11, toneB, 1);
      await voiceExtras(beep, squelch);
    });
  }

  /// 0x12 按键提示音和 0x14 静噪都是 inst=0 的普通参数，合成一条批量写
  /// （0x04）：设备只做一次 Flash 保存，就少一次「刚写完 Flash 不应字节」
  /// 的窗口，真机上这两条逐条写最容易丢。
  Future<void> voiceExtras(
    bool beep,
    TextEditingController squelchController,
  ) async {
    final batch = <int, List<int>>{0x12: encodeU32(beep ? 1 : 0)};
    final text = squelchController.text.trim();
    if (text.isNotEmpty) {
      final param = configParam(0x14)!;
      final value = int.tryParse(text);
      if (value == null) throw FormatException('「${param.name}」要填整数');
      final reason = param.validate(value);
      if (reason != null) throw FormatException('「${param.name}」$reason');
      batch[0x14] = encodeU32(value);
    }
    await client.writeMany(batch);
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
    await _run('写入蓝牙上报周期', () => client.writeNumber(0x22, value));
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
    final passwordChanged =
        password.text.trim() != (client.text(0x21) ?? '');
    if (!nameChanged && !passwordChanged) {
      setState(() {
        messageIsError = false;
        message = '设备名和密码都没有改动，未发送';
      });
      return;
    }
    final changed = [
      if (nameChanged) '设备名 → $value',
      if (passwordChanged) '连接密码 → ${password.text.trim().isEmpty ? '（关闭认证）' : password.text.trim()}',
    ].join('\n');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('写入蓝牙身份'),
        content: Text(
          '将写入：\n$changed\n\n'
          '设备会先应答成功，再复位蓝牙模块：当前连接会断开，'
          '新名称或密码在重新广播后生效，需要重新扫描连接。确定写入吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('写入'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // 名称和密码都用「写多个」一次发完：固件在校验整批后统一保存，响应发完
    // 才复位模块，所以两项能一起生效，只断一次连接。
    final entries = <int, List<int>>{
      if (nameChanged) 0x20: encodeAscii(value),
      if (passwordChanged) 0x21: encodeAscii(password.text.trim()),
    };
    await _run('写入蓝牙身份', () => client.writeMany(entries));
    if (!mounted) return;
    if (!messageIsError) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已写入，模块即将复位，蓝牙会断开，请重新扫描连接')),
      );
    }
  }

  String _hz(String text) {
    final value = int.tryParse(text.trim());
    if (value == null) return '';
    return '${(value / 1000000).toStringAsFixed(3)} MHz';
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
                _numberField('config-period', period, 0x01, '毫秒（ms）', '500–60000，500 的倍数，默认 10000'),
                _numberField('config-offset', offset, 0x02, '毫秒（ms）', '500 的倍数且不大于周期；除以 500 即槽号'),
                _numberField(
                  'config-freq',
                  freq,
                  0x03,
                  '赫兹（Hz）',
                  '150000000–960000000，默认 462000000（462.000 MHz）',
                  helper: _hz(freq.text),
                ),
                _numberField(
                  'config-rescue-freq',
                  rescueFreq,
                  0x04,
                  '赫兹（Hz）',
                  '150000000–960000000，默认 470000000（470.000 MHz）',
                  helper: _hz(rescueFreq.text),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  key: const Key('config-sos'),
                  initialValue: sosPlan,
                  decoration: const InputDecoration(labelText: 'SOS 方案'),
                  items: [
                    for (final entry
                        in configParam(0x05)!.options.entries)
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
                    for (final entry
                        in configParam(0x06)!.options.entries)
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
                _numberField('config-rescue-window', rescueWindow, 0x07, '毫秒（ms）', '500–60000，默认 10000'),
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
              note: 'A/B 两个通道各自写入（单条写入才能指定通道），其余参数作用于当前通道。'
                  '读全部只回当前通道的信道号与亚音，A/B 要单独读。',
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _numberField('config-channel-a', channelA, 0x10, 'A 通道信道号', '1–22'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _numberField('config-tone-a', toneA, 0x11, 'A 通道亚音索引', '0–120', dense: true),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _numberField('config-channel-b', channelB, 0x10, 'B 通道信道号', '1–22'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _numberField('config-tone-b', toneB, 0x11, 'B 通道亚音索引', '0–120', dense: true),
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
                _numberField('config-squelch', squelch, 0x14, '静噪', '1–62，默认 8'),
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
              note: '未定位时所有模式、定位后 PERIODIC 模式下，设备经蓝牙上报 JSON 的间隔。'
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
            style: TextStyle(fontSize: 13, color: message == null ? const Color(0xFF1D293D) : color),
          ),
          if (busy) const Padding(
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
      Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(note, style: const TextStyle(fontSize: 12, color: Color(0xFF69788E))),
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
    bool dense = false,
  }) {
    final hint = helper == null || helper.isEmpty ? range : '$range · $helper';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: Key(key),
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: label,
          helperText: hint,
          helperMaxLines: 2,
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
