import 'package:material_ui/material_ui.dart';

import '../domain/telemetry.dart';
import '../services/app_state.dart';

/// Long-press action on a device row: delete it, recoverable from 删除记录.
Future<void> showDeleteDeviceSheet(
  BuildContext context,
  AppState state,
  DeviceRecord device,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheetContext) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Text(
            '删除 ${state.nameOf(device)}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Text(
            '删除后不再出现在设备列表和地图上，最后位置会一起保留。'
            '随时可以在“我的 → 删除记录”里恢复。',
            style: const TextStyle(fontSize: 12, color: Color(0xFF69788E)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: FilledButton.icon(
            key: const Key('delete-device-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFBA3445),
            ),
            onPressed: () {
              state.remove(device.id);
              Navigator.pop(sheetContext);
            },
            icon: const Icon(Icons.delete_outline),
            label: const Text('删除设备'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: TextButton(
            onPressed: () => Navigator.pop(sheetContext),
            child: const Text('取消'),
          ),
        ),
      ],
    ),
  ),
);

/// 我的 → 删除记录：restore or permanently drop deleted devices.
class DeletedDevicesPage extends StatelessWidget {
  const DeletedDevicesPage({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text('删除记录'),
        actions: [
          if (state.deleted.isNotEmpty)
            TextButton(
              onPressed: () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('清空删除记录'),
                    content: const Text('清空后这些设备无法再恢复，确定吗？'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        child: const Text('取消'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                );
                if (confirmed ?? false) await state.purgeDeleted();
              },
              child: const Text('清空'),
            ),
        ],
      ),
      body: state.deleted.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  '没有删除记录。\n长按设备列表里的一台设备即可删除，之后可以在这里恢复。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF69788E), height: 1.7),
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: state.deleted.length,
              separatorBuilder: (_, index) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final item = state.deleted[index];
                return ListTile(
                  key: Key('deleted-${item.record.id}'),
                  leading: const Icon(
                    Icons.delete_outline,
                    color: Color(0xFF9AA5B4),
                  ),
                  title: Text(item.name),
                  subtitle: Text(
                    '${item.record.id} · 删除于 '
                    '${item.deletedAt.toLocal().toString().split('.').first}'
                    '${item.record.hasPosition ? '' : ' · 无定位'}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: TextButton(
                    key: Key('restore-${item.record.id}'),
                    onPressed: () => state.restore(item.record.id),
                    child: const Text('恢复'),
                  ),
                );
              },
            ),
    ),
  );
}