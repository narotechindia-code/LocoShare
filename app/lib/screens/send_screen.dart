import 'dart:io';
import 'dart:math' as math;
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

class _DropAuraPainter extends CustomPainter {
  final Color accent;
  final bool isDark;
  final bool active;

  const _DropAuraPainter({
    required this.accent,
    required this.isDark,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final bg1 = isDark
        ? Color.lerp(const Color(0xFF0E121A), accent, active ? 0.24 : 0.12)!
        : Color.lerp(const Color(0xFFF6F8FC), accent, active ? 0.22 : 0.10)!;
    final bg2 = isDark ? const Color(0xFF0A0C12) : Colors.white;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [bg1, bg2],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(rect),
    );
    final center = Offset(size.width * 0.5, size.height * 0.42);
    canvas.drawCircle(
      center,
      math.max(size.width, size.height) * 0.48,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: active ? 0.28 : 0.16),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: math.max(size.width, size.height) * 0.48)),
    );
  }

  @override
  bool shouldRepaint(covariant _DropAuraPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.isDark != isDark || oldDelegate.active != active;
}

class SendScreen extends StatefulWidget {
  final VoidCallback onAddDevice;
  const SendScreen({super.key, required this.onAddDevice});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  bool _isDragging = false;
  bool _isPickingFiles = false;
  bool _isPickingFolder = false;
  final Set<String> _selectedDeviceIds = {};

  Future<void> _pickFiles(AppState state) async {
    setState(() => _isPickingFiles = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        withReadStream: false,
      );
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
    } finally {
      if (mounted) setState(() => _isPickingFiles = false);
    }
  }

  Future<void> _pickFolder(AppState state) async {
    setState(() => _isPickingFolder = true);
    try {
      final dirPath = await FilePicker.platform.getDirectoryPath();
      if (dirPath == null) return;
      final dir = Directory(dirPath);
      if (!dir.existsSync()) return;
      final added = <PendingTransferFile>[];
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          final name = p.basename(entity.path);
          added.add(PendingTransferFile(
            id: const Uuid().v4(),
            name: name,
            path: entity.path,
            size: entity.lengthSync(),
            extension: p.extension(name).replaceFirst('.', ''),
          ));
        }
      }
      state.addPendingFiles(added);
    } finally {
      if (mounted) setState(() => _isPickingFolder = false);
    }
  }

  Future<void> _handleDrop(DropDoneDetails details, AppState state) async {
    final added = <PendingTransferFile>[];
    for (final xfile in details.files) {
      final path = xfile.path;
      final type = FileSystemEntity.typeSync(path);
      if (type == FileSystemEntityType.file) {
        final f = File(path);
        final name = p.basename(path);
        added.add(PendingTransferFile(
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
            added.add(PendingTransferFile(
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
    state.addPendingFiles(added);
  }

  Future<void> _startSend(AppState state) async {
    final recipients = state.connectedDevices
        .where((d) => _selectedDeviceIds.contains(d.id))
        .toList();
    if (recipients.isEmpty) {
      state.showResultToast('Select at least one destination device.', isError: true);
      return;
    }

    final results = await state.sendPendingFilesTo(recipients);
    if (!mounted) return;
    final ok = results.where((r) => r.status == TransferStatus.completed).length;
    final failed = results.length - ok;
    state.showResultToast(
      failed == 0
          ? 'Sent $ok file(s) successfully!'
          : '$ok sent, $failed failed or cancelled.',
      isSuccess: failed == 0,
      isError: failed > 0,
    );
  }

  Widget _buildDropStage(BuildContext context, AppState state, Color accent, bool isDark, {bool compact = false}) {
    return DropTarget(
      onDragEntered: (_) => setState(() => _isDragging = true),
      onDragExited: (_) => setState(() => _isDragging = false),
      onDragDone: (details) {
        setState(() => _isDragging = false);
        _handleDrop(details, state);
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: double.infinity,
          height: compact ? 186 : 230,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: _isDragging ? accent : Theme.of(context).dividerColor,
              width: _isDragging ? 2 : 1.2,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _DropAuraPainter(accent: accent, isDark: isDark, active: _isDragging),
              ),
              Positioned(
                right: -36,
                bottom: -36,
                child: Opacity(
                  opacity: isDark ? 0.07 : 0.06,
                  child: const LocoLogo(size: 190),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: compact ? 52 : 64,
                        height: compact ? 52 : 64,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                          border: Border.all(color: accent.withValues(alpha: 0.45)),
                        ),
                        child: Icon(
                          _isDragging ? Icons.file_download_rounded : Icons.cloud_upload_outlined,
                          color: accent,
                          size: compact ? 26 : 32,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _isDragging ? 'Release to queue files' : 'Drop files or folders to launch',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: compact ? 15 : 18),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Unlimited size • Full Wi-Fi speed • Encrypted LAN',
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          LocoLoadingButton(
                            label: 'Select Files',
                            loadingLabel: 'Opening...',
                            icon: Icons.folder_open_rounded,
                            isLoading: _isPickingFiles,
                            onPressed: () => _pickFiles(state),
                            height: 42,
                          ),
                          LocoLoadingButton(
                            label: 'Select Folder',
                            loadingLabel: 'Scanning...',
                            icon: Icons.create_new_folder_outlined,
                            outlined: true,
                            isLoading: _isPickingFolder,
                            onPressed: () => _pickFolder(state),
                            height: 42,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQueueSection(BuildContext context, AppState state, List<PendingTransferFile> files) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Selected Files (${files.length}) • ${formatBytes(state.totalPendingBytes)}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (files.isNotEmpty)
              TextButton(
                onPressed: () {
                  if (state.isSending) state.cancelActiveSend();
                  state.clearPendingFiles();
                },
                child: const Text('Clear All'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (files.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.inventory_2_outlined,
                  size: 30,
                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your transfer tray is empty',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (var i = 0; i < files.length; i++) ...[
                  ListTile(
                    leading: FileCategoryBadge(fileName: files[i].name),
                    title: Text(files[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(formatBytes(files[i].size)),
                    trailing: IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: state.isSending
                          ? null
                          : () => state.removePendingFile(files[i].id),
                    ),
                  ),
                  if (i < files.length - 1) const Divider(height: 1),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDestinations(BuildContext context, AppState state, List<DeviceInfoModel> devices, Color accent, bool isDark) {
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Destination Devices', style: Theme.of(context).textTheme.titleMedium),
            TextButton.icon(
              onPressed: widget.onAddDevice,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Pair Device'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (devices.isEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Column(
                children: [
                  const LocoLogo(size: 42),
                  const SizedBox(height: 10),
                  Text('No online devices', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Pair a phone or PC on the same Wi-Fi to send instantly.',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: widget.onAddDevice,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Connect Device'),
                  ),
                ],
              ),
            ),
          )
        else
          Column(
            children: [
              for (final d in devices) ...[
                Builder(
                  builder: (_) {
                    final selected = _selectedDeviceIds.contains(d.id);
                    final resolved = resolveBrandForDevice(d);
                    final statusColor = d.isOnline
                        ? LocoColors.success
                        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5);
                    return InkWell(
                      onTap: () => setState(() {
                        if (selected) {
                          _selectedDeviceIds.remove(d.id);
                        } else {
                          _selectedDeviceIds.add(d.id);
                        }
                      }),
                      borderRadius: BorderRadius.circular(20),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: double.infinity,
                          height: 88,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: isDark
                                  ? [
                                      Color.lerp(
                                        const Color(0xFF131720),
                                        accent,
                                        selected ? 0.24 : 0.08,
                                      )!,
                                      const Color(0xFF0E1117),
                                    ]
                                  : [
                                      Color.lerp(
                                        Colors.white,
                                        accent,
                                        selected ? 0.22 : 0.08,
                                      )!,
                                      Colors.white,
                                    ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: selected ? accent : Theme.of(context).dividerColor,
                              width: selected ? 1.8 : 1.0,
                            ),
                          ),
                          child: Stack(
                            children: [
                              Positioned(
                                right: 44,
                                bottom: -22,
                                child: Opacity(
                                  opacity: isDark ? 0.08 : 0.07,
                                  child: const LocoLogo(size: 116),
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
                                            .withValues(alpha: 0.62),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: accent.withValues(alpha: 0.30)),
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
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
                                            '${resolved.displayName} • ${d.platform} ${d.deviceType} • ${d.ipAddress}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context).textTheme.bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    AnimatedContainer(
                                      duration: const Duration(milliseconds: 160),
                                      width: 28,
                                      height: 28,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: selected ? accent : Colors.transparent,
                                        border: Border.all(
                                          color: selected ? accent : Theme.of(context).dividerColor,
                                          width: 1.8,
                                        ),
                                      ),
                                      child: selected
                                          ? Icon(Icons.check_rounded, size: 17, color: onAccent)
                                          : null,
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
    );
  }

  Widget _buildSendActionCard(BuildContext context, AppState state, List<PendingTransferFile> files, Color accent) {
    final ready = files.isNotEmpty && _selectedDeviceIds.isNotEmpty;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ready ? accent.withValues(alpha: 0.55) : Theme.of(context).dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.isSending) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    state.sendStatusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text('${formatBytes(state.currentSpeedBps.round())}/s'),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: state.sendProgress, minHeight: 8),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: state.cancelActiveSend,
              style: OutlinedButton.styleFrom(foregroundColor: LocoColors.error),
              icon: const Icon(Icons.close_rounded, size: 18),
              label: const Text('Cancel Transfer'),
            ),
          ] else ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${files.length} file(s) • ${formatBytes(state.totalPendingBytes)}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  '${_selectedDeviceIds.length} recipient(s)',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 12),
            LocoLoadingButton(
              width: double.infinity,
              height: 50,
              label: 'Send Files',
              loadingLabel: 'Sending...',
              icon: Icons.send_rounded,
              backgroundColor: accent,
              foregroundColor: onAccent,
              isLoading: state.isSending,
              enabled: ready,
              onPressed: () => _startSend(state),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isWide = MediaQuery.of(context).size.width >= 960;
    final files = state.pendingFiles;
    final devices = state.connectedDevices;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1320),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Send Files', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 2),
              Text(
                'Queue files on the left, pick target devices on the right.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (state.oneClickNotice != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: soft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.bolt_rounded, color: accent, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Text(state.oneClickNotice!)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Expanded(
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 6,
                            child: ListView(
                              children: [
                                _buildDropStage(context, state, accent, isDark),
                                const SizedBox(height: 18),
                                _buildQueueSection(context, state, files),
                              ],
                            ),
                          ),
                          const SizedBox(width: 24),
                          Expanded(
                            flex: 5,
                            child: Column(
                              children: [
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: _buildDestinations(context, state, devices, accent, isDark),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                _buildSendActionCard(context, state, files, accent),
                              ],
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(
                            child: ListView(
                              children: [
                                _buildDropStage(context, state, accent, isDark, compact: true),
                                const SizedBox(height: 16),
                                _buildQueueSection(context, state, files),
                                const SizedBox(height: 18),
                                _buildDestinations(context, state, devices, accent, isDark),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          _buildSendActionCard(context, state, files, accent),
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
