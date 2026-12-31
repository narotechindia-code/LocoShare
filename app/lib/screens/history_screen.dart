import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';
import 'transfer_status_screen.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String _selectedTab = 'All';
  String _search = '';
  final TextEditingController _searchCtrl = TextEditingController();

  static const _tabs = [
    (id: 'All', icon: Icons.layers_outlined),
    (id: 'Sent', icon: Icons.north_east_rounded),
    (id: 'Received', icon: Icons.south_west_rounded),
    (id: 'Videos', icon: Icons.play_arrow_rounded),
    (id: 'Photos', icon: Icons.image_outlined),
    (id: 'Files', icon: Icons.folder_outlined),
    (id: 'Failed', icon: Icons.error_outline_rounded),
  ];
  static const _tabIds = {'All', 'Sent', 'Received', 'Videos', 'Photos', 'Files', 'Failed'};
  static const _videoExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp', 'm4v'};
  static const _photoExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'heic', 'heif'};
  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final filter = context.read<AppState>().historyCategoryFilter;
    if (filter != null && _tabIds.contains(filter)) {
      _selectedTab = filter;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<TransferRecord> _filtered(List<TransferRecord> all) {
    final q = _search.trim().toLowerCase();
    return all.where((r) {
      final ext = r.fileType.toLowerCase();
      final tabMatch = switch (_selectedTab) {
        'Sent' => r.direction == TransferDirection.sent,
        'Received' => r.direction == TransferDirection.received,
        'Failed' => r.status == TransferStatus.failed || r.status == TransferStatus.cancelled,
        'Videos' => _videoExts.contains(ext),
        'Photos' => _photoExts.contains(ext),
        'Files' => !_videoExts.contains(ext) && !_photoExts.contains(ext),
        _ => true,
      };
      if (!tabMatch) return false;
      if (q.isNotEmpty) {
        return r.fileName.toLowerCase().contains(q) ||
            r.peerDeviceName.toLowerCase().contains(q) ||
            ext.contains(q);
      }
      return true;
    }).toList();
  }

  String _dateLabel(DateTime ts) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(ts.year, ts.month, ts.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    if (ts.year == now.year) return '${_months[ts.month - 1]} ${ts.day}';
    return '${_months[ts.month - 1]} ${ts.day}, ${ts.year}';
  }

  String _clockTime(DateTime ts) {
    final h12 = ts.hour == 0 ? 12 : (ts.hour > 12 ? ts.hour - 12 : ts.hour);
    final m = ts.minute.toString().padLeft(2, '0');
    final ap = ts.hour >= 12 ? 'PM' : 'AM';
    return '$h12:$m $ap';
  }

  Future<void> _confirmClear(BuildContext context, AppState state) async {
    final confirm = await showLocoBlurDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Clear Transfer History?'),
        content: const Text(
          'This removes history records from LocoShare. Your downloaded files will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: LocoColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear All'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await state.clearAllHistory();
    }
  }

  Future<void> _previewAt(BuildContext context, List<TransferRecord> allItems, int index) async {
    await showInAppFileViewer(
      context,
      items: allItems
          .map(
            (it) => PreviewFileItem(
              id: it.filePath,
              fileName: it.fileName,
              localPath: it.filePath,
              fileSize: it.fileSize,
            ),
          )
          .toList(),
      initialIndex: index,
    );
  }

  Widget _buildCategoryTabs(Color accent, Color onSurf, Color cardColor, bool isDark) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final t in _tabs)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: InkWell(
                onTap: () => setState(() => _selectedTab = t.id),
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: _selectedTab == t.id
                        ? accent.withValues(alpha: isDark ? 0.18 : 0.14)
                        : onSurf.withValues(alpha: isDark ? 0.05 : 0.04),
                    borderRadius: BorderRadius.circular(10),
                    border: _selectedTab == t.id
                        ? Border.all(color: accent.withValues(alpha: 0.55))
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        t.icon,
                        size: 15,
                        color: _selectedTab == t.id ? accent : onSurf.withValues(alpha: 0.58),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        t.id,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _selectedTab == t.id ? onSurf : onSurf.withValues(alpha: 0.66),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onSurf = theme.colorScheme.onSurface;
    final cardColor = theme.cardTheme.color ?? theme.colorScheme.surface;
    final isWide = MediaQuery.of(context).size.width >= 820;

    final items = _filtered(state.history);
    final totalBytes = items.fold<int>(0, (s, r) => s + r.fileSize);

    // Flat sequence of date label headers + individual unified row cards
    final flat = <Object>[];
    String? lastDate;
    for (var i = 0; i < items.length; i++) {
      final label = _dateLabel(items[i].timestamp);
      if (label != lastDate) {
        flat.add(label);
        lastDate = label;
      }
      flat.add((record: items[i], index: i));
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: Padding(
          padding: EdgeInsets.fromLTRB(isWide ? 24 : 14, isWide ? 14 : 10, isWide ? 24 : 14, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Same editorial header style as DeviceMediaScreen / FileManagerScreen
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    'History',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontSize: isWide ? 28 : 22,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (items.isNotEmpty)
                    Text(
                      '${items.length} items • ${formatBytes(totalBytes)}',
                      style: TextStyle(fontSize: 13, color: onSurf.withValues(alpha: 0.48)),
                    ),
                  const Spacer(),
                  if (state.history.isNotEmpty)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        foregroundColor: LocoColors.error,
                        side: BorderSide(color: LocoColors.error.withValues(alpha: 0.35)),
                      ),
                      onPressed: () => _confirmClear(context, state),
                      icon: const Icon(Icons.delete_sweep_rounded, size: 17),
                      label: Text(isWide ? 'Clear History' : 'Clear', style: const TextStyle(fontSize: 12.5)),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // Same category chip strip as FileManagerScreen
              _buildCategoryTabs(accent, onSurf, cardColor, isDark),
              const SizedBox(height: 10),

              // Same inline search field style as DeviceMediaScreen
              SizedBox(
                height: 38,
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _search = v),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Filter transfers by name, extension, or device...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _search.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _search = '');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    filled: true,
                    fillColor: onSurf.withValues(alpha: isDark ? 0.05 : 0.04),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              Container(
                height: 1,
                color: onSurf.withValues(alpha: 0.06),
              ),

              // Unified theme-native card rows (soft shadows, zero harsh borders)
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          _search.isNotEmpty
                              ? 'No transfers match "$_search".'
                              : 'No transfer records in "$_selectedTab".',
                          style: TextStyle(color: onSurf.withValues(alpha: 0.55)),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(top: 10, bottom: 24),
                        itemCount: flat.length,
                        itemBuilder: (_, idx) {
                          final entry = flat[idx];
                          if (entry is String) {
                            return Padding(
                              padding: EdgeInsets.fromLTRB(4, idx == 0 ? 4 : 16, 4, 8),
                              child: Text(
                                entry,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontSize: 13,
                                  color: onSurf.withValues(alpha: 0.58),
                                ),
                              ),
                            );
                          }
                          final data = entry as ({TransferRecord record, int index});
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _buildRowCard(
                              context,
                              state,
                              items,
                              data.record,
                              data.index,
                              accent,
                              cardColor,
                              onSurf,
                              isDark,
                              isWide,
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

  Widget _buildRowCard(
    BuildContext context,
    AppState state,
    List<TransferRecord> allItems,
    TransferRecord r,
    int index,
    Color accent,
    Color cardColor,
    Color onSurf,
    bool isDark,
    bool isWide,
  ) {
    final isSent = r.direction == TransferDirection.sent;
    final isFailed = r.status == TransferStatus.failed || r.status == TransferStatus.cancelled;
    final isLive = r.status == TransferStatus.inProgress;
    final statusColor = isFailed ? LocoColors.error : (isLive ? accent : LocoColors.success);

    return Container(
      decoration: LocoTheme.elevatedBox(
        color: cardColor,
        isDark: isDark,
        radius: 16,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: () => TransferStatusScreen.open(
            context,
            transferId: r.id,
            fallbackRecord: r,
          ),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isWide ? 16 : 12, vertical: 11),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: NativeFileThumbnail(
                      filePath: r.filePath,
                      fileName: r.fileName,
                      width: 44,
                      height: 44,
                      badgeSize: 44,
                      showVideoBadge: false,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: themeText(context, 14.2, onSurf),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(
                            isSent ? Icons.north_east_rounded : Icons.south_west_rounded,
                            size: 13.5,
                            color: statusColor,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${isSent ? "To" : "From"} ${r.peerDeviceName}  •  ${_clockTime(r.timestamp)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.56)),
                            ),
                          ),
                          if (isFailed) ...[
                            const SizedBox(width: 8),
                            Text(
                              r.status.name.toUpperCase(),
                              style: const TextStyle(fontSize: 10.5, color: LocoColors.error),
                            ),
                          ] else if (isLive) ...[
                            const SizedBox(width: 8),
                            Text('LIVE', style: TextStyle(fontSize: 10.5, color: accent)),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  formatBytes(r.fileSize),
                  style: TextStyle(
                    fontSize: 12.8,
                    color: onSurf.withValues(alpha: 0.78),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (isWide) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Preview',
                    onPressed: () => _previewAt(context, allItems, index),
                    icon: Icon(Icons.visibility_outlined,
                        size: 18, color: onSurf.withValues(alpha: 0.60)),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Open Folder',
                    onPressed: () => state.openFolder(r.filePath),
                    icon: Icon(Icons.folder_open_outlined,
                        size: 18, color: onSurf.withValues(alpha: 0.60)),
                  ),
                ],
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.more_vert_rounded,
                      size: 19, color: onSurf.withValues(alpha: 0.55)),
                  onSelected: (action) async {
                    if (action == 'open') {
                      await _previewAt(context, allItems, index);
                    } else if (action == 'folder') {
                      await state.openFolder(r.filePath);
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
                    const PopupMenuItem(value: 'open', child: Text('Preview File')),
                    const PopupMenuItem(value: 'folder', child: Text('Open Folder')),
                    if (r.status == TransferStatus.failed && isSent)
                      const PopupMenuItem(value: 'retry', child: Text('Retry Transfer')),
                    const PopupMenuItem(value: 'remove', child: Text('Remove Entry')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  TextStyle themeText(BuildContext context, double size, Color color) => TextStyle(
        fontSize: size,
        color: color,
      );
}
