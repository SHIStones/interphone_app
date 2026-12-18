import 'package:material_ui/material_ui.dart';

import '../domain/device_tracks.dart';
import '../domain/telemetry.dart';
import '../services/app_state.dart';

class DeviceTrackHistoryPanel extends StatefulWidget {
  const DeviceTrackHistoryPanel({
    super.key,
    required this.state,
    required this.deviceId,
    required this.deviceName,
    required this.onClose,
    required this.onSelectTrack,
    required this.onSelectPoint,
    required this.onTrackDeleted,
  });

  final AppState state;
  final String deviceId;
  final String deviceName;
  final VoidCallback onClose;
  final ValueChanged<DeviceTrack> onSelectTrack;
  final void Function(DeviceTrack track, int pointIndex) onSelectPoint;
  final ValueChanged<DeviceTrack> onTrackDeleted;

  @override
  State<DeviceTrackHistoryPanel> createState() =>
      _DeviceTrackHistoryPanelState();
}

class _DeviceTrackHistoryPanelState extends State<DeviceTrackHistoryPanel> {
  late DateTime from;
  late DateTime to;
  List<DeviceTrack> tracks = const [];
  String? error;
  bool searched = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    from = DateTime(now.year, now.month, now.day);
    to = now;
  }

  Future<void> _pickDateTime({required bool isStart}) async {
    final current = isStart ? from : to;
    final selectedDate = await showDatePicker(
      context: context,
      locale: const Locale('zh'),
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (selectedDate == null || !mounted) return;
    final selectedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (selectedTime == null || !mounted) return;
    final selected = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedTime.hour,
      selectedTime.minute,
    );
    setState(() {
      if (isStart) {
        from = selected;
      } else {
        to = selected;
      }
      error = null;
    });
  }

  void _search() {
    if (from.isAfter(to)) {
      setState(() => error = '开始时间不能晚于结束时间');
      return;
    }
    try {
      setState(() {
        tracks = widget.state.trackStore.searchTracks(
          widget.deviceId,
          from: from,
          to: to,
        );
        searched = true;
        error = null;
      });
    } catch (failure) {
      setState(() {
        tracks = const [];
        searched = true;
        error = '搜索失败：$failure';
      });
    }
  }

  Future<void> _delete(DeviceTrack track) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这段轨迹？'),
        content: Text(
          '${_date(track.day)} · ${track.points.length} 个轨迹点\n'
          '删除后地图轨迹不可恢复，设备接收总数不会改变。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除轨迹'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    widget.state.trackStore.deleteTrack(track);
    widget.state.notifyListeners();
    widget.onTrackDeleted(track);
    _search();
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('轨迹已删除')));
    }
  }

  String _date(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String _time(DateTime date) =>
      '${date.hour.toString().padLeft(2, '0')}:'
      '${date.minute.toString().padLeft(2, '0')}:'
      '${date.second.toString().padLeft(2, '0')}';

  String _pointTimestamp(DateTime date) => '${_date(date)} ${_time(date)}';

  String _range(DeviceTrack track) => track.startedAt.day == track.endedAt.day
      ? '${_time(track.startedAt)} – ${_time(track.endedAt)}'
      : '${_date(track.startedAt)} ${_time(track.startedAt)} – '
            '${_date(track.endedAt)} ${_time(track.endedAt)}';

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xFFF8F9FD),
    elevation: 20,
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.route_outlined, color: Color(0xFF496591)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '设备轨迹',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        widget.deviceName,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF69788E),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('track-panel-close'),
                  tooltip: '关闭轨迹面板',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  key: const Key('track-start-time'),
                  onPressed: () => _pickDateTime(isStart: true),
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text('开始  ${_date(from)} ${_time(from)}'),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  key: const Key('track-end-time'),
                  onPressed: () => _pickDateTime(isStart: false),
                  icon: const Icon(Icons.schedule_outlined),
                  label: Text('结束  ${_date(to)} ${_time(to)}'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('track-search'),
                  onPressed: _search,
                  icon: const Icon(Icons.search),
                  label: const Text('一键搜索轨迹'),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: Color(0xFFBA3445),
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Text(
              searched ? '轨迹记录 · ${tracks.length} 段' : '选择日期和时间后搜索',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF496591),
              ),
            ),
          ),
          Expanded(
            child: tracks.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        searched ? '所选时间内没有有效轨迹点' : '位置点按手机收取时间保存。',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF69788E),
                          fontSize: 13,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    key: const Key('track-results'),
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 18),
                    itemCount: tracks.length,
                    separatorBuilder: (_, index) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final track = tracks[index];
                      return Card(
                        margin: EdgeInsets.zero,
                        color: const Color(0xFFEAF0FC),
                        child: Column(
                          children: [
                            ListTile(
                              key: Key(
                                'track-row-${track.day.toIso8601String()}',
                              ),
                              onTap: () => widget.onSelectTrack(track),
                              leading: const CircleAvatar(
                                backgroundColor: Color(0xFFDDE7FC),
                                foregroundColor: Color(0xFF496591),
                                child: Icon(Icons.route),
                              ),
                              title: Text(_date(track.day)),
                              subtitle: Text(
                                '${_range(track)}\n'
                                '${track.points.length} 点 · ${formatMeters(track.distanceMeters)}',
                                maxLines: 2,
                              ),
                              isThreeLine: true,
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    key: Key('track-show-all-${index + 1}'),
                                    tooltip: '在地图显示整段轨迹',
                                    onPressed: () =>
                                        widget.onSelectTrack(track),
                                    icon: const Icon(Icons.map_outlined),
                                  ),
                                  IconButton(
                                    key: Key(
                                      'track-delete-${track.day.toIso8601String()}',
                                    ),
                                    tooltip: '删除这段轨迹',
                                    onPressed: () => _delete(track),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ),
                            ),
                            ExpansionTile(
                              key: Key(
                                'track-points-${track.day.toIso8601String()}',
                              ),
                              initiallyExpanded: index == 0,
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              childrenPadding: const EdgeInsets.only(bottom: 8),
                              title: Text('点位明细（${track.points.length}）'),
                              children: [
                                for (
                                  var pointIndex = 0;
                                  pointIndex < track.points.length;
                                  pointIndex++
                                )
                                  ListTile(
                                    key: Key(
                                      'track-point-row-${index + 1}-${pointIndex + 1}',
                                    ),
                                    dense: true,
                                    contentPadding: const EdgeInsets.only(
                                      left: 24,
                                      right: 16,
                                    ),
                                    leading: CircleAvatar(
                                      radius: 14,
                                      backgroundColor: const Color(0xFFDDE7FC),
                                      foregroundColor: const Color(0xFF315D96),
                                      child: Text(
                                        '${pointIndex + 1}',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    title: Text('点位 ${pointIndex + 1}'),
                                    subtitle: Text(
                                      _pointTimestamp(
                                        track.points[pointIndex].receivedAt,
                                      ),
                                    ),
                                    trailing: const Icon(
                                      Icons.my_location_outlined,
                                      size: 18,
                                    ),
                                    onTap: () =>
                                        widget.onSelectPoint(track, pointIndex),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}
