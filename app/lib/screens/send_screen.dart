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

class SendScreen extends StatefulWidget {
  final VoidCallback onAddDevice;
  const SendScreen({super.key, required this.onAddDevice});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  bool _isDragging = false;
  bool _isPicking = false;
  final Set<String> _selectedDeviceIds = {};

  Future<void> _pickFiles(AppState state) async {
    setState(() => _isPicking = true);
    try {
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
    } finally {
      if (mounted) setState(() => _isPicking = false);
    }
  }

  Future<void> _pickFolder(AppState state) async {
    setState(() => _isPicking = true);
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
      if (mounted) setState(() => _isPicking = false);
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least one destination device.')),
      );
      return;
    }

    final results = await state.sendPendingFilesTo(recipients);
    if (!mounted) return;
    final ok = results.where((r) => r.status == TransferStatus.completed).length;
    final failed = results.length - ok;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? 'Successfully sent $ok file(s)!'
              : '$ok sent, $failed failed or cancelled.',
        ),
        backgroundColor: failed == 0 ? LocoColors.success : LocoColors.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final files = state.pendingFiles;
    final devices = state.connectedDevices;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Send Files', style: Theme.of(context).textTheme.headlineMedium),
          if (state.oneClickNotice != null) ...[
            const SizedBox(height: 10),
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
          const SizedBox(height: 16),

          // Drag & Drop Zone
          DropTarget(
            onDragEntered: (_) => setState(() => _isDragging = true),
            onDragExited: (_) => setState(() => _isDragging = false),
            onDragDone: (details) {
              setState(() => _isDragging = false);
              _handleDrop(details, state);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
              decoration: BoxDecoration(
                color: _isDragging ? soft : Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _isDragging ? accent : Theme.of(context).dividerColor,
                  width: _isDragging ? 2 : 1.4,
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: soft,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.cloud_upload_outlined, color: accent, size: 30),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Drag and drop files here',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text('or', style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      LocoLoadingButton(
                        label: 'Select Files',
                        loadingLabel: 'Opening...',
                        icon: Icons.folder_open_rounded,
                        isLoading: _isPicking,
                        onPressed: () => _pickFiles(state),
                      ),
                      LocoLoadingButton(
                        label: 'Select Folder',
                        loadingLabel: 'Scanning...',
                        icon: Icons.create_new_folder_outlined,
                        outlined: true,
                        isLoading: _isPicking,
                        onPressed: () => _pickFolder(state),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Selected Files + Recipients
          Expanded(
            child: ListView(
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
                        onPressed: state.clearPendingFiles,
                        child: const Text('Clear All'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (files.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No files selected yet. Add files or a folder above.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  )
                else
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < files.length; i++) ...[
                          ListTile(
                            leading: FileCategoryBadge(fileName: files[i].name),
                            title: Text(
                              files[i].name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(formatBytes(files[i].size)),
                            trailing: IconButton(
                              icon: const Icon(Icons.close_rounded),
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
                const SizedBox(height: 18),

                // Destination Devices
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Destination Devices',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    TextButton.icon(
                      onPressed: widget.onAddDevice,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Pair Device'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (devices.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No devices available. Pair a device on the same network.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  )
                else
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final d in devices)
                        FilterChip(
                          selected: _selectedDeviceIds.contains(d.id),
                          label: Text('${d.name} (${d.isOnline ? "Online" : "Offline"})'),
                          avatar: Icon(
                            deviceTypeIcon(d.deviceType, d.platform),
                            size: 18,
                          ),
                          selectedColor: soft,
                          checkmarkColor: LocoColors.mainText,
                          onSelected: (val) {
                            setState(() {
                              if (val) {
                                _selectedDeviceIds.add(d.id);
                              } else {
                                _selectedDeviceIds.remove(d.id);
                              }
                            });
                          },
                        ),
                    ],
                  ),

                if (state.isSending) ...[
                  const SizedBox(height: 18),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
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
                            child: LinearProgressIndicator(
                              value: state.sendProgress,
                              minHeight: 8,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: state.cancelActiveSend,
                              child: const Text(
                                'Cancel Transfer',
                                style: TextStyle(color: LocoColors.error),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 12),
          LocoLoadingButton(
            width: double.infinity,
            height: 52,
            label: 'Send',
            loadingLabel: 'Preparing...',
            icon: Icons.send_rounded,
            isLoading: state.isSending,
            enabled: files.isNotEmpty && _selectedDeviceIds.isNotEmpty,
            onPressed: () => _startSend(state),
          ),
        ],
          ),
        ),
      ),
    );
  }
}
