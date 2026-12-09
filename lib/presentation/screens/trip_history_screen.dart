import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/storage/trip_log_store.dart';
import '../controllers/raw_log_controller.dart';
import '../widgets/mono_bitmap_preview.dart';

class TripHistoryScreen extends StatelessWidget {
  const TripHistoryScreen({super.key, required this.controller});

  final RawLogController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final trips = controller.trips;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Lịch sử chuyến đi'),
            actions: [
              if (trips.isNotEmpty)
                IconButton(
                  tooltip: 'Xóa toàn bộ lịch sử',
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Xóa toàn bộ lịch sử?'),
                        content: const Text(
                          'Tất cả các file log chuyến đi sẽ bị xóa vĩnh viễn.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Hủy'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Xóa'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true) {
                      await controller.clearAllTrips();
                    }
                  },
                ),
            ],
          ),
          body: trips.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Chưa có chuyến đi nào được lưu.\nKhi Google Maps bắt đầu chỉ đường, ứng dụng sẽ tự động ghi lại Trip Log.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: trips.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final trip = trips[index];
                    return _TripSummaryCard(
                      trip: trip,
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TripDetailScreen(
                              controller: controller,
                              tripId: trip.id,
                            ),
                          ),
                        );
                      },
                      onCopyJson: () async {
                        await Clipboard.setData(
                          ClipboardData(text: trip.toPrettyJson()),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Đã copy JSON chuyến đi'),
                          ),
                        );
                      },
                      onDelete: () => controller.deleteTrip(trip.id),
                    );
                  },
                ),
        );
      },
    );
  }
}

class _TripSummaryCard extends StatelessWidget {
  const _TripSummaryCard({
    required this.trip,
    required this.onTap,
    required this.onCopyJson,
    required this.onDelete,
  });

  final TripRecord trip;
  final VoidCallback onTap;
  final VoidCallback onCopyJson;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final startStr = _formatDateTime(trip.startTime);
    final statusLabel = trip.isActive
        ? 'Đang ghi'
        : (trip.endStatus == 'arrived' ? 'Đã đến nơi' : 'Đã dừng');
    final statusColor = trip.isActive
        ? Colors.green
        : (trip.endStatus == 'arrived' ? Colors.blue : Colors.grey);

    final firstStreet = trip.steps
        .map((s) => s.data.street)
        .firstWhere((s) => s.isNotEmpty, orElse: () => 'Không rõ điểm đầu');

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      startStr,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      statusLabel,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: statusColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                firstStreet,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    '${trip.steps.length} bước',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Copy JSON',
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: onCopyJson,
                  ),
                  IconButton(
                    tooltip: 'Xóa chuyến đi',
                    icon: const Icon(Icons.delete_outline, size: 18),
                    onPressed: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TripDetailScreen extends StatelessWidget {
  const TripDetailScreen({
    super.key,
    required this.controller,
    required this.tripId,
  });

  final RawLogController controller;
  final String tripId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final trip = controller.trips.cast<TripRecord?>().firstWhere(
          (t) => t?.id == tripId,
          orElse: () => null,
        );

        if (trip == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chi tiết chuyến đi')),
            body: const Center(child: Text('Chuyến đi không còn tồn tại.')),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(_formatDateTime(trip.startTime)),
            actions: [
              IconButton(
                tooltip: 'Copy JSON chuyến đi',
                icon: const Icon(Icons.copy),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: trip.toPrettyJson()),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Đã copy JSON chuyến đi')),
                  );
                },
              ),
            ],
          ),
          body: trip.steps.isEmpty
              ? const Center(child: Text('Chuyến đi chưa có bước nào.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: trip.steps.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final step = trip.steps[index];
                    final pngBytes = controller.getIconPng(step.largeIconHash);
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: pngBytes != null
                                  ? Image.memory(
                                      pngBytes,
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                    )
                                  : const Icon(
                                      Icons.navigation_outlined,
                                      color: Colors.white70,
                                      size: 18,
                                    ),
                            ),
                            const SizedBox(width: 6),
                            MonoBitmapPreview(
                              icoBase64: step.data.ico,
                              size: 40,
                              padding: 5,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        _formatTime(step.timestamp),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.labelSmall,
                                      ),
                                      if (step.data.ico.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primaryContainer,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            '32x32 1-bit',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ],
                                      const Spacer(),
                                      Text(
                                        'st: ${step.data.status} (${step.data.statusLabel})',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.labelSmall,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    [
                                      if (step.data.distance.isNotEmpty)
                                        step.data.distance,
                                      if (step.data.street.isNotEmpty)
                                        step.data.street,
                                    ].join(' • '),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodyMedium,
                                  ),
                                  if (step.data.duration.isNotEmpty ||
                                      step.data.remainingDistance.isNotEmpty ||
                                      step.data.eta.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        [
                                          if (step.data.duration.isNotEmpty)
                                            step.data.duration,
                                          if (step
                                              .data
                                              .remainingDistance
                                              .isNotEmpty)
                                            step.data.remainingDistance,
                                          if (step.data.eta.isNotEmpty)
                                            'ETA ${step.data.eta}',
                                        ].join(' · '),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ),
                                  if (step.largeIconHash != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: SelectableText(
                                        'hash: ${step.largeIconHash}',
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

String _formatDateTime(DateTime dt) {
  final d = dt.day.toString().padLeft(2, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final y = dt.year.toString();
  return '$d/$m/$y ${_formatTime(dt)}';
}

String _formatTime(DateTime dt) {
  final h = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  final s = dt.second.toString().padLeft(2, '0');
  return '$h:$min:$s';
}
