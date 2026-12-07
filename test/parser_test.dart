import 'package:flutter_test/flutter_test.dart';
import 'package:navistream/core/native/notification_bridge.dart';
import 'package:navistream/core/parser/maps_notification_parser.dart';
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

  group('MapsNotificationParser', () {
    test('parses real Google Maps Android 15 raw notification sample', () {
      final parser = MapsNotificationParser();
      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'largeIconHash': 'deadbeef12345678',
        'extras': {
          'android.title': '700 m',
          'android.text': 'Đ. Lê Văn Việt',
          'android.subText': '25 phút · 13 km · Dự kiến 15:35',
        },
      });

      final parsed = parser.parsePosted(event);
      expect(parsed, isNotNull);
      expect(parsed!.toJson(), {
        'st': 1,
        'dist': '700 m',
        'str': 'D. Le Van Viet',
        'dir': 'UNK',
        'dur': '25 phut',
        'rem': '13 km',
        'eta': '15:35',
      });
    });

    test('maps known largeIconHash to dir', () {
      final parser = MapsNotificationParser(
        iconHashToDir: {'a1b2c3d4e5f60708': 'TL'},
      );
      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'largeIconHash': 'a1b2c3d4e5f60708',
        'extras': {
          'android.title': '200 m',
          'android.text': 'Đ. Võ Văn Ngân',
          'android.subText': '5 phút · 1,2 km · Dự kiến 15:40',
        },
      });

      final parsed = parser.parsePosted(event);
      expect(parsed, isNotNull);
      expect(parsed!.dir, 'TL');
      expect(parsed.street, 'D. Vo Van Ngan');
    });

    test('default parser maps captured Android 15 largeIconHash values', () {
      final parser = MapsNotificationParser();
      final samples = {
        '13ed96aa7be74e96': 'ST',
        'd3b4613b56437752': 'TR',
        '6b3b9b43a4850093': 'TL',
      };

      for (final entry in samples.entries) {
        final event = RawNotificationEvent.fromMap({
          'eventType': 'posted',
          'packageName': 'com.google.android.apps.maps',
          'id': 1,
          'postTime': 1700000000000,
          'isOngoing': true,
          'category': 'navigation',
          'largeIconHash': entry.key,
          'extras': {
            'android.title': '300 m',
            'android.text': 'Đ. Lê Văn Việt',
            'android.subText': '5 phút · 1 km · Dự kiến 16:05',
          },
        });
        expect(parser.parsePosted(event)?.dir, entry.value);
      }
    });

    test('falls back to keyword matching when hash is unmapped', () {
      final parser = MapsNotificationParser();
      final event = RawNotificationEvent.fromMap({
        'eventType': 'posted',
        'packageName': 'com.google.android.apps.maps',
        'id': 1,
        'postTime': 1700000000000,
        'isOngoing': true,
        'category': 'navigation',
        'extras': {
          'android.title': '100 m',
          'android.text': 'Rẽ phải vào Xa lộ Hà Nội',
          'android.subText': '10 phút · 4 km · Dự kiến 15:50',
        },
      });

      final parsed = parser.parsePosted(event);
      expect(parsed, isNotNull);
      expect(parsed!.dir, 'TR');
      expect(parsed.street, 'Re phai vao Xa lo Ha Noi');
    });

    test('ignores non-navigation notifications', () {
      final parser = MapsNotificationParser();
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

    test('emits stopped status when no posted follows removed', () async {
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

      tracker.dispose();
    });
  });
}
