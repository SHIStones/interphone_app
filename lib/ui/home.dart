import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/device_tracks.dart';
import '../domain/telemetry.dart';
import '../services/app_state.dart';
import '../services/map_store.dart';
import 'bluetooth_page.dart';
import 'config_page.dart';
import 'deleted_page.dart';
import 'device_track_history.dart';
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
    final reception = state.receptionStatsOf(device.id);
    final isLocalGateway = state.isLocalGateway(device);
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
                        isLocalGateway ? '信噪比 —' : '信噪比 ${device.snr} dB',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        isLocalGateway ? '信号 —' : '信号 ${device.rssi} dBm',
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
                      if (isLocalGateway)
                        const Text(
                          '本机网关（自身 BLE 上报不计入 LoRa 收到数）',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF3E78BE),
                          ),
                        )
                      else ...[
                        Text(
                          '收到 ${reception.total} 次',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          '近1分 ${reception.lastMinute} 次',
                          style: const TextStyle(fontSize: 12),
                        ),
                        Text(
                          '近1时 ${reception.lastHour} 次',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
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
          0.2126,
          0.7152,
          0.0722,
          0,
          0,
          0.2126,
          0.7152,
          0.0722,
          0,
          0,
          0.2126,
          0.7152,
          0.0722,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]),
        child: row,
      ),
    );
  }
}

class DeviceDetails extends StatefulWidget {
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

  @override
  State<DeviceDetails> createState() => _DeviceDetailsState();
}

class _DeviceDetailsState extends State<DeviceDetails> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _mapKey = GlobalKey();
  DeviceTrack? _selectedTrack;
  int? _selectedTrackPointIndex;
  int _trackPointJumpToken = 0;
  bool _trackPanelOpen = false;
  double _horizontalDrag = 0;

  AppState get state => widget.state;
  MapStore get maps => widget.maps;
  String get id => widget.id;

  @override
  void initState() {
    super.initState();
    unawaited(state.refreshLoraPeriod());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> rename(DeviceRecord record) async {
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
    controller.dispose();
    if (value != null) await state.rename(id, value);
  }

  void _openTrackPanel() => setState(() => _trackPanelOpen = true);

  void _closeTrackPanel() => setState(() => _trackPanelOpen = false);

  void _selectTrack(DeviceTrack track) {
    setState(() {
      _selectedTrack = track;
      _selectedTrackPointIndex = null;
      _trackPanelOpen = false;
    });
    _scrollToMap();
  }

  void _selectTrackPoint(DeviceTrack track, int pointIndex) {
    if (pointIndex < 0 || pointIndex >= track.points.length) return;
    setState(() {
      _selectedTrack = track;
      _selectedTrackPointIndex = pointIndex;
      _trackPointJumpToken++;
      _trackPanelOpen = false;
    });
    _scrollToMap();
  }

  void _scrollToMap() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final mapContext = _mapKey.currentContext;
      if (mounted && mapContext != null) {
        Scrollable.ensureVisible(
          mapContext,
          alignment: 0.45,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  String _selectedTrackSummaryText() {
    final track = _selectedTrack!;
    final summary =
        '${track.points.length} 点 · ${formatMeters(track.distanceMeters)}';
    final pointIndex = _selectedTrackPointIndex;
    if (pointIndex == null || pointIndex >= track.points.length) {
      return summary;
    }
    final pointTime = track.points[pointIndex].receivedAt;
    final time =
        '${pointTime.hour.toString().padLeft(2, '0')}:'
        '${pointTime.minute.toString().padLeft(2, '0')}:'
        '${pointTime.second.toString().padLeft(2, '0')}';
    return '$summary\n已定位到点位 ${pointIndex + 1} · $time';
  }

  void _trackDeleted(DeviceTrack track) {
    final selected = _selectedTrack;
    if (selected?.deviceId == track.deviceId &&
        selected?.startedAt == track.startedAt &&
        selected?.endedAt == track.endedAt) {
      setState(() {
        _selectedTrack = null;
        _selectedTrackPointIndex = null;
      });
    }
  }

  void _clearSelectedTrack() => setState(() {
    _selectedTrack = null;
    _selectedTrackPointIndex = null;
  });

  String _rate(double? value) =>
      value == null ? '—' : '${value.toStringAsFixed(1)}%';

  String _periodText(String deviceId) {
    final milliseconds = state.loraPeriodForDevice(deviceId);
    if (milliseconds == null) {
      return state.loraPeriodLoading ? '正在读取设备周期…' : '尚未读取设备 LoRa 周期';
    }
    if (milliseconds % 1000 == 0) return '${milliseconds ~/ 1000} 秒';
    return '${(milliseconds / 1000).toStringAsFixed(1)} 秒';
  }

  Widget _receptionBlock(DeviceRecord record) {
    if (state.isLocalGateway(record)) {
      return Container(
        key: const Key('device-reception-stats'),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFEAF0FC),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'LoRa 接收统计',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 4),
            Text(
              '本机网关的 BLE 周期状态上报不是 LoRa 接收记录，接收次数与成功率不适用。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      );
    }
    final stats = state.receptionStatsOf(record.id);
    final minuteExpected = stats.expectedPerMinute;
    final hourExpected = stats.expectedPerHour;
    return Container(
      key: const Key('device-reception-stats'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF0FC),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'LoRa 接收统计',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '按设备收到的记录统计 · 当前周期 ${_periodText(record.id)}',
            style: const TextStyle(fontSize: 11, color: Color(0xFF69788E)),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 20,
            runSpacing: 10,
            children: [
              _Metric('累计收到', '${stats.total} 条'),
              _Metric('近 1 分钟', '${stats.lastMinute} 条'),
              _Metric('近 1 小时', '${stats.lastHour} 条'),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '1 分钟成功率  ${_rate(stats.successPerMinute)}'
            '${minuteExpected == null ? '（周期满 1 分钟后按小时统计）' : '（${stats.lastMinute}/$minuteExpected）'}',
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 4),
          Text(
            '1 小时成功率  ${_rate(stats.successPerHour)}'
            '${hourExpected == null ? '（周期超过 1 小时，暂无理论值）' : '（${stats.lastHour}/$hourExpected）'}',
            style: const TextStyle(fontSize: 12),
          ),
          if (state.loraPeriodForDevice(record.id) == null && !state.ble.ready)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '连接本机并读取设备参数后可计算周期成功率。',
                style: TextStyle(fontSize: 11, color: Color(0xFF69788E)),
              ),
            ),
        ],
      ),
    );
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
                key: const Key('device-track-open'),
                tooltip: '查看历史轨迹',
                onPressed: _openTrackPanel,
                icon: const Icon(Icons.route_outlined),
              ),
            if (record != null)
              IconButton(
                tooltip: '修改名称',
                onPressed: () => rename(record),
                icon: const Icon(Icons.edit_outlined),
              ),
            if (record != null && state.isLocalGateway(record))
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
            : LayoutBuilder(
                builder: (context, constraints) {
                  final panelWidth = (constraints.maxWidth * 0.86)
                      .clamp(300.0, 420.0)
                      .toDouble();
                  return Stack(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onHorizontalDragStart: (_) => _horizontalDrag = 0,
                        onHorizontalDragUpdate: (details) {
                          _horizontalDrag += details.delta.dx;
                        },
                        onHorizontalDragEnd: (_) {
                          if (!_trackPanelOpen && _horizontalDrag > 80) {
                            _openTrackPanel();
                          }
                        },
                        child: ListView(
                          controller: _scrollController,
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
                                      if (state.isLocalGateway(record))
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
                                        state.isLocalGateway(record)
                                            ? '—'
                                            : '${record.rssi} dBm',
                                      ),
                                      _Metric(
                                        '信噪比',
                                        state.isLocalGateway(record)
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
                                  const SizedBox(height: 12),
                                  _receptionBlock(record),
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
                                  if (_selectedTrack != null) ...[
                                    const SizedBox(height: 12),
                                    Card(
                                      key: const Key('selected-track-summary'),
                                      color: const Color(0xFFEAF0FC),
                                      child: ListTile(
                                        leading: const Icon(Icons.route),
                                        title: Text(
                                          '已显示 ${_selectedTrack!.day.year}-'
                                          '${_selectedTrack!.day.month.toString().padLeft(2, '0')}-'
                                          '${_selectedTrack!.day.day.toString().padLeft(2, '0')} 轨迹',
                                        ),
                                        subtitle: Text(
                                          _selectedTrackSummaryText(),
                                        ),
                                        trailing: IconButton(
                                          tooltip: '清除地图轨迹',
                                          onPressed: _clearSelectedTrack,
                                          icon: const Icon(Icons.close),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            SizedBox(
                              key: _mapKey,
                              height: MediaQuery.sizeOf(context).height * 0.48,
                              child: DeviceMap(
                                state: state,
                                maps: maps,
                                deviceId: id,
                                track: _selectedTrack,
                                selectedTrackPointIndex:
                                    _selectedTrackPointIndex,
                                trackPointJumpToken: _trackPointJumpToken,
                                renderTiles: widget.renderTiles,
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                '位置取自设备上报；轨迹仅包含手机已收到的有效定位点。',
                                style: TextStyle(
                                  color: Color(0xFF69788E),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!_trackPanelOpen)
                        Positioned(
                          right: 0,
                          top: constraints.maxHeight * 0.38,
                          child: GestureDetector(
                            key: const Key('device-track-edge-tab'),
                            onTap: _openTrackPanel,
                            onHorizontalDragStart: (_) => _horizontalDrag = 0,
                            onHorizontalDragUpdate: (details) {
                              _horizontalDrag += details.delta.dx;
                            },
                            onHorizontalDragEnd: (_) {
                              if (_horizontalDrag > 12) _openTrackPanel();
                            },
                            child: Container(
                              width: 38,
                              height: 124,
                              decoration: const BoxDecoration(
                                color: Color(0xFFDDE7FC),
                                borderRadius: BorderRadius.horizontal(
                                  left: Radius.circular(12),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Color(0x22000000),
                                    blurRadius: 8,
                                    offset: Offset(-2, 2),
                                  ),
                                ],
                              ),
                              child: const Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.route_outlined, size: 18),
                                  SizedBox(height: 5),
                                  RotatedBox(
                                    quarterTurns: 1,
                                    child: Text(
                                      '轨迹',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      if (_trackPanelOpen)
                        Positioned.fill(
                          child: GestureDetector(
                            key: const Key('track-panel-barrier'),
                            onTap: _closeTrackPanel,
                            child: const ColoredBox(color: Color(0x55000000)),
                          ),
                        ),
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        top: 0,
                        bottom: 0,
                        right: _trackPanelOpen ? 0 : -panelWidth,
                        width: panelWidth,
                        child: GestureDetector(
                          onHorizontalDragStart: (_) => _horizontalDrag = 0,
                          onHorizontalDragUpdate: (details) {
                            _horizontalDrag += details.delta.dx;
                          },
                          onHorizontalDragEnd: (_) {
                            if (_horizontalDrag < -55) _closeTrackPanel();
                          },
                          child: DeviceTrackHistoryPanel(
                            state: state,
                            deviceId: record.id,
                            deviceName: state.nameOf(record),
                            onClose: _closeTrackPanel,
                            onSelectTrack: _selectTrack,
                            onSelectPoint: _selectTrackPoint,
                            onTrackDeleted: _trackDeleted,
                          ),
                        ),
                      ),
                    ],
                  );
                },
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
          MaterialPageRoute<void>(
            builder: (_) => DeletedDevicesPage(state: state),
          ),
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
                  : '${state.phonePositionSimulated ? '模拟手机位置' : '手机位置'}：'
                        '${state.phoneLatitude!.toStringAsFixed(6)}, '
                        '${state.phoneLongitude!.toStringAsFixed(6)}',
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
          '同行对讲 0.4.0',
          style: const TextStyle(fontSize: 12, color: Color(0xFF7B8798)),
        ),
      ),
    ],
  );
}
