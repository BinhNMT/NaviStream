import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/native/notification_bridge.dart';
import '../../core/parser/mono_bitmap_encoder.dart';
import '../../core/transport/mcu_transport.dart';
import '../controllers/raw_log_controller.dart';
import '../widgets/mono_bitmap_preview.dart';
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
  late final TextEditingController _hostController;
  late final TextEditingController _portController;
  bool _hasEditedEndpoint = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? RawLogController();
    _hostController = TextEditingController(text: _controller.mcuEndpoint.host);
    _portController = TextEditingController(
      text: _controller.mcuEndpoint.port.toString(),
    );
    _initializeController();
  }

  Future<void> _initializeController() async {
    await _controller.initialize();
    if (!mounted || _hasEditedEndpoint) return;
    final endpoint = _controller.mcuEndpoint;
    if (_hostController.text != endpoint.host) {
      _hostController.text = endpoint.host;
    }
    final portText = endpoint.port.toString();
    if (_portController.text != portText) {
      _portController.text = portText;
    }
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
    _hostController.dispose();
    _portController.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _sendTestPayload() async {
    final sent = await _controller.sendTestToMcu();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent ? 'Đã gửi gói test sang MCU' : 'Gửi gói test thất bại',
        ),
      ),
    );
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
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    _StatusCard(controller: _controller),
                    _McuConnectionCard(
                      controller: _controller,
                      hostController: _hostController,
                      portController: _portController,
                      onEndpointEdited: () {
                        _hasEditedEndpoint = true;
                      },
                      onSendTest: _sendTestPayload,
                    ),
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
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onErrorContainer,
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
                  ],
                ),
              ),
              if (_controller.logs.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyLogState(),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  sliver: SliverList.separated(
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
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(10),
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

class _McuConnectionCard extends StatelessWidget {
  const _McuConnectionCard({
    required this.controller,
    required this.hostController,
    required this.portController,
    required this.onEndpointEdited,
    required this.onSendTest,
  });

  final RawLogController controller;
  final TextEditingController hostController;
  final TextEditingController portController;
  final VoidCallback onEndpointEdited;
  final VoidCallback onSendTest;

  @override
  Widget build(BuildContext context) {
    final status = controller.mcuStatus;
    final isLocked = status.isConnected || status.isBusy;
    final errorMessage = controller.mcuErrorMessage;
    final statusBadge = _statusDisplay(context, status.state);

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(statusBadge.icon, color: statusBadge.color, size: 18),
                const SizedBox(width: 6),
                Text(
                  'MCU Wi-Fi TCP',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: statusBadge.color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    statusBadge.label,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: statusBadge.color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Spacer(),
                if (status.isBusy)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: hostController,
                    enabled: !isLocked,
                    onChanged: (_) => onEndpointEdited(),
                    decoration: const InputDecoration(
                      labelText: 'IP MCU',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 96,
                  child: TextField(
                    controller: portController,
                    enabled: !isLocked,
                    onChanged: (_) => onEndpointEdited(),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Port',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (isLocked)
                  OutlinedButton.icon(
                    onPressed: controller.disconnectMcu,
                    icon: const Icon(Icons.link_off, size: 18),
                    label: const Text('Ngắt kết nối'),
                  )
                else
                  FilledButton.icon(
                    onPressed: () => controller.connectMcu(
                      host: hostController.text,
                      portText: portController.text,
                    ),
                    icon: const Icon(Icons.wifi, size: 18),
                    label: const Text('Kết nối'),
                  ),
                OutlinedButton.icon(
                  onPressed: status.isConnected ? onSendTest : null,
                  icon: const Icon(Icons.send, size: 18),
                  label: const Text('Send Test'),
                ),
              ],
            ),
            if (status.sentCount > 0 || status.isConnected) ...[
              const SizedBox(height: 6),
              Text(
                _formatTelemetry(status),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (errorMessage != null) ...[
              const SizedBox(height: 4),
              Text(
                errorMessage,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatTelemetry(McuTransportStatus status) {
    final base = 'Đã gửi: ${status.sentCount} gói';
    final sentAt = status.lastSentAt;
    if (sentAt == null) return base;
    final hh = sentAt.hour.toString().padLeft(2, '0');
    final mm = sentAt.minute.toString().padLeft(2, '0');
    final ss = sentAt.second.toString().padLeft(2, '0');
    return '$base • $hh:$mm:$ss';
  }

  _StatusBadge _statusDisplay(BuildContext context, McuConnectionState state) {
    switch (state) {
      case McuConnectionState.connected:
        return _StatusBadge(
          icon: Icons.wifi,
          color: Colors.green.shade700,
          label: 'Đã kết nối',
        );
      case McuConnectionState.connecting:
        return _StatusBadge(
          icon: Icons.sync,
          color: Colors.blue.shade700,
          label: 'Đang kết nối...',
        );
      case McuConnectionState.reconnecting:
        return _StatusBadge(
          icon: Icons.sync_problem,
          color: Colors.orange.shade800,
          label: 'Đang kết nối lại...',
        );
      case McuConnectionState.error:
        return _StatusBadge(
          icon: Icons.error_outline,
          color: Theme.of(context).colorScheme.error,
          label: 'Lỗi',
        );
      case McuConnectionState.disconnected:
        return _StatusBadge(
          icon: Icons.wifi_off,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          label: 'Chưa kết nối',
        );
    }
  }
}

class _StatusBadge {
  const _StatusBadge({
    required this.icon,
    required this.color,
    required this.label,
  });

  final IconData icon;
  final Color color;
  final String label;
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
            if (iconHash != null ||
                iconPng != null ||
                (parsed?.ico.isNotEmpty ?? false)) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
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
                      const SizedBox(height: 2),
                      Text(
                        'Gốc',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                  const SizedBox(width: 8),
                  Column(
                    children: [
                      MonoBitmapPreview(
                        icoBase64: parsed?.ico ?? '',
                        size: 48,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '1-bit 32x32',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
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
                        if (parsed != null && parsed.ico.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            '${MonoBitmapEncoder.packedByteLength} B • ${parsed.ico.length} chars Base64',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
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
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 150),
                child: SingleChildScrollView(
                  child: SelectableText(
                    parsed.toPrettyJson(),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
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
