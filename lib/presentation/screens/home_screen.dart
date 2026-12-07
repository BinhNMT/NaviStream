import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/native/notification_bridge.dart';
import '../controllers/raw_log_controller.dart';
import 'trip_history_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.controller});

  final RawLogController? controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final RawLogController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? RawLogController();
    _controller.initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.refreshStatus();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _copyAllLogs() async {
    final text = _controller.exportLogsAsText();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã copy toàn bộ Raw Log vào clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('NaviStream — Raw Log'),
        actions: [
          IconButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TripHistoryScreen(controller: _controller),
                ),
              );
            },
            tooltip: 'Lịch sử chuyến đi',
            icon: const Icon(Icons.history),
          ),
          IconButton(
            onPressed: _controller.refreshStatus,
            tooltip: 'Kiểm tra lại trạng thái',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          return Column(
            children: [
              _StatusCard(controller: _controller),
              _ParsedPreviewCard(controller: _controller),
              if (_controller.errorMessage != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Material(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            color: Theme.of(context).colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _controller.errorMessage!,
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              _LogToolbar(
                logCount: _controller.logs.length,
                onCopy: _copyAllLogs,
                onClear: _controller.clearLogs,
              ),
              Expanded(
                child: _controller.logs.isEmpty
                    ? const _EmptyLogState()
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                        itemCount: _controller.logs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          return _RawLogCard(event: _controller.logs[index]);
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.controller});

  final RawLogController controller;

  @override
  Widget build(BuildContext context) {
    final granted = controller.isPermissionGranted;
    final connected = controller.isListenerConnected;

    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  granted ? Icons.verified_user : Icons.gpp_maybe,
                  color: granted ? Colors.green : Colors.orange,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    granted
                        ? 'Quyền Notification Listener: Đã cấp'
                        : 'Quyền Notification Listener: Chưa cấp',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (controller.isLoading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Trạng thái Service: ${connected ? "Đang kết nối (Bound)" : "Chưa kết nối"}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: controller.openSettings,
                  icon: const Icon(Icons.settings),
                  label: Text(
                    granted ? 'Cài đặt quyền' : 'Cấp quyền Notification',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: controller.refreshStatus,
                  icon: const Icon(Icons.sync),
                  label: const Text('Làm mới'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ParsedPreviewCard extends StatelessWidget {
  const _ParsedPreviewCard({required this.controller});

  final RawLogController controller;

  @override
  Widget build(BuildContext context) {
    final parsed = controller.latestNavigation;
    final iconHash = controller.latestIconHash;
    final iconPng = controller.latestIconPng;
    final activeTrip = controller.activeTrip;

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Parsed JSON Preview',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const Spacer(),
                if (activeTrip != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      'Trip: ${activeTrip.steps.length} bước',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Colors.green.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (iconHash != null || iconPng != null) ...[
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: iconPng != null
                        ? Image.memory(
                            iconPng,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          )
                        : const Icon(
                            Icons.navigation_outlined,
                            color: Colors.white70,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Bitmap Hash ID',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                        const SizedBox(height: 2),
                        SelectableText(
                          iconHash ?? 'none',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (iconHash != null)
                    IconButton(
                      tooltip: 'Copy hash ID',
                      icon: const Icon(Icons.copy, size: 18),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: iconHash));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Đã copy hash: $iconHash')),
                        );
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (parsed == null)
              Text(
                'Chưa có dữ liệu chỉ đường được parse.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )
            else
              SelectableText(
                parsed.toPrettyJson(),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}

class _LogToolbar extends StatelessWidget {
  const _LogToolbar({
    required this.logCount,
    required this.onCopy,
    required this.onClear,
  });

  final int logCount;
  final VoidCallback onCopy;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Text(
            'Google Maps Raw Logs ($logCount)',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: logCount == 0 ? null : onCopy,
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy'),
          ),
          TextButton.icon(
            onPressed: logCount == 0 ? null : onClear,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Clear'),
          ),
        ],
      ),
    );
  }
}

class _EmptyLogState extends StatelessWidget {
  const _EmptyLogState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Chưa có thông báo nào từ Google Maps.\n'
          'Hãy cấp quyền Notification Listener rồi bắt đầu chỉ đường trên Google Maps để thu thập Raw Log.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _RawLogCard extends StatelessWidget {
  const _RawLogCard({required this.event});

  final RawNotificationEvent event;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Badge(
                  label: Text(event.eventType.toUpperCase()),
                  backgroundColor: event.eventType == 'posted'
                      ? Colors.teal
                      : Colors.grey,
                ),
                const SizedBox(width: 8),
                Text(
                  'id=${event.id} • ongoing=${event.isOngoing}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            SelectableText(
              event.toFormattedLog(),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
