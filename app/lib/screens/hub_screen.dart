import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';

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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final devices = state.connectedDevices;
    final progressMap = state.hubProgress;
    final totalFileSize = _hubFiles.fold<int>(0, (s, f) => s + f.size);
    final totalDistributionSize = totalFileSize * _selectedDeviceIds.length;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Hub', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 4),
          Text(
            'Distribute files or folders to multiple connected devices simultaneously.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),

          Expanded(
            child: ListView(
              children: [
                // File Selection
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Files (${_hubFiles.length}) • ${formatBytes(totalFileSize)}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Wrap(
                              spacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _distributing ? null : _pickFiles,
                                  icon: const Icon(Icons.insert_drive_file_outlined, size: 18),
                                  label: const Text('Add Files'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _distributing ? null : _pickFolder,
                                  icon: const Icon(Icons.folder_outlined, size: 18),
                                  label: const Text('Add Folder'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (_hubFiles.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (final f in _hubFiles.take(5))
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: FileCategoryBadge(fileName: f.name, size: 32),
                              title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(formatBytes(f.size)),
                              trailing: IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: _distributing
                                    ? null
                                    : () => setState(() => _hubFiles.remove(f)),
                              ),
                            ),
                          if (_hubFiles.length > 5)
                            Text(
                              '+ ${_hubFiles.length - 5} more files',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // Recipients
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Recipients (${_selectedDeviceIds.length}/${devices.length}) • Total ${formatBytes(totalDistributionSize)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: _distributing
                              ? null
                              : () => setState(
                                    () => _selectedDeviceIds.addAll(devices.map((d) => d.id)),
                                  ),
                          child: const Text('Select All'),
                        ),
                        TextButton(
                          onPressed: _distributing
                              ? null
                              : () => setState(() => _selectedDeviceIds.clear()),
                          child: const Text('Deselect All'),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (devices.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No connected devices available for Hub distribution.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  )
                else
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < devices.length; i++) ...[
                          CheckboxListTile(
                            value: _selectedDeviceIds.contains(devices[i].id),
                            onChanged: _distributing
                                ? null
                                : (v) => setState(() {
                                      if (v == true) {
                                        _selectedDeviceIds.add(devices[i].id);
                                      } else {
                                        _selectedDeviceIds.remove(devices[i].id);
                                      }
                                    }),
                            secondary: Icon(
                              deviceTypeIcon(devices[i].deviceType, devices[i].platform),
                            ),
                            title: Text(devices[i].name),
                            subtitle: DeviceStatusDot(status: devices[i].status),
                          ),
                          if (i < devices.length - 1) const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),

                // Per-device progress
                if (progressMap.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Distribution Progress', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (final entry in progressMap.values)
                          Padding(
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
                      ],
                    ),
                  ),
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
          ),
        ),
      ),
    );
  }
}
