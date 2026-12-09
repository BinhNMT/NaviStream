import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navistream/core/native/notification_bridge.dart';
import 'package:navistream/core/parser/maps_notification_parser.dart';
import 'package:navistream/core/parser/mono_bitmap_encoder.dart';
import 'package:navistream/core/parser/navigation_data.dart';
import 'package:navistream/core/parser/vietnamese_normalizer.dart';

void main() {
  group('VietnameseNormalizer', () {
    test('converts Vietnamese accented text to ASCII-only', () {
      expect(
        VietnameseNormalizer.toAscii('Đ. Lê Văn Việt'),
        'D. Le Van Viet',
      );
      expect(
        VietnameseNormalizer.toAscii('25 phút · 13 km · Dự kiến 15:35'),
        '25 phut 13 km Du kien 15:35',
      );
      expect(
        VietnameseNormalizer.toAscii('Rẽ trái vào Đường Nguyễn Thị Minh Khai'),
        'Re trai vao Duong Nguyen Thi Minh Khai',
      );
    });
  });

  group('MonoBitmapEncoder', () {
    test('applies alpha > 128 threshold and packs Horizontal MSB-first 128 bytes', () {
      final alpha = Uint8List(MonoBitmapEncoder.pixelCount);
      // Threshold boundary: 128 -> 0, 129 -> 1.
      alpha[0] = 129; // (0, 0) -> byte[0] bit 7 (0x80)
      alpha[1] = 128; // (1, 0) -> bit 6 stays 0
      alpha[7] = 255; // (7, 0) -> byte[0] bit 0 (0x01)
      alpha[8] = 200; // (8, 0) -> byte[1] bit 7 (0x80)
      alpha[32] = 255; // (0, 1) -> byte[4] bit 7 (0x80)
      alpha[1023] = 255; // (31, 31) -> byte[127] bit 0 (0x01)

      final packed = MonoBitmapEncoder.packAlpha32(alpha);
      expect(packed.length, 128);
      expect(packed[0], 0x81);
      expect(packed[1], 0x80);
      expect(packed[4], 0x80);
      expect(packed[127], 0x01);

      final b64 = MonoBitmapEncoder.encodeAlpha32ToBase64(alpha);
      expect(b64.length, 172);
      expect(MonoBitmapEncoder.decodeBase64ToMonoBytes(b64), equals(packed));
    });

    test('decodeBase64ToMonoBytes returns null for empty or invalid input', () {
      expect(MonoBitmapEncoder.decodeBase64ToMonoBytes(''), isNull);
      expect(MonoBitmapEncoder.decodeBase64ToMonoBytes('not-valid!'), isNull);
      expect(MonoBitmapEncoder.decodeBase64ToMonoBytes('AQID'), isNull);
    });
  });

  group('MapsNotificationParser', () {
    test('parses raw notification with largeIconAlpha32 into compact JSON with ico and no dir', () {
      const parser = MapsNotificationParser();
      final alpha32 = Uint8List(MonoBitmapEncoder.pixelCount);
      alpha32[0] = 255;
      final expectedIco = MonoBitmapEncoder.encodeAlpha32ToBase64(alpha32);

      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'largeIconHash': 'deadbeef12345678',
        'largeIconAlpha32': alpha32,
        'extras': {
          'android.title': '700 m',
          'android.text': 'Đ. Lê Văn Việt',
          'android.subText': '25 phút · 13 km · Dự kiến 15:35',
        },
      });

      final parsed = parser.parsePosted(event);
      expect(parsed, isNotNull);
      final json = parsed!.toJson();
      expect(json.containsKey('dir'), isFalse);
      expect(json, {
        'st': 1,
        'dist': '700 m',
        'str': 'D. Le Van Viet',
        'ico': expectedIco,
        'dur': '25 phut',
        'rem': '13 km',
        'eta': '15:35',
      });
      expect(parsed.ico.length, 172);
    });

    test('sets ico to empty string when largeIconAlpha32 is absent', () {
      const parser = MapsNotificationParser();
      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'extras': {
          'android.title': '200 m',
          'android.text': 'Đ. Võ Văn Ngân',
          'android.subText': '5 phút · 1,2 km · Dự kiến 15:40',
        },
      });

      final parsed = parser.parsePosted(event);
      expect(parsed, isNotNull);
      expect(parsed!.ico, '');
      expect(parsed.status, NavigationData.statusNavigating);
    });

    test('detects arrived status from Vietnamese and English keywords', () {
      const parser = MapsNotificationParser();
      for (final phrase in ['Đã đến nơi', 'Arrived at destination']) {
        final event = RawNotificationEvent.fromMap({
          'eventType': 'posted',
          'packageName': 'com.google.android.apps.maps',
          'id': 1,
          'postTime': 1700000000000,
          'isOngoing': true,
          'category': 'navigation',
          'extras': {
            'android.title': '0 m',
            'android.text': phrase,
            'android.subText': '0 phút · 0 m · Dự kiến 16:05',
          },
        });
        expect(parser.parsePosted(event)?.status, NavigationData.statusArrived);
      }
    });

    test('ignores non-navigation notifications', () {
      const parser = MapsNotificationParser();
      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 99,
        'postTime': 1700000000000,
        'isOngoing': false,
        'category': 'recommendation',
        'extras': {
          'android.title': 'Đánh giá địa điểm',
          'android.text': 'Bạn thấy quán này thế nào?',
        },
      });

      expect(parser.parsePosted(event), isNull);
    });
  });

  group('NavigationSessionTracker', () {
    test('suppresses stopped status when posted arrives within 500 ms after removed', () async {
      final tracker = NavigationSessionTracker(
        removedDebounce: const Duration(milliseconds: 50),
      );
      final emitted = <NavigationData>[];

      final removedEvent = RawNotificationEvent.fromMap({
        'eventType': 'removed',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'extras': <String, String>{},
      });
      final postedEvent = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000001,
        'isOngoing': true,
        'category': 'navigation',
        'extras': {
          'android.title': '650 m',
          'android.text': 'Đ. Lê Văn Việt',
          'android.subText': '24 phút · 12 km · Dự kiến 15:35',
        },
      });

      tracker.handleEvent(removedEvent, emitted.add);
      tracker.handleEvent(postedEvent, emitted.add);

      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(emitted.length, 1);
      expect(emitted.first.status, NavigationData.statusNavigating);
      expect(emitted.first.distance, '650 m');

      tracker.dispose();
    });

    test('emits stopped status with empty ico when no posted follows removed', () async {
      final tracker = NavigationSessionTracker(
        removedDebounce: const Duration(milliseconds: 30),
      );
      final emitted = <NavigationData>[];

      final removedEvent = RawNotificationEvent.fromMap({
        'eventType': 'removed',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'extras': <String, String>{},
      });

      tracker.handleEvent(removedEvent, emitted.add);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(emitted.length, 1);
      expect(emitted.first.status, NavigationData.statusStopped);
      expect(emitted.first.ico, '');

      tracker.dispose();
    });
  });
}
