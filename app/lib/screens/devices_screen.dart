import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';

class DevicesScreen extends StatelessWidget {
  final VoidCallback onAddDevice;
  const DevicesScreen({super.key, required this.onAddDevice});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final devices = state.devices;
    final accent = Theme.of(context).colorScheme.primary;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        onPressed: onAddDevice,
        backgroundColor: accent,
        foregroundColor: LocoColors.mainText,
        child: const Icon(Icons.add_rounded),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1480),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Connected Devices',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                ElevatedButton.icon(
                  onPressed: onAddDevice,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Device'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: devices.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.devices_other_rounded,
                            size: 56,
                            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.35),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No devices discovered or paired',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Tap Add Device to pair via 4-digit code, QR, or IP address.',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      itemCount: devices.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final d = devices[index];
                        return Card(
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            onTap: () => state.openDeviceDetails(d.id),
                            leading: Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.secondary,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(deviceTypeIcon(d.deviceType, d.platform)),
                            ),
                            title: Text(
                              d.name,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 2),
                                Text('${d.platform} • ${d.deviceType} • ${d.connectionMethod}'),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    DeviceStatusDot(status: d.status),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Last active ${formatRelativeTime(d.lastActive)}',
                                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
          ),
        ),
      ),
    );
  }
}

class DeviceDetailsScreen extends StatefulWidget {
  const DeviceDetailsScreen({super.key});

  @override
  State<DeviceDetailsScreen> createState() => _DeviceDetailsScreenState();
}

class _DeviceDetailsScreenState extends State<DeviceDetailsScreen> {
  bool _reconnecting = false;

  Future<void> _reconnect(AppState state, DeviceInfoModel device) async {
    setState(() => _reconnecting = true);
    try {
      await state.reconnectDevice(device.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Connected to ${device.name}'),
            backgroundColor: LocoColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Reconnect failed: $e'),
            backgroundColor: LocoColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _reconnecting = false);
    }
  }

  void _confirmForget(BuildContext context, AppState state, DeviceInfoModel device) {
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget Device?'),
        content: Text(
          'This will revoke pairing credentials and connection authorization for "${device.name}". Your transferred files will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: LocoColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await state.forgetDevice(device.id);
            },
            child: const Text('Forget Device'),
          ),
        ],
      ),
    );
  }

  void _showDeviceInfoDialog(BuildContext context, DeviceInfoModel device) {
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(device.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow('Platform', device.platform),
            _InfoRow('Device Type', device.deviceType),
            _InfoRow('IP Address', '${device.ipAddress}:${device.port}'),
            _InfoRow('Method', device.connectionMethod),
            _InfoRow('Fingerprint', device.fingerprint),
            _InfoRow('Trusted', device.isTrusted ? 'Yes' : 'No'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final device = state.selectedDevice;
    if (device == null) {
      return Center(
        child: TextButton(
          onPressed: () => state.navigateToTab(2),
          child: const Text('Back to Devices'),
        ),
      );
    }
    final soft = Theme.of(context).colorScheme.secondary;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text('Device Details', style: Theme.of(context).textTheme.headlineMedium),
              ),
              const SizedBox(height: 20),

              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Icon(
                  deviceTypeIcon(device.deviceType, device.platform),
                  size: 44,
                ),
              ),
              const SizedBox(height: 14),
              Text(device.name, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 6),
              DeviceStatusDot(status: device.status),
              const SizedBox(height: 20),

              LocoLoadingButton(
                width: double.infinity,
                height: 50,
                label: 'Send Files',
                loadingLabel: 'Opening...',
                icon: Icons.send_rounded,
                onPressed: () => state.openSend(),
              ),
              const SizedBox(height: 18),

              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.link_rounded),
                      title: const Text('Connection'),
                      subtitle: Text('${device.ipAddress}:${device.port} • ${device.connectionMethod}'),
                      trailing: _reconnecting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : TextButton(
                              onPressed: () => _reconnect(state, device),
                              child: const Text('Reconnect'),
                            ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text('Device Info'),
                      subtitle: Text('${device.platform} • ${device.deviceType}'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _showDeviceInfoDialog(context, device),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.speed_rounded),
                      title: const Text('Transfer Speed'),
                      trailing: Text(
                        device.lastSpeedBps > 0
                            ? '${formatBytes(device.lastSpeedBps.round())}/s'
                            : 'No transfers yet',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      secondary: const Icon(Icons.bolt_rounded),
                      title: const Text('Whitelist for One Click Share'),
                      subtitle: const Text('Allow automatic transfer when shared from Android'),
                      value: device.isWhitelisted,
                      onChanged: (v) => state.toggleDeviceWhitelisted(device.id, v),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.delete_outline_rounded, color: LocoColors.error),
                      title: const Text(
                        'Forget Device',
                        style: TextStyle(color: LocoColors.error, fontWeight: FontWeight.w600),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded, color: LocoColors.error),
                      onTap: () => _confirmForget(context, state, device),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}
