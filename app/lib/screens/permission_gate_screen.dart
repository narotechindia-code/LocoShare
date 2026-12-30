import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';

/// Mandatory startup permission gate.
/// Users cannot enter LocoShare until all required OS permissions are genuinely granted.
class PermissionGateScreen extends StatefulWidget {
  const PermissionGateScreen({super.key});

  @override
  State<PermissionGateScreen> createState() => _PermissionGateScreenState();
}

class _PermissionGateScreenState extends State<PermissionGateScreen>
    with WidgetsBindingObserver {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final s = context.read<AppState>();
      if (Platform.isAndroid) {
        await s.refreshAndroidPermissions();
      } else if (Platform.isWindows) {
        await s.refreshWindowsPermissions();
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;

    final rows = Platform.isAndroid
        ? <_GateItem>[
            _GateItem(
              title: 'All Files Access',
              subtitle: 'Required to browse & send ZIPs, PDFs, photos and folders',
              granted: state.androidPermissions['allFiles'] == true,
              onGrant: state.openAllFilesPermissionSettings,
            ),
            _GateItem(
              title: 'Notification Access',
              subtitle: 'Required to mirror phone alerts & OTPs to PC',
              granted: state.androidPermissions['notificationListener'] == true,
              onGrant: state.openNotificationListenerSettings,
            ),
            _GateItem(
              title: 'Unrestricted Background Run',
              subtitle: 'Keeps LAN discovery, transfers & calls alive in background',
              granted: state.androidPermissions['batteryOptimization'] == true,
              onGrant: state.openBatteryOptimizationSettings,
            ),
            _GateItem(
              title: 'Phone & Call Control',
              subtitle: 'Detect incoming calls, dialpad & Answer/Decline from PC',
              granted: (state.androidPermissions['phone'] == true) &&
                  (state.androidPermissions['answerPhoneCalls'] == true) &&
                  (state.androidPermissions['callPhone'] == true) &&
                  (state.androidPermissions['callLog'] == true),
              onGrant: state.requestAllAndroidRuntimePermissions,
            ),
            _GateItem(
              title: 'Nearby Wi-Fi, Mic & Notifications',
              subtitle: 'LAN discovery, voice calls & ringing call alerts',
              granted: (state.androidPermissions['nearbyWifi'] == true) &&
                  (state.androidPermissions['microphone'] == true) &&
                  (state.androidPermissions['notifications'] == true),
              onGrant: state.requestAllAndroidRuntimePermissions,
            ),
            _GateItem(
              title: 'Camera Access',
              subtitle: 'Scan QR codes to pair quickly with your PC or phone',
              granted: state.androidPermissions['camera'] == true,
              onGrant: state.requestAllAndroidRuntimePermissions,
            ),
            _GateItem(
              title: 'Remote Control (Accessibility)',
              subtitle: state.androidPermissions['remoteControl'] == true
                  ? 'Active & bound — PC mouse & keyboard control enabled'
                  : 'Optional — enables PC touch, typing & Recents/Home/Back during Screen Mirror',
              granted: state.androidPermissions['remoteControl'] == true,
              optional: true,
              onGrant: state.openAccessibilitySettings,
            ),
          ]
        : <_GateItem>[
            _GateItem(
              title: 'Local Network Firewall',
              subtitle: 'Allows incoming LAN discovery, transfers & screen mirror',
              granted: state.windowsPermissions['firewall'] == true,
              onGrant: state.requestWindowsFirewallRule,
            ),
            _GateItem(
              title: 'Microphone Privacy Access',
              subtitle: 'Required for hands-free LAN & Bluetooth voice calls',
              granted: state.windowsPermissions['microphone'] == true,
              onGrant: () => state.openWindowsSettingsUri('ms-settings:privacy-microphone'),
            ),
            _GateItem(
              title: 'Desktop Toast Notifications',
              subtitle: 'Shows native floating pop-ups matching your theme',
              granted: state.windowsPermissions['notifications'] == true,
              onGrant: state.enableWindowsToastNotifications,
            ),
            _GateItem(
              title: 'Windows Startup Apps',
              subtitle: 'Registers LocoShare in Windows Startup Apps',
              granted: state.windowsPermissions['startup'] == true,
              onGrant: () async {
                await state.updateStartOnBoot(true);
                await state.refreshWindowsPermissions();
              },
            ),
          ];

    final requiredRows = rows.where((r) => !r.optional).toList();
    final grantedCount = requiredRows.where((r) => r.granted).length;
    final allGranted = grantedCount == requiredRows.length;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: soft,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: accent.withValues(alpha: 0.45)),
                        ),
                        child: const LocoLogo(size: 38),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Permissions Required',
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Grant all $grantedCount / ${requiredRows.length} required permissions to enter LocoShare.',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: requiredRows.isEmpty ? 1 : grantedCount / requiredRows.length,
                      minHeight: 7,
                      backgroundColor: soft,
                      color: allGranted ? LocoColors.success : accent,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: Card(
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 14),
                        itemCount: rows.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final item = rows[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(vertical: 6),
                            leading: Icon(
                              item.granted ? Icons.verified_rounded : Icons.lock_outline_rounded,
                              color: item.granted ? LocoColors.success : accent,
                            ),
                            title: Text(item.title),
                            subtitle: Text(item.subtitle),
                            trailing: item.granted
                                ? const Text(
                                    'Granted',
                                    style: TextStyle(color: LocoColors.success),
                                  )
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (item.optional) ...[
                                        Text(
                                          'Optional',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                                .withValues(alpha: 0.55),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      SizedBox(
                                        height: 36,
                                        child: OutlinedButton(
                                          onPressed: () async {
                                            item.onGrant();
                                            await Future<void>.delayed(
                                              const Duration(milliseconds: 500),
                                            );
                                            if (mounted) await _refresh();
                                          },
                                          child: const Text('Grant'),
                                        ),
                                      ),
                                    ],
                                  ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: _checking ? null : _refresh,
                            icon: _checking
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 19),
                            label: Text(_checking ? 'Checking...' : 'Check Again'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton.icon(
                            onPressed: allGranted ? state.markPermissionGatePassed : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: allGranted ? LocoColors.success : accent,
                              foregroundColor: allGranted ? Colors.white : onAccent,
                            ),
                            icon: Icon(
                              allGranted ? Icons.check_circle_rounded : Icons.lock_rounded,
                              size: 19,
                            ),
                            label: Text(
                              allGranted ? 'Enter LocoShare' : 'Grant All to Continue',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GateItem {
  final String title;
  final String subtitle;
  final bool granted;
  final bool optional;
  final VoidCallback onGrant;
  const _GateItem({
    required this.title,
    required this.subtitle,
    required this.granted,
    this.optional = false,
    required this.onGrant,
  });
}
