import 'dart:convert';
import 'dart:io';

import '../parser/navigation_data.dart';

/// A single parsed navigation step recorded during a trip.
class TripStep {
  const TripStep({
    required this.timestampMs,
    required this.data,
    this.largeIconHash,
  });

  final int timestampMs;
  final String? largeIconHash;
  final NavigationData data;

  DateTime get timestamp => DateTime.fromMillisecondsSinceEpoch(timestampMs);

  bool hasSameContent(TripStep other) {
    return largeIconHash == other.largeIconHash &&
        data.status == other.data.status &&
        data.distance == other.data.distance &&
        data.street == other.data.street &&
        data.dir == other.data.dir &&
        data.duration == other.data.duration &&
        data.remainingDistance == other.data.remainingDistance &&
        data.eta == other.data.eta;
  }

  Map<String, dynamic> toJson() {
    return {
      'timestampMs': timestampMs,
      'timestamp': timestamp.toIso8601String(),
      'largeIconHash': largeIconHash,
      'data': data.toJson(),
    };
  }

  factory TripStep.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    return TripStep(
      timestampMs: (json['timestampMs'] as num?)?.toInt() ?? 0,
      largeIconHash: json['largeIconHash']?.toString(),
      data: rawData is Map<String, dynamic>
          ? NavigationData.fromJson(rawData)
          : NavigationData.fromJson(
              Map<String, dynamic>.from(rawData as Map? ?? const {}),
            ),
    );
  }
}

/// Represents a complete or active navigation trip persisted as a JSON file.
class TripRecord {
  TripRecord({
    required this.id,
    required this.startTimeMs,
    this.endTimeMs,
    this.endStatus,
    List<TripStep>? steps,
  }) : steps = steps ?? [];

  final String id;
  final int startTimeMs;
  int? endTimeMs;
  String? endStatus;
  final List<TripStep> steps;

  bool get isActive => endTimeMs == null;
  DateTime get startTime => DateTime.fromMillisecondsSinceEpoch(startTimeMs);
  DateTime? get endTime =>
      endTimeMs != null ? DateTime.fromMillisecondsSinceEpoch(endTimeMs!) : null;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'startTimeMs': startTimeMs,
      'startTime': startTime.toIso8601String(),
      'endTimeMs': endTimeMs,
      'endTime': endTime?.toIso8601String(),
      'endStatus': endStatus,
      'stepCount': steps.length,
      'steps': steps.map((s) => s.toJson()).toList(),
    };
  }

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory TripRecord.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'];
    final parsedSteps = <TripStep>[];
    if (rawSteps is List) {
      for (final item in rawSteps) {
        if (item is Map) {
          parsedSteps.add(TripStep.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    return TripRecord(
      id: json['id']?.toString() ?? 'trip_0',
      startTimeMs: (json['startTimeMs'] as num?)?.toInt() ?? 0,
      endTimeMs: (json['endTimeMs'] as num?)?.toInt(),
      endStatus: json['endStatus']?.toString(),
      steps: parsedSteps,
    );
  }
}

/// Persists navigation trips as individual JSON files in `<storageDir>/trips/`.
class TripLogStore {
  Directory? _tripsDir;
  final List<TripRecord> _trips = [];
  TripRecord? _activeTrip;

  List<TripRecord> get trips => List.unmodifiable(_trips);
  TripRecord? get activeTrip => _activeTrip;

  Future<void> init(String? storageDirPath) async {
    _trips.clear();
    _activeTrip = null;
    if (storageDirPath == null || storageDirPath.isEmpty) return;

    final dir = Directory('$storageDirPath${Platform.pathSeparator}trips');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _tripsDir = dir;

    await _loadExistingTrips();
  }

  Future<void> _loadExistingTrips() async {
    final dir = _tripsDir;
    if (dir == null) return;

    final loaded = <TripRecord>[];
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final content = await entity.readAsString();
        final decoded = jsonDecode(content);
        if (decoded is Map<String, dynamic>) {
          loaded.add(TripRecord.fromJson(decoded));
        }
      } catch (_) {
        // Skip corrupted trip files so history remains accessible.
      }
    }

    loaded.sort((a, b) => b.startTimeMs.compareTo(a.startTimeMs));
    _trips.addAll(loaded);
  }

  /// Records a parsed navigation state into the active trip, automatically
  /// starting a new trip on `navigating` and closing it on `stopped`/`arrived`.
  Future<void> recordNavigation(
    NavigationData data, {
    String? largeIconHash,
    DateTime? timestamp,
  }) async {
    final nowMs = (timestamp ?? DateTime.now()).millisecondsSinceEpoch;

    if (data.status == NavigationData.statusStopped) {
      final active = _activeTrip;
      if (active == null) return;

      active.steps.add(
        TripStep(
          timestampMs: nowMs,
          largeIconHash: largeIconHash,
          data: data,
        ),
      );
      active.endTimeMs = nowMs;
      active.endStatus = 'stopped';
      await _persistTrip(active);
      _activeTrip = null;
      return;
    }

    var active = _activeTrip;
    if (active == null) {
      active = TripRecord(
        id: 'trip_$nowMs',
        startTimeMs: nowMs,
      );
      _activeTrip = active;
      _trips.insert(0, active);
    }

    final step = TripStep(
      timestampMs: nowMs,
      largeIconHash: largeIconHash,
      data: data,
    );
    if (active.steps.isEmpty || !active.steps.last.hasSameContent(step)) {
      active.steps.add(step);
    }

    if (data.status == NavigationData.statusArrived) {
      active.endTimeMs = nowMs;
      active.endStatus = 'arrived';
      await _persistTrip(active);
      _activeTrip = null;
      return;
    }

    await _persistTrip(active);
  }

  Future<void> deleteTrip(String tripId) async {
    _trips.removeWhere((t) => t.id == tripId);
    if (_activeTrip?.id == tripId) {
      _activeTrip = null;
    }
    final dir = _tripsDir;
    if (dir == null) return;
    final file = File('${dir.path}${Platform.pathSeparator}$tripId.json');
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> clearAllTrips() async {
    _trips.clear();
    _activeTrip = null;
    final dir = _tripsDir;
    if (dir == null) return;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.json')) {
        await entity.delete();
      }
    }
  }

  Future<void> _persistTrip(TripRecord trip) async {
    final dir = _tripsDir;
    if (dir == null) return;
    final file = File('${dir.path}${Platform.pathSeparator}${trip.id}.json');
    await file.writeAsString(trip.toPrettyJson(), flush: false);
  }
}
