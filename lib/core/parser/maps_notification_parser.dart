import 'dart:async';

import '../native/notification_bridge.dart';
import 'navigation_data.dart';
import 'vietnamese_normalizer.dart';

/// Pure Dart parser that converts Google Maps raw notifications into [NavigationData].
class MapsNotificationParser {
  MapsNotificationParser({
    Map<String, String>? iconHashToDir,
  }) : _iconHashToDir = Map.unmodifiable(
         iconHashToDir ?? defaultIconHashToDir,
       );

  /// Default largeIcon SHA-256 (16-char hex) mappings captured on Android 15.
  static const Map<String, String> defaultIconHashToDir = {
    '13ed96aa7be74e96': 'ST',
    'd3b4613b56437752': 'TR',
    '6b3b9b43a4850093': 'TL',
  };

  final Map<String, String> _iconHashToDir;

  static final List<MapEntry<RegExp, String>> _keywordRules = [
    MapEntry(RegExp(r'\b(re trai|turn left)\b'), 'TL'),
    MapEntry(RegExp(r'\b(re phai|turn right)\b'), 'TR'),
    MapEntry(RegExp(r'\b(chech trai|keep left|slight left)\b'), 'SL'),
    MapEntry(RegExp(r'\b(chech phai|keep right|slight right)\b'), 'SR'),
    MapEntry(RegExp(r'\b(quay dau|u-?turn)\b'), 'UT'),
    MapEntry(RegExp(r'\b(vong xuyen|roundabout)\b'), 'RA'),
    MapEntry(RegExp(r'\b(di thang|continue|straight)\b'), 'ST'),
    MapEntry(RegExp(r'\b(den noi|da den|arrived)\b'), 'AR'),
  ];

  /// Parses a single `posted` notification event. Returns `null` if the
  /// notification is not an active navigation update.
  NavigationData? parsePosted(RawNotificationEvent event) {
    if (event.eventType != 'posted') return null;
    if (event.category != 'navigation') return null;

    final rawTitle = _cleanExtra(event.extras['android.title']);
    final rawText = _cleanExtra(event.extras['android.text']);
    final rawSubText = _cleanExtra(event.extras['android.subText']);

    final distance = VietnameseNormalizer.toAscii(rawTitle);
    final street = VietnameseNormalizer.toAscii(rawText);
    final subParts = _parseSubText(rawSubText);

    final dir = _resolveDir(
      largeIconHash: event.largeIconHash,
      normalizedCombinedText: '$distance $street'.toLowerCase(),
    );

    final isArrived =
        dir == 'AR' ||
        street.toLowerCase().contains('da den') ||
        street.toLowerCase().contains('den noi') ||
        street.toLowerCase().contains('arrived');

    return NavigationData(
      status: isArrived
          ? NavigationData.statusArrived
          : NavigationData.statusNavigating,
      distance: distance,
      street: street,
      dir: dir,
      duration: subParts.duration,
      remainingDistance: subParts.remainingDistance,
      eta: subParts.eta,
    );
  }

  String _resolveDir({
    required String? largeIconHash,
    required String normalizedCombinedText,
  }) {
    if (largeIconHash != null && _iconHashToDir.containsKey(largeIconHash)) {
      return _iconHashToDir[largeIconHash]!;
    }

    for (final rule in _keywordRules) {
      if (rule.key.hasMatch(normalizedCombinedText)) {
        return rule.value;
      }
    }

    return 'UNK';
  }

  _SubTextParts _parseSubText(String rawSubText) {
    if (rawSubText.isEmpty) {
      return const _SubTextParts();
    }

    final segments = rawSubText
        .split('·')
        .map((s) => VietnameseNormalizer.toAscii(s))
        .where((s) => s.isNotEmpty)
        .toList();

    var duration = '';
    var remainingDistance = '';
    var eta = '';

    for (final segment in segments) {
      final lower = segment.toLowerCase();
      if (lower.startsWith('du kien ') || lower.startsWith('eta ')) {
        eta = segment
            .replaceFirst(RegExp(r'^(du kien|eta)\s+', caseSensitive: false), '')
            .trim();
      } else if (RegExp(r'\b(phut|gio|min|mins|hr|hrs|h)\b').hasMatch(lower)) {
        duration = segment;
      } else if (RegExp(r'\b(km|m)\b').hasMatch(lower)) {
        remainingDistance = segment;
      }
    }

    // Positional fallback when 3 standard segments exist without recognized units.
    if (segments.length == 3) {
      if (duration.isEmpty) duration = segments[0];
      if (remainingDistance.isEmpty) remainingDistance = segments[1];
      if (eta.isEmpty) eta = segments[2];
    }

    return _SubTextParts(
      duration: duration,
      remainingDistance: remainingDistance,
      eta: eta,
    );
  }

  String _cleanExtra(String? value) {
    if (value == null || value == 'null') return '';
    return value.trim();
  }
}

class _SubTextParts {
  const _SubTextParts({
    this.duration = '',
    this.remainingDistance = '',
    this.eta = '',
  });

  final String duration;
  final String remainingDistance;
  final String eta;
}

/// Tracks navigation notification stream and debounces `removed` events (500 ms)
/// so rapid `removed` -> `posted` updates from Google Maps do not flicker `stopped`.
class NavigationSessionTracker {
  NavigationSessionTracker({
    MapsNotificationParser? parser,
    this.removedDebounce = const Duration(milliseconds: 500),
  }) : _parser = parser ?? MapsNotificationParser();

  final MapsNotificationParser _parser;
  final Duration removedDebounce;
  Timer? _removedTimer;

  void handleEvent(
    RawNotificationEvent event,
    void Function(NavigationData data) onData,
  ) {
    if (event.category != 'navigation') return;

    if (event.eventType == 'posted') {
      _removedTimer?.cancel();
      _removedTimer = null;
      final parsed = _parser.parsePosted(event);
      if (parsed != null) {
        onData(parsed);
      }
      return;
    }

    if (event.eventType == 'removed') {
      _removedTimer?.cancel();
      _removedTimer = Timer(removedDebounce, () {
        onData(NavigationData.stopped());
      });
    }
  }

  void dispose() {
    _removedTimer?.cancel();
    _removedTimer = null;
  }
}
