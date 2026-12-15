import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/telemetry.dart';
import '../services/app_state.dart';
import '../services/map_store.dart';
import 'bluetooth_page.dart';
import 'config_page.dart';
import 'deleted_page.dart';
import 'map_view.dart';
import 'offline_page.dart';
import 'settings_page.dart';
import 'simulate_sheet.dart';

class AppHome extends StatefulWidget {
  const AppHome({
    super.key,
    required this.state,
    required this.maps,
    required this.renderTiles,
  });
  final AppState state;
  final MapStore maps;
  final bool renderTiles;
  @override
  State<AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<AppHome> {
  int selected = 0;
  void details(String id) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => DeviceDetails(
        state: widget.state,
        maps: widget.maps,
        id: id,
        renderTiles: widget.renderTiles,
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.state, widget.maps]),
    builder: (context, _) {
      final state = widget.state;
      return Scaffold(
        appBar: AppBar(
          title: Text(['设备', '蓝牙', '我的'][selected]),
          actions: [
            if (selected == 0)
              IconButton(
                tooltip: '刷新手机定位',
                onPressed: state.locating
                    ? null
                    : () => unawaited(state.locate()),
                icon: const Icon(Icons.my_location),
              ),
          ],
        ),
        body: IndexedStack(
          index: selected,
          children: [
            Column(
              children: [
                Container(
                  width: double.infinity,
                  color: const Color(0xFFEAF0FC),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        state.ble.connected
                            ? Icons.bluetooth_connected
                            : Icons.bluetooth,
                        size: 18,
                        color: const Color(0xFF496591),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.ble.connected
                              ? '${state.ble.deviceName} · ${state.ble.status}'
                              : '连接蓝牙后，自动接收设备信息',
                          style: const TextStyle(fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${state.records.length} 台',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: state.devices.isEmpty
                      ? EmptyPanel(
                          icon: Icons.sensors,
                          title: '还没有设备数据',
                          subtitle: '前往蓝牙页面，打开扫描并连接对讲机。',
                          action: '连接对讲机',
                          onAction: () => setState(() => selected = 1),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                          itemCount: state.devices.length,
                          separatorBuilder: (_, index) =>
                              const Divider(height: 1),
                          itemBuilder: (context, index) => DeviceRow(
                            key: Key('device-row-${state.devices[index].id}'),
                            device: state.devices[index],
                            state: state,
                            onTap: () => details(state.devices[index].id),
                            onLongPress: () => showDeleteDeviceSheet(
                              context,
                              state,
                              state.devices[index],
                            ),
                          ),
                        ),
                ),
              ],
            ),
            BluetoothPage(state: state),
            ProfilePage(state: state, maps: widget.maps),
          ],
        ),
        floatingActionButton: selected == 0
            ? FloatingActionButton.extended(
                key: const Key('all-devices-map'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => AllDevicesMapPage(
                      state: state,
                      maps: widget.maps,
                      renderTiles: widget.renderTiles,
                      onDeviceTap: details,
                    ),
                  ),
                ),
                icon: const Icon(Icons.map_outlined),
                label: const Text('地图'),
              )
            : null,
        bottomNavigationBar: NavigationBar(
          selectedIndex: selected,
          onDestinationSelected: (value) => setState(() => selected = value),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dns_outlined),
              selectedIcon: Icon(Icons.dns),
              label: '设备',
            ),
            NavigationDestination(
              icon: Icon(Icons.bluetooth),
              selectedIcon: Icon(Icons.bluetooth_connected),
              label: '蓝牙',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: '我的',
            ),
          ],
        ),
      );
    },
  );
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 54, color: const Color(0xFF8CADD7)),
            const SizedBox(height: 18),
            Text(
              title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF69788E), height: 1.7),
            ),
            if (action != null)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: FilledButton(onPressed: onAction, child: Text(action!)),
              ),
          ],
        ),
      ),
    ),
  );
}

class DeviceRow extends StatelessWidget {
  const DeviceRow({
    super.key,
    required this.device,
    required this.state,
    required this.onTap,
    this.onLongPress,
  });
  final DeviceRecord device;
  final AppState state;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  @override
  Widget build(BuildContext context) {
    final presence = state.presenceOf(device);
    final offline = presence == Presence.offline;
    final row = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 46,
              margin: const EdgeInsets.only(right: 12),
              decoration: BoxDecoration(
                color: device.sos
                    ? const Color(0xFFFBE3E5)
                    : const Color(0xFFDCE9FC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                device.sos ? Icons.sos : Icons.cell_tower,
                color: device.sos
                    ? const Color(0xFFBA3445)
                    : const Color(0xFF3E78BE),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          state.nameOf(device),
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${device.battery}%',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: device.battery <= 20
                              ? const Color(0xFFBA3445)
                              : const Color(0xFF548B59),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    device.time.isEmpty ? '设备尚未授时' : device.time,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF7B8798),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      Text(
                        device.id == state.localId
                            ? '信噪比 —'
                            : '信噪比 ${device.snr} dB',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        device.id == state.localId
                            ? '信号 —'
                            : '信号 ${device.rssi} dBm',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    children: [
                      Text(
                        state.stateOf(device),
                        key: Key('state-${device.id}'),
                        style: TextStyle(
                          fontSize: 12,
                          color: offline
                              ? const Color(0xFF8B95A6)
                              : const Color(0xFF69788E),
                          fontWeight: offline
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      Text(
                        '距手机 ${state.distanceTo(device)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        '收到 ${state.packetsOf(device.id)} 次',
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (device.id == state.localId)
                        const Text(
                          '本机',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF3E78BE),
                          ),
                        ),
                      if (!device.hasPosition)
                        const Text(
                          '待定位',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF9A7134),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!offline) return row;
    // Offline devices stay listed with their last position, drawn greyed out.
    return Opacity(
      opacity: 0.55,
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix(<double>[
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0, 0, 0, 1, 0,
        ]),
        child: row,
      ),
    );
  }
}

class DeviceDetails extends StatelessWidget {
  const DeviceDetails({
    super.key,
    required this.state,
    required this.maps,
    required this.id,
    required this.renderTiles,
  });
  final AppState state;
  final MapStore maps;
  final String id;
  final bool renderTiles;
  Future<void> rename(BuildContext context, DeviceRecord record) async {
    final controller = TextEditingController(text: state.aliases[id] ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('设备名称'),
        content: TextField(
          controller: controller,
          maxLength: 24,
          decoration: InputDecoration(hintText: record.id),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (value != null) await state.rename(id, value);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([state, maps]),
    builder: (context, _) {
      final record = state.records[id];
      return Scaffold(
        appBar: AppBar(
          title: Text(record == null ? '设备详情' : state.nameOf(record)),
          actions: [
            if (record != null)
              IconButton(
                tooltip: '修改名称',
                onPressed: () => rename(context, record),
                icon: const Icon(Icons.edit_outlined),
              ),
            if (record != null && record.id == state.localId)
              IconButton(
                key: const Key('device-config-action'),
                tooltip: '设备参数',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => DeviceConfigPage(state: state),
                  ),
                ),
                icon: const Icon(Icons.tune),
              ),
          ],
        ),
        body: record == null
            ? const Center(child: Text('记录已移除'))
            : ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          children: [
                            Chip(label: Text(state.stateOf(record))),
                            if (record.id == state.localId)
                              const Chip(label: Text('本机')),
                            if (record.sos)
                              const Chip(
                                label: Text('SOS 求救'),
                                backgroundColor: Color(0xFFFBE3E5),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 28,
                          runSpacing: 14,
                          children: [
                            _Metric('电量', '${record.battery}%'),
                            _Metric(
                              '信号强度',
                              record.id == state.localId
                                  ? '—'
                                  : '${record.rssi} dBm',
                            ),
                            _Metric(
                              '信噪比',
                              record.id == state.localId
                                  ? '—'
                                  : '${record.snr} dB',
                            ),
                            _Metric('距手机', state.distanceTo(record)),
                            _Metric('发送槽号', '${record.slot}'),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '设备编号  ${record.id}',
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '设备时间  ${record.time.isEmpty ? '尚未授时' : record.time}',
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '手机收取  ${record.receivedAt.toLocal().toString().split('.').first}',
                          style: const TextStyle(fontSize: 13),
                        ),
                        if (record.transmissions != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Text(
                              'LoRa 发射  启动 ${record.transmissions!['started']} · 完成 ${record.transmissions!['done']} · 失败 ${record.transmissions!['failed']}',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        const SizedBox(height: 14),
                        SelectableText(
                          record.hasPosition
                              ? '纬度 ${record.latitude.toStringAsFixed(6)}  经度 ${record.longitude.toStringAsFixed(6)}'
                              : '当前没有有效位置',
                          style: const TextStyle(
                            color: Color(0xFF496591),
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _RelativeBlock(
                          key: const Key('device-relative-block'),
                          state: state,
                          record: record,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: MediaQuery.sizeOf(context).height * 0.48,
                    child: DeviceMap(
                      state: state,
                      maps: maps,
                      deviceId: id,
                      renderTiles: renderTiles,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      '位置取自设备上报；历史记录不代表设备仍在原地。',
                      style: TextStyle(color: Color(0xFF69788E), fontSize: 12),
                    ),
                  ),
                ],
              ),
      );
    },
  );
}

class _RelativeBlock extends StatelessWidget {
  const _RelativeBlock({super.key, required this.state, required this.record});
  final AppState state;
  final DeviceRecord record;

  @override
  Widget build(BuildContext context) {
    final phoneLatitude = state.phoneLatitude;
    final phoneLongitude = state.phoneLongitude;
    String? missing;
    if (!record.hasPosition) {
      missing = '设备没有有效位置，无法计算相对位置。';
    } else if (phoneLatitude == null || phoneLongitude == null) {
      missing = '手机尚未定位，获取手机位置后才能算相对本机的偏移。';
    }
    // 我相对设备：从设备指向手机，东/北为正。
    final mine = missing == null
        ? geoOffset(
            record.latitude,
            record.longitude,
            phoneLatitude!,
            phoneLongitude!,
          )
        : null;
    // 设备相对我：从手机指向设备，只取方位，方向与上面相反。
    final theirs = missing == null
        ? geoOffset(
            phoneLatitude!,
            phoneLongitude!,
            record.latitude,
            record.longitude,
          )
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5FC),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '相对位置',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (missing != null)
            Text(
              missing,
              style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
            )
          else ...[
            _row('我相对设备', '东 ${mine!.eastText} · 北 ${mine.northText}'),
            _row('直线距离', formatMeters(mine.distance)),
            _row(
              '设备方位',
              theirs!.isCoincident
                  ? '同一位置'
                  : '${theirs.compass} ${theirs.bearingText}（从我看向设备）',
            ),
            const SizedBox(height: 6),
            const Text(
              '东/北为正表示我在设备的东侧/北侧；方位以正北为 0°、顺时针增加。',
              style: TextStyle(fontSize: 11, color: Color(0xFF69788E)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 78,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.state, required this.maps});
  final AppState state;
  final MapStore maps;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      ListTile(
        leading: const Icon(Icons.tune),
        title: const Text('设置'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => SettingsPage(state: state)),
        ),
      ),
      const Divider(height: 1),
      ListTile(
        key: const Key('config-entry'),
        leading: const Icon(Icons.tune_outlined),
        title: const Text('设备参数'),
        subtitle: Text(
          state.ble.ready
              ? '读写 LoRa、对讲与蓝牙参数'
              : '需连接设备；当前${state.ble.connected ? '通道未就绪' : '未连接'}',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => DeviceConfigPage(state: state),
          ),
        ),
      ),
      const Divider(height: 1),
      ListTile(
        leading: const Icon(Icons.download_for_offline_outlined),
        title: const Text('离线地图'),
        subtitle: Text('${maps.packs.length} 个地图包'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => OfflinePage(maps: maps, state: state),
          ),
        ),
      ),
      const Divider(height: 1),
      ListTile(
        key: const Key('deleted-entry'),
        leading: const Icon(Icons.restore_from_trash_outlined),
        title: const Text('删除记录'),
        subtitle: Text(
          state.deleted.isEmpty ? '没有删除的设备' : '${state.deleted.length} 台可恢复',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => DeletedDevicesPage(state: state)),
        ),
      ),
      const Divider(height: 1),
      ListTile(
        key: const Key('simulate-entry'),
        leading: const Icon(Icons.science_outlined),
        title: const Text('模拟接收（调试）'),
        subtitle: const Text('注入固件格式的上报，无硬件时用来看效果'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showSimulateSheet(context, state),
      ),
      const Spacer(),
      Container(
        margin: const EdgeInsets.all(20),
        padding: const EdgeInsets.all(16),
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFFDDE7FC),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            Text(
              state.phoneLatitude == null
                  ? '手机定位尚未获取'
                  : '手机位置：${state.phoneLatitude!.toStringAsFixed(6)}, ${state.phoneLongitude!.toStringAsFixed(6)}',
              textAlign: TextAlign.center,
            ),
            if (state.phonePositionAt != null)
              Text(
                '更新于 ${state.phonePositionAt!.toLocal().toString().split('.').first}',
                style: const TextStyle(fontSize: 11),
              ),
            if (state.locationError != null)
              Text(
                state.locationError!,
                style: const TextStyle(fontSize: 12, color: Color(0xFFBA3445)),
              ),
            TextButton.icon(
              onPressed: state.locating
                  ? null
                  : () => unawaited(state.locate()),
              icon: const Icon(Icons.my_location),
              label: Text(state.locating ? '正在定位…' : '获取手机位置'),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(
          '同行对讲 0.2.0',
          style: const TextStyle(fontSize: 12, color: Color(0xFF7B8798)),
        ),
      ),
    ],
  );
}
