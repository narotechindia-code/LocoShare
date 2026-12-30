import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../services/win32_native_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';
import '../widgets/screen_mirror_dialog.dart';

class FileManagerScreen extends StatefulWidget {
  final VoidCallback onOpenConnect;
  const FileManagerScreen({super.key, required this.onOpenConnect});

  @override
  State<FileManagerScreen> createState() => _FileManagerScreenState();
}

class _FileManagerScreenState extends State<FileManagerScreen> {
  String _section = 'Recent';
  bool _gridMode = true;
  bool _loading = false;
  String? _error;
  String? _loadedDeviceId;
  List<Map<String, dynamic>> _items = [];
  final Set<String> _selectedPaths = {};
  final Map<String, Uint8List> _thumbCache = {};
  int _thumbSessionId = 0;

  static const _imgExts = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic'};
  static const _vidExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'};

  static const _sections = [
    (id: 'Recent', label: 'Recent', icon: Icons.access_time_rounded),
    (id: 'Images', label: 'Images', icon: Icons.image_outlined),
    (id: 'Videos', label: 'Videos', icon: Icons.play_circle_outline_rounded),
    (id: 'Audio', label: 'Audio', icon: Icons.audiotrack_outlined),
    (id: 'Documents', label: 'Docs', icon: Icons.description_outlined),
    (id: 'Downloads', label: 'Downloads', icon: Icons.download_outlined),
  ];

  Future<void> _loadRemoteFiles(AppState state, DeviceInfoModel peer) async {
    setState(() {
      _loading = true;
      _error = null;
      _loadedDeviceId = peer.id;
    });
    try {
      final list = await state.network.fetchRemoteFiles(peer, _section);
      if (mounted) {
        setState(() {
          _items = list;
          _loading = false;
          _selectedPaths.clear();
        });
        _loadThumbnailsForList(state, peer, list, ++_thumbSessionId);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not load files from ${peer.name}: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadThumbnailsForList(
    AppState state,
    DeviceInfoModel peer,
    List<Map<String, dynamic>> list,
    int sessionId,
  ) async {
    final pending = <Map<String, dynamic>>[];
    for (final item in list) {
      final path = (item['path'] as String?) ?? '';
      final ext = ((item['ext'] as String?) ?? '').toLowerCase();
      if (path.isEmpty || _thumbCache.containsKey(path)) continue;
      final isImg = _imgExts.contains(ext);
      final isVid = _vidExts.contains(ext);
      if (isImg || isVid) {
        pending.add({'path': path, 'isVideo': isVid});
        if (pending.length >= 96) break;
      }
    }
    for (int i = 0; i < pending.length; i += 16) {
      if (!mounted || sessionId != _thumbSessionId) return;
      final batch = pending.sublist(i, (i + 16).clamp(0, pending.length));
      try {
        final thumbs = await state.network.fetchRemoteThumbnailsBatch(peer, batch);
        if (!mounted || sessionId != _thumbSessionId) return;
        if (thumbs.isNotEmpty) {
          setState(() {
            thumbs.forEach((p, b64) {
              try {
                _thumbCache[p] = base64Decode(b64);
              } catch (_) {}
            });
          });
        }
      } catch (_) {}
    }
  }

  Future<void> _importSelected(AppState state, DeviceInfoModel peer) async {
    if (_selectedPaths.isEmpty) return;
    final paths = _selectedPaths.toList();
    int ok = 0;
    for (final remotePath in paths) {
      try {
        await state.network.pullRemoteFile(peer, remotePath);
        ok++;
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported $ok/${paths.length} file(s) from ${peer.name}'),
          backgroundColor: ok > 0 ? LocoColors.success : LocoColors.error,
        ),
      );
    }
  }

  Future<void> _dragOutToWindows(
    BuildContext context,
    AppState state,
    DeviceInfoModel peer,
    Map<String, dynamic> item,
  ) async {
    if (!Platform.isWindows) return;
    final remotePath = (item['path'] as String?) ?? '';
    final name = (item['name'] as String?) ?? 'file';
    try {
      final localFile = await state.network.pullRemoteFile(peer, remotePath);
      await Win32NativeService.startFileDragOut([localFile.path]);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text('Drag failed for $name: $e'),
              backgroundColor: LocoColors.error,
              duration: const Duration(seconds: 4),
            ),
          );
      }
    }
  }

  Future<void> _copyRemoteFileToPc(
    BuildContext context,
    AppState state,
    DeviceInfoModel peer,
    Map<String, dynamic> item, {
    bool openPreview = false,
  }) async {
    final name = (item['name'] as String?) ?? 'file';
    final size = (item['size'] as int?) ?? 0;
    final remotePath = (item['path'] as String?) ?? '';
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(openPreview ? 'Opening $name...' : 'Copying $name...'),
          duration: const Duration(seconds: 2),
        ),
      );
      final localFile = await state.network.pullRemoteFile(peer, remotePath);
      if (!context.mounted) return;
      if (Platform.isWindows && !openPreview) {
        final copied = Win32NativeService.copyFilesToClipboard([localFile.path]);
        final messenger = ScaffoldMessenger.of(context);
        messenger.clearSnackBars();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              copied
                  ? 'Copied "$name" to PC — press Ctrl+V to paste anywhere.'
                  : 'Saved "$name" to ${localFile.parent.path}',
            ),
            backgroundColor: LocoColors.success,
            duration: const Duration(seconds: 4),
            persist: false,
            behavior: SnackBarBehavior.floating,
            showCloseIcon: true,
            closeIconColor: Colors.white,
            action: SnackBarAction(
              label: 'Preview',
              textColor: Colors.white,
              onPressed: () {
                messenger.hideCurrentSnackBar();
                showInAppFileViewer(
                  context,
                  filePath: localFile.path,
                  fileName: name,
                  fileSize: size,
                );
              },
            ),
          ),
        );
        return;
      }
      await showInAppFileViewer(
        context,
        filePath: localFile.path,
        fileName: name,
        fileSize: size,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to open $name: $e'), backgroundColor: LocoColors.error),
        );
      }
    }
  }

  Future<void> _openMirror(BuildContext context, AppState state, DeviceInfoModel peer) async {
    final ok = await state.startViewingScreen(peer);
    if (!context.mounted) return;
    if (ok) {
      if (!Platform.isWindows) {
        await showScreenMirrorDialog(context);
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            state.lastScreenMirrorError ?? 'Remote screen share declined or unavailable.',
          ),
        ),
      );
    }
  }

  Widget _buildPeerActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
    bool expand = false,
  }) {
    final btn = SizedBox(
      height: 40,
      child: OutlinedButton.icon(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          foregroundColor: color,
        ),
        icon: Icon(icon, size: 16, color: color),
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: color),
        ),
      ),
    );
    return expand ? Expanded(child: btn) : btn;
  }

  Widget _buildFileGrid(
    BuildContext context,
    AppState state,
    DeviceInfoModel activePeer,
    Color accent,
    Color soft, {
    required bool isMobile,
  }) {
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.92,
      ),
      itemCount: _items.length,
      itemBuilder: (ctx, i) => _buildGridCard(ctx, state, activePeer, _items[i], accent, soft),
    );
  }

  Widget _buildGridCard(
    BuildContext context,
    AppState state,
    DeviceInfoModel activePeer,
    Map<String, dynamic> item,
    Color accent,
    Color soft,
  ) {
    final name = (item['name'] as String?) ?? 'file';
    final path = (item['path'] as String?) ?? '';
    final size = (item['size'] as int?) ?? 0;
    final checked = _selectedPaths.contains(path);
    final thumbBytes = _thumbCache[path];

    final card = InkWell(
      onTap: () => _copyRemoteFileToPc(context, state, activePeer, item),
      onDoubleTap: () => _copyRemoteFileToPc(
        context,
        state,
        activePeer,
        item,
        openPreview: true,
      ),
      onLongPress: () => _copyRemoteFileToPc(
        context,
        state,
        activePeer,
        item,
        openPreview: true,
      ),
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: checked
              ? soft
              : Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: checked ? accent : Theme.of(context).dividerColor,
            width: checked ? 1.6 : 1,
          ),
        ),
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Center(
                    child: thumbBytes != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              thumbBytes,
                              width: double.infinity,
                              height: double.infinity,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) =>
                                  FileCategoryBadge(fileName: name, size: 52),
                            ),
                          )
                        : FileCategoryBadge(fileName: name, size: 52),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          if (checked) {
                            _selectedPaths.remove(path);
                          } else {
                            _selectedPaths.add(path);
                          }
                        });
                      },
                      child: CircleAvatar(
                        radius: 13,
                        backgroundColor: checked ? accent : Colors.black45,
                        child: Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: checked ? LocoColors.mainText : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
            Text(
              formatBytes(size),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );

    if (!Platform.isWindows) return card;
    return Draggable<Map<String, dynamic>>(
      data: item,
      onDragStarted: () => _dragOutToWindows(context, state, activePeer, item),
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 150,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: accent, width: 1.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.insert_drive_file_rounded, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.4,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Theme.of(context).dividerColor),
          ),
        ),
      ),
      child: card,
    );
  }

  Widget _buildFileList(
    BuildContext context,
    AppState state,
    DeviceInfoModel activePeer,
    Color accent,
  ) {
    return ListView.separated(
      itemCount: _items.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (ctx, i) {
        final item = _items[i];
        final name = (item['name'] as String?) ?? 'file';
        final path = (item['path'] as String?) ?? '';
        final size = (item['size'] as int?) ?? 0;
        final checked = _selectedPaths.contains(path);
        final thumbBytes = _thumbCache[path];
        final tile = GestureDetector(
          onDoubleTap: () => _copyRemoteFileToPc(
            context,
            state,
            activePeer,
            item,
            openPreview: true,
          ),
          child: ListTile(
            onTap: () => _copyRemoteFileToPc(context, state, activePeer, item),
            leading: thumbBytes != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Image.memory(
                      thumbBytes,
                      width: 42,
                      height: 42,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => FileCategoryBadge(fileName: name),
                    ),
                  )
                : FileCategoryBadge(fileName: name),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(formatBytes(size)),
            trailing: Checkbox(
              value: checked,
              onChanged: (v) {
                setState(() {
                  if (v == true) {
                    _selectedPaths.add(path);
                  } else {
                    _selectedPaths.remove(path);
                  }
                });
              },
            ),
          ),
        );
        if (!Platform.isWindows) return tile;
        return Draggable<Map<String, dynamic>>(
          data: item,
          onDragStarted: () => _dragOutToWindows(context, state, activePeer, item),
          feedback: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: accent, width: 1.5),
              ),
              child: Text(name, style: const TextStyle(fontSize: 12.5)),
            ),
          ),
          child: tile,
        );
      },
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    AppState state,
    DeviceInfoModel activePeer,
    Color accent, {
    required bool isMobile,
  }) {
    final allSelected = _items.isNotEmpty && _selectedPaths.length == _items.length;
    return Row(
      children: [
        Flexible(
          child: SizedBox(
            height: 38,
            child: ElevatedButton.icon(
              onPressed: _selectedPaths.isEmpty
                  ? null
                  : () => _importSelected(state, activePeer),
              style: ElevatedButton.styleFrom(
                padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.download_rounded, size: 17),
              label: Text(
                _selectedPaths.isEmpty
                    ? (isMobile ? 'Import' : 'Import Selected')
                    : 'Import (${_selectedPaths.length})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: () {
            setState(() {
              if (allSelected) {
                _selectedPaths.clear();
              } else {
                _selectedPaths.addAll(_items.map((e) => (e['path'] as String?) ?? ''));
              }
            });
          },
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  allSelected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                  size: 19,
                  color: allSelected ? accent : null,
                ),
                if (!isMobile) ...[
                  const SizedBox(width: 5),
                  const Text('Select all', style: TextStyle(fontSize: 12.5)),
                ],
              ],
            ),
          ),
        ),
        const Spacer(),
        IconButton(
          onPressed: () => setState(() => _gridMode = true),
          icon: Icon(Icons.grid_view_rounded, color: _gridMode ? accent : null, size: 20),
          tooltip: 'Grid view',
        ),
        IconButton(
          onPressed: () => setState(() => _gridMode = false),
          icon: Icon(Icons.view_list_rounded, color: !_gridMode ? accent : null, size: 20),
          tooltip: 'List view',
        ),
        IconButton(
          onPressed: () => _loadRemoteFiles(state, activePeer),
          icon: const Icon(Icons.refresh_rounded, size: 20),
          tooltip: 'Refresh',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final activePeer = state.connectedDevices.firstOrNull;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final soft = theme.colorScheme.secondary;
    final isMobile = MediaQuery.of(context).size.width < 760;

    if (activePeer != null && _loadedDeviceId != activePeer.id && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadRemoteFiles(state, activePeer);
      });
    }

    if (activePeer == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(18)),
                    child: Icon(Icons.phonelink_off_rounded, size: 32, color: accent),
                  ),
                  const SizedBox(height: 16),
                  Text('No Connected Device', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 6),
                  Text(
                    'Connect a phone or PC on the same Wi-Fi to browse and import its files.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 18),
                  ElevatedButton.icon(
                    onPressed: widget.onOpenConnect,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Connect Device'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Mobile responsive stacked layout — zero squeezed columns or clipped text!
    if (isMobile) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          children: [
            // Sleek ambient peer hero card
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isDark
                      ? [Color.lerp(const Color(0xFF121722), accent, 0.14)!, const Color(0xFF0E1118)]
                      : [Color.lerp(Colors.white, accent, 0.16)!, Colors.white],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: accent.withValues(alpha: 0.34)),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: accent.withValues(alpha: 0.32)),
                        ),
                        child: DeviceBrandLogo.forDevice(
                          activePeer,
                          width: 28,
                          height: 28,
                          color: isDark ? Colors.white : LocoColors.mainText,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    activePeer.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: LocoColors.success.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    'Online',
                                    style: TextStyle(fontSize: 11, color: LocoColors.success),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${resolveBrandForDevice(activePeer).displayName} • ${activePeer.ipAddress}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // Highlighted Screen Mirror CTA
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: () => _openMirror(context, state, activePeer),
                      style: ElevatedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                      ),
                      icon: const Icon(Icons.screen_share_rounded, size: 18),
                      label: Text('Mirror ${activePeer.name} Screen'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _buildPeerActionButton(
                        expand: true,
                        icon: Icons.call_rounded,
                        label: 'Call',
                        onTap: () => showDialPhoneDialog(context, state, activePeer),
                      ),
                      const SizedBox(width: 8),
                      _buildPeerActionButton(
                        expand: true,
                        icon: Icons.link_off_rounded,
                        label: 'Disconnect',
                        onTap: () => state.disconnectDevice(activePeer.id),
                      ),
                      const SizedBox(width: 8),
                      _buildPeerActionButton(
                        expand: true,
                        icon: Icons.delete_outline_rounded,
                        label: 'Forget',
                        color: LocoColors.error,
                        onTap: () => confirmAndForgetDevice(context, state, activePeer),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Horizontal category pill strip
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _sections.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (ctx, idx) {
                  final sec = _sections[idx];
                  final selected = _section == sec.id;
                  return ChoiceChip(
                    avatar: Icon(
                      sec.icon,
                      size: 16,
                      color: selected ? accent : null,
                    ),
                    label: Text(sec.label, style: const TextStyle(fontSize: 12.5)),
                    selected: selected,
                    selectedColor: soft,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: selected ? accent.withValues(alpha: 0.65) : theme.dividerColor,
                      ),
                    ),
                    onSelected: (_) {
                      setState(() => _section = sec.id);
                      _loadRemoteFiles(state, activePeer);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 10),

            // Files panel
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: Column(
                    children: [
                      _buildToolbar(context, state, activePeer, accent, isMobile: true),
                      const Divider(height: 12),
                      Expanded(
                        child: _loading
                            ? const Center(child: CircularProgressIndicator())
                            : _error != null
                                ? Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(_error!, textAlign: TextAlign.center),
                                        const SizedBox(height: 10),
                                        OutlinedButton(
                                          onPressed: () => _loadRemoteFiles(state, activePeer),
                                          child: const Text('Retry'),
                                        ),
                                      ],
                                    ),
                                  )
                                : _items.isEmpty
                                    ? Center(
                                        child: Text('No $_section found on ${activePeer.name}.'),
                                      )
                                    : _gridMode
                                        ? _buildFileGrid(context, state, activePeer, accent, soft, isMobile: true)
                                        : _buildFileList(context, state, activePeer, accent),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Tap to open • Use checkbox to import multiple',
                        style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

    // Desktop two-column layout
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
      child: Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 2,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Text(activePeer.name, style: theme.textTheme.titleMedium),
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(
                                  color: LocoColors.success.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'Connected',
                                  style: TextStyle(fontSize: 12, color: LocoColors.success),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _buildPeerActionButton(
                                icon: Icons.history_rounded,
                                label: 'Transfer history',
                                onTap: () => state.navigateToTab(1),
                              ),
                              _buildPeerActionButton(
                                icon: Icons.call_rounded,
                                label: 'Call',
                                onTap: () => showDialPhoneDialog(context, state, activePeer),
                              ),
                              _buildPeerActionButton(
                                icon: Icons.link_off_rounded,
                                label: 'Disconnect',
                                onTap: () => state.disconnectDevice(activePeer.id),
                              ),
                              _buildPeerActionButton(
                                icon: Icons.delete_outline_rounded,
                                label: 'Forget',
                                color: LocoColors.error,
                                onTap: () => confirmAndForgetDevice(context, state, activePeer),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _openMirror(context, state, activePeer),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(14)),
                              child: Icon(Icons.screen_share_rounded, color: accent),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('Screen Mirroring', style: theme.textTheme.titleMedium),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Mirror & control ${activePeer.name} screen',
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 196,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                            child: Text('File Manager', style: theme.textTheme.titleLarge),
                          ),
                          for (final sec in _sections)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: ListTile(
                                dense: true,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                tileColor: _section == sec.id ? soft : Colors.transparent,
                                leading: Icon(sec.icon, size: 19),
                                title: Text(sec.label),
                                onTap: () {
                                  setState(() => _section = sec.id);
                                  _loadRemoteFiles(state, activePeer);
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          _buildToolbar(context, state, activePeer, accent, isMobile: false),
                          const Divider(),
                          Expanded(
                            child: _loading
                                ? const Center(child: CircularProgressIndicator())
                                : _error != null
                                    ? Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(_error!, textAlign: TextAlign.center),
                                            const SizedBox(height: 10),
                                            OutlinedButton(
                                              onPressed: () => _loadRemoteFiles(state, activePeer),
                                              child: const Text('Retry'),
                                            ),
                                          ],
                                        ),
                                      )
                                    : _items.isEmpty
                                        ? Center(
                                            child: Text('No $_section found on ${activePeer.name}.'),
                                          )
                                        : _gridMode
                                            ? GridView.builder(
                                                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                                                  maxCrossAxisExtent: 156,
                                                  mainAxisSpacing: 12,
                                                  crossAxisSpacing: 12,
                                                  childAspectRatio: 0.86,
                                                ),
                                                itemCount: _items.length,
                                                itemBuilder: (ctx, i) => _buildGridCard(
                                                  ctx,
                                                  state,
                                                  activePeer,
                                                  _items[i],
                                                  accent,
                                                  soft,
                                                ),
                                              )
                                            : _buildFileList(context, state, activePeer, accent),
                          ),
                          const SizedBox(height: 8),
                          DragTarget<Map<String, dynamic>>(
                            onAcceptWithDetails: (details) {
                              _copyRemoteFileToPc(context, state, activePeer, details.data);
                            },
                            builder: (ctx, candidate, _) {
                              final active = candidate.isNotEmpty;
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: active ? soft : theme.scaffoldBackgroundColor,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: active ? accent : theme.dividerColor,
                                    width: active ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.save_alt_rounded,
                                      size: 16,
                                      color: active
                                          ? accent
                                          : theme.colorScheme.onSurface.withValues(alpha: 0.65),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        active
                                            ? 'Release to Copy & Save to PC'
                                            : 'Single-click: Copy • Double-click: Open • Drag out to Desktop/Explorer',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
