import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/native/notification_bridge.dart';
import '../../core/parser/maps_notification_parser.dart';
import '../../core/parser/navigation_data.dart';
import '../../core/storage/icon_cache_store.dart';
import '../../core/storage/trip_log_store.dart';

/// Manages notification listener permission state, live raw logs, bitmap cache,
/// parsed preview, and trip history persistence.
class RawLogController extends ChangeNotifier {
  RawLogController({
    NotificationBridge? bridge,
    NavigationSessionTracker? tracker,
    IconCacheStore? iconCache,
    TripLogStore? tripStore,
    this.maxLogEntries = 200,
  }) : _bridge = bridge ?? MethodChannelNotificationBridge(),
       _tracker = tracker ?? NavigationSessionTracker(),
       _iconCache = iconCache ?? IconCacheStore(),
       _tripStore = tripStore ?? TripLogStore();

  final NotificationBridge _bridge;
  final NavigationSessionTracker _tracker;
  final IconCacheStore _iconCache;
  final TripLogStore _tripStore;
  final int maxLogEntries;

  final List<RawNotificationEvent> _logs = [];
  StreamSubscription<RawNotificationEvent>? _subscription;

  bool _isPermissionGranted = false;
  bool _isListenerConnected = false;
  bool _isLoading = false;
  String? _errorMessage;
  NavigationData? _latestNavigation;
  String? _latestIconHash;

  bool get isPermissionGranted => _isPermissionGranted;
  bool get isListenerConnected => _isListenerConnected;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  NavigationData? get latestNavigation => _latestNavigation;
  String? get latestIconHash => _latestIconHash;
  Uint8List? get latestIconPng => _iconCache.getCachedSync(_latestIconHash);
  List<RawNotificationEvent> get logs => List.unmodifiable(_logs);
  List<TripRecord> get trips => _tripStore.trips;
  TripRecord? get activeTrip => _tripStore.activeTrip;

  Uint8List? getIconPng(String? hash) => _iconCache.getCachedSync(hash);

  Future<void> initialize() async {
    await _initStorage();
    _listenToNotifications();
    await refreshStatus();
  }

  Future<void> _initStorage() async {
    try {
      final storageDir = await _bridge.getAppStorageDir();
      await _iconCache.init(storageDir);
      await _tripStore.init(storageDir);
      notifyListeners();
    } catch (_) {
      // Fallback to in-memory only if storage directory is unavailable.
    }
  }

  void _listenToNotifications() {
    _subscription?.cancel();
    _subscription = _bridge.rawNotifications.listen(
      (event) {
        _logs.insert(0, event);
        if (_logs.length > maxLogEntries) {
          _logs.removeRange(maxLogEntries, _logs.length);
        }
        if (event.largeIconHash != null && event.largeIconPng != null) {
          unawaited(
            _iconCache.saveIfPresent(event.largeIconHash, event.largeIconPng),
          );
        }
        if (event.category == 'navigation' && event.eventType == 'posted') {
          _latestIconHash = event.largeIconHash;
        }
        _tracker.handleEvent(event, (parsed) {
          _latestNavigation = parsed;
          final isStopped = parsed.status == NavigationData.statusStopped;
          if (isStopped) {
            _latestIconHash = null;
          }
          unawaited(
            _tripStore
                .recordNavigation(
                  parsed,
                  largeIconHash: isStopped ? null : event.largeIconHash,
                  timestamp: isStopped ? DateTime.now() : event.timestamp,
                )
                .then((_) => notifyListeners()),
          );
          notifyListeners();
        });
        notifyListeners();
      },
      onError: (Object error) {
        _errorMessage = 'Stream error: $error';
        notifyListeners();
      },
    );
  }

  Future<void> refreshStatus() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _isPermissionGranted = await _bridge.isPermissionGranted();
      _isListenerConnected = await _bridge.isListenerConnected();
    } catch (error) {
      _errorMessage = 'Không thể kiểm tra trạng thái quyền: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> openSettings() async {
    try {
      await _bridge.openNotificationListenerSettings();
    } catch (error) {
      _errorMessage = 'Không thể mở cài đặt hệ thống: $error';
      notifyListeners();
    }
  }

  void clearLogs() {
    if (_logs.isEmpty && _latestNavigation == null) return;
    _logs.clear();
    _latestNavigation = null;
    _latestIconHash = null;
    notifyListeners();
  }

  String exportLogsAsText() {
    if (_logs.isEmpty) return '';
    return _logs.map((e) => e.toFormattedLog()).join('\n---\n');
  }

  Future<void> deleteTrip(String tripId) async {
    await _tripStore.deleteTrip(tripId);
    notifyListeners();
  }

  Future<void> clearAllTrips() async {
    await _tripStore.clearAllTrips();
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _tracker.dispose();
    super.dispose();
  }
}
