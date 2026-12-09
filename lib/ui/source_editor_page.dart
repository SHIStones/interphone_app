import 'package:material_ui/material_ui.dart';

import '../domain/map_models.dart';
import '../services/map_store.dart';

class SourceEditor extends StatefulWidget {
  const SourceEditor({super.key, required this.maps});
  final MapStore maps;
  @override
  State<SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends State<SourceEditor> {
  final name = TextEditingController();
  final url = TextEditingController();
  final attribution = TextEditingController();
  bool gcj02 = false;
  bool offline = false;
  @override
  void dispose() {
    name.dispose();
    url.dispose();
    attribution.dispose();
    super.dispose();
  }

  void save() {
    final template = url.text.trim();
    final uri = Uri.tryParse(
      template
          .replaceAll('{z}', '0')
          .replaceAll('{x}', '0')
          .replaceAll('{y}', '0'),
    );
    String? error;
    if (name.text.trim().isEmpty || attribution.text.trim().isEmpty) {
      error = '请填写图源名称和来源署名';
    }
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        !['{z}', '{x}', '{y}'].every(template.contains)) {
      error = '请输入包含 {z}、{x}、{y} 的 HTTPS 图片瓦片地址';
    }
    if (offline &&
        uri != null &&
        (uri.host == 'tile.openstreetmap.org' ||
            uri.host.endsWith('.tile.openstreetmap.org'))) {
      error = '公共 OSM 图源不支持区域下载';
    }
    if (error != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    widget.maps.addSource(
      MapSource(
        id: 'custom-${DateTime.now().microsecondsSinceEpoch}',
        name: name.text.trim(),
        url: template,
        attribution: attribution.text.trim(),
        gcj02: gcj02,
        downloadable: offline,
      ),
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('添加地图图源')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: '图源名称'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: url,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'XYZ 图片瓦片地址',
            hintText: 'https://地图服务/{z}/{x}/{y}.png',
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: attribution,
          decoration: const InputDecoration(labelText: '地图来源署名'),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('使用 GCJ-02 坐标'),
          subtitle: const Text('高德底图使用 GCJ-02，其他图源请核对提供方说明。'),
          value: gcj02,
          onChanged: (value) => setState(() => gcj02 = value),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('此图源允许离线下载'),
          subtitle: const Text('按服务提供方的授权与配额使用。'),
          value: offline,
          onChanged: (value) => setState(() => offline = value ?? false),
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: save, child: const Text('保存图源')),
      ],
    ),
  );
}