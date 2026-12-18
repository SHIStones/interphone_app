import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_mbtiles/flutter_map_mbtiles.dart';
import 'package:latlong2/latlong.dart';

import '../domain/map_models.dart';
import '../domain/device_tracks.dart';
import '../domain/telemetry.dart';
import '../services/app_state.dart';
import '../services/map_store.dart';
import 'offline_page.dart';

class LocalFirstProvider extends TileProvider {
  LocalFirstProvider(this.maps, {NetworkTileProvider? network})
    : network = network ?? NetworkTileProvider();
  final MapStore maps;
  final NetworkTileProvider network;
  @override
  bool get supportsCancelLoading => true;
  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) {
    final local = maps.tilePath(coordinates.z, coordinates.x, coordinates.y);
    if (local != null) return FileImage(File(local));
    if (maps.offlineOnly || maps.source.url.isEmpty) {
      return MemoryImage(TileProvider.transparentImage);
    }
    network.headers.addAll(headers);
    return network.getImageWithCancelLoadingSupport(
      coordinates,
      options,
      cancelLoading,
    );
  }

  @override
  Future<void> dispose() => network.dispose();
}

class ManagedTileLayer extends StatefulWidget {
  const ManagedTileLayer({super.key, required this.maps});
  final MapStore maps;
  @override
  State<ManagedTileLayer> createState() => _ManagedTileLayerState();
}

class _ManagedTileLayerState extends State<ManagedTileLayer> {
  late final TileProvider provider;
  @override
  void initState() {
    super.initState();
    final file = widget.maps.selectedPack?.mbtilesFile;
    provider = file == null
        ? LocalFirstProvider(widget.maps)
        : MbTilesTileProvider.fromPath(path: file, silenceTileNotFound: true);
  }

  @override
  Widget build(BuildContext context) => TileLayer(
    urlTemplate: widget.maps.source.url.isEmpty ? null : widget.maps.source.url,
    tileProvider: provider,
    userAgentPackageName: 'com.shistones.interphone_app',
    minNativeZoom: widget.maps.offlineOnly
        ? widget.maps.selectedPack?.minZoom ?? 0
        : 0,
    maxNativeZoom: widget.maps.source.maxZoom,
    errorImage: MemoryImage(TileProvider.transparentImage),
  );
}

class DeviceMap extends StatefulWidget {
  const DeviceMap({
    super.key,
    required this.state,
    required this.maps,
    this.deviceId,
    this.track,
    this.selectedTrackPointIndex,
    this.trackPointJumpToken = 0,
    this.renderTiles = true,
    this.onDeviceTap,
  });
  final AppState state;
  final MapStore maps;
  final String? deviceId;
  final DeviceTrack? track;
  final int? selectedTrackPointIndex;
  final int trackPointJumpToken;
  final bool renderTiles;
  final ValueChanged<String>? onDeviceTap;
  @override
  State<DeviceMap> createState() => _DeviceMapState();
}

class _DeviceMapState extends State<DeviceMap> {
  final controller = MapController();
  bool _ready = false;
  bool _hadPoints = false;
  bool _hadPhonePosition = false;
  String? _lastMapIdentity;
  String? _lastTrackIdentity;
  int? _lastSelectedTrackPointIndex;
  int? _lastTrackPointJumpToken;
  bool _showTrackPointNumbers = false;
  late final StreamSubscription<MapEvent> _mapEventSubscription;

  @override
  void initState() {
    super.initState();
    _mapEventSubscription = controller.mapEventStream.listen((_) {
      if (!mounted) return;
      final showNumbers = controller.camera.zoom >= 19.5;
      if (showNumbers != _showTrackPointNumbers) {
        setState(() => _showTrackPointNumbers = showNumbers);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.deviceId == null && phonePosition == null) {
        widget.state.locate();
      }
    });
  }

  double get packPreviewZoom {
    final pack = widget.maps.selectedPack;
    return pack == null
        ? 4
        : (pack.maxZoom - 4).clamp(pack.minZoom, pack.maxZoom).toDouble();
  }

  LatLng? get phonePosition =>
      widget.state.phoneLatitude == null || widget.state.phoneLongitude == null
      ? null
      : sourcePosition(
          LatLng(widget.state.phoneLatitude!, widget.state.phoneLongitude!),
          widget.maps.source.gcj02,
        );
  List<DeviceRecord> get records => widget.state.devices
      .where(
        (device) =>
            device.hasPosition &&
            (widget.deviceId == null || widget.deviceId == device.id),
      )
      .toList();
  List<LatLng> get trackPoints =>
      widget.track?.points
          .map(
            (point) => sourcePosition(
              LatLng(point.latitude, point.longitude),
              widget.maps.source.gcj02,
            ),
          )
          .toList(growable: false) ??
      const [];
  List<LatLng> get points => records
      .map(
        (device) => sourcePosition(
          LatLng(device.latitude, device.longitude),
          widget.maps.source.gcj02,
        ),
      )
      .toList();
  void fit() {
    if (!_ready) return;
    final visiblePoints = [
      ...(trackPoints.isEmpty ? points : trackPoints),
      if (widget.deviceId == null && phonePosition != null) phonePosition!,
    ];
    if (visiblePoints.length == 1) {
      controller.move(visiblePoints.first, 15);
    } else if (visiblePoints.isNotEmpty) {
      controller.fitCamera(
        CameraFit.coordinates(
          coordinates: visiblePoints,
          padding: const EdgeInsets.all(60),
          maxZoom: 16,
        ),
      );
    } else if (phonePosition != null) {
      controller.move(phonePosition!, 14);
    } else if (widget.maps.selectedPack != null) {
      controller.move(widget.maps.selectedPack!.center, packPreviewZoom);
    }
  }

  Future<void> locatePhone() async {
    if (_ready && phonePosition != null) {
      controller.move(phonePosition!, 15);
    }
    await widget.state.locate();
    if (!mounted || !_ready) return;
    if (phonePosition != null) controller.move(phonePosition!, 15);
  }

  @override
  void dispose() {
    unawaited(_mapEventSubscription.cancel());
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.state, widget.maps]),
    builder: (context, _) => buildMap(context),
  );

  Widget buildMap(BuildContext context) {
    final currentPoints = points;
    final currentTrackPoints = trackPoints;
    final phone = phonePosition;
    final identity = '${widget.maps.source.id}/${widget.maps.selectedPack?.id}';
    final trackIdentity = widget.track == null
        ? null
        : '${widget.track!.deviceId}/${widget.track!.startedAt.microsecondsSinceEpoch}/'
              '${widget.track!.endedAt.microsecondsSinceEpoch}';
    final selectedPointIndex = widget.selectedTrackPointIndex;
    final canJumpToSelectedPoint =
        selectedPointIndex != null &&
        selectedPointIndex >= 0 &&
        selectedPointIndex < currentTrackPoints.length;
    final shouldJumpToSelectedPoint =
        _ready &&
        canJumpToSelectedPoint &&
        _lastTrackPointJumpToken != widget.trackPointJumpToken;
    final shouldFit =
        (!_hadPoints && currentPoints.isNotEmpty) ||
        (!_hadPhonePosition && phone != null && currentPoints.isEmpty) ||
        _lastMapIdentity != identity ||
        _lastTrackIdentity != trackIdentity ||
        (_lastSelectedTrackPointIndex != null && selectedPointIndex == null);
    if (shouldJumpToSelectedPoint) {
      _lastTrackPointJumpToken = widget.trackPointJumpToken;
      final selectedPoint = currentTrackPoints[selectedPointIndex];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _ready) controller.move(selectedPoint, 20);
      });
    } else if (_ready && shouldFit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _ready) fit();
      });
    }
    _hadPoints = currentPoints.isNotEmpty;
    _hadPhonePosition = phone != null;
    _lastMapIdentity = identity;
    _lastTrackIdentity = trackIdentity;
    _lastSelectedTrackPointIndex = selectedPointIndex;
    final initial =
        currentTrackPoints.firstOrNull ??
        currentPoints.firstOrNull ??
        phone ??
        widget.maps.selectedPack?.center ??
        const LatLng(35, 105);
    return Stack(
      children: [
        FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: initial,
            initialZoom:
                currentTrackPoints.isNotEmpty ||
                    currentPoints.isNotEmpty ||
                    phone != null
                ? 14
                : widget.maps.selectedPack != null
                ? packPreviewZoom
                : 4,
            onMapReady: () {
              _ready = true;
              if (currentTrackPoints.isNotEmpty ||
                  currentPoints.length > 1 ||
                  (widget.deviceId == null &&
                      currentPoints.isNotEmpty &&
                      phone != null)) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  final pointIndex = widget.selectedTrackPointIndex;
                  final hasPoint =
                      pointIndex != null &&
                      pointIndex >= 0 &&
                      pointIndex < trackPoints.length;
                  if (hasPoint) {
                    _lastTrackPointJumpToken = widget.trackPointJumpToken;
                    controller.move(trackPoints[pointIndex], 20);
                  } else {
                    fit();
                  }
                });
              }
            },
            maxZoom: 20,
            minZoom: 0,
            backgroundColor: const Color(0xFFE6ECF3),
          ),
          children: [
            if (widget.renderTiles)
              ManagedTileLayer(
                key: ValueKey(
                  '${widget.maps.source.id}-${widget.maps.selectedPack?.id}-${widget.maps.offlineOnly}',
                ),
                maps: widget.maps,
              ),
            if (currentTrackPoints.length > 1)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: currentTrackPoints,
                    color: const Color(0xFF2F67B2),
                    strokeWidth: 4,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                for (final device in records)
                  Marker(
                    point: sourcePosition(
                      LatLng(device.latitude, device.longitude),
                      widget.maps.source.gcj02,
                    ),
                    width: 120,
                    height: 72,
                    alignment: Alignment.topCenter,
                    child: GestureDetector(
                      onTap: () => widget.onDeviceTap?.call(device.id),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: const [
                                BoxShadow(
                                  blurRadius: 4,
                                  color: Color(0x22000000),
                                ),
                              ],
                            ),
                            child: Text(
                              widget.state.nameOf(device),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Icon(
                            device.sos ? Icons.sos : Icons.location_on,
                            size: 36,
                            color: device.sos
                                ? const Color(0xFFBA3445)
                                : widget.state.isLocalGateway(device)
                                ? const Color(0xFF2F67B2)
                                : const Color(0xFF318079),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (phone != null)
                  Marker(
                    key: const Key('phone-position-marker'),
                    point: phone,
                    width: 110,
                    height: 70,
                    alignment: Marker.computePixelAlignment(
                      width: 110,
                      height: 70,
                      left: 55,
                      top: 54,
                    ),
                    child: Semantics(
                      label: '我的位置，手机定位',
                      child: Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              '我的位置',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const Positioned(
                            bottom: 0,
                            child: Icon(
                              Icons.my_location,
                              size: 32,
                              color: Color(0xFF2563EB),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (currentTrackPoints.isNotEmpty)
                  for (
                    var pointIndex = 0;
                    pointIndex < currentTrackPoints.length;
                    pointIndex++
                  )
                    Marker(
                      key: ValueKey<String>(
                        'track-point-marker-${pointIndex + 1}',
                      ),
                      point: currentTrackPoints[pointIndex],
                      width: _showTrackPointNumbers ? 18 : 7,
                      height: _showTrackPointNumbers ? 18 : 7,
                      child: _TrackPointBadge(
                        pointNumber: pointIndex + 1,
                        selected: pointIndex == selectedPointIndex,
                        showNumber: _showTrackPointNumbers,
                      ),
                    ),
                if (currentTrackPoints.isNotEmpty)
                  Marker(
                    key: const Key('track-start-marker'),
                    point: currentTrackPoints.first,
                    width: 86,
                    height: 44,
                    alignment: Alignment.topCenter,
                    child: const _TrackEndpointMarker(
                      label: '开始',
                      icon: Icons.play_arrow_rounded,
                      color: Color(0xFF318079),
                    ),
                  ),
                if (currentTrackPoints.length > 1)
                  Marker(
                    key: const Key('track-end-marker'),
                    point: currentTrackPoints.last,
                    width: 86,
                    height: 44,
                    alignment: Alignment.topCenter,
                    child: const _TrackEndpointMarker(
                      label: '结束',
                      icon: Icons.flag_rounded,
                      color: Color(0xFFBA3445),
                    ),
                  ),
                if (canJumpToSelectedPoint)
                  Marker(
                    key: const Key('selected-track-point-marker'),
                    point: currentTrackPoints[selectedPointIndex],
                    width: 86,
                    height: 44,
                    alignment: Alignment.topCenter,
                    child: _SelectedTrackPointMarker(
                      pointNumber: selectedPointIndex + 1,
                    ),
                  ),
              ],
            ),
          ],
        ),
        Positioned(
          left: 10,
          right: 10,
          top: 10,
          child: Align(
            alignment: Alignment.topLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${widget.maps.offlineOnly ? '离线地图' : widget.maps.source.name}'
                ' · ${records.length} 台对讲机'
                '${widget.track == null ? '' : ' · 轨迹 ${currentTrackPoints.length} 点'}'
                '${widget.track == null || _showTrackPointNumbers ? '' : ' · 放大查看点位号'}'
                '${phone == null ? '' : ' · 手机已定位'}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ),
        if (widget.state.locating ||
            widget.state.locationError != null ||
            (records.isEmpty && phone == null))
          Positioned(
            left: 10,
            right: 10,
            top: 52,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  widget.state.locating
                      ? '正在获取手机位置…'
                      : widget.state.locationError != null
                      ? '手机定位失败，请点击定位按钮重试。${widget.state.locationError}'
                      : '暂无对讲机位置，点击定位按钮查看我的位置',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
        Positioned(
          right: 12,
          bottom: 45,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FloatingActionButton.small(
                heroTag: null,
                tooltip: '放大地图',
                onPressed: () => controller.move(
                  controller.camera.center,
                  (controller.camera.zoom + 1).clamp(0, 20),
                ),
                child: const Icon(Icons.add),
              ),
              const SizedBox(height: 8),
              FloatingActionButton.small(
                heroTag: null,
                tooltip: '缩小地图',
                onPressed: () => controller.move(
                  controller.camera.center,
                  (controller.camera.zoom - 1).clamp(0, 20),
                ),
                child: const Icon(Icons.remove),
              ),
              const SizedBox(height: 8),
              if (widget.deviceId == null) ...[
                FloatingActionButton.small(
                  heroTag: null,
                  tooltip: '回到我的位置',
                  onPressed: widget.state.locating ? null : locatePhone,
                  child: const Icon(Icons.my_location),
                ),
                const SizedBox(height: 8),
              ],
              FloatingActionButton.small(
                heroTag: null,
                tooltip: '显示全部位置',
                onPressed: fit,
                child: const Icon(Icons.center_focus_strong),
              ),
            ],
          ),
        ),
        Positioned(left: 10, bottom: 26, child: MapCompass()),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            color: const Color(0xEFFFFFFF),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              '${widget.maps.source.attribution}${widget.maps.offlineOnly ? ' · 仅显示已下载瓦片' : ''}',
              style: const TextStyle(fontSize: 10),
            ),
          ),
        ),
      ],
    );
  }
}

/// North-up compass rose with the four cardinal points in Chinese.
///
/// The map is always north-up (no rotation), so a static rose is enough to tell
/// the user which way to walk towards a marker.
class MapCompass extends StatelessWidget {
  const MapCompass({super.key, this.size = 66});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '指南针，地图上方为北',
    child: Container(
      key: const Key('map-compass'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xE8FFFFFF),
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFFB9C6D8)),
        boxShadow: const [BoxShadow(blurRadius: 4, color: Color(0x22000000))],
      ),
      child: Stack(
        children: [
          Positioned.fill(child: CustomPaint(painter: _CompassPainter())),
          const Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: 3),
              child: Text(
                '北',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFBA3445),
                ),
              ),
            ),
          ),
          const Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: EdgeInsets.only(right: 4),
              child: Text(
                '东',
                style: TextStyle(fontSize: 10, color: Color(0xFF3E5A7E)),
              ),
            ),
          ),
          const Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.only(bottom: 3),
              child: Text(
                '南',
                style: TextStyle(fontSize: 10, color: Color(0xFF3E5A7E)),
              ),
            ),
          ),
          const Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(left: 4),
              child: Text(
                '西',
                style: TextStyle(fontSize: 10, color: Color(0xFF3E5A7E)),
              ),
            ),
          ),
          Align(
            alignment: Alignment.center,
            child: Container(
              width: 5,
              height: 5,
              decoration: const BoxDecoration(
                color: Color(0xFF3E5A7E),
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _TrackPointBadge extends StatelessWidget {
  const _TrackPointBadge({
    required this.pointNumber,
    required this.selected,
    required this.showNumber,
  });

  final int pointNumber;
  final bool selected;
  final bool showNumber;

  @override
  Widget build(BuildContext context) {
    final number = pointNumber.toString();
    final foreground = selected
        ? const Color(0xFF523400)
        : const Color(0xFF234B81);
    return Semantics(
      key: Key('track-point-label-$pointNumber'),
      label: '轨迹点 $pointNumber',
      child: Container(
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFFC857) : Colors.white,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? const Color(0xFF9A5D00) : const Color(0xFF2F67B2),
            width: 1.5,
          ),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 3)],
        ),
        alignment: Alignment.center,
        child: showNumber
            ? FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  number,
                  style: TextStyle(
                    color: foreground,
                    fontSize: pointNumber >= 100 ? 7 : 9,
                    fontWeight: FontWeight.w700,
                    height: 1,
                  ),
                ),
              )
            : null,
      ),
    );
  }
}

class _SelectedTrackPointMarker extends StatelessWidget {
  const _SelectedTrackPointMarker({required this.pointNumber});

  final int pointNumber;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '已选中轨迹点 $pointNumber',
    child: Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFFFC857),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF9A5D00)),
            boxShadow: const [
              BoxShadow(color: Color(0x44000000), blurRadius: 4),
            ],
          ),
          child: Text(
            '点位 $pointNumber',
            style: const TextStyle(
              color: Color(0xFF523400),
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ),
  );
}

class _TrackEndpointMarker extends StatelessWidget {
  const _TrackEndpointMarker({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '轨迹$label',
    child: Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(color: Color(0x44000000), blurRadius: 4),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: Colors.white),
              const SizedBox(width: 3),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    ),
  );
}

class _CompassPainter extends CustomPainter {
  const _CompassPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = const Color(0xFF8CA0B8)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(centre.dx, 14),
      Offset(centre.dx, size.height - 14),
      paint,
    );
    canvas.drawLine(
      Offset(14, centre.dy),
      Offset(size.width - 14, centre.dy),
      paint,
    );
    // North needle: a slim red triangle just under the 北 label.
    final needle = ui.Path()
      ..moveTo(centre.dx, 15)
      ..lineTo(centre.dx - 4, 26)
      ..lineTo(centre.dx + 4, 26)
      ..close();
    canvas.drawPath(needle, Paint()..color = const Color(0xFFBA3445));
  }

  @override
  bool shouldRepaint(covariant _CompassPainter oldDelegate) => false;
}

class AllDevicesMapPage extends StatelessWidget {
  const AllDevicesMapPage({
    super.key,
    required this.state,
    required this.maps,
    required this.renderTiles,
    required this.onDeviceTap,
  });
  final AppState state;
  final MapStore maps;
  final bool renderTiles;
  final ValueChanged<String> onDeviceTap;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([state, maps]),
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text('全部设备地图'),
        actions: [
          IconButton(
            tooltip: '离线地图',
            icon: const Icon(Icons.download_for_offline_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => OfflinePage(maps: maps, state: state),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: maps.offlineOnly
                      ? DropdownButton<String>(
                          key: const Key('offline-pack-dropdown'),
                          isExpanded: true,
                          value:
                              maps.packs.any(
                                (pack) => pack.id == maps.selectedPack?.id,
                              )
                              ? maps.selectedPack!.id
                              : null,
                          hint: Text(
                            maps.selectedPack?.name ??
                                (maps.packs.isEmpty
                                    ? '暂无离线地图，先去导入'
                                    : '选择离线地图包'),
                          ),
                          items: [
                            for (final pack in maps.packs)
                              DropdownMenuItem(
                                value: pack.id,
                                child: Text(
                                  pack.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: maps.packs.isEmpty
                              ? null
                              : (id) {
                                  if (id == null) return;
                                  maps.selectPack(
                                    maps.packs.firstWhere(
                                      (pack) => pack.id == id,
                                    ),
                                  );
                                },
                        )
                      : DropdownButton<String>(
                          isExpanded: true,
                          value: maps.selectedPack == null
                              ? maps.source.id
                              : null,
                          hint: Text(
                            maps.selectedPack?.name ?? maps.source.name,
                          ),
                          items: maps.sources
                              .map(
                                (source) => DropdownMenuItem(
                                  value: source.id,
                                  child: Text(source.name),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            if (id != null) {
                              maps.selectSource(
                                maps.sources.firstWhere(
                                  (source) => source.id == id,
                                ),
                              );
                            }
                          },
                        ),
                ),
                const SizedBox(width: 12),
                const Text('仅离线'),
                Switch(
                  value: maps.offlineOnly,
                  onChanged: (value) {
                    maps.setOffline(value);
                    if (value &&
                        maps.selectedPack == null &&
                        maps.packs.isNotEmpty) {
                      maps.selectPack(maps.packs.first);
                    }
                  },
                ),
              ],
            ),
          ),
          if (maps.offlineOnly && maps.selectedPack == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                maps.packs.isEmpty
                    ? '还没有离线地图。在“离线地图”里导入或下载一个，再回来选择。'
                    : '请在上方选择一个离线地图包，地图只显示已下载的瓦片。',
                style: const TextStyle(fontSize: 12, color: Color(0xFF9A7134)),
              ),
            ),
          Expanded(
            child: DeviceMap(
              // The tile source can change without changing the source id
              // (e.g. flipping 仅离线 keeps "amap"), and flutter_map keeps the
              // old placeholder tiles until the camera moves. Rebuilding the
              // map with the source makes the new tiles load immediately.
              key: ValueKey(
                '${maps.source.id}-${maps.selectedPack?.id}-${maps.offlineOnly}',
              ),
              state: state,
              maps: maps,
              renderTiles: renderTiles,
              onDeviceTap: onDeviceTap,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '对讲机 ${state.records.length} 台 · '
              '${state.devices.where((device) => !device.hasPosition).length} 台未定位'
              '${state.phoneLatitude == null ? '' : ' · 蓝色标记为手机'}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ),
        ],
      ),
    ),
  );
}
