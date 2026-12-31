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

class _CornerBracketsPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;
  final double length;

  const _CornerBracketsPainter({
    required this.color,
    this.strokeWidth = 2.0,
    this.length = 24.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const pad = 10.0;
    final l = length;
    final w = size.width;
    final h = size.height;

    // Top-left
    canvas.drawLine(const Offset(pad, pad), Offset(pad + l, pad), paint);
    canvas.drawLine(const Offset(pad, pad), Offset(pad, pad + l), paint);
    // Top-right
    canvas.drawLine(Offset(w - pad, pad), Offset(w - pad - l, pad), paint);
    canvas.drawLine(Offset(w - pad, pad), Offset(w - pad, pad + l), paint);
    // Bottom-left
    canvas.drawLine(Offset(pad, h - pad), Offset(pad + l, h - pad), paint);
    canvas.drawLine(Offset(pad, h - pad), Offset(pad, h - pad - l), paint);
    // Bottom-right
    canvas.drawLine(Offset(w - pad, h - pad), Offset(w - pad - l, h - pad), paint);
    canvas.drawLine(Offset(w - pad, h - pad), Offset(w - pad, h - pad - l), paint);
  }

  @override
  bool shouldRepaint(covariant _CornerBracketsPainter old) =>
      old.color != color || old.strokeWidth != strokeWidth || old.length != length;
}

class SendScreen extends StatefulWidget {
  final VoidCallback onAddDevice;
  const SendScreen({super.key, required this.onAddDevice});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  bool _isDraggingCanvas = false;
  String? _hoveredDeviceId;
  bool _isPickingFiles = false;
  bool _isPickingFolder = false;
  final Set<String> _selectedDeviceIds = {};

  Future<List<PendingTransferFile>> _collectDropped(DropDoneDetails details) async {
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
    return added;
  }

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

  Future<void> _handleCanvasDrop(DropDoneDetails details, AppState state) async {
    final added = await _collectDropped(details);
    state.addPendingFiles(added);
  }

  /// Dropping files straight onto any device card or pill sends immediately — zero modal!
  Future<void> _directSendToDevice(
    DropDoneDetails details,
    AppState state,
    DeviceInfoModel target,
  ) async {
    final dropped = await _collectDropped(details);
    if (dropped.isEmpty || !mounted) return;
    state.showResultToast('Sending ${dropped.length} file(s) directly to ${target.name}...');
    final results = await state.sendPendingFilesTo([target], overrideFiles: dropped);
    if (!mounted) return;
    final ok = results.where((r) => r.status == TransferStatus.completed).length;
    final failed = results.length - ok;
    state.showResultToast(
      failed == 0
          ? 'Sent $ok file(s) to ${target.name}!'
          : '$ok sent, $failed failed sending to ${target.name}.',
      isSuccess: failed == 0,
      isError: failed > 0,
    );
  }

  Future<void> _startSend(AppState state) async {
    final recipients = state.connectedDevices
        .where((d) => _selectedDeviceIds.contains(d.id))
        .toList();
    if (recipients.isEmpty) {
      state.showResultToast('Select at least one recipient below.', isError: true);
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

  Widget _buildDirectDropDeviceCard(
    BuildContext context,
    AppState state,
    DeviceInfoModel d,
    Color accent,
    Color cardColor,
    Color onSurf,
    Color onAccent,
    bool isDark,
  ) {
    final hovered = _hoveredDeviceId == d.id;
    final selected = _selectedDeviceIds.contains(d.id);
    final resolved = resolveBrandForDevice(d);

    return DropTarget(
      onDragEntered: (_) => setState(() => _hoveredDeviceId = d.id),
      onDragExited: (_) {
        if (_hoveredDeviceId == d.id) setState(() => _hoveredDeviceId = null);
      },
      onDragDone: (details) {
        setState(() => _hoveredDeviceId = null);
        _directSendToDevice(details, state, d);
      },
      child: InkWell(
        onTap: () => setState(() {
          if (selected) {
            _selectedDeviceIds.remove(d.id);
          } else {
            _selectedDeviceIds.add(d.id);
          }
        }),
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 248,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: hovered
                ? Color.lerp(cardColor, accent, isDark ? 0.24 : 0.18)
                : (selected
                    ? Color.lerp(cardColor, accent, isDark ? 0.14 : 0.10)
                    : cardColor),
            borderRadius: BorderRadius.circular(18),
            border: (hovered || selected) ? Border.all(color: accent, width: hovered ? 2.0 : 1.5) : null,
            boxShadow: LocoTheme.softShadow(
              isDark,
              elevated: hovered || selected,
              accentGlow: hovered ? accent : null,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 38,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: onSurf.withValues(alpha: isDark ? 0.08 : 0.05),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: DeviceBrandLogo(
                  brand: resolved,
                  width: 34,
                  height: 26,
                  color: onSurf,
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
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            d.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                        const SizedBox(width: 6),
                        CircleAvatar(
                          radius: 3.5,
                          backgroundColor: d.isOnline ? LocoColors.success : onSurf.withValues(alpha: 0.3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hovered ? 'Release to send!' : 'Drop files to send',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: hovered ? accent : onSurf.withValues(alpha: 0.50),
                      ),
                    ),
                  ],
                ),
              ),
              if (selected && !hovered)
                Icon(Icons.check_circle_rounded, size: 19, color: accent),
              if (hovered)
                Icon(Icons.send_rounded, size: 18, color: accent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConnectedDeviceBox(
    BuildContext context,
    AppState state,
    DeviceInfoModel d,
    Color accent,
    Color cardColor,
    Color onSurf,
    Color onAccent,
    bool isDark,
  ) {
    final hovered = _hoveredDeviceId == d.id;
    final selected = _selectedDeviceIds.contains(d.id);
    final resolved = resolveBrandForDevice(d);
    final statusColor = d.isOnline ? LocoColors.success : onSurf.withValues(alpha: 0.48);

    return DropTarget(
      onDragEntered: (_) => setState(() => _hoveredDeviceId = d.id),
      onDragExited: (_) {
        if (_hoveredDeviceId == d.id) setState(() => _hoveredDeviceId = null);
      },
      onDragDone: (details) {
        setState(() => _hoveredDeviceId = null);
        _directSendToDevice(details, state, d);
      },
      child: InkWell(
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
            height: 100,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color.lerp(
                    cardColor,
                    accent,
                    hovered
                        ? (isDark ? 0.28 : 0.24)
                        : (selected ? (isDark ? 0.20 : 0.16) : (isDark ? 0.10 : 0.09)),
                  )!,
                  cardColor,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: (hovered || selected)
                  ? Border.all(color: accent, width: hovered ? 2.0 : 1.6)
                  : null,
              boxShadow: LocoTheme.softShadow(
                isDark,
                elevated: hovered || selected,
                accentGlow: hovered ? accent : null,
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  right: 34,
                  bottom: -22,
                  child: Opacity(
                    opacity: isDark ? 0.07 : 0.06,
                    child: const LocoLogo(size: 112),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Container(
                        width: 60,
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.48),
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: LocoTheme.softShadow(isDark),
                        ),
                        child: DeviceBrandLogo(
                          brand: resolved,
                          width: 44,
                          height: 32,
                          color: onSurf,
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
                                    hovered ? 'Drop to send' : (d.isOnline ? 'Online' : 'Offline'),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: hovered ? accent : statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              hovered
                                  ? 'Release to send directly to ${d.name}'
                                  : '${resolved.displayName} • ${d.platform} ${d.deviceType} • ${d.ipAddress}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: hovered ? accent : onSurf.withValues(alpha: 0.56),
                              ),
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
                          color: (selected || hovered) ? accent : Colors.transparent,
                          border: Border.all(
                            color: (selected || hovered) ? accent : onSurf.withValues(alpha: 0.25),
                            width: 1.8,
                          ),
                        ),
                        child: hovered
                            ? Icon(Icons.send_rounded, size: 15, color: onAccent)
                            : (selected
                                ? Icon(Icons.check_rounded, size: 17, color: onAccent)
                                : null),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onAccent = theme.colorScheme.onPrimary;
    final onSurf = theme.colorScheme.onSurface;
    final cardColor = theme.cardTheme.color ?? theme.colorScheme.surface;
    final isWide = MediaQuery.of(context).size.width >= 860;
    final files = state.pendingFiles;
    final devices = state.connectedDevices;
    final ready = files.isNotEmpty && _selectedDeviceIds.isNotEmpty;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1460),
        child: Padding(
          padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, 14, isWide ? 28 : 16, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Clean editorial top strip — zero heavy wrapper boxes
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Send Files',
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontSize: isWide ? 28 : 22,
                                letterSpacing: -0.6,
                              ),
                            ),
                            if (files.isNotEmpty) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: isDark ? 0.18 : 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${files.length} queued • ${formatBytes(state.totalPendingBytes)}',
                                  style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.85)),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          devices.isNotEmpty
                              ? 'Drag files anywhere to queue, or drop straight onto a device to send instantly.'
                              : 'Queue files here, then pair a device on your Wi-Fi to beam them at full speed.',
                          style: TextStyle(fontSize: 13, color: onSurf.withValues(alpha: 0.54)),
                        ),
                      ],
                    ),
                  ),
                  if (files.isNotEmpty) ...[
                    if (isWide) ...[
                      LocoLoadingButton(
                        label: 'Add Files',
                        loadingLabel: '...',
                        icon: Icons.add_rounded,
                        isLoading: _isPickingFiles,
                        onPressed: () => _pickFiles(state),
                        height: 40,
                      ),
                      const SizedBox(width: 8),
                      LocoLoadingButton(
                        label: 'Folder',
                        loadingLabel: '...',
                        icon: Icons.create_new_folder_outlined,
                        outlined: true,
                        isLoading: _isPickingFolder,
                        onPressed: () => _pickFolder(state),
                        height: 40,
                      ),
                      const SizedBox(width: 8),
                    ],
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: LocoColors.error,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: () {
                        if (state.isSending) state.cancelActiveSend();
                        state.clearPendingFiles();
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),

              // Open Theme-Native Main Stage
              Expanded(
                child: DropTarget(
                  onDragEntered: (_) => setState(() => _isDraggingCanvas = true),
                  onDragExited: (_) => setState(() => _isDraggingCanvas = false),
                  onDragDone: (details) {
                    setState(() => _isDraggingCanvas = false);
                    _handleCanvasDrop(details, state);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    decoration: BoxDecoration(
                      color: _isDraggingCanvas
                          ? Color.lerp(cardColor, accent, isDark ? 0.14 : 0.10)
                          : cardColor,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: LocoTheme.softShadow(
                        isDark,
                        elevated: _isDraggingCanvas,
                        accentGlow: _isDraggingCanvas ? accent : null,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: CustomPaint(
                        painter: _CornerBracketsPainter(
                          color: _isDraggingCanvas
                              ? accent
                              : onSurf.withValues(alpha: isDark ? 0.10 : 0.09),
                          strokeWidth: _isDraggingCanvas ? 2.6 : 1.6,
                          length: _isDraggingCanvas ? 34 : 22,
                        ),
                        child: files.isEmpty
                            ? Center(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _isDraggingCanvas
                                            ? 'Release to queue files'
                                            : 'Drop anything here.',
                                        textAlign: TextAlign.center,
                                        style: theme.textTheme.headlineLarge?.copyWith(
                                          fontSize: isWide ? 42 : 28,
                                          letterSpacing: -1.1,
                                          color: _isDraggingCanvas ? accent : onSurf,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        'Photos, 4K videos, PDFs, or whole folders — sent over encrypted LAN with zero limits.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          color: onSurf.withValues(alpha: 0.56),
                                        ),
                                      ),
                                      const SizedBox(height: 24),
                                      Wrap(
                                        spacing: 12,
                                        runSpacing: 10,
                                        alignment: WrapAlignment.center,
                                        children: [
                                          LocoLoadingButton(
                                            label: 'Select Files',
                                            loadingLabel: 'Opening...',
                                            icon: Icons.folder_open_rounded,
                                            isLoading: _isPickingFiles,
                                            onPressed: () => _pickFiles(state),
                                            height: 46,
                                          ),
                                          LocoLoadingButton(
                                            label: 'Select Folder',
                                            loadingLabel: 'Scanning...',
                                            icon: Icons.create_new_folder_outlined,
                                            outlined: true,
                                            isLoading: _isPickingFolder,
                                            onPressed: () => _pickFolder(state),
                                            height: 46,
                                          ),
                                        ],
                                      ),
                                      if (devices.isNotEmpty) ...[
                                        const SizedBox(height: 36),
                                        Text(
                                          'OR DROP DIRECTLY ON A DEVICE TO SEND INSTANTLY',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            letterSpacing: 1.4,
                                            color: onSurf.withValues(alpha: 0.42),
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Wrap(
                                          spacing: 12,
                                          runSpacing: 12,
                                          alignment: WrapAlignment.center,
                                          children: [
                                            for (final d in devices)
                                              _buildDirectDropDeviceCard(
                                                context,
                                                state,
                                                d,
                                                accent,
                                                isDark
                                                    ? Color.lerp(cardColor, Colors.white, 0.05)!
                                                    : theme.scaffoldBackgroundColor,
                                                onSurf,
                                                onAccent,
                                                isDark,
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              )
                            : GridView.builder(
                                padding: const EdgeInsets.all(20),
                                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: isWide ? 196 : 168,
                                  mainAxisSpacing: 14,
                                  crossAxisSpacing: 14,
                                  childAspectRatio: 0.90,
                                ),
                                itemCount: files.length,
                                itemBuilder: (_, i) {
                                  final f = files[i];
                                  final ext = f.extension.isEmpty ? 'FILE' : f.extension.toUpperCase();
                                  return Container(
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? Color.lerp(cardColor, Colors.white, 0.045)
                                          : theme.scaffoldBackgroundColor,
                                      borderRadius: BorderRadius.circular(16),
                                      boxShadow: LocoTheme.softShadow(isDark),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              NativeFileThumbnail(
                                                filePath: f.path,
                                                fileName: f.name,
                                                badgeSize: 48,
                                              ),
                                              Positioned(
                                                left: 8,
                                                bottom: 8,
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(
                                                      horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black.withValues(alpha: 0.62),
                                                    borderRadius: BorderRadius.circular(5),
                                                  ),
                                                  child: Text(
                                                    ext,
                                                    style: const TextStyle(
                                                      fontSize: 9.5,
                                                      color: Colors.white,
                                                      letterSpacing: 0.5,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Positioned(
                                                top: 6,
                                                right: 6,
                                                child: Material(
                                                  color: Colors.black.withValues(alpha: 0.52),
                                                  shape: const CircleBorder(),
                                                  child: InkWell(
                                                    customBorder: const CircleBorder(),
                                                    onTap: state.isSending
                                                        ? null
                                                        : () => state.removePendingFile(f.id),
                                                    child: const Padding(
                                                      padding: EdgeInsets.all(5),
                                                      child: Icon(
                                                        Icons.close_rounded,
                                                        size: 14,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                f.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontSize: 12.5),
                                              ),
                                              Text(
                                                formatBytes(f.size),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: onSurf.withValues(alpha: 0.50),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Spacious Theme-Native Bottom Section: Connected Devices Boxes + Launch Bar
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    'Connected Devices (${devices.length})',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(width: 8),
                  if (devices.isNotEmpty)
                    Text(
                      '• Click to select or drop files directly onto a device',
                      style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.50)),
                    ),
                  const Spacer(),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: widget.onAddDevice,
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Pair Device'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (devices.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
                  decoration: LocoTheme.elevatedBox(
                    color: cardColor,
                    isDark: isDark,
                    radius: 20,
                  ),
                  child: Row(
                    children: [
                      const LocoLogo(size: 38),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('No connected devices', style: theme.textTheme.titleMedium),
                            Text(
                              'Pair a phone or PC on the same Wi-Fi to send files instantly.',
                              style: TextStyle(fontSize: 12.5, color: onSurf.withValues(alpha: 0.55)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          side: BorderSide(color: onSurf.withValues(alpha: 0.16)),
                        ),
                        onPressed: widget.onAddDevice,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Connect Device'),
                      ),
                    ],
                  ),
                )
              else if (isWide)
                SizedBox(
                  height: 104,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 7,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: devices.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 12),
                          itemBuilder: (_, idx) => SizedBox(
                            width: devices.length == 1 ? 460 : 340,
                            child: _buildConnectedDeviceBox(
                              context,
                              state,
                              devices[idx],
                              accent,
                              cardColor,
                              onSurf,
                              onAccent,
                              isDark,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                        decoration: LocoTheme.elevatedBox(
                          color: cardColor,
                          isDark: isDark,
                          radius: 20,
                          elevated: true,
                          accentGlow: ready ? accent.withValues(alpha: 0.35) : null,
                        ),
                        child: state.isSending
                            ? Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          state.sendStatusText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12.5),
                                        ),
                                      ),
                                      Text(
                                        '${formatBytes(state.currentSpeedBps.round())}/s',
                                        style: TextStyle(fontSize: 12.5, color: accent),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: LinearProgressIndicator(value: state.sendProgress, minHeight: 7),
                                  ),
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: LocoColors.error,
                                        minimumSize: const Size(0, 30),
                                      ),
                                      onPressed: state.cancelActiveSend,
                                      child: const Text('Cancel'),
                                    ),
                                  ),
                                ],
                              )
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        '${files.length} file(s) • ${formatBytes(state.totalPendingBytes)}',
                                        style: TextStyle(fontSize: 12.5, color: onSurf.withValues(alpha: 0.72)),
                                      ),
                                      Text(
                                        '${_selectedDeviceIds.length} selected',
                                        style: TextStyle(fontSize: 12.5, color: onSurf.withValues(alpha: 0.56)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  LocoLoadingButton(
                                    width: double.infinity,
                                    height: 44,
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
                              ),
                      ),
                    ),
                  ],
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final d in devices) ...[
                      _buildConnectedDeviceBox(
                        context,
                        state,
                        d,
                        accent,
                        cardColor,
                        onSurf,
                        onAccent,
                        isDark,
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 4),
                    LocoLoadingButton(
                      width: double.infinity,
                      height: 48,
                      label: state.isSending
                          ? state.sendStatusText
                          : 'Send ${files.length} File(s) • ${formatBytes(state.totalPendingBytes)}',
                      loadingLabel: 'Sending...',
                      icon: Icons.send_rounded,
                      backgroundColor: accent,
                      foregroundColor: onAccent,
                      isLoading: state.isSending,
                      enabled: ready,
                      onPressed: () => _startSend(state),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
