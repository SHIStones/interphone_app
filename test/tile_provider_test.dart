import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:interphone_app/domain/map_models.dart';
import 'package:interphone_app/services/map_store.dart';
import 'package:interphone_app/ui/map_view.dart';
import 'package:latlong2/latlong.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real network provider loads tile and forwards package User-Agent',
    (tester) async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response.bytes(TileProvider.transparentImage, 200);
      });
      final store = MapStore();
      final network = NetworkTileProvider(
        httpClient: client,
        cachingProvider: const DisabledMapCachingProvider(),
      );
      final provider = LocalFirstProvider(store, network: network);
      final options = TileLayer(
        tileProvider: provider,
        urlTemplate: 'https://maps.example/{z}/{x}/{y}.png',
        userAgentPackageName: 'com.shistones.interphone_app',
      );
      final cancel = Completer<void>();
      final loaded = Completer<void>();
      expect(provider.supportsCancelLoading, true);
      final image = provider.getImageWithCancelLoadingSupport(
        const TileCoordinates(1, 1, 2),
        options,
        cancel.future,
      );
      late ImageStream stream;
      final listener = ImageStreamListener(
        (_, _) => loaded.complete(),
        onError: (Object error, StackTrace? stack) =>
            loaded.completeError(error, stack),
      );
      await tester.runAsync(() async {
        stream = image.resolve(ImageConfiguration.empty);
        stream.addListener(listener);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
      expect(loaded.isCompleted, true);
      await loaded.future;
      expect(requests.single.url.path, '/2/1/1.png');
      expect(
        requests.single.headers['user-agent'],
        contains('com.shistones.interphone_app'),
      );
      stream.removeListener(listener);
      cancel.complete();
      await provider.dispose();
      client.close();
      store.dispose();
    },
  );

  test(
    'offline mode serves local file and missing tile never requests network',
    () async {
      final root = await Directory.systemTemp.createTemp('local-provider-');
      final store = MapStore();
      final provider = LocalFirstProvider(store);
      try {
        await store.initialize(root);
        final file = File('${root.path}/2/1/1.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(TileProvider.transparentImage);
        final pack = OfflinePack(
          id: 'test',
          name: 'test',
          directory: root.path,
          source: defaultSources.first,
          center: const LatLng(0, 0),
        );
        store.selectPack(pack);
        final options = TileLayer(tileProvider: provider);
        final cancel = Completer<void>();
        expect(
          provider.getImageWithCancelLoadingSupport(
            const TileCoordinates(1, 1, 2),
            options,
            cancel.future,
          ),
          isA<FileImage>(),
        );
        expect(
          provider.getImageWithCancelLoadingSupport(
            const TileCoordinates(2, 1, 2),
            options,
            cancel.future,
          ),
          isA<MemoryImage>(),
        );
        await store.save();
        cancel.complete();
      } finally {
        await provider.dispose();
        store.dispose();
        await root.delete(recursive: true);
      }
    },
  );
}
