import 'dart:io';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String _selectedTab = 'All';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final filter = context.read<AppState>().historyCategoryFilter;
    if (filter != null) {
      _selectedTab = filter;
    }
  }

  List<TransferRecord> _filtered(List<TransferRecord> all) {
    switch (_selectedTab) {
      case 'Sent':
        return all.where((r) => r.direction == TransferDirection.sent).toList();
      case 'Received':
        return all.where((r) => r.direction == TransferDirection.received).toList();
      case 'Failed':
        return all.where((r) => r.status == TransferStatus.failed).toList();
      case 'Videos':
        return all.where((r) {
          final e = r.fileType.toLowerCase();
          return ['mp4', 'mkv', 'mov', 'avi', 'webm'].contains(e);
        }).toList();
      case 'Photos':
        return all.where((r) {
          final e = r.fileType.toLowerCase();
          return ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'].contains(e);
        }).toList();
      case 'Files':
        return all.where((r) {
          final e = r.fileType.toLowerCase();
          return !['mp4', 'mkv', 'mov', 'avi', 'webm', 'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp']
              .contains(e);
        }).toList();
      default:
        return all;
    }
  }

  Future<void> _openFolder(String filePath) async {
    final dir = p.dirname(filePath);
    if (Platform.isWindows) {
      await Process.run('explorer.exe', [dir]);
    } else {
      await OpenFilex.open(dir);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final items = _filtered(state.history);
    final tabs = ['All', 'Sent', 'Received', 'Failed', 'Videos', 'Photos', 'Files'];

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('History', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final t in tabs)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(t),
                      selected: _selectedTab == t,
                      selectedColor: Theme.of(context).colorScheme.secondary,
                      onSelected: (_) => setState(() => _selectedTab = t),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      'No transfer records in "$_selectedTab".',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final r = items[index];
                      final isOk = r.status == TransferStatus.completed;
                      return Card(
                        child: ListTile(
                          onTap: () => showInAppFileViewer(
                            context,
                            filePath: r.filePath,
                            fileName: r.fileName,
                            fileSize: r.fileSize,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          leading: FileCategoryBadge(fileName: r.fileName),
                          title: Text(
                            r.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 2),
                              Text(
                                '${formatBytes(r.fileSize)} • ${r.direction == TransferDirection.sent ? "To" : "From"} ${r.peerDeviceName}',
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${r.status.name.toUpperCase()} • ${formatRelativeTime(r.timestamp)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isOk ? LocoColors.success : LocoColors.error,
                                ),
                              ),
                            ],
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) async {
                              if (action == 'open') {
                                await showInAppFileViewer(
                                  context,
                                  filePath: r.filePath,
                                  fileName: r.fileName,
                                  fileSize: r.fileSize,
                                );
                              } else if (action == 'folder') {
                                await _openFolder(r.filePath);
                              } else if (action == 'retry') {
                                final file = File(r.filePath);
                                if (file.existsSync()) {
                                  state.openSend(preselected: [
                                    PendingTransferFile(
                                      id: r.id,
                                      name: r.fileName,
                                      path: r.filePath,
                                      size: r.fileSize,
                                      extension: r.fileType,
                                    ),
                                  ]);
                                }
                              } else if (action == 'remove') {
                                await state.removeHistoryEntry(r.id);
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(value: 'open', child: Text('Open File')),
                              const PopupMenuItem(value: 'folder', child: Text('Open Folder')),
                              if (r.status == TransferStatus.failed &&
                                  r.direction == TransferDirection.sent)
                                const PopupMenuItem(
                                  value: 'retry',
                                  child: Text('Retry Failed Transfer'),
                                ),
                              const PopupMenuItem(
                                value: 'remove',
                                child: Text('Remove History Entry'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
        ),
      ),
    );
  }
}
