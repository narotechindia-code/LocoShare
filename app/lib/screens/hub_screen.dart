import 'dart:io';
import 'dart:math' as math;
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

class _HubConstellationPainter extends CustomPainter {
  final Color accent;
  final bool isDark;
  final List<Offset> activeBeamTargets;
  final List<Offset> idleBeamTargets;

  const _HubConstellationPainter({
    required this.accent,
    required this.isDark,
    required this.activeBeamTargets,
    required this.idleBeamTargets,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final bg1 = isDark
        ? Color.lerp(const Color(0xFF0A0C12), accent, 0.14)!
        : Color.lerp(const Color(0xFFF3F5FA), accent, 0.16)!;
    final bg2 = isDark ? const Color(0xFF05060A) : Colors.white;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [bg1, bg2],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(rect),
    );

    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.shortestSide * 0.44;

    // Soft glowing hub aura
    canvas.drawCircle(
      center,
      maxR * 1.15,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: isDark ? 0.24 : 0.20),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: maxR * 1.15)),
    );

    // Concentric orbit rings
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: isDark ? 0.08 : 0.07);
    canvas.drawCircle(center, maxR * 0.48, ringPaint);
    canvas.drawCircle(center, maxR * 0.78, ringPaint);
    canvas.drawCircle(center, maxR * 1.0, ringPaint);

    // Idle connection lines
    final idlePaint = Paint()
      ..strokeWidth = 1.4
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: isDark ? 0.12 : 0.10);
    for (final pt in idleBeamTargets) {
      canvas.drawLine(center, pt, idlePaint);
    }

    // Active glowing broadcast beams
    final glowPaint = Paint()
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..color = accent.withValues(alpha: 0.24);
    final beamPaint = Paint()
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..color = accent;
    for (final pt in activeBeamTargets) {
      canvas.drawLine(center, pt, glowPaint);
      canvas.drawLine(center, pt, beamPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _HubConstellationPainter oldDelegate) {
    if (oldDelegate.accent != accent || oldDelegate.isDark != isDark) return true;
    if (oldDelegate.activeBeamTargets.length != activeBeamTargets.length ||
        oldDelegate.idleBeamTargets.length != idleBeamTargets.length) {
      return true;
    }
    for (var i = 0; i < activeBeamTargets.length; i++) {
      if (oldDelegate.activeBeamTargets[i] != activeBeamTargets[i]) return true;
    }
    for (var i = 0; i < idleBeamTargets.length; i++) {
      if (oldDelegate.idleBeamTargets[i] != idleBeamTargets[i]) return true;
    }
    return false;
  }
}

class HubScreen extends StatefulWidget {
  const HubScreen({super.key});

  @override
  State<HubScreen> createState() => _HubScreenState();
}

class _HubScreenState extends State<HubScreen> {
  final List<PendingTransferFile> _hubFiles = [];
  final Set<String> _selectedDeviceIds = {};
  bool _distributing = false;

  Future<void> _pickFiles() async {
    final res = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (res == null) return;
    setState(() {
      for (final f in res.files) {
        if (f.path == null) continue;
        final ioFile = File(f.path!);
        if (!ioFile.existsSync()) continue;
        if (!_hubFiles.any((e) => e.path == f.path)) {
          _hubFiles.add(PendingTransferFile(
            id: const Uuid().v4(),
            name: f.name,
            path: f.path!,
            size: ioFile.lengthSync(),
            extension: p.extension(f.name).replaceFirst('.', ''),
          ));
        }
      }
    });
  }

  Future<void> _pickFolder() async {
    final dirPath = await FilePicker.platform.getDirectoryPath();
    if (dirPath == null) return;
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return;
    final found = <PendingTransferFile>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        found.add(PendingTransferFile(
          id: const Uuid().v4(),
          name: name,
          path: entity.path,
          size: entity.lengthSync(),
          extension: p.extension(name).replaceFirst('.', ''),
        ));
      }
    }
    setState(() => _hubFiles.addAll(found));
  }

  Future<void> _startDistribution(AppState state, {List<DeviceInfoModel>? onlyDevices}) async {
    final targets = onlyDevices ??
        state.connectedDevices.where((d) => _selectedDeviceIds.contains(d.id)).toList();
    if (_hubFiles.isEmpty || targets.isEmpty) return;

    setState(() => _distributing = true);
    try {
      await state.startHubDistribution(files: _hubFiles, recipients: targets);
    } finally {
      if (mounted) setState(() => _distributing = false);
    }
  }

  Widget _buildOrbitStage(
    BuildContext context,
    AppState state,
    List<DeviceInfoModel> devices,
    Map<String, HubRecipientProgress> progressMap,
  ) {
    final accent = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: LayoutBuilder(
          builder: (ctx, c) {
            final size = Size(c.maxWidth, c.maxHeight);
            final center = Offset(size.width / 2, size.height / 2);
            final orbitR = math.max(96.0, size.shortestSide * 0.34);

            final positions = <String, Offset>{};
            final activeBeams = <Offset>[];
            final idleBeams = <Offset>[];

            for (var i = 0; i < devices.length; i++) {
              final angle = -math.pi / 2 + (2 * math.pi * i) / math.max(1, devices.length);
              final pt = Offset(
                center.dx + math.cos(angle) * orbitR,
                center.dy + math.sin(angle) * orbitR,
              );
              positions[devices[i].id] = pt;
              if (_selectedDeviceIds.contains(devices[i].id)) {
                activeBeams.add(pt);
              } else {
                idleBeams.add(pt);
              }
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  painter: _HubConstellationPainter(
                    accent: accent,
                    isDark: isDark,
                    activeBeamTargets: activeBeams,
                    idleBeamTargets: idleBeams,
                  ),
                ),
                // Watermark logo in corner
                Positioned(
                  right: -46,
                  bottom: -46,
                  child: Opacity(
                    opacity: isDark ? 0.08 : 0.065,
                    child: const LocoLogo(size: 240),
                  ),
                ),
                // Top controls overlay
                Positioned(
                  left: 18,
                  right: 18,
                  top: 18,
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: Text(
                          '${_selectedDeviceIds.length} / ${devices.length} targeted',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: _distributing || devices.isEmpty
                            ? null
                            : () => setState(() => _selectedDeviceIds.addAll(devices.map((d) => d.id))),
                        child: const Text('Select All'),
                      ),
                      TextButton(
                        onPressed: _distributing || _selectedDeviceIds.isEmpty
                            ? null
                            : () => setState(() => _selectedDeviceIds.clear()),
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                ),
                // Center host hub node
                Positioned(
                  left: center.dx - 52,
                  top: center.dy - 52,
                  child: Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardTheme.color,
                      shape: BoxShape.circle,
                      border: Border.all(color: accent, width: 2.2),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.28),
                          blurRadius: 28,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const LocoLogo(size: 38),
                        const SizedBox(height: 4),
                        Text(
                          state.settings.deviceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
                // Orbiting clickable recipient devices
                for (final d in devices)
                  Positioned(
                    left: positions[d.id]!.dx - 48,
                    top: positions[d.id]!.dy - 48,
                    child: Builder(
                      builder: (_) {
                        final selected = _selectedDeviceIds.contains(d.id);
                        final prog = progressMap[d.id];
                        return InkWell(
                          onTap: _distributing
                              ? null
                              : () => setState(() {
                                    if (selected) {
                                      _selectedDeviceIds.remove(d.id);
                                    } else {
                                      _selectedDeviceIds.add(d.id);
                                    }
                                  }),
                          customBorder: const CircleBorder(),
                          child: SizedBox(
                            width: 96,
                            height: 96,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                if (prog != null && prog.progress > 0)
                                  SizedBox(
                                    width: 78,
                                    height: 78,
                                    child: CircularProgressIndicator(
                                      value: prog.progress,
                                      strokeWidth: 3.5,
                                      color: prog.status == TransferStatus.failed
                                          ? LocoColors.error
                                          : (prog.status == TransferStatus.completed
                                              ? LocoColors.success
                                              : accent),
                                    ),
                                  ),
                                Container(
                                  width: 70,
                                  height: 70,
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? accent.withValues(alpha: 0.22)
                                        : Theme.of(context).cardTheme.color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: selected ? accent : Theme.of(context).dividerColor,
                                      width: selected ? 2 : 1.2,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      DeviceBrandLogo.forDevice(
                                        d,
                                        width: 44,
                                        height: 20,
                                        color: selected
                                            ? accent
                                            : (isDark ? Colors.white : LocoColors.mainText),
                                      ),
                                      const SizedBox(height: 4),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                        child: Text(
                                          d.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 10),
                                        ),
                                      ),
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
                if (devices.isEmpty)
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 24,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: Text(
                          'Connect devices to see them orbit the Hub for instant broadcast.',
                          style: Theme.of(context).textTheme.bodySmall,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  )
                else
                  Positioned(
                    left: 18,
                    bottom: 18,
                    child: Text(
                      'Tap any orbiting device to toggle broadcast target',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final devices = state.connectedDevices;
    final progressMap = state.hubProgress;
    final totalFileSize = _hubFiles.fold<int>(0, (s, f) => s + f.size);
    final totalDistributionSize = totalFileSize * _selectedDeviceIds.length;
    final isWide = MediaQuery.of(context).size.width >= 960;

    final queuePanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Hub Broadcast', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 2),
        Text(
          'Send files to multiple devices simultaneously over encrypted LAN.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 14),
        // Drop/pick hero box
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_hubFiles.length} file(s) • ${formatBytes(totalFileSize)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'Total broadcast: ${formatBytes(totalDistributionSize)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _distributing ? null : _pickFiles,
                  icon: const Icon(Icons.insert_drive_file_outlined, size: 17),
                  label: const Text('Files'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _distributing ? null : _pickFolder,
                  icon: const Icon(Icons.folder_outlined, size: 17),
                  label: const Text('Folder'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView(
            children: [
              if (_hubFiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      'No files queued yet. Click Files or Folder above.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                )
              else
                for (final f in _hubFiles) ...[
                  Card(
                    child: ListTile(
                      dense: true,
                      leading: FileCategoryBadge(fileName: f.name, size: 36),
                      title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(formatBytes(f.size)),
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: _distributing
                            ? null
                            : () => setState(() => _hubFiles.remove(f)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              if (progressMap.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('Live Progress', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final entry in progressMap.values) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(entry.deviceName, style: Theme.of(context).textTheme.labelLarge),
                              if (entry.status == TransferStatus.completed)
                                const Text('Completed', style: TextStyle(color: LocoColors.success))
                              else if (entry.status == TransferStatus.failed)
                                TextButton(
                                  onPressed: _distributing
                                      ? null
                                      : () {
                                          final dev = devices
                                              .where((d) => d.id == entry.deviceId)
                                              .toList();
                                          _startDistribution(state, onlyDevices: dev);
                                        },
                                  child: const Text('Retry', style: TextStyle(color: LocoColors.error)),
                                )
                              else
                                Text('${(entry.progress * 100).round()}%'),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: entry.progress,
                              minHeight: 6,
                              color: entry.status == TransferStatus.failed
                                  ? LocoColors.error
                                  : null,
                            ),
                          ),
                          if (entry.error != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              entry.error!,
                              style: const TextStyle(fontSize: 12, color: LocoColors.error),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        LocoLoadingButton(
          width: double.infinity,
          height: 50,
          label: 'Start Hub Transfer',
          loadingLabel: 'Distributing...',
          icon: Icons.hub_rounded,
          isLoading: _distributing,
          enabled: _hubFiles.isNotEmpty && _selectedDeviceIds.isNotEmpty,
          onPressed: () => _startDistribution(state),
        ),
      ],
    );

    if (isWide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Row(
          children: [
            Expanded(
              flex: 6,
              child: _buildOrbitStage(context, state, devices, progressMap),
            ),
            const SizedBox(width: 22),
            Expanded(
              flex: 5,
              child: queuePanel,
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          SizedBox(
            height: 250,
            child: _buildOrbitStage(context, state, devices, progressMap),
          ),
          const SizedBox(height: 14),
          Expanded(child: queuePanel),
        ],
      ),
    );
  }
}
