import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/sample_report.dart';
import '../services/app_state.dart';

class _SimulationIntervalField extends StatefulWidget {
  const _SimulationIntervalField({
    required this.enabled,
    required this.onChanged,
    required this.helperText,
    this.errorText,
  });

  final bool enabled;
  final ValueChanged<String> onChanged;
  final String helperText;
  final String? errorText;

  @override
  State<_SimulationIntervalField> createState() =>
      _SimulationIntervalFieldState();
}

class _SimulationIntervalFieldState extends State<_SimulationIntervalField> {
  late final TextEditingController controller;

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(text: '5');
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    key: const Key('simulate-position-interval'),
    controller: controller,
    enabled: widget.enabled,
    keyboardType: TextInputType.number,
    onChanged: widget.onChanged,
    decoration: InputDecoration(
      labelText: '模拟更新间隔（秒）',
      helperText: widget.helperText,
      errorText: widget.errorText,
    ),
  );
}

/// Debug-only controls; every simulated report requires an explicit tap.
Future<void> showSimulateSheet(BuildContext context, AppState state) {
  Timer? positionTimer;
  var running = false;
  var simulatePhonePosition = false;
  var phonePositionWasChanged = false;
  var sampleIndex = 0;
  StateSetter? updateSheetState;
  var intervalText = '5';
  String? intervalError;
  final originalPhoneLatitude = state.phoneLatitude;
  final originalPhoneLongitude = state.phoneLongitude;
  final originalPhonePositionAt = state.phonePositionAt;

  void restorePhonePosition() {
    if (!phonePositionWasChanged) return;
    state.phoneLatitude = originalPhoneLatitude;
    state.phoneLongitude = originalPhoneLongitude;
    state.phonePositionAt = originalPhonePositionAt;
    state.phonePositionSimulated = false;
    phonePositionWasChanged = false;
    state.notifyListeners();
  }

  void emitPositionUpdate() {
    state.receive(
      utf8.encode(simulatedTatanPositionUpdateFrame(step: sampleIndex)),
    );
    if (simulatePhonePosition) {
      final position = simulatedTatanRoutePosition(sampleIndex);
      state.phoneLatitude = position.latitude;
      state.phoneLongitude = position.longitude;
      state.phonePositionAt = DateTime.now();
      state.phonePositionSimulated = true;
      phonePositionWasChanged = true;
      state.notifyListeners();
    }
    sampleIndex++;
    updateSheetState?.call(() {});
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, updateSheet) {
        updateSheetState = updateSheet;
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text(
                    '模拟接收（自用调试）',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    '数据只写入本机显示，不发送蓝牙字节。模拟设备位置固定在石家庄塔谈南大街周边，不使用北京或手机实况坐标。',
                    style: TextStyle(fontSize: 12, color: Color(0xFF69788E)),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.groups_outlined),
                  title: const Text('模拟 4 台设备上报'),
                  subtitle: const Text('塔谈附近 1 台本机网关 + 3 台成员'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    state.receive(
                      utf8.encode(
                        simulatedReportFrame(
                          latitude: simulatedTatanLatitude,
                          longitude: simulatedTatanLongitude,
                        ),
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已在塔谈附近注入 4 台模拟设备')),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.sos),
                  title: const Text('模拟 SOS 上报'),
                  subtitle: const Text('塔谈附近追加一台求救设备，电量 6%'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    state.receive(
                      utf8.encode(
                        simulatedReportFrame(
                          latitude: simulatedTatanLatitude,
                          longitude: simulatedTatanLongitude,
                          sos: true,
                        ),
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已注入塔谈附近的 SOS 上报')),
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: _SimulationIntervalField(
                    enabled: !running,
                    onChanged: (value) => updateSheet(() {
                      intervalText = value;
                      intervalError = null;
                    }),
                    helperText: '每隔指定秒数新增一次位置记录，范围 1–3600 秒',
                    errorText: intervalError,
                  ),
                ),
                SwitchListTile(
                  key: const Key('simulate-phone-position'),
                  title: const Text('同时模拟手机位置'),
                  subtitle: const Text('手机定位标记同步沿塔谈路线移动；停止后恢复原手机位置'),
                  value: simulatePhonePosition,
                  onChanged: running
                      ? null
                      : (value) => updateSheet(() {
                          simulatePhonePosition = value;
                        }),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: FilledButton.icon(
                    key: const Key('simulate-position-toggle'),
                    onPressed: () {
                      if (running) {
                        positionTimer?.cancel();
                        positionTimer = null;
                        restorePhonePosition();
                        updateSheet(() {
                          running = false;
                          intervalError = null;
                        });
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已停止塔谈位置模拟')),
                        );
                        return;
                      }
                      final seconds = int.tryParse(intervalText.trim());
                      if (seconds == null || seconds < 1 || seconds > 3600) {
                        updateSheet(() {
                          intervalError = '请输入 1–3600 之间的整数秒';
                        });
                        return;
                      }
                      FocusScope.of(sheetContext).unfocus();
                      sampleIndex = 0;
                      emitPositionUpdate();
                      updateSheet(() {
                        running = true;
                        intervalError = null;
                      });
                      positionTimer = Timer.periodic(
                        Duration(seconds: seconds),
                        (_) => emitPositionUpdate(),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('已开始模拟塔谈约 3 公里路线，每 $seconds 秒更新一次'),
                        ),
                      );
                    },
                    icon: Icon(running ? Icons.stop : Icons.play_arrow),
                    label: Text(running ? '停止模拟位置更新' : '开始模拟位置更新'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    running
                        ? '正在运行：已更新 $sampleIndex 次 · 每 $intervalText 秒 · 3 台设备沿约 3 公里路线往返'
                        : '设备轨迹会逐次累积，停止后可在设备详情按时间搜索。',
                    key: const Key('simulate-position-status'),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF69788E),
                    ),
                  ),
                ),
                ListTile(
                  key: const Key('simulate-tatan-tracks'),
                  leading: const Icon(Icons.route_outlined),
                  title: const Text('注入塔谈附近历史轨迹'),
                  subtitle: Text(
                    '4 台设备 · 最近 1 小时 · '
                    '${(state.loraPeriodMilliseconds ?? 10000) / 1000} 秒采样',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    final period = state.loraPeriodMilliseconds ?? 10000;
                    final reports = simulatedTatanTrackRecords(
                      periodMilliseconds: period,
                    );
                    state.injectSimulatedReports(
                      reports,
                      periodMilliseconds: period,
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '已注入塔谈附近 4 台模拟设备，'
                          '每台 ${reports.length ~/ 4} 个轨迹点；可打开设备详情搜索轨迹。',
                        ),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('清除模拟设备'),
                  subtitle: const Text('删除编号以 FEED 开头的记录'),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    await state.forget(
                      (record) => record.id.startsWith(simulatedIdPrefix),
                    );
                    if (sheetContext.mounted) {
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(const SnackBar(content: Text('已清除模拟设备')));
                    }
                  },
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    ),
  ).whenComplete(() {
    positionTimer?.cancel();
    restorePhonePosition();
  });
}
