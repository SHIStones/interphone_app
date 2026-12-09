import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/map_models.dart';
import '../domain/sample_report.dart';
import '../services/app_state.dart';

/// Bottom sheet behind the hidden entry (long-press the version line).
///
/// Everything here needs an explicit tap: the app never invents device data on
/// its own. Simulated ids start with `FEED`, so one tap removes them again.
Future<void> showSimulateSheet(BuildContext context, AppState state) {
  final latitude = state.phoneLatitude ?? beijingCenter.latitude;
  final longitude = state.phoneLongitude ?? beijingCenter.longitude;
  final origin = state.phoneLatitude == null ? '北京天安门' : '手机位置';
  void inject(String frame, String message) {
    state.receive(utf8.encode(frame));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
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
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              '按固件的 CRLF 分帧 JSON 注入一次上报，中心取$origin。只影响本机显示，不会发送任何字节。',
              style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: const Text('模拟 4 台设备上报'),
            subtitle: const Text('1 台本机网关 + 3 台成员，含低电量'),
            onTap: () {
              Navigator.pop(sheet);
              inject(
                simulatedReportFrame(latitude: latitude, longitude: longitude),
                '已注入 4 台模拟设备',
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.sos),
            title: const Text('模拟 SOS 上报'),
            subtitle: const Text('追加一台求救设备，电量 6%'),
            onTap: () {
              Navigator.pop(sheet);
              inject(
                simulatedReportFrame(
                  latitude: latitude,
                  longitude: longitude,
                  sos: true,
                ),
                '已注入含 SOS 的上报',
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.moving),
            title: const Text('模拟位置更新'),
            subtitle: const Text('只更新两台成员的位置，观察标记移动'),
            onTap: () {
              Navigator.pop(sheet);
              inject(
                simulatedUpdateFrame(
                  latitude: latitude,
                  longitude: longitude,
                ),
                '已注入位置更新',
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('清除模拟设备'),
            subtitle: const Text('删除编号以 FEED 开头的记录'),
            onTap: () async {
              Navigator.pop(sheet);
              await state.forget(
                (record) => record.id.startsWith(simulatedIdPrefix),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已清除模拟设备')),
                );
              }
            },
          ),
          const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}