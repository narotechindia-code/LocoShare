import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';
import '../widgets/screen_mirror_dialog.dart';

class HomeScreen extends StatefulWidget {
  final VoidCallback? onOpenDrawer;
  final VoidCallback onAddDevice;

  const HomeScreen({
    super.key,
    this.onOpenDrawer,
    required this.onAddDevice,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _isDraggingHome = false;
  bool _isDraggingHero = false;
  String? _selectedHeroDeviceId;

  Future<List<PendingTransferFile>> _collectDroppedFiles(DropDoneDetails details) async {
    final dropped = <PendingTransferFile>[];
    for (final xfile in details.files) {
      final path = xfile.path;
      final type = FileSystemEntity.typeSync(path);
      if (type == FileSystemEntityType.file) {
        final f = File(path);
        final name = p.basename(path);
        dropped.add(PendingTransferFile(
          id: const Uuid().v4(),
          name: name,
          path: path,
          size: f.lengthSync(),
          extension: p.extension(name).replaceFirst('.', ''),
        ));
      } else if (type == FileSystemEntityType.directory) {
        await for (final entity in Directory(path).list(recursive: true, followLinks: false)) {
          if (entity is File) {
            final name = p.basename(entity.path);
            dropped.add(PendingTransferFile(
              id: const Uuid().v4(),
              name: name,
              path: entity.path,
              size: entity.lengthSync(),
              extension: p.extension(name).replaceFirst('.', ''),
            ));
          }
        }
      }
    }
    return dropped;
  }

  Future<void> _sendDroppedDirectlyToDevice(
    DropDoneDetails details,
    AppState state,
    DeviceInfoModel target,
  ) async {
    final dropped = await _collectDroppedFiles(details);
    if (dropped.isEmpty) return;
    if (!mounted) return;
    state.showResultToast('Sending ${dropped.length} file(s) directly to ${target.name}...');
    final results = await state.sendPendingFilesTo([target], overrideFiles: dropped);
    if (!mounted) return;
    final ok = results.where((r) => r.status == TransferStatus.completed).length;
    final fail = results.length - ok;
    state.showResultToast(
      fail == 0
          ? 'Sent $ok file(s) to ${target.name}!'
          : '$ok sent, $fail failed sending to ${target.name}.',
      isSuccess: fail == 0,
      isError: fail > 0,
    );
  }

  Future<void> _handleHomeDrop(DropDoneDetails details, AppState state) async {
    final dropped = await _collectDroppedFiles(details);

    if (dropped.isEmpty || !mounted) return;
    state.addPendingFiles(dropped);

    final onlineTargets = state.connectedDevices.where((d) => d.isOnline).toList();
    if (state.autoSendOnDrop && onlineTargets.isNotEmpty) {
      final results = await state.sendPendingFilesTo(onlineTargets);
      if (!mounted) return;
      final ok = results.where((r) => r.status == TransferStatus.completed).length;
      final failed = results.length - ok;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failed == 0
                ? 'Auto-sent $ok file(s) to ${onlineTargets.length} connected device(s)!'
                : '$ok sent, $failed failed.',
          ),
          backgroundColor: failed == 0 ? LocoColors.success : LocoColors.error,
        ),
      );
    }
  }

  Future<void> _pickFilesForDropBox(AppState state) async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    final added = <PendingTransferFile>[];
    for (final f in result.files) {
      if (f.path == null) continue;
      final ioFile = File(f.path!);
      if (!ioFile.existsSync()) continue;
      added.add(PendingTransferFile(
        id: const Uuid().v4(),
        name: f.name,
        path: f.path!,
        size: ioFile.lengthSync(),
        extension: p.extension(f.name).replaceFirst('.', ''),
      ));
    }
    state.addPendingFiles(added);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isDesktop = MediaQuery.of(context).size.width >= 840;
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final connected = state.connectedDevices;
    final recent = state.history.take(5).toList();
    final pending = state.pendingFiles;

    if (!isDesktop) {
      return _buildMobileHome(context, state, connected, recent, accent, soft);
    }

    final activeDevice = connected
        .where((d) => d.id == _selectedHeroDeviceId)
        .firstOrNull ??
        connected.firstOrNull;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 16, 28, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Theme-native Hero Showcase — dropping files here sends DIRECTLY with zero modal!
              DropTarget(
                onDragEntered: (_) => setState(() => _isDraggingHero = true),
                onDragExited: (_) => setState(() => _isDraggingHero = false),
                onDragDone: (details) {
                  setState(() => _isDraggingHero = false);
                  if (activeDevice != null) {
                    _sendDroppedDirectlyToDevice(details, state, activeDevice);
                  } else {
                    _handleHomeDrop(details, state);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Color.lerp(
                          Theme.of(context).cardTheme.color!,
                          accent,
                          _isDraggingHero
                              ? 0.28
                              : (Theme.of(context).brightness == Brightness.dark ? 0.14 : 0.16),
                        )!,
                        Theme.of(context).cardTheme.color!,
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(26),
                    border: _isDraggingHero ? Border.all(color: accent, width: 2.2) : null,
                    boxShadow: LocoTheme.softShadow(
                      Theme.of(context).brightness == Brightness.dark,
                      elevated: true,
                      accentGlow: _isDraggingHero ? accent : null,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(26),
                    child: Stack(
                      children: [
                        // Translucent company logo watermark
                        Positioned(
                          right: 170,
                          top: -54,
                          child: Opacity(
                            opacity: Theme.of(context).brightness == Brightness.dark ? 0.06 : 0.05,
                            child: const LocoLogo(size: 260),
                          ),
                        ),
                        if (_isDraggingHero && activeDevice != null)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Container(
                                color: accent.withValues(alpha: 0.12),
                                alignment: Alignment.center,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(999),
                                    boxShadow: LocoTheme.softShadow(
                                      Theme.of(context).brightness == Brightness.dark,
                                      accentGlow: accent,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.send_rounded,
                                        size: 18,
                                        color: ThemeData.estimateBrightnessForColor(accent) ==
                                                Brightness.dark
                                            ? Colors.white
                                            : LocoColors.mainText,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Drop to send directly to ${activeDevice.name}',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: ThemeData.estimateBrightnessForColor(accent) ==
                                                  Brightness.dark
                                              ? Colors.white
                                              : LocoColors.mainText,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(26, 18, 26, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Smooth Sliding Device Tabs (Name ●   Name2  |  + Connect to other devices)
                            Row(
                              children: [
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        for (final dev in connected) ...[
                                          Builder(
                                            builder: (_) {
                                              final isSel = activeDevice?.id == dev.id;
                                              final onSurf = Theme.of(context).colorScheme.onSurface;
                                              return InkWell(
                                                onTap: () => setState(() => _selectedHeroDeviceId = dev.id),
                                                borderRadius: BorderRadius.circular(8),
                                                splashColor: Colors.transparent,
                                                highlightColor: Colors.transparent,
                                                child: Padding(
                                                  padding: const EdgeInsets.only(right: 22, top: 4),
                                                  child: Column(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Row(
                                                        mainAxisSize: MainAxisSize.min,
                                                        children: [
                                                          Text(
                                                            dev.name,
                                                            style: TextStyle(
                                                              fontSize: 14.5,
                                                              color: isSel
                                                                  ? onSurf
                                                                  : onSurf.withValues(alpha: 0.62),
                                                            ),
                                                          ),
                                                          if (dev.isOnline) ...[
                                                            const SizedBox(width: 7),
                                                            const CircleAvatar(
                                                              radius: 4,
                                                              backgroundColor: LocoColors.success,
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      const SizedBox(height: 6),
                                                      AnimatedContainer(
                                                        duration: const Duration(milliseconds: 220),
                                                        curve: Curves.easeOutCubic,
                                                        width: isSel ? 28 : 0,
                                                        height: 3.2,
                                                        decoration: BoxDecoration(
                                                          color: accent,
                                                          borderRadius: BorderRadius.circular(999),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        ],
                                        if (connected.isNotEmpty)
                                          Container(
                                            width: 1,
                                            height: 18,
                                            margin: const EdgeInsets.only(right: 12, bottom: 8),
                                            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.22),
                                          ),
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 4),
                                          child: TextButton.icon(
                                            style: TextButton.styleFrom(
                                              minimumSize: const Size(0, 34),
                                              padding: const EdgeInsets.symmetric(horizontal: 10),
                                              foregroundColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.80),
                                            ),
                                            onPressed: widget.onAddDevice,
                                            icon: const Icon(Icons.add_rounded, size: 17),
                                            label: const Text('Connect to other devices', style: TextStyle(fontSize: 13.5)),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                TextButton.icon(
                                  onPressed: () => state.navigateToTab(1),
                                  icon: const Icon(Icons.history_rounded, size: 17),
                                  label: const Text('Transfer History'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              activeDevice?.name ?? state.settings.deviceName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context).textTheme.headlineLarge?.copyWith(fontSize: 32),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                            decoration: BoxDecoration(
                                              color: activeDevice != null
                                                  ? LocoColors.success.withValues(alpha: 0.18)
                                                  : Theme.of(context).cardTheme.color,
                                              borderRadius: BorderRadius.circular(999),
                                              border: Border.all(
                                                color: activeDevice != null
                                                    ? LocoColors.success.withValues(alpha: 0.4)
                                                    : Theme.of(context).dividerColor,
                                              ),
                                            ),
                                            child: Text(
                                              activeDevice != null ? 'Connected' : 'Ready on LAN',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: activeDevice != null
                                                    ? LocoColors.success
                                                    : Theme.of(context).colorScheme.onSurface,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        activeDevice != null
                                            ? '${resolveBrandForDevice(activeDevice).displayName} • ${activeDevice.platform} • ${activeDevice.ipAddress} • Encrypted Session'
                                            : '${state.network.localIp}:${state.network.tcpPort} • Connect a phone or PC to mirror, call, and share',
                                        style: Theme.of(context).textTheme.bodyMedium,
                                      ),
                                      const SizedBox(height: 20),
                                      Wrap(
                                        spacing: 10,
                                        runSpacing: 10,
                                        children: [
                                          ElevatedButton.icon(
                                            onPressed: activeDevice == null
                                                ? widget.onAddDevice
                                                : () async {
                                                    final ok = await state.startViewingScreen(activeDevice);
                                                    if (!context.mounted) return;
                                                    if (ok) {
                                                      if (!Platform.isWindows) {
                                                        await showScreenMirrorDialog(context);
                                                      }
                                                    } else {
                                                      state.showResultToast(
                                                        state.lastScreenMirrorError ??
                                                            'Screen mirror declined or unavailable.',
                                                        isError: true,
                                                      );
                                                    }
                                                  },
                                            icon: const Icon(Icons.screen_share_rounded, size: 18),
                                            label: const Text('Screen Mirror'),
                                          ),
                                          ElevatedButton.icon(
                                            onPressed: () => state.openFileManager(),
                                            icon: const Icon(Icons.folder_open_rounded, size: 18),
                                            label: const Text('File Manager'),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: Theme.of(context).cardTheme.color,
                                              foregroundColor: Theme.of(context).colorScheme.onSurface,
                                            ),
                                          ),
                                          if (activeDevice != null) ...[
                                            OutlinedButton.icon(
                                              onPressed: () => state.disconnectDevice(activeDevice.id),
                                              icon: const Icon(Icons.link_off_rounded, size: 17),
                                              label: const Text('Disconnect'),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: () => confirmAndForgetDevice(context, state, activeDevice),
                                              icon: const Icon(Icons.delete_outline_rounded, size: 17, color: LocoColors.error),
                                              label: const Text('Forget', style: TextStyle(color: LocoColors.error)),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 24),
                                // Sleek glowing hardware brand showcase card (replaces pasted white JPEG!)
                                Container(
                                  width: 232,
                                  height: 138,
                                  padding: const EdgeInsets.all(18),
                                  decoration: BoxDecoration(
                                    color: (Theme.of(context).brightness == Brightness.dark
                                            ? Colors.black
                                            : Colors.white)
                                        .withValues(alpha: 0.48),
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: accent.withValues(alpha: 0.36),
                                      width: 1.4,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.16),
                                        blurRadius: 28,
                                      ),
                                    ],
                                  ),
                                  child: activeDevice != null
                                      ? Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            DeviceBrandLogo.forDevice(
                                              activeDevice,
                                              width: 148,
                                              height: 54,
                                              color: Theme.of(context).colorScheme.onSurface,
                                            ),
                                            const SizedBox(height: 10),
                                            Text(
                                              '${activeDevice.platform} ${activeDevice.deviceType}',
                                              style: Theme.of(context).textTheme.bodySmall,
                                            ),
                                          ],
                                        )
                                      : Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const LocoLogo(size: 52),
                                            const SizedBox(height: 8),
                                            Text(
                                              'PIN: ${state.network.discoveryCode}',
                                              style: Theme.of(context).textTheme.labelLarge,
                                            ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Compact Category Tiles: Videos, Photos, Files, History
              SizedBox(
                height: 72,
                child: Row(
                  children: [
                    Expanded(
                      child: _CategoryTile(
                        title: 'Videos',
                        icon: Icons.play_circle_filled_rounded,
                        bgColor: LocoColors.videoTileBg,
                        accentColor: LocoColors.videoTileAccent,
                        onTap: () => state.openMediaBrowser('Videos'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _CategoryTile(
                        title: 'Photos',
                        icon: Icons.image_rounded,
                        bgColor: LocoColors.photoTileBg,
                        accentColor: LocoColors.photoTileAccent,
                        onTap: () => state.openMediaBrowser('Photos'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _CategoryTile(
                        title: 'Files',
                        icon: Icons.folder_rounded,
                        bgColor: LocoColors.filesTileBg,
                        accentColor: LocoColors.filesTileAccent,
                        onTap: () => state.openMediaBrowser('Files'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _CategoryTile(
                        title: 'History',
                        icon: Icons.history_rounded,
                        bgColor: LocoColors.historyTileBg,
                        accentColor: LocoColors.historyTileAccent,
                        onTap: () => state.navigateToTab(1),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Two-Column Bento Cards (Uniform height via IntrinsicHeight)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  // Left Card: File Transfer + Drag & Drop
                  Expanded(
                    flex: 6,
                    child: DropTarget(
                      onDragEntered: (_) => setState(() => _isDraggingHome = true),
                      onDragExited: (_) => setState(() => _isDraggingHome = false),
                      onDragDone: (details) {
                        setState(() => _isDraggingHome = false);
                        _handleHomeDrop(details, state);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        constraints: const BoxConstraints(minHeight: 310),
                        padding: const EdgeInsets.all(20),
                        decoration: LocoTheme.elevatedBox(
                          color: _isDraggingHome ? soft : Theme.of(context).cardTheme.color!,
                          isDark: Theme.of(context).brightness == Brightness.dark,
                          radius: 20,
                          elevated: _isDraggingHome,
                          accentGlow: _isDraggingHome ? accent : null,
                          border: _isDraggingHome ? Border.all(color: accent, width: 2.2) : null,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                Text('File Transfer', style: Theme.of(context).textTheme.titleLarge),
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Checkbox(
                                          value: state.autoSendOnDrop,
                                          activeColor: accent,
                                          checkColor: LocoColors.mainText,
                                          onChanged: (v) => state.setAutoSendOnDrop(v ?? false),
                                        ),
                                        GestureDetector(
                                          onTap: () => state.setAutoSendOnDrop(!state.autoSendOnDrop),
                                          child: const Text('Auto-send', style: TextStyle(fontSize: 13)),
                                        ),
                                      ],
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () => state.openReceive(),
                                      icon: const Icon(Icons.qr_code_rounded, size: 17),
                                      label: const Text('Receive'),
                                    ),
                                    ElevatedButton.icon(
                                      onPressed: () => _pickFilesForDropBox(state),
                                      icon: const Icon(Icons.add_rounded, size: 18),
                                      label: const Text('Add Files'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            if (pending.isEmpty)
                              Container(
                                width: double.infinity,
                                height: 210,
                                decoration: BoxDecoration(
                                  color: Theme.of(context).scaffoldBackgroundColor,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: Theme.of(context).dividerColor),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.cloud_upload_outlined, size: 42, color: accent),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Drag & drop files or folders here',
                                      style: Theme.of(context).textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      state.autoSendOnDrop
                                          ? 'Auto-send is ON — dropped files send immediately'
                                          : 'Drop files to preview & send to connected devices',
                                      style: Theme.of(context).textTheme.bodyMedium,
                                    ),
                                  ],
                                ),
                              )
                            else ...[
                              Container(
                                constraints: const BoxConstraints(maxHeight: 200),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).scaffoldBackgroundColor,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Theme.of(context).dividerColor),
                                ),
                                child: ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: pending.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1),
                                  itemBuilder: (ctx, i) => ListTile(
                                    dense: true,
                                    onTap: () => showInAppFileViewer(
                                      context,
                                      items: pending
                                          .map((f) => PreviewFileItem(
                                                id: f.path,
                                                fileName: f.name,
                                                localPath: f.path,
                                                fileSize: f.size,
                                              ))
                                          .toList(),
                                      initialIndex: i,
                                    ),
                                    leading: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 38,
                                        height: 38,
                                        child: NativeFileThumbnail(
                                          filePath: pending[i].path,
                                          fileName: pending[i].name,
                                          width: 38,
                                          height: 38,
                                          badgeSize: 36,
                                          showVideoBadge: false,
                                        ),
                                      ),
                                    ),
                                    title: Text(pending[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    subtitle: Text(formatBytes(pending[i].size)),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.close_rounded, size: 18),
                                      onPressed: state.isSending
                                          ? null
                                          : () => state.removePendingFile(pending[i].id),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('${pending.length} file(s) • ${formatBytes(state.totalPendingBytes)}'),
                                  Row(
                                    children: [
                                      TextButton(
                                        onPressed: state.isSending ? null : state.clearPendingFiles,
                                        child: const Text('Clear'),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton.icon(
                                        onPressed: () => state.openSend(),
                                        icon: const Icon(Icons.send_rounded, size: 18),
                                        label: const Text('Send Files'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 18),

                  // Right Card: Recent Transfers
                  Expanded(
                    flex: 5,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 310),
                      padding: const EdgeInsets.all(20),
                      decoration: LocoTheme.elevatedBox(
                        color: Theme.of(context).cardTheme.color!,
                        isDark: Theme.of(context).brightness == Brightness.dark,
                        radius: 20,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Recent Transfers', style: Theme.of(context).textTheme.titleLarge),
                              TextButton(
                                onPressed: () => state.navigateToTab(1),
                                child: const Text('See History'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (recent.isEmpty)
                            Container(
                              width: double.infinity,
                              height: 210,
                              alignment: Alignment.center,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.swap_vert_circle_outlined,
                                    size: 40,
                                    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.35),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No recent transfers yet',
                                    style: Theme.of(context).textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            )
                          else
                            Column(
                              children: [
                                for (var i = 0; i < recent.length; i++) ...[
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    onTap: () => showInAppFileViewer(
                                      context,
                                      items: recent
                                          .map((r) => PreviewFileItem(
                                                id: r.filePath,
                                                fileName: r.fileName,
                                                localPath: r.filePath,
                                                fileSize: r.fileSize,
                                              ))
                                          .toList(),
                                      initialIndex: i,
                                    ),
                                    leading: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 38,
                                        height: 38,
                                        child: NativeFileThumbnail(
                                          filePath: recent[i].filePath,
                                          fileName: recent[i].fileName,
                                          width: 38,
                                          height: 38,
                                          badgeSize: 36,
                                          showVideoBadge: false,
                                        ),
                                      ),
                                    ),
                                    title: Text(
                                      recent[i].fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${formatBytes(recent[i].fileSize)} • ${recent[i].peerDeviceName}',
                                    ),
                                    trailing: Icon(
                                      recent[i].status == TransferStatus.completed
                                          ? Icons.check_circle_rounded
                                          : Icons.error_rounded,
                                      color: recent[i].status == TransferStatus.completed
                                          ? LocoColors.success
                                          : LocoColors.error,
                                      size: 20,
                                    ),
                                  ),
                                  if (i < recent.length - 1) const Divider(height: 1),
                                ],
                              ],
                            ),
                        ],
                      ),
                    ),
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

  Widget _buildMobileHome(
    BuildContext context,
    AppState state,
    List<DeviceInfoModel> connected,
    List<TransferRecord> recent,
    Color accent,
    Color soft,
  ) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Stack(
      fit: StackFit.expand,
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(18, 14, 18, 92 + bottomInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: soft,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: accent.withValues(alpha: 0.45)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('File Transfer', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    'Transfer files with friends in quick ways',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => state.openSend(),
                          icon: const Icon(Icons.upload_rounded, size: 18),
                          label: const Text('Send'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Theme.of(context).cardTheme.color,
                            foregroundColor: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => state.openReceive(),
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: const Text('Receive'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Theme.of(context).cardTheme.color,
                            foregroundColor: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 2.35,
              children: [
                _CategoryTile(
                  title: 'Videos',
                  icon: Icons.play_circle_filled_rounded,
                  bgColor: LocoColors.videoTileBg,
                  accentColor: LocoColors.videoTileAccent,
                  onTap: () => state.openMediaBrowser('Videos'),
                ),
                _CategoryTile(
                  title: 'Photos',
                  icon: Icons.image_rounded,
                  bgColor: LocoColors.photoTileBg,
                  accentColor: LocoColors.photoTileAccent,
                  onTap: () => state.openMediaBrowser('Photos'),
                ),
                _CategoryTile(
                  title: 'Files',
                  icon: Icons.folder_rounded,
                  bgColor: LocoColors.filesTileBg,
                  accentColor: LocoColors.filesTileAccent,
                  onTap: () => state.openMediaBrowser('Files'),
                ),
                _CategoryTile(
                  title: 'History',
                  icon: Icons.history_rounded,
                  bgColor: LocoColors.historyTileBg,
                  accentColor: LocoColors.historyTileAccent,
                  onTap: () => state.navigateToTab(1),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Connected Devices (${connected.length})', style: Theme.of(context).textTheme.titleMedium),
                TextButton(onPressed: () => state.navigateToTab(2), child: const Text('View All')),
              ],
            ),
            const SizedBox(height: 8),
            if (connected.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardTheme.color,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Text(
                  'No connected devices yet. Tap + below to connect.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              )
            else
              Column(
                children: [
                  for (final d in connected) ...[
                    Builder(
                      builder: (_) {
                        final isDark = Theme.of(context).brightness == Brightness.dark;
                        final resolved = resolveBrandForDevice(d);
                        final statusColor = d.isOnline
                            ? LocoColors.success
                            : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55);
                        return InkWell(
                          onTap: () => state.openDeviceDetails(d.id),
                          borderRadius: BorderRadius.circular(20),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              width: double.infinity,
                              height: 88,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Color.lerp(
                                      Theme.of(context).cardTheme.color!,
                                      accent,
                                      isDark ? 0.14 : 0.15,
                                    )!,
                                    Theme.of(context).cardTheme.color!,
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: LocoTheme.softShadow(isDark),
                              ),
                              child: Stack(
                                children: [
                                  Positioned(
                                    right: 34,
                                    bottom: -22,
                                    child: Opacity(
                                      opacity: isDark ? 0.08 : 0.07,
                                      child: const LocoLogo(size: 112),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 16),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 62,
                                          height: 48,
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: (isDark ? Colors.black : Colors.white)
                                                .withValues(alpha: 0.65),
                                            borderRadius: BorderRadius.circular(14),
                                            border: Border.all(
                                              color: accent.withValues(alpha: 0.30),
                                            ),
                                          ),
                                          child: DeviceBrandLogo(
                                            brand: resolved,
                                            width: 46,
                                            height: 34,
                                            color: isDark ? Colors.white : LocoColors.mainText,
                                            fallbackDeviceType: d.deviceType,
                                            fallbackPlatform: d.platform,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      d.name,
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                      style: Theme.of(context).textTheme.titleMedium,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: statusColor.withValues(alpha: 0.16),
                                                      borderRadius: BorderRadius.circular(999),
                                                    ),
                                                    child: Text(
                                                      d.isOnline ? 'Online' : 'Offline',
                                                      style: TextStyle(fontSize: 11, color: statusColor),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                '${resolved.displayName} • ${d.platform} ${d.deviceType}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: Theme.of(context).textTheme.bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
          ],
        ),
      ),
    ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _BottomConnectBoxBar(
            accent: accent,
            bottomInset: bottomInset,
            onTap: widget.onAddDevice,
          ),
        ),
      ],
    );
  }
}

class _BottomConnectBoxBar extends StatelessWidget {
  final Color accent;
  final double bottomInset;
  final VoidCallback onTap;

  const _BottomConnectBoxBar({
    required this.accent,
    required this.bottomInset,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : LocoColors.mainText;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 16 + bottomInset),
      child: SizedBox(
        width: double.infinity,
        height: 48,
        child: ElevatedButton.icon(
          onPressed: onTap,
          icon: Icon(Icons.add_rounded, size: 22, color: onAccent),
          label: Text(
            'Connect',
            style: TextStyle(fontSize: 15, color: onAccent),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: onAccent,
            elevation: 4,
            shadowColor: accent.withValues(alpha: 0.35),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color bgColor;
  final Color accentColor;
  final VoidCallback onTap;

  const _CategoryTile({
    required this.title,
    required this.icon,
    required this.bgColor,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? Theme.of(context).cardTheme.color : bgColor,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? Theme.of(context).dividerColor : accentColor.withValues(alpha: 0.18),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: accentColor, size: 22),
              ),
              const SizedBox(width: 12),
              Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 15)),
            ],
          ),
        ),
      ),
    );
  }
}
