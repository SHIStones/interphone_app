import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/map_models.dart';
import '../services/app_state.dart';
import '../services/map_store.dart';
import 'source_editor_page.dart';

/// Picks the tiles to keep offline on a live map.
///
/// The map itself is the page: drag to look around, tap anywhere to drop the
/// download centre. All numeric settings live in a panel that slides in from
/// the right, so the map keeps the whole screen until it is needed.
class DownloadPreviewPage extends StatefulWidget {
  const DownloadPreviewPage({
    super.key,
    required this.maps,
    required this.state,
    this.renderTiles = true,
  });
  final MapStore maps;
  final AppState state;
  final bool renderTiles;
  @override
  State<DownloadPreviewPage> createState() => _DownloadPreviewPageState();
}

class _DownloadPreviewPageState extends State<DownloadPreviewPage> {
  final controller = MapController();
  late final NetworkTileProvider network = NetworkTileProvider();
  final name = TextEditingController(text: '离线区域');
  final latitude = TextEditingController();
  final longitude = TextEditingController();
  final width = TextEditingController(text: '5');
  final height = TextEditingController(text: '5');
  final minimum = TextEditingController(text: '12');
  final maximum = TextEditingController(text: '16');

  /// Only the two online basemaps are offered for preview; downloads use the
  /// source chosen in the settings panel, which may be a custom tile server.
  late final List<MapSource> previewSources = [
    for (final id in const ['amap', 'esri'])
      defaultSources.firstWhere((source) => source.id == id),
  ];
  int _preview = 0;
  bool _ready = false;
  bool _userMoved = false;
  bool _settingsOpen = false;
  int? _tiles;
  String? _estimateFor;
  LatLng? _picked;

  MapSource get _previewSource => previewSources[_preview];

  LatLng get _fallbackCenter => defaultDownloadCenter(
    latitude: widget.state.phoneLatitude,
    longitude: widget.state.phoneLongitude,
  );

  LatLng get _center => _picked ?? _fallbackCenter;

  String get _origin => _picked != null
      ? '地图选点'
      : widget.state.phoneLatitude == null
      ? '北京天安门（未定位）'
      : '手机定位';

  @override
  void initState() {
    super.initState();
    _syncFields(force: true);
    widget.state.addListener(_onStateChanged);
    widget.maps.addListener(_onMapsChanged);
    if (widget.state.phoneLatitude == null) {
      unawaited(widget.state.locate());
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    widget.maps.removeListener(_onMapsChanged);
    controller.dispose();
    network.dispose();
    for (final field in [
      name,
      latitude,
      longitude,
      width,
      height,
      minimum,
      maximum,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _onMapsChanged() {
    if (mounted) setState(() {});
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() {});
    if (_picked != null) return;
    _syncFields();
    if (_ready && !_userMoved) {
      final target = sourcePosition(_fallbackCenter, _previewSource.gcj02);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _ready && _picked == null && !_userMoved) {
          controller.move(target, controller.camera.zoom);
        }
      });
    }
  }

  void _syncFields({bool force = false}) {
    final center = _center;
    final lat = center.latitude.toStringAsFixed(6);
    final lon = center.longitude.toStringAsFixed(6);
    if (force || latitude.text.trim() != lat) latitude.text = lat;
    if (force || longitude.text.trim() != lon) longitude.text = lon;
  }

  void _pick(LatLng point) {
    setState(() {
      _picked = wgs84FromSourcePosition(point, _previewSource.gcj02);
      _tiles = null;
      _estimateFor = null;
    });
    _syncFields(force: true);
  }

  void _applyTypedCenter() {
    final parsedLatitude = double.tryParse(latitude.text.trim());
    final parsedLongitude = double.tryParse(longitude.text.trim());
    if (parsedLatitude == null || parsedLongitude == null) return;
    if (parsedLatitude.abs() > 80 || parsedLongitude.abs() > 180) return;
    setState(() {
      _picked = LatLng(parsedLatitude, parsedLongitude);
      _tiles = null;
      _estimateFor = null;
    });
  }

  void _selectPreview(int index) {
    if (index == _preview) return;
    final target = sourcePosition(_center, previewSources[index].gcj02);
    final zoom = (_ready ? controller.camera.zoom : 13.0).clamp(3.0, 18.0);
    setState(() => _preview = index);
    if (!_ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _ready) controller.move(target, zoom);
    });
  }

  Future<void> _locatePhone() async {
    await widget.state.locate();
    if (!mounted) return;
    final latitude = widget.state.phoneLatitude;
    final longitude = widget.state.phoneLongitude;
    if (latitude == null || longitude == null) return;
    if (_picked == null) _syncFields(force: true);
    if (_ready) {
      controller.move(
        sourcePosition(LatLng(latitude, longitude), _previewSource.gcj02),
        15,
      );
    }
  }

  void _recenter() {
    if (!_ready) return;
    controller.move(
      sourcePosition(_center, _previewSource.gcj02),
      _picked == null ? 14 : controller.camera.zoom,
    );
  }

  String _inputSignature() =>
      '${_center.latitude.toStringAsFixed(6)}|'
      '${_center.longitude.toStringAsFixed(6)}|'
      '${width.text.trim()}|${height.text.trim()}|'
      '${minimum.text.trim()}|${maximum.text.trim()}|'
      '${widget.maps.source.id}';

  void _calculate({bool start = false}) {
    try {
      final wgs84Center = _center;
      final widthKm = double.parse(width.text.trim());
      final heightKm = double.parse(height.text.trim());
      final minZoom = int.parse(minimum.text.trim());
      final maxZoom = int.parse(maximum.text.trim());
      if (!widthKm.isFinite ||
          !heightKm.isFinite ||
          wgs84Center.latitude.abs() > 80 ||
          wgs84Center.longitude.abs() > 180 ||
          maxZoom > widget.maps.source.maxZoom) {
        throw const FormatException('范围或级别无效');
      }
      // The map is WGS84/GPS; the pack stores the coordinates of its own
      // source datum because that is what the tiles use.
      final sourceCenter = sourcePosition(
        wgs84Center,
        widget.maps.source.gcj02,
      );
      final tiles = regionTiles(
        sourceCenter,
        widthKm,
        heightKm,
        minZoom,
        maxZoom,
      );
      setState(() {
        _tiles = tiles.length;
        _estimateFor = _inputSignature();
      });
      if (!start) return;
      final pack = widget.maps.createDownload(
        name: name.text.trim().isEmpty ? '离线区域' : name.text.trim(),
        center: sourceCenter,
        width: widthKm,
        height: heightKm,
        minimum: minZoom,
        maximum: maxZoom,
      );
      unawaited(widget.maps.download(pack));
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(
        const SnackBar(content: Text('已开始下载，可在离线地图列表查看进度')),
      );
    } catch (failure) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$failure')));
    }
  }

  List<LatLng>? _regionPolygon() {
    final rect = regionRect(
      _center,
      double.tryParse(width.text.trim()) ?? double.nan,
      double.tryParse(height.text.trim()) ?? double.nan,
    );
    if (rect == null) return null;
    final gcj02 = _previewSource.gcj02;
    final northWest = sourcePosition(rect.northWest, gcj02);
    final southEast = sourcePosition(rect.southEast, gcj02);
    return [
      LatLng(northWest.latitude, northWest.longitude),
      LatLng(northWest.latitude, southEast.longitude),
      LatLng(southEast.latitude, southEast.longitude),
      LatLng(southEast.latitude, northWest.longitude),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final phoneLatitude = widget.state.phoneLatitude;
    final phoneLongitude = widget.state.phoneLongitude;
    final phone = phoneLatitude == null || phoneLongitude == null
        ? null
        : sourcePosition(
            LatLng(phoneLatitude, phoneLongitude),
            _previewSource.gcj02,
          );
    final polygon = _regionPolygon();
    final marker = sourcePosition(_center, _previewSource.gcj02);
    return Scaffold(
      appBar: AppBar(
        title: const Text('下载地图区域'),
        actions: [
          IconButton(
            key: const Key('download-settings-action'),
            tooltip: '下载设置',
            icon: const Icon(Icons.tune),
            onPressed: () => setState(() => _settingsOpen = true),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final panelWidth = math.min(constraints.maxWidth * 0.88, 400.0);
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: FlutterMap(
                  key: const Key('download-preview-map'),
                  mapController: controller,
                  options: MapOptions(
                    initialCenter: sourcePosition(
                      _center,
                      _previewSource.gcj02,
                    ),
                    initialZoom: widget.state.phoneLatitude == null ? 13 : 14,
                    minZoom: 3,
                    maxZoom: 20,
                    backgroundColor: const Color(0xFFE6ECF3),
                    onMapReady: () {
                      if (mounted) setState(() => _ready = true);
                    },
                    onTap: (_, point) => _pick(point),
                    onPositionChanged: (_, hasGesture) {
                      if (hasGesture) _userMoved = true;
                    },
                  ),
                  children: [
                    if (widget.renderTiles)
                      TileLayer(
                        key: ValueKey('preview-${_previewSource.id}'),
                        urlTemplate: _previewSource.url,
                        tileProvider: network,
                        userAgentPackageName: 'com.shistones.interphone_app',
                        maxNativeZoom: _previewSource.maxZoom,
                        errorImage: MemoryImage(
                          TileProvider.transparentImage,
                        ),
                      ),
                    if (polygon != null)
                      PolygonLayer(
                        polygons: [
                          Polygon(
                            points: polygon,
                            color: const Color(0x262F67B2),
                            borderColor: const Color(0xCC2F67B2),
                            borderStrokeWidth: 2,
                          ),
                        ],
                      ),
                    if (phone != null)
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: phone,
                            radius: 7,
                            color: const Color(0xFF2563EB),
                            borderColor: Colors.white,
                            borderStrokeWidth: 2,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          key: const Key('download-point-marker'),
                          point: marker,
                          width: 26,
                          height: 26,
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFBA3445),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 3,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    blurRadius: 6,
                                    color: Color(0x55000000),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                top: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sourceSwitcher(),
                    const SizedBox(height: 8),
                    _centerChip(),
                  ],
                ),
              ),
              if (widget.state.locating || widget.state.locationError != null)
                Positioned(
                  left: 12,
                  right: 68,
                  top: 108,
                  child: Card(
                    color: const Color(0xF2FFFFFF),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        widget.state.locating
                            ? '正在获取手机位置，先使用北京天安门…'
                            : '手机定位失败，使用北京天安门。${widget.state.locationError}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 12,
                bottom: 60,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _mapButton(
                      tooltip: '放大地图',
                      icon: Icons.add,
                      onPressed: () => controller.move(
                        controller.camera.center,
                        (controller.camera.zoom + 1).clamp(3, 20),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _mapButton(
                      tooltip: '缩小地图',
                      icon: Icons.remove,
                      onPressed: () => controller.move(
                        controller.camera.center,
                        (controller.camera.zoom - 1).clamp(3, 20),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _mapButton(
                      tooltip: '我的位置',
                      icon: Icons.my_location,
                      onPressed: widget.state.locating ? null : _locatePhone,
                    ),
                    const SizedBox(height: 8),
                    _mapButton(
                      tooltip: '回到下载中心',
                      icon: Icons.center_focus_strong,
                      onPressed: _recenter,
                    ),
                  ],
                ),
              ),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                right: _settingsOpen ? -80 : 0,
                top: constraints.maxHeight * 0.34,
                child: _settingsTab(),
              ),
              if (_settingsOpen)
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () => setState(() => _settingsOpen = false),
                    child: Container(color: Colors.black26),
                  ),
                ),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                top: 0,
                bottom: 0,
                right: _settingsOpen ? 0 : -panelWidth,
                width: panelWidth,
                child: _settingsPanel(context),
              ),
              if (!_settingsOpen)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      color: const Color(0xEFFFFFFF),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        '拖动查看地图，轻点设置下载中心 · ${_previewSource.attribution}',
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _sourceSwitcher() => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: const Color(0xF2FFFFFF),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < previewSources.length; index++)
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: ChoiceChip(
              key: Key('preview-source-${previewSources[index].id}'),
              label: Text(previewSources[index].name),
              selected: _preview == index,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              labelStyle: TextStyle(
                fontSize: 12,
                fontWeight: _preview == index
                    ? FontWeight.w600
                    : FontWeight.w400,
              ),
              onSelected: (_) => _selectPreview(index),
            ),
          ),
      ],
    ),
  );

  Widget _centerChip() => Container(
    key: const Key('download-center-chip'),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: const Color(0xF2FFFFFF),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      '中心 ${_center.latitude.toStringAsFixed(5)}, '
      '${_center.longitude.toStringAsFixed(5)} · $_origin',
      style: const TextStyle(fontSize: 11),
    ),
  );

  Widget _mapButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) => Material(
    color: const Color(0xF2FFFFFF),
    shape: const CircleBorder(),
    elevation: 2,
    child: IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
    ),
  );

  Widget _settingsTab() => Material(
    color: const Color(0xFF2F67B2),
    borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
    elevation: 4,
    child: InkWell(
      key: const Key('download-settings-toggle'),
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(12)),
      onTap: () => setState(() => _settingsOpen = true),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.tune, color: Colors.white, size: 18),
            const SizedBox(height: 6),
            RotatedBox(
              quarterTurns: 1,
              child: const Text(
                '下载设置',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _settingsPanel(BuildContext context) {
    final source = widget.maps.source;
    final estimate = _tiles != null && _estimateFor == _inputSignature()
        ? _tiles
        : null;
    return Material(
      key: const Key('download-settings-panel'),
      color: const Color(0xFFF8F9FD),
      elevation: 16,
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 14),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '下载配置',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭下载配置',
                  onPressed: () => setState(() => _settingsOpen = false),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const Text(
              '预览为在线地图；下载按下面所选图源与区域进行。',
              style: TextStyle(fontSize: 11, color: Color(0xFF69788E)),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('download-source-${source.id}'),
              initialValue: widget.maps.sources.any(
                (item) => item.id == source.id,
              )
                ? source.id
                : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '图源'),
              items: [
                for (final item in widget.maps.sources)
                  DropdownMenuItem(value: item.id, child: Text(item.name)),
              ],
              onChanged: (id) {
                if (id == null) return;
                widget.maps.selectSource(
                  widget.maps.sources.firstWhere((item) => item.id == id),
                );
                setState(() {
                  _tiles = null;
                  _estimateFor = null;
                });
              },
            ),
            const SizedBox(height: 6),
            if (!source.downloadable)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => SourceEditor(maps: widget.maps),
                      ),
                    );
                    if (mounted) {
                      setState(() {
                        _tiles = null;
                        _estimateFor = null;
                      });
                    }
                  },
                  icon: const Icon(Icons.add_link, size: 18),
                  label: const Text('添加允许离线下载的图源'),
                ),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: '地图包名称'),
            ),
            const SizedBox(height: 14),
            const Text(
              '中心坐标（WGS84 / GPS）',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const Text(
              '轻点地图选点，或直接修改数值；下载时自动转换为所选图源坐标。',
              style: TextStyle(fontSize: 11, color: Color(0xFF69788E)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('download-center-latitude'),
                    controller: latitude,
                    onChanged: (_) => _applyTypedCenter(),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(labelText: '纬度'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    key: const Key('download-center-longitude'),
                    controller: longitude,
                    onChanged: (_) => _applyTypedCenter(),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: const InputDecoration(labelText: '经度'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: width,
                    onChanged: (_) => setState(() {
                      _tiles = null;
                      _estimateFor = null;
                    }),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '东西宽度（km）',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: height,
                    onChanged: (_) => setState(() {
                      _tiles = null;
                      _estimateFor = null;
                    }),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '南北高度（km）',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: minimum,
                    onChanged: (_) => setState(() {
                      _tiles = null;
                      _estimateFor = null;
                    }),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '开始级别'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: maximum,
                    onChanged: (_) => setState(() {
                      _tiles = null;
                      _estimateFor = null;
                    }),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '结束级别'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              '范围最大 200 × 200 km，最多 25000 张瓦片；实际大小依地图内容而变。',
              style: TextStyle(
                fontSize: 11,
                height: 1.6,
                color: Color(0xFF69788E),
              ),
            ),
            const SizedBox(height: 10),
            if (estimate != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '$estimate 张 · 约 ${(estimate * 40 / 1024).toStringAsFixed(1)} MB（按每张 40 KB）',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            if (!source.downloadable)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  '该图源未开放批量下载，请先添加允许下载的图源。',
                  style: TextStyle(fontSize: 11, color: Color(0xFF69788E)),
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  '下载会逐张请求瓦片，请只取自用的小范围，遵守图源服务条款。',
                  style: TextStyle(fontSize: 11, color: Color(0xFF69788E)),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _calculate,
                    child: const Text('估算容量'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: source.downloadable
                        ? () => _calculate(start: true)
                        : null,
                    child: const Text('开始下载'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}