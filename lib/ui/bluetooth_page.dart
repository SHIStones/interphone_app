import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../domain/ble_channels.dart';
import '../domain/telemetry.dart';
import '../services/app_state.dart';
import '../services/ble_link.dart';

class BluetoothPage extends StatefulWidget {
  const BluetoothPage({super.key, required this.state});
  final AppState state;
  @override
  State<BluetoothPage> createState() => _BluetoothPageState();
}

class _BluetoothPageState extends State<BluetoothPage> {
  final pages = PageController();
  int page = 0;
  @override
  void dispose() {
    pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(
                    value: 0,
                    label: Text('扫描连接'),
                    icon: Icon(Icons.bluetooth_searching),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text('数据收发'),
                    icon: Icon(Icons.swap_horiz),
                  ),
                ],
                selected: {page},
                onSelectionChanged: (value) => pages.animateToPage(
                  value.first,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                ),
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: PageView(
          reverse: true,
          controller: pages,
          onPageChanged: (value) => setState(() => page = value),
          children: [
            _Scanner(state: widget.state),
            TerminalPanel(state: widget.state),
          ],
        ),
      ),
    ],
  );
}

class _Scanner extends StatelessWidget {
  const _Scanner({required this.state});
  final AppState state;
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
    children: [
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Text(
          '蓝牙扫描',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('扫描开关'),
        subtitle: Text(state.ble.scanning ? '正在自动搜索附近蓝牙设备' : '打开后自动搜索'),
        value: state.ble.scanning,
        onChanged: (value) =>
            unawaited(value ? state.ble.startScan() : state.ble.stopScan()),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('排除无名称设备'),
        value: state.hideUnnamed,
        onChanged: state.setHideUnnamed,
      ),
      const SizedBox(height: 10),
      TextField(
        onChanged: state.setFilter,
        decoration: const InputDecoration(
          hintText: '搜索名称或设备地址',
          prefixIcon: Icon(Icons.search),
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        '连接后向右滑动，可查看和发送蓝牙数据',
        style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
      ),
      if (state.ble.error != null)
        Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFFBE9E9),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(state.ble.error!, style: const TextStyle(fontSize: 13)),
        ),
      if (state.ble.connecting || state.ble.connected)
        Card(
          margin: const EdgeInsets.only(top: 16),
          color: const Color(0xFFEAF0FC),
          child: ListTile(
            leading:
                state.ble.connecting ||
                    state.ble.discoveringChannels ||
                    state.ble.selectingChannels
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.bluetooth_connected),
            title: Text(state.ble.deviceName, overflow: TextOverflow.ellipsis),
            subtitle: Text(state.ble.status),
            trailing: TextButton(
              onPressed: () => unawaited(state.ble.disconnect()),
              child: const Text('断开'),
            ),
          ),
        ),
      if (state.ble.connected)
        _ChannelPicker(
          key: ObjectKey(state.ble.discoveredServices),
          link: state.ble,
        ),
      const Divider(height: 32),
      if (state.ble.scanning) const LinearProgressIndicator(minHeight: 2),
      if (state.nearby.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 34),
          child: Text(
            state.ble.scanning ? '正在寻找设备，请让对讲机保持开机…' : '扫描结果会显示在这里',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF7B8798)),
          ),
        ),
      for (final device in state.nearby)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            vertical: 4,
            horizontal: 2,
          ),
          leading: Icon(
            device.name.endsWith('_talkie')
                ? Icons.cell_tower
                : Icons.bluetooth,
            color: const Color(0xFF496591),
          ),
          title: Text(
            device.name.isEmpty ? '无名称设备' : device.name,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${device.id}\n${device.rssi} dBm',
            style: const TextStyle(fontSize: 12),
          ),
          isThreeLine: true,
          trailing: const Icon(Icons.chevron_right),
          onTap: state.ble.connecting
              ? null
              : () => unawaited(state.ble.connect(device)),
        ),
    ],
  );
}

class _ChannelPicker extends StatefulWidget {
  const _ChannelPicker({super.key, required this.link});
  final BleLink link;
  @override
  State<_ChannelPicker> createState() => _ChannelPickerState();
}

class _ChannelPickerState extends State<_ChannelPicker> {
  BleGattService? service;
  BleGattCharacteristic? notify;
  BleGattCharacteristic? write;

  @override
  void initState() {
    super.initState();
    final active = widget.link.activeChannels;
    service = active?.service;
    notify = active?.notify;
    write = active?.write;
  }

  Future<void> apply() async {
    try {
      await widget.link.selectChannels(
        service: service!,
        notify: notify!,
        write: write!,
      );
    } catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$failure')));
      }
    }
  }

  String capabilities(BleGattCharacteristic item) => [
    if (item.notifiable) 'Notify',
    if (item.indicatable) 'Indicate',
    if (item.writeWithResponse) 'Write',
    if (item.writeWithoutResponse) 'Write Without Response',
    if (!item.canNotify && !item.canWrite) '无收发能力',
  ].join(' / ');

  Widget selector<T>({
    required String label,
    required T? value,
    required List<T> choices,
    required String Function(T) describe,
    required ValueChanged<T?>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          hint: Text(
            choices.isEmpty ? '无可用选项' : '请选择',
            style: const TextStyle(fontSize: 13),
          ),
          isExpanded: true,
          itemHeight: null,
          items: choices
              .map(
                (item) => DropdownMenuItem<T>(
                  value: item,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      describe(item),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final busy =
        link.discoveringChannels || link.selectingChannels || link.sending;
    final services = link.discoveredServices;
    final characteristics =
        service?.characteristics ?? <BleGattCharacteristic>[];
    final active = link.activeChannels;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: ExpansionTile(
        initiallyExpanded: !link.ready,
        title: const Text('收发通道', style: TextStyle(fontSize: 15)),
        subtitle: Text(
          link.discoveringChannels
              ? '正在读取设备服务…'
              : link.ready
              ? '已启用，可展开查看或更换'
              : '保持连接，选择后点击应用',
          style: const TextStyle(fontSize: 12),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        children: [
          if (active != null)
            Text(
              '当前服务 ${active.service.uuid}\n接收 ${active.notify.uuid}\n发送 ${active.write.uuid}',
              style: const TextStyle(fontSize: 11),
            ),
          const SizedBox(height: 8),
          const Text(
            '接收和发送请选择同一服务下的特征。应用仅启用通道；发送数据需到数据收发页操作。手动选择仅用于本次连接。',
            style: TextStyle(fontSize: 12),
          ),
          selector<BleGattService>(
            label: '服务 UUID',
            value: service,
            choices: services,
            describe: (item) => '${services.indexOf(item) + 1}. ${item.uuid}',
            onChanged: busy
                ? null
                : (value) => setState(() {
                    service = value;
                    notify = null;
                    write = null;
                  }),
          ),
          selector<BleGattCharacteristic>(
            label: '接收特征（Notify / Indicate）',
            value: notify,
            choices: characteristics.where((item) => item.canNotify).toList(),
            describe: (item) =>
                '${characteristics.indexOf(item) + 1}. ${item.uuid}\n${capabilities(item)}',
            onChanged: busy ? null : (value) => setState(() => notify = value),
          ),
          selector<BleGattCharacteristic>(
            label: '发送特征（Write）',
            value: write,
            choices: characteristics.where((item) => item.canWrite).toList(),
            describe: (item) =>
                '${characteristics.indexOf(item) + 1}. ${item.uuid}\n${capabilities(item)}',
            onChanged: busy ? null : (value) => setState(() => write = value),
          ),
          if (service != null &&
              (characteristics.every((item) => !item.canNotify) ||
                  characteristics.every((item) => !item.canWrite)))
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                '此服务没有完整收发能力，请选择其他服务。',
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed:
                busy || service == null || notify == null || write == null
                ? null
                : apply,
            child: Text(link.selectingChannels ? '正在应用' : '应用所选通道'),
          ),
          if (!link.ready)
            TextButton(
              onPressed: busy
                  ? null
                  : () => unawaited(link.rediscoverChannels()),
              child: const Text('重新发现服务'),
            ),
          if (characteristics.isNotEmpty)
            ExpansionTile(
              title: const Text('查看此服务的全部特征', style: TextStyle(fontSize: 12)),
              children: [
                for (final item in characteristics)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${characteristics.indexOf(item) + 1}. ${item.uuid}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    subtitle: Text(
                      capabilities(item),
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class TerminalPanel extends StatefulWidget {
  const TerminalPanel({super.key, required this.state});
  final AppState state;
  @override
  State<TerminalPanel> createState() => _TerminalPanelState();
}

class _TerminalPanelState extends State<TerminalPanel> {
  final input = TextEditingController();
  bool sendHex = false;
  bool viewHex = false;
  bool paused = false;
  List<TerminalEntry> frozen = [];
  String ending = '\r\n';
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> send() async {
    try {
      await widget.state.send(input.text, hex: sendHex, ending: ending);
      if (mounted) FocusScope.of(context).unfocus();
    } catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$failure')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final entries = paused ? frozen : state.terminal;
    return Column(
      children: [
        Container(
          color: const Color(0xFFEAF0FC),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                state.ble.connected ? state.ble.deviceName : '未连接蓝牙设备',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'RX ${state.receivedBytes} 字节   TX ${state.sentBytes} 字节   解析异常 ${state.invalidReports + state.router.jsonDrops}   配置 ${state.configFrames} 帧   合并 ${state.rxJoinMs == 0 ? '关闭' : '${state.rxJoinMs} ms'}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF69788E)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: const Text('HEX 显示'),
                selected: viewHex,
                onSelected: (value) => setState(() => viewHex = value),
              ),
              IconButton(
                tooltip: paused ? '继续显示' : '暂停显示',
                onPressed: () => setState(() {
                  paused = !paused;
                  if (paused) frozen = List.of(state.terminal);
                }),
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
              ),
              IconButton(
                tooltip: '复制日志',
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(
                      text: entries
                          .map(
                            (entry) =>
                                '${entry.time.toIso8601String()} ${entry.direction} ${entry.message ?? (viewHex ? hexBytes(entry.bytes) : entry.text)}',
                          )
                          .join('\n'),
                    ),
                  );
                },
                icon: const Icon(Icons.copy),
              ),
              IconButton(
                tooltip: '清空日志',
                onPressed: () {
                  state.clearTerminal();
                  setState(() => frozen = []);
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: const Color(0xFFF0F3F8),
            child: entries.isEmpty
                ? const Center(
                    child: Text(
                      '等待蓝牙数据…',
                      style: TextStyle(color: Color(0xFF7B8798)),
                    ),
                  )
                : ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.all(12),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[entries.length - 1 - index];
                      final color = entry.direction == 'RX'
                          ? const Color(0xFF318079)
                          : entry.direction == 'TX'
                          ? const Color(0xFF496591)
                          : const Color(0xFFBA3445);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border(
                            left: BorderSide(color: color, width: 3),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${entry.direction}  ${entry.time.toLocal().toString().split(' ').last}',
                              style: TextStyle(
                                color: color,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 5),
                            SelectableText(
                              entry.message ??
                                  (viewHex
                                      ? hexBytes(entry.bytes)
                                      : entry.text),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              children: [
                Row(
                  children: [
                    FilterChip(
                      label: const Text('HEX 发送'),
                      selected: sendHex,
                      onSelected: (value) => setState(() => sendHex = value),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: ending,
                        items: const [
                          DropdownMenuItem(value: '', child: Text('无换行')),
                          DropdownMenuItem(value: '\n', child: Text('追加 LF')),
                          DropdownMenuItem(
                            value: '\r\n',
                            child: Text('追加 CRLF'),
                          ),
                        ],
                        onChanged: sendHex
                            ? null
                            : (value) => setState(() => ending = value!),
                      ),
                    ),
                  ],
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('terminal-input'),
                        controller: input,
                        minLines: 1,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText: sendHex ? '例如 01 A0 FF' : '输入发送内容',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: state.ble.ready && !state.ble.sending
                          ? send
                          : null,
                      child: Text(state.ble.sending ? '发送中' : '发送'),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                const Text(
                  'TX 表示已提交蓝牙写入，不代表设备执行或回显。',
                  style: TextStyle(fontSize: 10, color: Color(0xFF7B8798)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
