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
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';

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

  Future<void> _handleHomeDrop(DropDoneDetails details, AppState state) async {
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
    final recent = state.history.take(4).toList();
    final pending = state.pendingFiles;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: isDesktop ? 32 : 18,
            vertical: isDesktop ? 20 : 14,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // File Transfer Hero Card
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(isDesktop ? 24 : 18),
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'File Transfer',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                  fontSize: isDesktop ? 23 : 19,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Transfer files with friends in quick ways',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 18),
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
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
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
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (isDesktop) ...[
                      const SizedBox(width: 28),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/images/hero_transfer.jpg',
                          width: 240,
                          height: 146,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Large PC Drag & Drop Sharing Box with File Icons & Thumbnails
              if (isDesktop) ...[
                const SizedBox(height: 18),
                DropTarget(
                  onDragEntered: (_) => setState(() => _isDraggingHome = true),
                  onDragExited: (_) => setState(() => _isDraggingHome = false),
                  onDragDone: (details) {
                    setState(() => _isDraggingHome = false);
                    _handleHomeDrop(details, state);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 195),
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: _isDraggingHome ? soft : Theme.of(context).cardTheme.color,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _isDraggingHome ? accent : Theme.of(context).dividerColor,
                        width: _isDraggingHome ? 2.2 : 1.4,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: soft,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(Icons.cloud_upload_outlined, color: accent, size: 26),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Quick Drag & Drop Share',
                                    style: Theme.of(context).textTheme.titleMedium,
                                  ),
                                  Text(
                                    state.autoSendOnDrop
                                        ? 'Drop files or folders here to auto-send to connected devices'
                                        : 'Drop files or folders here to preview & send',
                                    style: Theme.of(context).textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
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
                                  child: Text(
                                    'Auto-send to connected',
                                    style: Theme.of(context).textTheme.labelLarge,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                OutlinedButton.icon(
                                  onPressed: () => _pickFilesForDropBox(state),
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('Add Files'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (pending.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            decoration: BoxDecoration(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Theme.of(context).dividerColor,
                              ),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.file_present_rounded,
                                  size: 34,
                                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Drag & drop multiple files or folders anywhere in this box',
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          )
                        else ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(context).scaffoldBackgroundColor,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Theme.of(context).dividerColor),
                            ),
                            child: Column(
                              children: [
                                for (var i = 0; i < pending.length; i++) ...[
                                  ListTile(
                                    dense: true,
                                    onTap: () => showInAppFileViewer(
                                      context,
                                      filePath: pending[i].path,
                                      fileName: pending[i].name,
                                      fileSize: pending[i].size,
                                    ),
                                    leading: ['png', 'jpg', 'jpeg', 'webp', 'gif']
                                            .contains(pending[i].extension.toLowerCase())
                                        ? ClipRRect(
                                            borderRadius: BorderRadius.circular(8),
                                            child: Image.file(
                                              File(pending[i].path),
                                              width: 38,
                                              height: 38,
                                              fit: BoxFit.cover,
                                              cacheWidth: 100,
                                              errorBuilder: (_, __, ___) =>
                                                  FileCategoryBadge(fileName: pending[i].name, size: 38),
                                            ),
                                          )
                                        : FileCategoryBadge(fileName: pending[i].name, size: 38),
                                    title: Text(
                                      pending[i].name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(formatBytes(pending[i].size)),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.close_rounded, size: 18),
                                      onPressed: state.isSending
                                          ? null
                                          : () => state.removePendingFile(pending[i].id),
                                    ),
                                  ),
                                  if (i < pending.length - 1) const Divider(height: 1),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '${pending.length} file(s) • ${formatBytes(state.totalPendingBytes)}',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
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
                        if (state.isSending) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  state.sendStatusText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ),
                              Text('${formatBytes(state.currentSpeedBps.round())}/s'),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: state.sendProgress,
                              minHeight: 6,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),

              // Four Category Tiles: Videos, Photos, Files, then History (compact height on PC!)
              if (isDesktop)
                SizedBox(
                  height: 74,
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
                )
              else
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
              const SizedBox(height: 22),

              if (isDesktop)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildConnectedDevicesSection(context, state, connected, accent, soft, isDesktop),
                          if (recent.isNotEmpty) ...[
                            const SizedBox(height: 22),
                            _buildRecentTransfersSection(context, state, recent),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      flex: 2,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.asset(
                                  'assets/images/hub_devices.jpg',
                                  width: double.infinity,
                                  height: 190,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'Multi-Device Hub',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Distribute folders & files to multiple connected devices in one tap.',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 14),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: () => state.navigateToTab(3),
                                  icon: const Icon(Icons.hub_rounded, size: 18),
                                  label: const Text('Open Hub'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              else ...[
                _buildConnectedDevicesSection(context, state, connected, accent, soft, isDesktop),
                if (recent.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  _buildRecentTransfersSection(context, state, recent),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConnectedDevicesSection(
    BuildContext context,
    AppState state,
    List<DeviceInfoModel> connected,
    Color accent,
    Color soft,
    bool isDesktop,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Connected Devices (${connected.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            TextButton(
              onPressed: () => state.navigateToTab(2),
              child: const Text('View All'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (connected.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.devices_rounded, color: Theme.of(context).colorScheme.onSurface),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('No devices connected yet', style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          'Pair using a QR code, 4-digit code, or IP.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: widget.onAddDevice,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add'),
                  ),
                ],
              ),
            ),
          )
        else
          SizedBox(
            height: 88,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: connected.length + 1,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return InkWell(
                    onTap: widget.onAddDevice,
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      width: 74,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_rounded, color: LocoColors.mainText, size: 28),
                          SizedBox(height: 4),
                          Text(
                            'Add',
                            style: TextStyle(color: LocoColors.mainText, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final device = connected[index - 1];
                return InkWell(
                  onTap: () => state.openDeviceDetails(device.id),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    width: isDesktop ? 210 : 175,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardTheme.color,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                    child: Row(
                      children: [
                        Icon(deviceTypeIcon(device.deviceType, device.platform), size: 28),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                device.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                              const SizedBox(height: 4),
                              DeviceStatusDot(status: device.status),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildRecentTransfersSection(
    BuildContext context,
    AppState state,
    List<TransferRecord> recent,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Recent Transfers', style: Theme.of(context).textTheme.titleMedium),
            TextButton(
              onPressed: () => state.navigateToTab(1),
              child: const Text('See History'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              for (var i = 0; i < recent.length; i++) ...[
                ListTile(
                  onTap: () => showInAppFileViewer(
                    context,
                    filePath: recent[i].filePath,
                    fileName: recent[i].fileName,
                    fileSize: recent[i].fileSize,
                  ),
                  leading: FileCategoryBadge(fileName: recent[i].fileName),
                  title: Text(
                    recent[i].fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${formatBytes(recent[i].fileSize)} • ${recent[i].direction == TransferDirection.sent ? "Sent to" : "Received from"} ${recent[i].peerDeviceName}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatRelativeTime(recent[i].timestamp),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        recent[i].status == TransferStatus.completed
                            ? Icons.check_circle_rounded
                            : Icons.error_rounded,
                        color: recent[i].status == TransferStatus.completed
                            ? LocoColors.success
                            : LocoColors.error,
                        size: 20,
                      ),
                    ],
                  ),
                ),
                if (i < recent.length - 1) const Divider(height: 1),
              ],
            ],
          ),
        ),
      ],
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
              color: isDark
                  ? Theme.of(context).dividerColor
                  : accentColor.withValues(alpha: 0.18),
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
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 15),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
