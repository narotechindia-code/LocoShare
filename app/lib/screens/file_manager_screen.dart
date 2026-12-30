import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../services/win32_native_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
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
    (id: 'Recent', label: 'Recent files', icon: Icons.access_time_rounded),
    (id: 'Images', label: 'Images', icon: Icons.image_outlined),
    (id: 'Videos', label: 'Videos', icon: Icons.play_circle_outline_rounded),
    (id: 'Audio', label: 'Audio', icon: Icons.audiotrack_outlined),
    (id: 'Documents', label: 'Documents', icon: Icons.description_outlined),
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
          content: Text(openPreview ? 'Opening $name...' : 'Copying $name to PC clipboard...'),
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
          SnackBar(content: Text('Failed to copy $name: $e'), backgroundColor: LocoColors.error),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final activePeer = state.connectedDevices.firstOrNull;
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;

    if (activePeer != null && _loadedDeviceId != activePeer.id && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadRemoteFiles(state, activePeer);
      });
    }

    if (activePeer == null) {
      return Center(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(32),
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
                Text('No Connected Device', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  'File Manager browses files on your connected phone or PC.\nConnect a device to view and import its files.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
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
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
      child: Column(
        children: [
          // Top 2-card strip with UNIFORM height via IntrinsicHeight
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
                              Text(activePeer.name, style: Theme.of(context).textTheme.titleMedium),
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
                              OutlinedButton(
                                onPressed: () => state.navigateToTab(1),
                                child: const Text('Transfer history'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => showDialPhoneDialog(context, state, activePeer),
                                icon: const Icon(Icons.call_rounded, size: 16),
                                label: const Text('Call'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => state.disconnectDevice(activePeer.id),
                                icon: const Icon(Icons.link_off_rounded, size: 16),
                                label: const Text('Disconnect'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => confirmAndForgetDevice(context, state, activePeer),
                                icon: const Icon(Icons.delete_outline_rounded, size: 16, color: LocoColors.error),
                                label: const Text('Forget', style: TextStyle(color: LocoColors.error)),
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
                    onTap: () async {
                      final ok = await state.startViewingScreen(activePeer);
                      if (!context.mounted) return;
                      if (ok) {
                        await showScreenMirrorDialog(context);
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              state.lastScreenMirrorError ??
                                  'Remote screen share declined or unavailable.',
                            ),
                          ),
                        );
                      }
                    },
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(14)),
                              child: Icon(Icons.screen_share_rounded, color: accent),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('Screen Mirroring', style: Theme.of(context).textTheme.titleMedium),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Mirror & control ${activePeer.name} screen',
                                    style: Theme.of(context).textTheme.bodyMedium,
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

          // Split File Manager Body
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
                            child: Text('File Manager', style: Theme.of(context).textTheme.titleLarge),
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
                          Row(
                            children: [
                              ElevatedButton.icon(
                                onPressed: _selectedPaths.isEmpty
                                    ? null
                                    : () => _importSelected(state, activePeer),
                                icon: const Icon(Icons.download_rounded, size: 18),
                                label: Text(
                                  _selectedPaths.isEmpty
                                      ? 'Import Selected'
                                      : 'Import (${_selectedPaths.length})',
                                ),
                              ),
                              const SizedBox(width: 12),
                              Checkbox(
                                value: _items.isNotEmpty && _selectedPaths.length == _items.length,
                                onChanged: (v) {
                                  setState(() {
                                    if (v == true) {
                                      _selectedPaths.addAll(
                                        _items.map((e) => (e['path'] as String?) ?? ''),
                                      );
                                    } else {
                                      _selectedPaths.clear();
                                    }
                                  });
                                },
                              ),
                              const Text('Select all'),
                              const Spacer(),
                              IconButton(
                                onPressed: () => setState(() => _gridMode = true),
                                icon: Icon(Icons.grid_view_rounded, color: _gridMode ? accent : null),
                              ),
                              IconButton(
                                onPressed: () => setState(() => _gridMode = false),
                                icon: Icon(Icons.view_list_rounded, color: !_gridMode ? accent : null),
                              ),
                              IconButton(
                                onPressed: () => _loadRemoteFiles(state, activePeer),
                                icon: const Icon(Icons.refresh_rounded),
                              ),
                            ],
                          ),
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
                                                  maxCrossAxisExtent: 150,
                                                  mainAxisSpacing: 12,
                                                  crossAxisSpacing: 12,
                                                  childAspectRatio: 0.85,
                                                ),
                                                itemCount: _items.length,
                                                itemBuilder: (ctx, i) {
                                                  final item = _items[i];
                                                  final name = (item['name'] as String?) ?? 'file';
                                                  final path = (item['path'] as String?) ?? '';
                                                  final size = (item['size'] as int?) ?? 0;
                                                  final checked = _selectedPaths.contains(path);
                                                  final thumbBytes = _thumbCache[path];
                                                  return Draggable<Map<String, dynamic>>(
                                                    data: item,
                                                    onDragStarted: () {
                                                      if (Platform.isWindows) {
                                                        _dragOutToWindows(context, state, activePeer, item);
                                                      }
                                                    },
                                                    feedback: Material(
                                                      elevation: 6,
                                                      borderRadius: BorderRadius.circular(14),
                                                      child: Container(
                                                        width: 140,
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
                                                      opacity: 0.45,
                                                      child: Container(
                                                        decoration: BoxDecoration(
                                                          borderRadius: BorderRadius.circular(14),
                                                          border: Border.all(color: Theme.of(context).dividerColor),
                                                        ),
                                                      ),
                                                    ),
                                                    child: InkWell(
                                                    onTap: () => _copyRemoteFileToPc(context, state, activePeer, item),
                                                    onDoubleTap: () => _copyRemoteFileToPc(
                                                      context,
                                                      state,
                                                      activePeer,
                                                      item,
                                                      openPreview: true,
                                                    ),
                                                    borderRadius: BorderRadius.circular(14),
                                                    child: Container(
                                                      padding: const EdgeInsets.all(8),
                                                      decoration: BoxDecoration(
                                                        color: checked
                                                            ? soft
                                                            : Theme.of(context).scaffoldBackgroundColor,
                                                        borderRadius: BorderRadius.circular(14),
                                                        border: Border.all(
                                                          color: checked ? accent : Theme.of(context).dividerColor,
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
                                                                          borderRadius: BorderRadius.circular(10),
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
                                                                  top: 2,
                                                                  right: 2,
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
                                                                      radius: 12,
                                                                      backgroundColor: checked ? accent : Colors.black38,
                                                                      child: Icon(
                                                                        Icons.check_rounded,
                                                                        size: 14,
                                                                        color: checked ? LocoColors.mainText : Colors.white,
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                          const SizedBox(height: 6),
                                                          Text(
                                                            name,
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                            style: const TextStyle(fontSize: 12),
                                                          ),
                                                          Text(
                                                            formatBytes(size),
                                                            style: Theme.of(context)
                                                                .textTheme
                                                                .bodyMedium
                                                                ?.copyWith(fontSize: 11),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    ),
                                                  );
                                                },
                                              )
                                            : ListView.separated(
                                                itemCount: _items.length,
                                                separatorBuilder: (_, __) => const Divider(height: 1),
                                                itemBuilder: (ctx, i) {
                                                  final item = _items[i];
                                                  final name = (item['name'] as String?) ?? 'file';
                                                  final path = (item['path'] as String?) ?? '';
                                                  final size = (item['size'] as int?) ?? 0;
                                                  final checked = _selectedPaths.contains(path);
                                                  final thumbBytes = _thumbCache[path];
                                                  return Draggable<Map<String, dynamic>>(
                                                    data: item,
                                                    onDragStarted: () {
                                                      if (Platform.isWindows) {
                                                        _dragOutToWindows(context, state, activePeer, item);
                                                      }
                                                    },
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
                                                    child: GestureDetector(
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
                                                            borderRadius: BorderRadius.circular(8),
                                                            child: Image.memory(
                                                              thumbBytes,
                                                              width: 40,
                                                              height: 40,
                                                              fit: BoxFit.cover,
                                                              gaplessPlayback: true,
                                                              errorBuilder: (_, __, ___) =>
                                                                  FileCategoryBadge(fileName: name),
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
                                                  ),
                                                  );
                                                },
                                              ),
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
                                  color: active ? soft : Theme.of(context).scaffoldBackgroundColor,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: active ? accent : Theme.of(context).dividerColor,
                                    width: active ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.save_alt_rounded,
                                      size: 16,
                                      color: active ? accent : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      active
                                          ? 'Release to Copy & Save to PC'
                                          : 'Single-click: Copy • Double-click: Open • Drag out to Desktop/Explorer',
                                      style: Theme.of(context).textTheme.bodySmall,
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
