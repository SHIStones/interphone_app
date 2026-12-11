import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../domain/ble_channels.dart';
import '../services/app_state.dart';
import '../services/ble_link.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.state});
  final AppState state;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController service;
  late final TextEditingController notify;
  late final TextEditingController write;
  late final TextEditingController detect;
  late final TextEditingController cycles;
  late final TextEditingController rxJoin;
  late DeviceSort sort;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    final link = widget.state.ble is ReactiveBleLink
        ? widget.state.ble as ReactiveBleLink
        : null;
    service = TextEditingController(
      text: link?.serviceUuid ?? ch9141ServiceUuid,
    );
    notify = TextEditingController(text: link?.notifyUuid ?? ch9141NotifyUuid);
    write = TextEditingController(text: link?.writeUuid ?? ch9141WriteUuid);
    detect = TextEditingController(text: '${widget.state.detectSeconds}');
    cycles = TextEditingController(text: '${widget.state.offlineCycles}');
    rxJoin = TextEditingController(text: '${widget.state.rxJoinMs}');
    sort = widget.state.deviceSort;
  }

  @override
  void dispose() {
    service.dispose();
    notify.dispose();
    write.dispose();
    detect.dispose();
    cycles.dispose();
    rxJoin.dispose();
    super.dispose();
  }

  Future<void> save() async {
    try {
      final seconds = int.tryParse(detect.text);
      final misses = int.tryParse(cycles.text);
      final join = int.tryParse(rxJoin.text);
      if (seconds == null || seconds < 5 || seconds > 3600) {
        throw const FormatException('检测周期应为 5～3600 秒');
      }
      if (misses == null || misses < 2 || misses > 20) {
        throw const FormatException('离线判定应为 2～20 个周期');
      }
      if (join == null || join < 0 || join > 1000) {
        throw const FormatException('接收合并超时应为 0～1000 毫秒');
      }
      final serviceId = normalizeBleUuid(service.text);
      final notifyId = normalizeBleUuid(notify.text);
      final writeId = normalizeBleUuid(write.text);
      setState(() => saving = true);
      await widget.state.setRxJoinMs(join);
      await widget.state.saveSettings(
        detect: seconds,
        cycles: misses,
        sort: sort,
        service: serviceId,
        notify: notifyId,
        write: writeId,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('设置已保存，请重新连接蓝牙')));
        Navigator.pop(context);
      }
    } catch (failure) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败：$failure')));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '设备状态',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('detect-seconds'),
          controller: detect,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '检测周期（秒）',
            helperText: '期望多久收到一次上报；超过一个周期算延迟，默认 60 秒。',
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('offline-cycles'),
          controller: cycles,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '离线判定（周期数）',
            helperText:
            '连续这么多个周期没收到就判为离线：设备名和颜色变灰、保留上次定位，默认 3 个周期。',
          ),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<DeviceSort>(
          key: const Key('device-sort'),
          initialValue: sort,
          decoration: const InputDecoration(labelText: '设备排列'),
          items: [
            for (final option in DeviceSort.values)
              DropdownMenuItem(
                value: option,
                child: Text(
                  option == DeviceSort.recent
                      ? '最近收到优先'
                      : '按${option.label}${option == DeviceSort.rssi ? '由强到弱' : '由小到大'}',
                ),
              ),
          ],
          onChanged: (value) {
            if (value != null) setState(() => sort = value);
          },
        ),
        const SizedBox(height: 8),
        const Text(
          '安全优先：任何排列下 SOS 求救设备都置顶。',
          style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
        ),
        const SizedBox(height: 30),
        const Text(
          '数据收发',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('rx-join-ms'),
          controller: rxJoin,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '接收合并超时（毫秒）',
            helperText:
                '这段时间内连续收到的字节算作一包，只显示一条 RX；超过就分开显示。'
                '默认 50，与串口助手的超时时间一致；填 0 表示不合并。',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          '只影响收发页的显示：解析和设备列表不受合并影响，分包缺失也能拼回完整 JSON。',
          style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
        ),
        const SizedBox(height: 30),
        const Text(
          '蓝牙收发通道',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        const Text(
          '优先使用此处配置，默认 CH9141：FFF0 / FFF1 / FFF2。'
          '未匹配时，仅当已知旧版服务的发送通道唯一，才自动启用兼容通道。'
          '否则保持连接，在蓝牙扫描页手动选择并应用。'
          '\nUUID 可填 4、8 位十六进制或完整 128 位格式。保存会断开当前连接，下次连接生效。',
          style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: service,
          decoration: const InputDecoration(labelText: '服务 UUID（默认 FFF0）'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: notify,
          decoration: const InputDecoration(labelText: '接收通知 UUID（默认 FFF1）'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: write,
          decoration: const InputDecoration(labelText: '发送写入 UUID（默认 FFF2）'),
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: saving ? null : save,
          child: Text(saving ? '正在保存' : '保存设置'),
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: openAppSettings,
          icon: const Icon(Icons.settings_outlined),
          label: const Text('打开系统权限设置'),
        ),
      ],
    ),
  );
}
