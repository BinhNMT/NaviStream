import 'dart:convert';

/// Parsed navigation payload ready to be serialized as compact JSON for the MCU.
class NavigationData {
  const NavigationData({
    required this.status,
    required this.distance,
    required this.street,
    required this.ico,
    required this.duration,
    required this.remainingDistance,
    required this.eta,
  });

  static const int statusStopped = 0;
  static const int statusNavigating = 1;
  static const int statusArrived = 2;

  factory NavigationData.stopped() {
    return const NavigationData(
      status: statusStopped,
      distance: '',
      street: '',
      ico: '',
      duration: '',
      remainingDistance: '',
      eta: '',
    );
  }

  factory NavigationData.fromJson(Map<String, dynamic> json) {
    return NavigationData(
      status: _parseStatus(json['st'] ?? json['status']),
      distance: (json['dist'] ?? json['distance'])?.toString() ?? '',
      street: (json['str'] ?? json['street'])?.toString() ?? '',
      ico: json['ico']?.toString() ?? '',
      duration: (json['dur'] ?? json['duration'])?.toString() ?? '',
      remainingDistance:
          (json['rem'] ?? json['remainingDistance'])?.toString() ?? '',
      eta: json['eta']?.toString() ?? '',
    );
  }

  final int status;
  final String distance;
  final String street;
  final String ico;
  final String duration;
  final String remainingDistance;
  final String eta;

  String get statusLabel {
    switch (status) {
      case statusNavigating:
        return 'navigating';
      case statusArrived:
        return 'arrived';
      case statusStopped:
      default:
        return 'stopped';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'st': status,
      'dist': distance,
      'str': street,
      'ico': ico,
      'dur': duration,
      'rem': remainingDistance,
      'eta': eta,
    };
  }

  String toJsonLine() => '${jsonEncode(toJson())}\n';

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());

  static int _parseStatus(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    switch (raw?.toString()) {
      case '1':
      case 'navigating':
        return statusNavigating;
      case '2':
      case 'arrived':
        return statusArrived;
      case '0':
      case 'stopped':
      default:
        return statusStopped;
    }
  }
}
