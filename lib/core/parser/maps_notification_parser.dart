import 'dart:async';

import '../native/notification_bridge.dart';
import 'mono_bitmap_encoder.dart';
import 'navigation_data.dart';
import 'vietnamese_normalizer.dart';

/// Pure Dart parser that converts Google Maps raw notifications into [NavigationData].
class MapsNotificationParser {
  const MapsNotificationParser();

  static final RegExp _arrivedPattern = RegExp(
    r'\b(den noi|da den|dich den|arrived|destination)\b',
  );

  /// Parses a single `posted` notification event. Returns `null` if the
  /// notification is not an active navigation update.
  NavigationData? parsePosted(RawNotificationEvent event) {
    if (event.eventType != 'posted') return null;
    if (event.category != 'navigation') return null;

    final rawTitle = _cleanExtra(event.extras['android.title']);
    final rawText = _cleanExtra(event.extras['android.text']);
    final rawBigText = _cleanExtra(event.extras['android.bigText']);
    final rawSubText = _cleanExtra(event.extras['android.subText']);
    final rawTicker = _cleanExtra(event.tickerText);

    final distance = VietnameseNormalizer.toAscii(rawTitle);
    final street = VietnameseNormalizer.toAscii(rawText);
    final bigText = VietnameseNormalizer.toAscii(rawBigText);
    final tickerText = VietnameseNormalizer.toAscii(rawTicker);
    final subParts = _parseSubText(rawSubText);

    final combinedForArrival = [
      distance,
      street,
      bigText,
      tickerText,
    ].where((s) => s.isNotEmpty).join(' ').toLowerCase();

    final isArrived = _arrivedPattern.hasMatch(combinedForArrival);

    final alpha32 = event.largeIconAlpha32;
    final ico =
        (alpha32 != null && alpha32.length == MonoBitmapEncoder.pixelCount)
            ? MonoBitmapEncoder.encodeAlpha32ToBase64(alpha32)
            : '';

    return NavigationData(
      status: isArrived
          ? NavigationData.statusArrived
          : NavigationData.statusNavigating,
      distance: distance,
      street: street,
      ico: ico,
      duration: subParts.duration,
      remainingDistance: subParts.remainingDistance,
      eta: subParts.eta,
    );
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
