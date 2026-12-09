import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import '../services/app_state.dart';
import '../services/map_store.dart';
import 'download_preview_page.dart';
import 'source_editor_page.dart';

class OfflinePage extends StatelessWidget {
  const OfflinePage({super.key, required this.maps, required this.state});
  final MapStore maps;
  final AppState state;
  // The plugin clears its entire cache, so serialize picker/import/cleanup
  // across page instances, including while the coordinate dialog is open.
  static bool _pickerImportActive = false;
  Future<void> import(BuildContext context) async {
    if (_pickerImportActive || maps.importing) return;
    _pickerImportActive = true;
    try {
      final selection = await FilePicker.pickFiles(type: FileType.any);
      final picked = selection.firstOrNull;
      if (picked == null) return;
      final extension = picked.name.split('.').last.toLowerCase();
      if (!['zip', 'mbtiles'].contains(extension)) {
        throw const FormatException('请选择 .zip 或 .mbtiles 地图包');
      }
      final path = picked.path;
      if (path == null) throw const FormatException('无法读取所选地图文件');
      if (extension == 'mbtiles') {
        if (!context.mounted) return;
        final gcj02 = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('离线地图坐标体系'),
            content: const Text('标准 MBTiles 使用 WGS84；如果地图来自高德，请选择 GCJ-02。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('WGS84'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('GCJ-02'),
              ),
            ],
          ),
        );
        if (gcj02 != null) await maps.importMbtiles(path, gcj02: gcj02);
      } else {
        await maps.importZip(path);
      }
    } catch (failure) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法打开地图包：$failure')));
      }
    } finally {
      try {
        // Desktop pickers return the user's original file. Only ask the mobile
        // plugin to remove its own temporary copies; never delete picked paths.
        if (Platform.isAndroid || Platform.isIOS) {
          await FilePicker.clearTemporaryFiles();
        }
      } catch (failure) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('临时地图文件清理失败：$failure')));
        }
      } finally {
        _pickerImportActive = false;
      }
    }
  }

  Future<void> remove(BuildContext context, OfflinePack pack) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除地图包'),
        content: Text('删除“${pack.name}”及其下载瓦片？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      try {
        await maps.remove(pack);
      } catch (failure) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$failure')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: maps,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text('离线地图'),
        actions: [
          IconButton(
            tooltip: '添加图源',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => SourceEditor(maps: maps)),
            ),
            icon: const Icon(Icons.add_link),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
            '把需要的地图，提前带在手机里。',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          const Text(
            '支持导入电脑下载器的 ZIP 地图包。手机内下载需使用允许离线下载的图源。',
            style: TextStyle(
              fontSize: 13,
              height: 1.6,
              color: Color(0xFF69788E),
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: maps.importing ? null : () => import(context),
                icon: const Icon(Icons.folder_open),
                label: const Text('导入地图包'),
              ),
              OutlinedButton.icon(
                onPressed: maps.active != null
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              DownloadPreviewPage(maps: maps, state: state),
                        ),
                      ),
                icon: const Icon(Icons.download),
                label: const Text('下载区域'),
              ),
            ],
          ),
          if (maps.importing)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Column(
                children: [
                  LinearProgressIndicator(),
                  SizedBox(height: 8),
                  Text('正在导入并校验地图图片…'),
                ],
              ),
            ),
          if (maps.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                maps.error!,
                style: const TextStyle(color: Color(0xFFBA3445)),
              ),
            ),
          const SizedBox(height: 20),
          if (maps.packs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Text(
                '暂无离线地图包',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF69788E)),
              ),
            ),
          for (final pack in maps.packs)
            Card(
              margin: const EdgeInsets.only(bottom: 14),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            pack.name,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '删除地图包',
                          onPressed: maps.active == pack
                              ? null
                              : () => remove(context, pack),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                    Text(
                      '${pack.source.name} · ${pack.source.gcj02 ? 'GCJ-02' : 'WGS84'}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF69788E),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('${pack.minZoom}～${pack.maxZoom} 级 · ${pack.state}'),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: pack.total == 0
                          ? 0
                          : (pack.done / pack.total).clamp(0, 1),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '可用 ${pack.done} / ${pack.total} 张 · 失败 ${pack.failed}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      children: [
                        TextButton(
                          onPressed: () {
                            maps.selectPack(pack);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已切换至此离线地图包')),
                            );
                          },
                          child: Text(
                            maps.selectedPack == pack ? '当前使用' : '使用此地图',
                          ),
                        ),
                        if (!pack.imported)
                          TextButton(
                            onPressed: maps.active == pack
                                ? maps.pause
                                : maps.active == null
                                ? () => unawaited(maps.download(pack))
                                : null,
                            child: Text(
                              maps.active == pack ? '暂停下载' : '继续 / 补全',
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          const Text(
            '下载在 App 前台进行，切到后台后暂停；再次打开可继续。地图只能显示已下载范围和级别。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: Color(0xFF69788E),
            ),
          ),
        ],
      ),
    ),
  );
}
