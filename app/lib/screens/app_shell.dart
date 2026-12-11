import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';
import '../services/network_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';
import 'clipboard_screen.dart';
import 'device_media_screen.dart';
import 'devices_screen.dart';
import 'history_screen.dart';
import 'home_screen.dart';
import 'hub_screen.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';
import '../widgets/in_app_file_viewer.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with TrayListener, WindowListener {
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
    final state = context.read<AppState>();
    state.uiIncomingTransferPrompt = _handleIncomingPrompt;
    state.uiFileConflictPrompt = _handleConflictPrompt;

    if (Platform.isWindows) {
      trayManager.addListener(this);
      windowManager.addListener(this);
      state.platform.initWindowsTray(
        onShow: () async {
          await windowManager.show();
          await windowManager.focus();
        },
        onExit: () async {
          await windowManager.destroy();
        },
      );
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) {
      trayManager.removeListener(this);
      windowManager.removeListener(this);
    }
    super.dispose();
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
    } else if (menuItem.key == 'exit') {
      await windowManager.destroy();
    }
  }

  @override
  void onWindowClose() async {
    final state = context.read<AppState>();
    if (state.settings.minimizeToTray) {
      await windowManager.hide();
    } else {
      await windowManager.destroy();
    }
  }

  Future<bool> _handleIncomingPrompt(IncomingTransferPrompt prompt) async {
    if (!mounted) return false;
    final res = await showLocoBlurDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Incoming File Transfer'),
        content: Text(
          '${prompt.sender.name} (${prompt.sender.ipAddress}) wants to send "${prompt.fileName}" (${formatBytes(prompt.fileSize)}).\n\nFingerprint: ${prompt.sender.fingerprint}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Decline'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  Future<FileConflictAction> _handleConflictPrompt(FileConflictPrompt prompt) async {
    if (!mounted) return FileConflictAction.rename;
    final res = await showLocoBlurDialog<FileConflictAction>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('File Already Exists'),
        content: Text('"${prompt.fileName}" already exists in your receive folder.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, FileConflictAction.skip),
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, FileConflictAction.replace),
            child: const Text('Replace'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, FileConflictAction.rename),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    return res ?? FileConflictAction.rename;
  }

  void _showAddDeviceDialog(BuildContext context) {
    final state = context.read<AppState>();
    final codeCtrl = TextEditingController();
    final ipCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: NetworkService.defaultTcpPort.toString());
    bool isPairing = false;
    String? errorMsg;

    showLocoBlurDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          return AlertDialog(
            title: const Text('Add Device'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Enter 4-digit discovery code (same Wi-Fi):'),
                  const SizedBox(height: 8),
                  TextField(
                    controller: codeCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 4,
                    decoration: const InputDecoration(
                      hintText: 'e.g. 8427',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Or connect by IP & Port:'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: ipCtrl,
                          decoration: const InputDecoration(hintText: '192.168.1.25'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 1,
                        child: TextField(
                          controller: portCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(hintText: '47778'),
                        ),
                      ),
                    ],
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMsg!,
                      style: const TextStyle(color: LocoColors.error, fontSize: 12.5),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isPairing ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              LocoLoadingButton(
                label: 'Pair Device',
                loadingLabel: 'Pairing...',
                isLoading: isPairing,
                height: 42,
                onPressed: () async {
                  setState(() {
                    isPairing = true;
                    errorMsg = null;
                  });
                  try {
                    final code = codeCtrl.text.trim();
                    String targetIp = ipCtrl.text.trim();
                    int targetPort = int.tryParse(portCtrl.text.trim()) ?? NetworkService.defaultTcpPort;
                    String method = 'Manual IP';

                    if (code.length == 4) {
                      final found = state.findByDiscoveryCode(code);
                      if (found == null) {
                        throw StateError('No device found on LAN with code $code');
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
                    setState(() {
                      isPairing = false;
                      errorMsg = e.toString();
                    });
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildUnifiedHeader(BuildContext context, AppState state, bool isDesktop) {
    final canGoBack = state.currentRoute != AppRoute.home;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(isDesktop ? 32 : 14, isDesktop ? 18 : 10, isDesktop ? 32 : 14, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.55)),
        ),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1480),
          child: Row(
            children: [
              if (!isDesktop) ...[
                IconButton(
                  onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  icon: const _ReferenceMenuIcon(),
                  tooltip: 'Open navigation menu',
                ),
              ],
              if (canGoBack) ...[
                IconButton(
                  onPressed: state.goBackToTab,
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Back',
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hello',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13),
                    ),
                    Text(
                      state.settings.deviceName,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontSize: isDesktop ? 22 : 20,
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => _showQuickSearch(context, state),
                icon: const Icon(Icons.search_rounded),
                tooltip: 'Search devices & transfers',
              ),
            ],
          ),
        ),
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
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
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
          onAddDevice: () => _showAddDeviceDialog(context),
        );
      case AppRoute.history:
        return const HistoryScreen();
      case AppRoute.devices:
        return DevicesScreen(onAddDevice: () => _showAddDeviceDialog(context));
      case AppRoute.hub:
        return const HubScreen();
      case AppRoute.clipboard:
        return const ClipboardScreen();
      case AppRoute.settings:
        return const SettingsScreen();
      case AppRoute.send:
        return SendScreen(onAddDevice: () => _showAddDeviceDialog(context));
      case AppRoute.receive:
        return const ReceiveScreen();
      case AppRoute.deviceDetails:
        return const DeviceDetailsScreen();
      case AppRoute.mediaBrowser:
        return const DeviceMediaScreen();
    }
  }

  Widget _buildNavContent(AppState state, {required bool isDrawer}) {
    final soft = Theme.of(context).colorScheme.secondary;
    final accent = Theme.of(context).colorScheme.primary;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Row(
              children: [
                const LocoLogo(size: 32),
                const SizedBox(width: 10),
                Text(
                  'LocoShare',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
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
                  child: AnimatedContainer(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    decoration: BoxDecoration(
                      color: active ? soft : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      leading: Icon(
                        active ? item.activeIcon : item.icon,
                        color: active
                            ? Theme.of(context).colorScheme.onSurface
                            : Theme.of(context).textTheme.bodyMedium?.color,
                      ),
                      title: Text(
                        item.label,
                        style: TextStyle(
                          fontWeight: FontWeight.w400,
                          color: active
                              ? Theme.of(context).colorScheme.onSurface
                              : Theme.of(context).textTheme.bodyMedium?.color,
                        ),
                      ),
                      onTap: () {
                        state.navigateToTab(index);
                        if (isDrawer) Navigator.of(context).pop();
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
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            title: Text(
              state.settings.deviceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              state.localPlatform,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: () {
              state.navigateToTab(5);
              if (isDrawer) Navigator.of(context).pop();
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
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: KeyedSubtree(
        key: ValueKey('${state.currentRoute.name}_${state.selectedDeviceId}'),
        child: _buildBody(state),
      ),
    );

    final bodyWithHeader = Column(
      children: [
        _buildUnifiedHeader(context, state, isDesktop),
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
                child: _buildNavContent(state, isDrawer: true),
              ),
        body: isDesktop
            ? Row(
                children: [
                  Container(
                    width: 232,
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardTheme.color,
                      border: Border(
                        right: BorderSide(color: Theme.of(context).dividerColor),
                      ),
                    ),
                    child: _buildNavContent(state, isDrawer: false),
                  ),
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
          Container(
            width: 22,
            height: 2.4,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
          ),
          Container(
            width: 15,
            height: 2.4,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
          ),
          Container(
            width: 19,
            height: 2.4,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
          ),
        ],
      ),
    );
  }
}
