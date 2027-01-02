import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';
import '../services/network_service.dart';
import '../services/update_service.dart';
import '../services/win32_native_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/common_widgets.dart';
import '../widgets/side_popup_overlay.dart';
import '../widgets/in_app_file_viewer.dart';
import 'clipboard_screen.dart';
import 'device_media_screen.dart';
import 'devices_screen.dart';
import 'file_manager_screen.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'hub_screen.dart';
import 'notifications_screen.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';
import 'transfer_status_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with TrayListener, WindowListener, WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  static const _navItems = [
    (label: 'Home', icon: Icons.home_outlined, activeIcon: Icons.home_rounded),
    (label: 'History', icon: Icons.history_rounded, activeIcon: Icons.history_rounded),
    (label: 'Devices', icon: Icons.devices_outlined, activeIcon: Icons.devices_rounded),
    (label: 'Hub', icon: Icons.hub_outlined, activeIcon: Icons.hub_rounded),
    (label: 'Clipboard', icon: Icons.content_paste_outlined, activeIcon: Icons.content_paste_rounded),
    (label: 'Settings', icon: Icons.settings_outlined, activeIcon: Icons.settings_rounded),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = context.read<AppState>();
    state.uiIncomingTransferPrompt = _handleIncomingPrompt;
    state.uiFileConflictPrompt = _handleConflictPrompt;
    state.uiIncomingCallPrompt = _handleIncomingCallPrompt;
    state.uiIncomingAccepted = (record) {
      if (!mounted) return;
      TransferStatusScreen.open(
        context,
        transferId: record.id,
        fallbackRecord: record,
      );
    };

    if (Platform.isWindows) {
      trayManager.addListener(this);
      windowManager.addListener(this);
      state.platform.initWindowsTray(
        onShow: () async {
          await windowManager.show();
          await windowManager.focus();
        },
        onExit: () async {
          await _performGracefulExit();
        },
      );
    }

    // Silent real-time GitHub Releases update check 4s after launch (ATONIX pattern)
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) {
        UpdateService.checkAndPrompt(context, silent: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isWindows) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final appState = context.read<AppState>();
    appState.handleAppLifecycleChange(state);
    if (state == AppLifecycleState.resumed) {
      appState.checkClipboardOnForeground();
      appState.refreshAndroidPermissions();
      appState.refreshWindowsPermissions();
    }
  }

  @override
  void onTrayIconMouseDown() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() async {
    await trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'show') {
      await windowManager.show();
      await windowManager.focus();
    } else if (menuItem.key == 'toggle_bg') {
      if (mounted) {
        await context.read<AppState>().toggleBackgroundWork();
      }
    } else if (menuItem.key == 'exit') {
      await _performGracefulExit();
    }
  }

  @override
  void onWindowClose() async {
    final state = context.read<AppState>();
    // BUG-003: Never kill the process while a remote control, mirror, call,
    // or file transfer session is active — keep it alive in the system tray!
    if (state.settings.minimizeToTray || state.hasOngoingSession) {
      await windowManager.hide();
      if (state.hasOngoingSession) {
        unawaited(
          state.platform.showNotification(
            title: 'LocoShare Running in Background',
            body: 'Active session kept alive in the system tray.',
            enabled: true,
          ),
        );
      }
    } else {
      await _performGracefulExit();
    }
  }

  Future<void> _performGracefulExit() async {
    final state = context.read<AppState>();
    state.beginExitSequence();
    // Tear down native windows, sockets & tray in parallel with zero TCP FIN delay
    unawaited(Win32NativeService.closeMirrorWindow());
    unawaited(Win32NativeService.hideDesktopPopup());
    state.network.forceCloseFast();
    unawaited(trayManager.destroy().catchError((_) {}));
    await Future<void>.delayed(const Duration(milliseconds: 240));
    exit(0);
  }

  Future<bool> _handleIncomingCallPrompt(DeviceInfoModel peer) async {
    if (!mounted) return false;
    final res = await showLocoBlurDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: LocoColors.success.withValues(alpha: 0.16),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.call_rounded, color: LocoColors.success, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Incoming Voice Call'),
                  Text(
                    peer.name,
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
        content: const Text(
          'Answer to speak and hear via encrypted LAN audio using your microphone & speaker.',
        ),
        actions: [
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: LocoColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(false),
            icon: const Icon(Icons.call_end_rounded, size: 18),
            label: const Text('Decline'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: LocoColors.success,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.call_rounded, size: 18),
            label: const Text('Answer'),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<bool> _handleIncomingPrompt(IncomingTransferPrompt prompt) async {
    if (!mounted) return false;
    final state = context.read<AppState>();
    final res = await showModalBottomSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const LocoLogo(size: 26),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Incoming File Transfer',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '${prompt.sender.name} (${prompt.sender.ipAddress}) wants to send "${prompt.fileName}" (${formatBytes(prompt.fileSize)}).',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.secondary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Fingerprint: ${prompt.sender.fingerprint}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Accept'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Decline'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: () {
                    state.updateShowSidePopups(false);
                    Navigator.pop(ctx, false);
                  },
                  child: const Text('Turn off pop-ups'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return res ?? false;
  }

  Future<FileConflictAction> _handleConflictPrompt(FileConflictPrompt prompt) async {
    if (!mounted) return FileConflictAction.rename;
    final res = await showModalBottomSheet<FileConflictAction>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).cardTheme.color,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'File Already Exists',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              Text(
                '"${prompt.fileName}" already exists in your receive folder.',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, FileConflictAction.rename),
                  child: const Text('Rename & Keep Both'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx, FileConflictAction.replace),
                  child: const Text('Replace Existing'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx, FileConflictAction.skip),
                  child: const Text('Skip File'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return res ?? FileConflictAction.rename;
  }

  void _showConnectDialog(BuildContext context) {
    final state = context.read<AppState>();
    final codeCtrl = TextEditingController();
    final ipCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: NetworkService.defaultTcpPort.toString());
    int tab = 0; // 0: Devices, 1: Scan, 2: PIN / IP
    bool isPairing = false;
    String? errorMsg;
    final isMobileSheet = MediaQuery.of(context).size.width < 640;

    Widget buildSheetContent(BuildContext ctx, StateSetter setLocal) {
      final accent = Theme.of(ctx).colorScheme.primary;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final onSurface = Theme.of(ctx).colorScheme.onSurface;
      final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
          ? Colors.white
          : LocoColors.mainText;
      final qrPayload = state.network.buildQrPayload();

      Widget segmentTab(int index, String label, IconData icon) {
        final active = tab == index;
        return Expanded(
          child: InkWell(
            onTap: () => setLocal(() {
              tab = index;
              errorMsg = null;
            }),
            borderRadius: BorderRadius.circular(11),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 40,
              decoration: BoxDecoration(
                color: active ? accent : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: active ? onAccent : onSurface.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: active ? onAccent : onSurface.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      Widget buildDeviceRow(DeviceInfoModel d) {
        final resolved = resolveBrandForDevice(d);
        final statusColor = d.isOnline ? LocoColors.success : onSurface.withValues(alpha: 0.55);
        return ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? [
                        Color.lerp(const Color(0xFF141820), accent, 0.14)!,
                        const Color(0xFF10131A),
                      ]
                    : [
                        Color.lerp(Colors.white, accent, 0.16)!,
                        Color.lerp(Colors.white, accent, 0.04)!,
                      ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: d.isOnline
                    ? accent.withValues(alpha: 0.45)
                    : Theme.of(ctx).dividerColor,
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  right: 12,
                  bottom: -24,
                  child: Opacity(
                    opacity: isDark ? 0.07 : 0.06,
                    child: const LocoLogo(size: 100),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 58,
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: accent.withValues(alpha: 0.30),
                          ),
                        ),
                        child: DeviceBrandLogo(
                          brand: resolved,
                          width: 42,
                          height: 32,
                          color: isDark ? Colors.white : LocoColors.mainText,
                          fallbackDeviceType: d.deviceType,
                          fallbackPlatform: d.platform,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              d.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontSize: 15),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: d.isPaired ? statusColor : accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    d.isPaired
                                        ? '${resolved.displayName} • ${d.isOnline ? "Connected" : "Offline"}'
                                        : 'Nearby • Code ${d.discoveryCode}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: d.isPaired ? statusColor : onSurface.withValues(alpha: 0.7),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 38,
                        child: !d.isPaired
                            ? ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                                ),
                                onPressed: () async {
                                  await state.connectAndPair(
                                    ip: d.ipAddress,
                                    port: d.port,
                                    method: 'LAN Discovery',
                                  );
                                  if (ctx.mounted) Navigator.pop(ctx);
                                },
                                child: const Text('Pair', style: TextStyle(fontSize: 13)),
                              )
                            : (d.isOnline
                                ? OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 14),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      state.openDeviceDetails(d.id);
                                    },
                                    child: const Text('Manage', style: TextStyle(fontSize: 13)),
                                  )
                                : ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 14),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                                    ),
                                    onPressed: () async {
                                      await state.reconnectDevice(d.id);
                                    },
                                    child: const Text('Connect', style: TextStyle(fontSize: 13)),
                                  )),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isMobileSheet) ...[
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: onSurface.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ],
          // Clean, never-truncated header
          Row(
            children: [
              const LocoLogo(size: 28),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Connect Device',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontSize: 20),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded, size: 22),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Single-row uniform 3-segment pill tab bar (never wraps unevenly!)
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: onSurface.withValues(alpha: isDark ? 0.08 : 0.06),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                segmentTab(0, 'Devices', Icons.devices_rounded),
                const SizedBox(width: 4),
                segmentTab(1, 'Scan QR', Icons.qr_code_rounded),
                const SizedBox(width: 4),
                segmentTab(2, 'PIN / IP', Icons.pin_rounded),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Tab body
          if (tab == 0) ...[
            Builder(
              builder: (_) {
                final list = [...state.devices, ...state.nearbyDevices];
                if (list.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                    decoration: BoxDecoration(
                      color: onSurface.withValues(alpha: 0.04),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Theme.of(ctx).dividerColor),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.radar_rounded, size: 32, color: onSurface.withValues(alpha: 0.45)),
                        const SizedBox(height: 8),
                        Text(
                          'No nearby or paired devices yet.\nUse Scan QR or PIN / IP to connect.',
                          textAlign: TextAlign.center,
                          style: Theme.of(ctx).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  );
                }
                return ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => buildDeviceRow(list[i]),
                  ),
                );
              },
            ),
          ] else if (tab == 1) ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Theme.of(ctx).dividerColor),
                ),
                child: QrImageView(
                  data: qrPayload,
                  version: QrVersions.auto,
                  size: 184,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'PIN Code: ${state.network.discoveryCode}',
                  style: TextStyle(fontSize: 13.5, color: isDark ? Colors.white : LocoColors.mainText),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Scan this QR code from another device running LocoShare.',
              textAlign: TextAlign.center,
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            if (Platform.isAndroid) ...[
              const SizedBox(height: 14),
              SizedBox(
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    state.openReceive();
                  },
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                  label: const Text('Open Camera Scanner'),
                ),
              ),
            ],
          ] else ...[
            TextField(
              controller: codeCtrl,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: '4-Digit Discovery Code (same Wi-Fi)',
                hintText: 'e.g. 8427',
                counterText: '',
                prefixIcon: Icon(Icons.pin_outlined),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: ipCtrl,
                    decoration: const InputDecoration(
                      labelText: 'IP Address',
                      hintText: '192.168.1.25',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 1,
                  child: TextField(
                    controller: portCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Port'),
                  ),
                ),
              ],
            ),
            if (errorMsg != null) ...[
              const SizedBox(height: 10),
              Text(errorMsg!, style: const TextStyle(color: LocoColors.error, fontSize: 12.5)),
            ],
            const SizedBox(height: 16),
            LocoLoadingButton(
              label: 'Pair Device',
              loadingLabel: 'Pairing...',
              isLoading: isPairing,
              height: 48,
              width: double.infinity,
              backgroundColor: accent,
              foregroundColor: onAccent,
              onPressed: () async {
                setLocal(() {
                  isPairing = true;
                  errorMsg = null;
                });
                try {
                  final code = codeCtrl.text.trim();
                  String targetIp = ipCtrl.text.trim();
                  int targetPort = int.tryParse(portCtrl.text.trim()) ?? NetworkService.defaultTcpPort;
                  String method = 'Manual IP';
                  if (code.length == 4) {
                    final found = await state.resolveDeviceByDiscoveryCode(code);
                    if (found == null) {
                      throw StateError(
                        'No device found on LAN with code $code. Check that both devices are on the same Wi-Fi and open.',
                      );
                    }
                    targetIp = found.ipAddress;
                    targetPort = found.port;
                    method = '4-Digit Code';
                  } else if (targetIp.isEmpty) {
                    throw StateError('Enter a 4-digit code or an IP address.');
                  }
                  final paired = await state.connectAndPair(
                    ip: targetIp,
                    port: targetPort,
                    method: method,
                  );
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Paired with ${paired.name}'),
                        backgroundColor: LocoColors.success,
                      ),
                    );
                  }
                } catch (e) {
                  setLocal(() {
                    isPairing = false;
                    errorMsg = e.toString();
                  });
                }
              },
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 40,
            child: TextButton(
              onPressed: () {
                state.updateShowSidePopups(false);
                Navigator.pop(ctx);
              },
              child: Text(
                'Turn off pop-ups',
                style: TextStyle(
                  fontSize: 13,
                  color: onSurface.withValues(alpha: 0.68),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (isMobileSheet) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Theme.of(context).cardTheme.color,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                14,
                18,
                16 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: SingleChildScrollView(child: buildSheetContent(ctx, setLocal)),
            ),
          ),
        ),
      );
      return;
    }

    showLocoBlurDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
          contentPadding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(child: buildSheetContent(ctx, setLocal)),
          ),
        ),
      ),
    );
  }

  Widget _buildUnifiedHeader(BuildContext context, AppState state, bool isDesktop) {
    final canGoBack = state.currentRoute != AppRoute.home;
    final callPeer = state.activeCallPeer;
    final accent = Theme.of(context).colorScheme.primary;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(isDesktop ? 28 : 14, isDesktop ? 14 : 10, isDesktop ? 28 : 14, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: isDesktop
            ? null
            : Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.55)),
              ),
      ),
      child: Row(
        children: [
          if (!isDesktop)
            IconButton(
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              icon: const _ReferenceMenuIcon(),
              tooltip: 'Open navigation menu',
            ),
          if (canGoBack) ...[
            IconButton(
              onPressed: state.goBackToTab,
              icon: const Icon(Icons.arrow_back_rounded),
              tooltip: 'Back',
            ),
            const SizedBox(width: 4),
          ],
          if (!isDesktop) ...[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hello', style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12.5)),
                  Text(
                    state.settings.deviceName,
                    style: Theme.of(context).textTheme.titleLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ] else ...[
            Expanded(
              child: Align(
                alignment: Alignment.center,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: InkWell(
                    onTap: () => _showQuickSearch(context, state),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardTheme.color,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Theme.of(context).dividerColor),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.search_rounded, size: 18, color: Theme.of(context).textTheme.bodyMedium?.color),
                          const SizedBox(width: 8),
                          Text(
                            'Search files, devices, and transfers...',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (callPeer != null) ...[
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: accent),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.call_rounded, size: 16, color: LocoColors.success),
                  const SizedBox(width: 6),
                  Text('Call: ${callPeer.name}', style: const TextStyle(fontSize: 13)),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: state.toggleCallMute,
                    icon: Icon(state.isCallMuted ? Icons.mic_off_rounded : Icons.mic_rounded, size: 17),
                    tooltip: state.isCallMuted ? 'Unmute' : 'Mute',
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: state.endVoiceCall,
                    icon: const Icon(Icons.call_end_rounded, size: 17, color: LocoColors.error),
                    tooltip: 'End Call',
                  ),
                ],
              ),
            ),
          ],
          if (!isDesktop) ...[
            _TransferCountCircle(
              state: state,
              onTap: () => _openActiveOrHistory(context, state),
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: () => _showQuickSearch(context, state),
              icon: const Icon(Icons.search_rounded),
              tooltip: 'Search',
            ),
          ],
        ],
      ),
    );
  }

  void _showQuickSearch(BuildContext context, AppState state) {
    showLocoBlurDialog(
      context: context,
      builder: (ctx) {
        String query = '';
        return StatefulBuilder(
          builder: (ctx, setState) {
            final matchingDevices = state.devices
                .where((d) => d.name.toLowerCase().contains(query.toLowerCase()))
                .toList();
            final matchingHistory = state.history
                .where((h) => h.fileName.toLowerCase().contains(query.toLowerCase()))
                .take(5)
                .toList();
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: const Text('Search LocoShare'),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Search devices or transfer history...',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                      onChanged: (v) => setState(() => query = v),
                    ),
                    const SizedBox(height: 12),
                    if (matchingDevices.isEmpty && matchingHistory.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No matching devices or files.'),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final d in matchingDevices)
                              ListTile(
                                leading: Icon(deviceTypeIcon(d.deviceType, d.platform)),
                                title: Text(d.name),
                                subtitle: Text(d.ipAddress),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  state.openDeviceDetails(d.id);
                                },
                              ),
                            for (final h in matchingHistory)
                              ListTile(
                                leading: FileCategoryBadge(fileName: h.fileName, size: 32),
                                title: Text(h.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text('${formatBytes(h.fileSize)} • ${h.peerDeviceName}'),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  showInAppFileViewer(
                                    context,
                                    filePath: h.filePath,
                                    fileName: h.fileName,
                                    fileSize: h.fileSize,
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildBody(AppState state) {
    switch (state.currentRoute) {
      case AppRoute.home:
        return HomeScreen(
          onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
          onAddDevice: () => _showConnectDialog(context),
        );
      case AppRoute.history:
        return const HistoryScreen();
      case AppRoute.devices:
        return DevicesScreen(onAddDevice: () => _showConnectDialog(context));
      case AppRoute.hub:
        return const HubScreen();
      case AppRoute.clipboard:
        return const ClipboardScreen();
      case AppRoute.settings:
        return const SettingsScreen();
      case AppRoute.send:
        return SendScreen(onAddDevice: () => _showConnectDialog(context));
      case AppRoute.receive:
        return const ReceiveScreen();
      case AppRoute.deviceDetails:
        return const DeviceDetailsScreen();
      case AppRoute.mediaBrowser:
        return const DeviceMediaScreen();
      case AppRoute.fileManager:
        return FileManagerScreen(onOpenConnect: () => _showConnectDialog(context));
      case AppRoute.transferStatus:
        return TransferStatusScreen(
          transferId: state.activeTransferStatusId ?? '',
          fallbackRecord: state.activeTransferFallback,
        );
      case AppRoute.notifications:
        return const NotificationsScreen();
    }
  }

  Widget _buildDesktopIconRail(AppState state) {
    final soft = Theme.of(context).colorScheme.secondary;

    int topActiveIndex = -1;
    if (state.currentRoute == AppRoute.home) {
      topActiveIndex = 0;
    } else if (state.currentRoute == AppRoute.devices ||
        state.currentRoute == AppRoute.deviceDetails ||
        state.currentRoute == AppRoute.fileManager) {
      topActiveIndex = 1;
    } else if (state.currentRoute == AppRoute.hub) {
      topActiveIndex = 2;
    } else if (state.currentRoute == AppRoute.clipboard) {
      topActiveIndex = 3;
    } else if (state.currentRoute == AppRoute.notifications) {
      topActiveIndex = 4;
    } else if (state.currentRoute == AppRoute.settings) {
      topActiveIndex = 5;
    }

    const double itemHeight = 62.0;

    Widget railItem({
      required IconData icon,
      required String label,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 68,
            height: 56,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: active
                      ? Theme.of(context).colorScheme.onSurface
                      : Theme.of(context).textTheme.bodyMedium?.color,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: active
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).textTheme.bodyMedium?.color,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 14, 0, 14),
      width: 84,
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Theme.of(context).dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          const SizedBox(height: 16),
          InkWell(
            onTap: () => showSettingsModal(context),
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                children: [
                  const LocoLogo(size: 38),
                  const SizedBox(height: 4),
                  Text(
                    state.settings.deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10.5),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: 84,
            height: itemHeight * 6,
            child: Stack(
              children: [
                if (topActiveIndex >= 0)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    left: 8,
                    top: topActiveIndex * itemHeight + 3,
                    width: 68,
                    height: 56,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: soft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                Column(
                  children: [
                    railItem(
                      icon: Icons.home_rounded,
                      label: 'Home',
                      active: topActiveIndex == 0,
                      onTap: () => state.navigateToTab(0),
                    ),
                    railItem(
                      icon: Icons.devices_rounded,
                      label: 'Devices',
                      active: topActiveIndex == 1,
                      onTap: () => state.navigateToTab(2),
                    ),
                    railItem(
                      icon: Icons.hub_outlined,
                      label: 'Hub',
                      active: topActiveIndex == 2,
                      onTap: () => state.navigateToTab(3),
                    ),
                    railItem(
                      icon: Icons.content_paste_rounded,
                      label: 'Clipboard',
                      active: topActiveIndex == 3,
                      onTap: () => state.navigateToTab(4),
                    ),
                    railItem(
                      icon: state.activePhoneNotifications.isNotEmpty
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_outlined,
                      label: state.activePhoneNotifications.isNotEmpty
                          ? 'Alerts (${state.activePhoneNotifications.length})'
                          : 'Alerts',
                      active: topActiveIndex == 4,
                      onTap: () => state.openNotifications(),
                    ),
                    railItem(
                      icon: Icons.settings_outlined,
                      label: 'Settings',
                      active: false,
                      onTap: () => showSettingsModal(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
          Center(
            child: _TransferCountCircle(
              state: state,
              onTap: () => _openActiveOrHistory(context, state),
            ),
          ),
          const SizedBox(height: 10),
          railItem(
            icon: Icons.help_outline_rounded,
            label: 'Help',
            active: false,
            onTap: () => _showHelpDialog(context),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  void _openActiveOrHistory(BuildContext context, AppState state) {
    final active = state.activeTransfers;
    if (active.isNotEmpty) {
      TransferStatusScreen.open(
        context,
        transferId: active.first.id,
        fallbackRecord: active.first,
      );
    } else {
      state.navigateToTab(1);
    }
  }

  void _showHelpDialog(BuildContext context) {
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Row(
          children: [
            LocoLogo(size: 32),
            SizedBox(width: 10),
            Text('LocoShare Help'),
          ],
        ),
        content: const SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('• Connect Devices: Open Devices or Connect to pair via QR code, 4-digit code, or LAN discovery.'),
              SizedBox(height: 8),
              Text('• Screen Mirror: Open File Manager / Device Details and tap Screen Mirroring, then approve on your phone.'),
              SizedBox(height: 8),
              Text('• Call from PC: Click Call on a connected phone to dial any phone number directly through your mobile.'),
              SizedBox(height: 8),
              Text('• Clipboard Sync: Enable Clipboard Sync to copy on PC and auto-sync to authorized devices.'),
              SizedBox(height: 12),
              Text('LocoShare by Narotech India • v27.01.05'),
            ],
          ),
        ),
        actions: [
          ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it')),
        ],
      ),
    );
  }

  Widget _buildDrawerContent(AppState state) {
    final soft = Theme.of(context).colorScheme.secondary;
    final accent = Theme.of(context).colorScheme.primary;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Row(
              children: [
                const LocoLogo(size: 40),
                const SizedBox(width: 12),
                Text('LocoShare', style: Theme.of(context).textTheme.titleLarge),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _navItems.length,
              itemBuilder: (context, index) {
                final item = _navItems[index];
                final active = state.navIndex == index &&
                    state.currentRoute != AppRoute.send &&
                    state.currentRoute != AppRoute.receive;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Container(
                    decoration: BoxDecoration(
                      color: active ? soft : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      leading: Icon(active ? item.activeIcon : item.icon),
                      title: Text(item.label),
                      onTap: () {
                        state.navigateToTab(index);
                        Navigator.of(context).pop();
                      },
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            leading: CircleAvatar(
              backgroundColor: accent,
              foregroundColor: LocoColors.mainText,
              child: Text(
                state.settings.deviceName.isNotEmpty
                    ? state.settings.deviceName[0].toUpperCase()
                    : 'L',
              ),
            ),
            title: Text(state.settings.deviceName, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(state.localPlatform, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12)),
            onTap: () {
              state.navigateToTab(5);
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isDesktop = MediaQuery.of(context).size.width >= 840;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final body = AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      child: KeyedSubtree(
        key: ValueKey('${state.currentRoute.name}_${state.selectedDeviceId}'),
        child: _buildBody(state),
      ),
    );

    final activeCall = state.activePhoneCall;
    final bodyWithHeader = Column(
      children: [
        _buildUnifiedHeader(context, state, isDesktop),
        if (activeCall != null && (!Platform.isWindows || activeCall.status != 'Ringing'))
          Container(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Theme.of(context).colorScheme.primary,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.call_rounded, color: LocoColors.success, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${activeCall.number} • ${activeCall.status}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        state.btAudioActive
                            ? 'Via ${activeCall.peerName} • Built-in BT HFP Audio Active'
                            : 'Via ${activeCall.peerName} • ${state.btHfpStatus}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (Platform.isWindows) ...[
                  IconButton(
                    tooltip: state.btAudioMuted ? 'Unmute PC Mic' : 'Mute PC Mic',
                    onPressed: () => state.toggleBtAudioMute(),
                    icon: Icon(
                      state.btAudioMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                      color: state.btAudioMuted ? LocoColors.error : LocoColors.success,
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                if (activeCall.status == 'Ringing') ...[
                  ElevatedButton(
                    onPressed: () => state.answerActivePhoneCall(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: LocoColors.success,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: const Text('Answer'),
                  ),
                  const SizedBox(width: 8),
                ],
                ElevatedButton(
                  onPressed: () => state.endActivePhoneCall(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: LocoColors.error,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: const Text('End'),
                ),
              ],
            ),
          ),
        Expanded(child: body),
      ],
    );

    return PopScope(
      canPop: state.currentRoute == AppRoute.home && state.navIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        state.goBackToTab();
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawerEnableOpenDragGesture: true,
        drawerEdgeDragWidth: 90,
        drawer: isDesktop
            ? null
            : Drawer(
                backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                child: _buildDrawerContent(state),
              ),
        body: Stack(
          children: [
            isDesktop
                ? Row(
                    children: [
                      _buildDesktopIconRail(state),
                      Expanded(child: bodyWithHeader),
                    ],
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragEnd: (details) {
                      if ((details.primaryVelocity ?? 0) > 300) {
                        _scaffoldKey.currentState?.openDrawer();
                      }
                    },
                    child: SafeArea(child: bodyWithHeader),
                  ),
            // Persistent live incoming LAN voice call card with real Answer & Decline buttons
            if (state.incomingCallPeer != null)
              Positioned(
                top: isDesktop ? 18 : 66,
                left: 16,
                right: 16,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Material(
                      color: Theme.of(context).cardTheme.color,
                      elevation: 16,
                      borderRadius: BorderRadius.circular(22),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: LocoColors.success, width: 1.8),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: LocoColors.success.withValues(alpha: 0.16),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.ring_volume_rounded, color: LocoColors.success),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Incoming Voice Call',
                                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                              color: LocoColors.success,
                                            ),
                                      ),
                                      Text(
                                        state.incomingCallPeer!.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context).textTheme.titleLarge,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: SizedBox(
                                    height: 44,
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: LocoColors.error,
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () => state.respondToIncomingCall(false),
                                      icon: const Icon(Icons.call_end_rounded, size: 18),
                                      label: const Text('Decline'),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: SizedBox(
                                    height: 44,
                                    child: ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: LocoColors.success,
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () => state.respondToIncomingCall(true),
                                      icon: const Icon(Icons.call_rounded, size: 18),
                                      label: const Text('Answer'),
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
              ),
            const SidePopupOverlay(),
          ],
        ),
      ),
    );
  }
}

class _TransferCountCircle extends StatelessWidget {
  final AppState state;
  final VoidCallback onTap;

  const _TransferCountCircle({required this.state, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final active = state.activeTransfers;
    final count = active.length;
    final hasActive = count > 0;
    final accent = Theme.of(context).colorScheme.primary;
    final isSending = hasActive && active.first.direction == TransferDirection.sent;
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : LocoColors.mainText;

    return Tooltip(
      message: hasActive
          ? '$count active transfer(s) — tap to view'
          : 'No active transfers — tap for History',
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 40,
          height: 40,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: hasActive ? accent : Theme.of(context).cardTheme.color,
              border: Border.all(
                color: hasActive ? accent : Theme.of(context).dividerColor,
                width: 1.2,
              ),
            ),
            child: Center(
              child: hasActive
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isSending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                          size: 13,
                          color: onAccent,
                        ),
                        Text(
                          '$count',
                          style: TextStyle(fontSize: 12.5, color: onAccent),
                        ),
                      ],
                    )
                  : Text(
                      '0',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReferenceMenuIcon extends StatelessWidget {
  const _ReferenceMenuIcon();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: 22,
      height: 18,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: 22, height: 2.4, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          Container(width: 15, height: 2.4, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          Container(width: 19, height: 2.4, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        ],
      ),
    );
  }
}
