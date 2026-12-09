import 'dart:convert';

import 'package:flutter/services.dart';

/// Raw notification payload emitted by Android's NotificationListenerService.
class RawNotificationEvent {
  const RawNotificationEvent({
    required this.eventType,
    required this.packageName,
    required this.id,
    required this.postTime,
    required this.isOngoing,
    required this.extras,
    this.tag,
    this.key,
    this.category,
    this.tickerText,
    this.largeIconHash,
    this.largeIconPng,
    this.largeIconAlpha32,
  });

  final String eventType;
  final String packageName;
  final int id;
  final String? tag;
  final String? key;
  final int postTime;
  final bool isOngoing;
  final String? category;
  final String? tickerText;
  final String? largeIconHash;
  final Uint8List? largeIconPng;
  final Uint8List? largeIconAlpha32;
  final Map<String, String> extras;

  factory RawNotificationEvent.fromMap(Map<Object?, Object?> map) {
    final rawExtras = map['extras'];
    final parsedExtras = <String, String>{};
    if (rawExtras is Map) {
      for (final entry in rawExtras.entries) {
        if (entry.key != null) {
          parsedExtras[entry.key.toString()] = entry.value?.toString() ?? 'null';
        }
      }
    }
    final rawPng = map['largeIconPng'];
    final rawAlpha32 = map['largeIconAlpha32'];

    return RawNotificationEvent(
      eventType: map['eventType']?.toString() ?? 'unknown',
      packageName: map['packageName']?.toString() ?? '',
      id: (map['id'] as num?)?.toInt() ?? 0,
      tag: map['tag']?.toString(),
      key: map['key']?.toString(),
      postTime: (map['postTime'] as num?)?.toInt() ?? 0,
      isOngoing: map['isOngoing'] == true,
      category: map['category']?.toString(),
      tickerText: map['tickerText']?.toString(),
      largeIconHash: map['largeIconHash']?.toString(),
      largeIconPng: rawPng is Uint8List ? rawPng : null,
      largeIconAlpha32: rawAlpha32 is Uint8List ? rawAlpha32 : null,
      extras: Map.unmodifiable(parsedExtras),
    );
  }

  DateTime get timestamp => DateTime.fromMillisecondsSinceEpoch(postTime);

  /// Formats the raw payload as indented JSON for easy inspection and sharing.
  String toFormattedLog() {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert({
      'timestamp': timestamp.toIso8601String(),
      'eventType': eventType,
      'packageName': packageName,
      'id': id,
      'tag': tag,
      'key': key,
      'isOngoing': isOngoing,
      'category': category,
      'tickerText': tickerText,
      'largeIconHash': largeIconHash,
      'hasLargeIconAlpha32': largeIconAlpha32 != null,
      'extras': extras,
    });
  }
}

/// Contract for communicating with the Android NotificationListenerService layer.
abstract class NotificationBridge {
  Future<bool> isPermissionGranted();
  Future<bool> isListenerConnected();
  Future<void> openNotificationListenerSettings();
  Future<String?> getAppStorageDir();
  Stream<RawNotificationEvent> get rawNotifications;
}

/// Default Platform Channel implementation of [NotificationBridge].
class MethodChannelNotificationBridge implements NotificationBridge {
  MethodChannelNotificationBridge({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  }) : _methodChannel =
           methodChannel ??
           const MethodChannel('dev.navistream.navistream/notifications'),
       _eventChannel =
           eventChannel ??
           const EventChannel('dev.navistream.navistream/notification_events');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  Stream<RawNotificationEvent>? _cachedStream;

  @override
  Future<bool> isPermissionGranted() async {
    final granted = await _methodChannel.invokeMethod<bool>(
      'isNotificationPermissionGranted',
    );
    return granted ?? false;
  }

  @override
  Future<bool> isListenerConnected() async {
    final connected = await _methodChannel.invokeMethod<bool>(
      'isListenerConnected',
    );
    return connected ?? false;
  }

  @override
  Future<void> openNotificationListenerSettings() async {
    await _methodChannel.invokeMethod<bool>(
      'openNotificationListenerSettings',
    );
  }

  @override
  Future<String?> getAppStorageDir() async {
    return _methodChannel.invokeMethod<String>('getAppStorageDir');
  }

  @override
  Stream<RawNotificationEvent> get rawNotifications {
    _cachedStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => RawNotificationEvent.fromMap(event as Map));
    return _cachedStream!;
  }
}
