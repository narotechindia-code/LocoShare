import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';

class ClipboardScreen extends StatefulWidget {
  const ClipboardScreen({super.key});

  @override
  State<ClipboardScreen> createState() => _ClipboardScreenState();
}

class _ClipboardScreenState extends State<ClipboardScreen> {
  bool _syncing = false;

  Future<void> _requestAndEnableClipboard(AppState state) async {
    final authorizedDevices = state.connectedDevices
        .where((d) => d.isPaired && d.clipboardAllowed)
        .map((d) => d.name)
        .toList();

    final approved = await showLocoBlurDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enable Clipboard Sync?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Clipboard synchronization shares copied text with your authorized connected devices over encrypted sessions.',
            ),
            const SizedBox(height: 12),
            Text(
              authorizedDevices.isEmpty
                  ? 'No paired devices are currently authorized for clipboard sync.'
                  : 'Authorized devices: ${authorizedDevices.join(", ")}',
              style: Theme.of(ctx).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            const Text(
              'Privacy: Clipboard data is never stored on disk by default, is only sent to devices you allow, and can be paused or revoked at any time. On Android 10+, clipboard reading only works while LocoShare is in the foreground.',
              style: TextStyle(fontSize: 12.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Decline'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Allow & Enable'),
          ),
        ],
      ),
    );

    if (approved == true) {
      await state.setClipboardSyncEnabled(enabled: true, permissionGranted: true);
    }
  }

  Future<void> _syncNow(AppState state) async {
    setState(() => _syncing = true);
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (text.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Clipboard is empty or contains non-text data.')),
          );
        }
        return;
      }
      await state.syncClipboardNow(text);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Clipboard synced to authorized devices'),
            backgroundColor: LocoColors.success,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final enabled = state.settings.clipboardSyncEnabled &&
        state.settings.clipboardPermissionGranted;
    final paused = state.settings.clipboardPaused;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ListView(
        children: [
          Text('Clipboard', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(
            'Permission-based text synchronization across your authorized devices.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),

          // Main Status Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.secondary,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.content_paste_rounded),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              enabled
                                  ? (paused ? 'Clipboard Sync Paused' : 'Clipboard Sync Active')
                                  : 'Clipboard Sync Disabled',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              enabled
                                  ? 'Explicit user permission granted • ${state.clipboardStatusText}'
                                  : 'Requires explicit user permission to enable',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: enabled,
                        onChanged: (v) {
                          if (v) {
                            _requestAndEnableClipboard(state);
                          } else {
                            state.setClipboardSyncEnabled(
                              enabled: false,
                              permissionGranted: false,
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  if (enabled) ...[
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        LocoLoadingButton(
                          label: 'Sync Clipboard',
                          loadingLabel: 'Syncing...',
                          icon: Icons.sync_rounded,
                          isLoading: _syncing,
                          enabled: !paused,
                          onPressed: () => _syncNow(state),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => state.toggleClipboardPaused(!paused),
                          icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                          label: Text(paused ? 'Resume' : 'Pause'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Per-device permissions
          Text('Device Clipboard Permissions', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (state.devices.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No devices discovered yet. Connect a device on the same network.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < state.devices.length; i++) ...[
                    SwitchListTile(
                      secondary: Icon(
                        deviceTypeIcon(state.devices[i].deviceType, state.devices[i].platform),
                      ),
                      title: Text(state.devices[i].name),
                      subtitle: Text(state.devices[i].isOnline ? 'Online' : 'Offline'),
                      value: state.devices[i].clipboardAllowed,
                      onChanged: enabled
                          ? (v) => state.toggleDeviceClipboardAllowed(state.devices[i].id, v)
                          : null,
                    ),
                    if (i < state.devices.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 18),

          // Recent Sync History (in-memory only)
          Text('Session Sync Activity', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (state.clipboardHistory.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No clipboard items synced in this session.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < state.clipboardHistory.length; i++) ...[
                    ListTile(
                      leading: Icon(
                        state.clipboardHistory[i].isIncoming
                            ? Icons.call_received_rounded
                            : Icons.call_made_rounded,
                        size: 20,
                      ),
                      title: Text(
                        state.clipboardHistory[i].content,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${state.clipboardHistory[i].isIncoming ? "From" : "Sent by"} ${state.clipboardHistory[i].sourceDeviceName} • ${formatRelativeTime(state.clipboardHistory[i].timestamp)}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(text: state.clipboardHistory[i].content),
                          );
                        },
                      ),
                    ),
                    if (i < state.clipboardHistory.length - 1) const Divider(height: 1),
                  ],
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
