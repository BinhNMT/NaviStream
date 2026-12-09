import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navistream/core/parser/mono_bitmap_encoder.dart';
import 'package:navistream/core/parser/navigation_data.dart';
import 'package:navistream/core/storage/icon_cache_store.dart';
import 'package:navistream/core/storage/trip_log_store.dart';

void main() {
  group('IconCacheStore', () {
    test('caches PNG bytes in memory and persists to disk by hash', () async {
      final tempDir = await Directory.systemTemp.createTemp('navistream_icon_');
      try {
        final store = IconCacheStore();
        await store.init(tempDir.path);

        final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
        await store.saveIfPresent('13ed96aa7be74e96', png);

        expect(store.getCachedSync('13ed96aa7be74e96'), equals(png));

        // New store instance should load from disk cache synchronously.
        final reloadedStore = IconCacheStore();
        await reloadedStore.init(tempDir.path);
        expect(reloadedStore.getCachedSync('13ed96aa7be74e96'), equals(png));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('TripLogStore', () {
    test(
      'auto-segments trips, deduplicates identical steps, and reloads from disk',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'navistream_trip_',
        );
        try {
          final store = TripLogStore();
          await store.init(tempDir.path);

          final alpha1 = Uint8List(MonoBitmapEncoder.pixelCount)..[0] = 255;
          final alpha2 = Uint8List(MonoBitmapEncoder.pixelCount)..[31] = 255;
          final ico1 = MonoBitmapEncoder.encodeAlpha32ToBase64(alpha1);
          final ico2 = MonoBitmapEncoder.encodeAlpha32ToBase64(alpha2);

          final step1 = NavigationData(
            status: NavigationData.statusNavigating,
            distance: '700 m',
            street: 'D. Le Van Viet',
            ico: ico1,
            duration: '25 phut',
            remainingDistance: '13 km',
            eta: '15:35',
          );
          final step2 = NavigationData(
            status: NavigationData.statusNavigating,
            distance: '200 m',
            street: 'Xa Lo Ha Noi',
            ico: ico2,
            duration: '20 phut',
            remainingDistance: '10 km',
            eta: '15:35',
          );

          await store.recordNavigation(
            step1,
            largeIconHash: '13ed96aa7be74e96',
            timestamp: DateTime.fromMillisecondsSinceEpoch(1700000001000),
          );
          // Duplicate consecutive update should be ignored.
          await store.recordNavigation(
            step1,
            largeIconHash: '13ed96aa7be74e96',
            timestamp: DateTime.fromMillisecondsSinceEpoch(1700000002000),
          );
          await store.recordNavigation(
            step2,
            largeIconHash: 'd3b4613b56437752',
            timestamp: DateTime.fromMillisecondsSinceEpoch(1700000010000),
          );

          expect(store.activeTrip, isNotNull);
          expect(store.activeTrip!.steps.length, 2);

          await store.recordNavigation(
            NavigationData.stopped(),
            timestamp: DateTime.fromMillisecondsSinceEpoch(1700000020000),
          );

          expect(store.activeTrip, isNull);
          expect(store.trips.length, 1);
          expect(store.trips.first.endStatus, 'stopped');
          expect(store.trips.first.steps.length, 3);

          // Reload from disk in a fresh TripLogStore.
          final reloaded = TripLogStore();
          await reloaded.init(tempDir.path);
          expect(reloaded.trips.length, 1);
          expect(reloaded.trips.first.steps.length, 3);
          expect(
            reloaded.trips.first.steps[1].largeIconHash,
            'd3b4613b56437752',
          );
          expect(reloaded.trips.first.steps[1].data.street, 'Xa Lo Ha Noi');
          expect(reloaded.trips.first.steps[1].data.ico, ico2);

          await reloaded.deleteTrip(reloaded.trips.first.id);
          expect(reloaded.trips, isEmpty);
        } finally {
          await tempDir.delete(recursive: true);
        }
      },
    );
  });
}
