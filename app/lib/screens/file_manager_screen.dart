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
  bool _importingSingle = false;
  String? _error;
  String? _loadedDeviceId;
  List<Map<String, dynamic>> _items = [];
  Map<String, dynamic>? _focusedItem;
  final Set<String> _selectedPaths = {};
  final Map<String, Uint8List> _thumbCache = {};
  final Map<String, String> _previewLocalCache = {};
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
      _focusedItem = null;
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
      final isPdf = ext == 'pdf';
      if (isImg || isVid || isPdf) {
        pending.add({'path': path, 'isVideo': isVid});
        if (pending.length >= 120) break;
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
      state.showResultToast(
        'Imported $ok/${paths.length} file(s) from ${peer.name}',
        isSuccess: ok > 0,
        isError: ok == 0,
      );
      setState(() => _selectedPaths.clear());
    }
  }

  Future<void> _importSingleItem(
    BuildContext context,
    AppState state,
    DeviceInfoModel peer,
    Map<String, dynamic> item, {
    bool copyToClipboard = false,
    bool openPreview = false,
  }) async {
    final name = (item['name'] as String?) ?? 'file';
    final remotePath = (item['path'] as String?) ?? '';
    setState(() => _importingSingle = true);
    try {
      final localFile = await state.network.pullRemoteFile(peer, remotePath);
      _previewLocalCache[remotePath] = localFile.path;
      if (!context.mounted) return;
      if (openPreview) {
        final idx = _items.indexWhere((e) => e['path'] == remotePath);
        await _openFullScreenPreview(context, state, peer, idx >= 0 ? idx : 0);
      } else if (copyToClipboard && Platform.isWindows) {
        final copied = Win32NativeService.copyFilesToClipboard([localFile.path]);
        state.showResultToast(
          copied ? 'Copied "$name" — press Ctrl+V to paste.' : 'Saved "$name" to Downloads.',
          isSuccess: true,
        );
      } else {
        state.showResultToast(
          'Imported "$name" to ${localFile.parent.path}',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (context.mounted) {
        state.showResultToast('Failed to import $name: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _importingSingle = false);
    }
  }

  Future<void> _openFullScreenPreview(
    BuildContext context,
    AppState state,
    DeviceInfoModel peer,
    int initialIndex,
  ) async {
    final previewItems = <PreviewFileItem>[];
    for (final it in _items) {
      final remotePath = (it['path'] as String?) ?? '';
      final name = (it['name'] as String?) ?? 'file';
      final size = (it['size'] as int?) ?? 0;
      final cached = _previewLocalCache[remotePath];
      final validCached = (cached != null && File(cached).existsSync()) ? cached : null;
      previewItems.add(
        PreviewFileItem(
          id: remotePath,
          fileName: name,
          localPath: validCached,
          fileSize: size,
          thumbnailBytes: _thumbCache[remotePath],
          isRemote: true,
          resolveLocalPath: () async {
            final existing = _previewLocalCache[remotePath];
            if (existing != null && File(existing).existsSync()) return existing;
            final pulled = await state.network.pullRemoteFile(peer, remotePath);
            _previewLocalCache[remotePath] = pulled.path;
            return pulled.path;
          },
          onImport: () async {
            final pulled = await state.network.pullRemoteFile(peer, remotePath);
            _previewLocalCache[remotePath] = pulled.path;
            return pulled.path;
          },
        ),
      );
    }
    if (!context.mounted || previewItems.isEmpty) return;
    await showInAppFileViewer(
      context,
      items: previewItems,
      initialIndex: initialIndex.clamp(0, previewItems.length - 1),
      selectedIds: _selectedPaths,
      onToggleSelect: (pItem) {
        setState(() {
          if (_selectedPaths.contains(pItem.id)) {
            _selectedPaths.remove(pItem.id);
          } else {
            _selectedPaths.add(pItem.id);
          }
        });
      },
    );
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
        state.showResultToast('Drag failed for $name: $e', isError: true);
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
      state.showResultToast(
        state.lastScreenMirrorError ?? 'Remote screen share declined or unavailable.',
        isError: true,
      );
    }
  }

  /// Sleek inline Import / Open / Copy dock shown whenever any remote item is clicked!
  Widget _buildFocusedItemBar(
    BuildContext context,
    AppState state,
    DeviceInfoModel peer,
    Map<String, dynamic> item,
    Color accent,
    bool isDark,
    bool isMobile,
  ) {
    final name = (item['name'] as String?) ?? 'file';
    final path = (item['path'] as String?) ?? '';
    final size = (item['size'] as int?) ?? 0;
    final thumbBytes = _thumbCache[path];
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 16, vertical: 10),
      decoration: LocoTheme.elevatedBox(
        color: Theme.of(context).cardTheme.color!,
        isDark: isDark,
        radius: 16,
        elevated: true,
        accentGlow: accent.withValues(alpha: 0.45),
      ),
      child: isMobile
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    thumbBytes != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(thumbBytes, width: 38, height: 38, fit: BoxFit.cover),
                          )
                        : FileCategoryBadge(fileName: name, size: 38),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                          Text(formatBytes(size), style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11)),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _focusedItem = null),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: SizedBox(
                        height: 42,
                        child: ElevatedButton.icon(
                          onPressed: _importingSingle
                              ? null
                              : () => _importSingleItem(context, state, peer, item),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: onAccent,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: _importingSingle
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.download_rounded, size: 16),
                          label: Text(_importingSingle ? 'Importing...' : 'Import', style: const TextStyle(fontSize: 13.5)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: OutlinedButton.icon(
                          onPressed: _importingSingle
                              ? null
                              : () {
                                  final idx = _items.indexWhere((e) => e['path'] == path);
                                  _openFullScreenPreview(context, state, peer, idx >= 0 ? idx : 0);
                                },
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text('Open', style: TextStyle(fontSize: 13)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            )
          : Row(
              children: [
                thumbBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(thumbBytes, width: 40, height: 40, fit: BoxFit.cover),
                      )
                    : FileCategoryBadge(fileName: name, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
                      Text(
                        '${formatBytes(size)}  •  From ${peer.name}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton.icon(
                  onPressed: _importingSingle
                      ? null
                      : () => _importSingleItem(context, state, peer, item),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: onAccent,
                    elevation: 0,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: _importingSingle
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded, size: 17),
                  label: Text(_importingSingle ? 'Importing...' : 'Import to PC'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _importingSingle
                      ? null
                      : () => _importSingleItem(
                            context,
                            state,
                            peer,
                            item,
                            copyToClipboard: true,
                          ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('Copy'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _importingSingle
                      ? null
                      : () {
                          final idx = _items.indexWhere((e) => e['path'] == path);
                          _openFullScreenPreview(context, state, peer, idx >= 0 ? idx : 0);
                        },
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('Preview'),
                ),
                const SizedBox(width: 4),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _focusedItem = null),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
    );
  }

  Widget _buildGridCard(
    BuildContext context,
    AppState state,
    DeviceInfoModel activePeer,
    Map<String, dynamic> item,
    Color accent,
    bool isDark,
  ) {
    final name = (item['name'] as String?) ?? 'file';
    final path = (item['path'] as String?) ?? '';
    final size = (item['size'] as int?) ?? 0;
    final ext = ((item['ext'] as String?) ?? '').toUpperCase();
    final checked = _selectedPaths.contains(path);
    final focused = _focusedItem?['path'] == path;
    final thumbBytes = _thumbCache[path];

    final card = InkWell(
      onTap: () => setState(() => _focusedItem = item),
      onDoubleTap: () {
        final idx = _items.indexWhere((e) => e['path'] == path);
        _openFullScreenPreview(context, state, activePeer, idx >= 0 ? idx : 0);
      },
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(14),
          border: (checked || focused) ? Border.all(color: accent, width: 2) : null,
          boxShadow: LocoTheme.softShadow(
            isDark,
            elevated: checked || focused,
            accentGlow: (checked || focused) ? accent : null,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  thumbBytes != null
                      ? Image.memory(
                          thumbBytes,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => Center(
                            child: FileCategoryBadge(fileName: name, size: 46),
                          ),
                        )
                      : Container(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.03)
                              : Colors.black.withValues(alpha: 0.025),
                          child: Center(child: FileCategoryBadge(fileName: name, size: 46)),
                        ),
                  if (thumbBytes != null && _vidExts.contains(ext.toLowerCase()))
                    Center(
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.56),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                      ),
                    ),
                  if (ext.isNotEmpty)
                    Positioned(
                      left: 7,
                      bottom: 7,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(ext, style: const TextStyle(fontSize: 9.5, color: Colors.white)),
                      ),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: GestureDetector(
                      onTap: () => setState(() {
                        if (checked) {
                          _selectedPaths.remove(path);
                        } else {
                          _selectedPaths.add(path);
                        }
                      }),
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: checked ? accent : Colors.black.withValues(alpha: 0.44),
                          border: Border.all(
                            color: checked ? accent : Colors.white.withValues(alpha: 0.72),
                            width: 1.3,
                          ),
                        ),
                        child: checked
                            ? Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: ThemeData.estimateBrightnessForColor(accent) ==
                                        Brightness.dark
                                    ? Colors.white
                                    : LocoColors.mainText,
                              )
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.2)),
                  Text(
                    formatBytes(size),
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.50),
                    ),
                  ),
                ],
              ),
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
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 150,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent, width: 1.5),
          ),
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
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
    bool isDark,
  ) {
    final onSurf = Theme.of(context).colorScheme.onSurface;
    return ListView.builder(
      itemCount: _items.length,
      itemBuilder: (ctx, i) {
        final item = _items[i];
        final name = (item['name'] as String?) ?? 'file';
        final path = (item['path'] as String?) ?? '';
        final size = (item['size'] as int?) ?? 0;
        final checked = _selectedPaths.contains(path);
        final focused = _focusedItem?['path'] == path;
        final thumbBytes = _thumbCache[path];
        final row = InkWell(
          onTap: () => setState(() => _focusedItem = item),
          onDoubleTap: () {
            final idx = _items.indexWhere((e) => e['path'] == path);
            _openFullScreenPreview(context, state, activePeer, idx >= 0 ? idx : 0);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: (focused || checked)
                  ? accent.withValues(alpha: isDark ? 0.14 : 0.10)
                  : Colors.transparent,
              border: Border(
                bottom: BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.05),
                ),
              ),
            ),
            child: Row(
              children: [
                thumbBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          thumbBytes,
                          width: 38,
                          height: 38,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => FileCategoryBadge(fileName: name),
                        ),
                      )
                    : FileCategoryBadge(fileName: name, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                      Text(formatBytes(size), style: TextStyle(fontSize: 11.5, color: onSurf.withValues(alpha: 0.50))),
                    ],
                  ),
                ),
                Checkbox(
                  value: checked,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selectedPaths.add(path);
                    } else {
                      _selectedPaths.remove(path);
                    }
                  }),
                ),
              ],
            ),
          ),
        );
        if (!Platform.isWindows) return row;
        return Draggable<Map<String, dynamic>>(
          data: item,
          onDragStarted: () => _dragOutToWindows(context, state, activePeer, item),
          feedback: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: accent, width: 1.5),
              ),
              child: Text(name, style: const TextStyle(fontSize: 12.5)),
            ),
          ),
          child: row,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final activePeer = state.connectedDevices.firstOrNull;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onSurf = theme.colorScheme.onSurface;
    final isMobile = MediaQuery.of(context).size.width < 760;

    if (activePeer != null && _loadedDeviceId != activePeer.id && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadRemoteFiles(state, activePeer);
      });
    }

    if (activePeer == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.devices_other_rounded, size: 48, color: onSurf.withValues(alpha: 0.35)),
              const SizedBox(height: 14),
              Text('No connected device', style: theme.textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                'Pair a phone or PC on the same Wi-Fi to browse and import its files.',
                textAlign: TextAlign.center,
                style: TextStyle(color: onSurf.withValues(alpha: 0.58)),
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
      );
    }

    final contentBody = _loading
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
                    child: Text(
                      'No $_section found on ${activePeer.name}.',
                      style: TextStyle(color: onSurf.withValues(alpha: 0.55)),
                    ),
                  )
                : _gridMode
                    ? GridView.builder(
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: isMobile ? 190 : 172,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.90,
                        ),
                        itemCount: _items.length,
                        itemBuilder: (ctx, i) => _buildGridCard(
                          ctx,
                          state,
                          activePeer,
                          _items[i],
                          accent,
                          isDark,
                        ),
                      )
                    : _buildFileList(context, state, activePeer, accent, isDark);

    return Padding(
      padding: EdgeInsets.fromLTRB(isMobile ? 14 : 24, isMobile ? 10 : 14, isMobile ? 14 : 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Clean architectural header bar (no bloated boxes!)
          Row(
            children: [
              DeviceBrandLogo.forDevice(
                activePeer,
                width: 28,
                height: 22,
                color: onSurf,
              ),
              const SizedBox(width: 10),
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
                            style: theme.textTheme.titleLarge?.copyWith(fontSize: isMobile ? 18 : 22),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const CircleAvatar(radius: 3.5, backgroundColor: LocoColors.success),
                        const SizedBox(width: 5),
                        Text(
                          '${_items.length}',
                          style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.5)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (!isMobile) ...[
                OutlinedButton.icon(
                  onPressed: () => _openMirror(context, state, activePeer),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36)),
                  icon: const Icon(Icons.screen_share_rounded, size: 16),
                  label: const Text('Mirror'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => showDialPhoneDialog(context, state, activePeer),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36)),
                  icon: const Icon(Icons.call_rounded, size: 16),
                  label: const Text('Call'),
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _gridMode = !_gridMode),
                icon: Icon(_gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded, size: 20),
                tooltip: _gridMode ? 'List view' : 'Grid view',
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => _loadRemoteFiles(state, activePeer),
                icon: const Icon(Icons.refresh_rounded, size: 20),
                tooltip: 'Refresh',
              ),
            ],
          ),
          if (isMobile) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton.icon(
                      onPressed: () => _openMirror(context, state, activePeer),
                      icon: const Icon(Icons.screen_share_rounded, size: 16),
                      label: const Text('Mirror', style: TextStyle(fontSize: 13)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton.icon(
                      onPressed: () => showDialPhoneDialog(context, state, activePeer),
                      icon: const Icon(Icons.call_rounded, size: 16),
                      label: const Text('Call', style: TextStyle(fontSize: 13)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => state.disconnectDevice(activePeer.id),
                  icon: const Icon(Icons.link_off_rounded, size: 18),
                  tooltip: 'Disconnect',
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => confirmAndForgetDevice(context, state, activePeer),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: LocoColors.error),
                  tooltip: 'Forget',
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),

          // Category strip
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final sec in _sections)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: InkWell(
                      onTap: () {
                        setState(() => _section = sec.id);
                        _loadRemoteFiles(state, activePeer);
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: _section == sec.id
                              ? accent.withValues(alpha: isDark ? 0.18 : 0.14)
                              : (isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : Colors.black.withValues(alpha: 0.035)),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _section == sec.id
                                ? accent.withValues(alpha: 0.55)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              sec.icon,
                              size: 15,
                              color: _section == sec.id ? accent : onSurf.withValues(alpha: 0.58),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              sec.label,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: _section == sec.id ? onSurf : onSurf.withValues(alpha: 0.68),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_selectedPaths.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  ElevatedButton.icon(
                    onPressed: () => _importSelected(state, activePeer),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor:
                          ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
                              ? Colors.white
                              : LocoColors.mainText,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text('Import (${_selectedPaths.length})'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: 1,
            color: isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.06),
          ),
          const SizedBox(height: 12),

          Expanded(child: contentBody),

          if (_focusedItem != null)
            _buildFocusedItemBar(
              context,
              state,
              activePeer,
              _focusedItem!,
              accent,
              isDark,
              isMobile,
            ),
        ],
      ),
    );
  }
}
