import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';

enum MediaSortOption { newest, oldest, nameAsc, largest }

const Set<String> _kVideoExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'};
const Set<String> _kPhotoExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'heic'};

class _ScannedFileEntry {
  final String name;
  final String path;
  final String folder;
  final int size;
  final String ext;
  final int modifiedMs;

  const _ScannedFileEntry({
    required this.name,
    required this.path,
    required this.folder,
    required this.size,
    required this.ext,
    required this.modifiedMs,
  });
}

class DeviceMediaScreen extends StatefulWidget {
  const DeviceMediaScreen({super.key});

  @override
  State<DeviceMediaScreen> createState() => _DeviceMediaScreenState();
}

class _DeviceMediaScreenState extends State<DeviceMediaScreen> {
  static const _mediaChannel = MethodChannel('com.narotech.locoshare/live_media');

  bool _loading = true;
  bool _showHiddenSystem = false;
  bool _gridMode = true;
  String _search = '';
  final TextEditingController _searchCtrl = TextEditingController();
  String? _loadedCategory;
  String? _error;
  List<_ScannedFileEntry> _allItems = [];
  String _selectedFolder = 'All';
  MediaSortOption _sortOption = MediaSortOption.newest;
  final Set<String> _selectedPaths = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scanDeviceFiles();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cat = context.read<AppState>().mediaBrowserCategory;
    if (_loadedCategory != null && _loadedCategory != cat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _loadedCategory != cat) _scanDeviceFiles();
      });
    }
  }

  Future<List<String>> _candidateDirPaths(String category, bool includeHidden) async {
    final dirs = <String>[];
    if (Platform.isAndroid) {
      final roots = includeHidden
          ? ['/storage/emulated/0']
          : switch (category) {
              'Videos' => [
                  '/storage/emulated/0/Movies',
                  '/storage/emulated/0/DCIM/Camera',
                  '/storage/emulated/0/DCIM',
                  '/storage/emulated/0/Download',
                ],
              'Photos' => [
                  '/storage/emulated/0/Pictures',
                  '/storage/emulated/0/DCIM/Camera',
                  '/storage/emulated/0/DCIM',
                  '/storage/emulated/0/Download',
                ],
              _ => [
                  '/storage/emulated/0/Download',
                  '/storage/emulated/0/Documents',
                  '/storage/emulated/0/Music',
                ],
            };
      for (final r in roots) {
        try {
          if (Directory(r).existsSync()) dirs.add(r);
        } catch (_) {}
      }
    } else if (Platform.isWindows) {
      final profile = Platform.environment['USERPROFILE'];
      if (profile != null) {
        final subdirs = switch (category) {
          'Videos' => ['Videos', 'Downloads'],
          'Photos' => ['Pictures', 'Downloads'],
          _ => ['Downloads', 'Documents', 'Music'],
        };
        for (final s in subdirs) {
          final path = p.join(profile, s);
          try {
            if (Directory(path).existsSync()) dirs.add(path);
          } catch (_) {}
        }
      }
    }

    try {
      final dl = await getDownloadsDirectory();
      if (dl != null && dl.existsSync() && !dirs.contains(dl.path)) {
        dirs.add(dl.path);
      }
    } catch (_) {}
    return dirs;
  }

  /// Pure non-blocking async directory walk — zero `Isolate.run` closure capture,
  /// zero unsendable-object crashes on any Dart/Flutter version!
  Future<List<_ScannedFileEntry>> _scanDirectoriesAsync(
    List<String> dirPaths,
    String category,
    bool includeHidden,
  ) async {
    final results = <_ScannedFileEntry>[];
    final seen = <String>{};
    final visitedDirs = <String>{};
    final maxDepth = includeHidden ? 4 : 3;
    final sw = Stopwatch()..start();

    Future<void> walk(Directory dir, int depth) async {
      if (depth > maxDepth || results.length >= 450 || sw.elapsedMilliseconds > 8000) {
        return;
      }
      if (!visitedDirs.add(dir.path)) return;
      try {
        await for (final entity in dir.list(recursive: false, followLinks: false)) {
          if (results.length >= 450 || sw.elapsedMilliseconds > 8000) break;
          final base = p.basename(entity.path);
          if (!includeHidden &&
              (base.startsWith('.') ||
                  base == 'Android' ||
                  base == 'cache' ||
                  base == 'node_modules' ||
                  base == 'System Volume Information')) {
            continue;
          }
          if (entity is Directory) {
            await walk(entity, depth + 1);
          } else if (entity is File) {
            if (seen.contains(entity.path)) continue;
            final ext = p.extension(base).replaceFirst('.', '').toLowerCase();
            final matches = (includeHidden && category == 'Files')
                ? true
                : switch (category) {
                    'Videos' => _kVideoExts.contains(ext),
                    'Photos' => _kPhotoExts.contains(ext),
                    _ => !_kVideoExts.contains(ext) && !_kPhotoExts.contains(ext),
                  };
            if (!matches) continue;
            seen.add(entity.path);
            int size = 0;
            int modMs = 0;
            try {
              final stat = await entity.stat();
              size = stat.size;
              modMs = stat.modified.millisecondsSinceEpoch;
            } catch (_) {}
            results.add(_ScannedFileEntry(
              name: base,
              path: entity.path,
              folder: p.basename(p.dirname(entity.path)),
              size: size,
              ext: ext,
              modifiedMs: modMs,
            ));
          }
        }
      } catch (_) {
        // Ignore unreadable OS folders gracefully
      }
    }

    for (final path in dirPaths) {
      await walk(Directory(path), 0);
    }
    return results;
  }

  Future<void> _scanDeviceFiles({String? categoryOverride}) async {
    final state = context.read<AppState>();
    final category = categoryOverride ?? state.mediaBrowserCategory;
    if (categoryOverride != null && state.mediaBrowserCategory != categoryOverride) {
      state.mediaBrowserCategory = categoryOverride;
    }
    final includeHidden = _showHiddenSystem;
    _loadedCategory = category;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (Platform.isAndroid) {
        final msCategory = switch (category) {
          'Videos' => 'Videos',
          'Photos' => 'Images',
          _ => 'Documents',
        };
        try {
          final raw = await _mediaChannel
              .invokeMethod<List<dynamic>>(
                'listMediaStoreFiles',
                {
                  'category': msCategory,
                  'limit': 400,
                  'includeHidden': includeHidden,
                },
              )
              .timeout(const Duration(seconds: 4));
          if (raw != null && raw.isNotEmpty) {
            final fastItems = <_ScannedFileEntry>[];
            for (final r in raw) {
              if (r is! Map) continue;
              final path = (r['path'] as String?) ?? '';
              if (path.isEmpty) continue;
              final name = (r['name'] as String?) ?? p.basename(path);
              final ext = (r['ext'] as String?) ??
                  p.extension(name).replaceFirst('.', '').toLowerCase();
              fastItems.add(_ScannedFileEntry(
                name: name,
                path: path,
                folder: p.basename(p.dirname(path)),
                size: (r['size'] as num?)?.toInt() ?? 0,
                ext: ext,
                modifiedMs: (r['modified'] as num?)?.toInt() ?? 0,
              ));
            }
            if (fastItems.isNotEmpty && mounted) {
              setState(() {
                _allItems = fastItems;
                _selectedFolder = 'All';
                _selectedPaths.clear();
                _loading = false;
              });
              return;
            }
          }
        } catch (_) {}
      }

      final dirPaths = await _candidateDirPaths(category, includeHidden);
      final entries = await _scanDirectoriesAsync(dirPaths, category, includeHidden);

      if (mounted) {
        setState(() {
          _allItems = entries;
          _selectedFolder = 'All';
          _selectedPaths.clear();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Map<String, int> get _folderCounts {
    final counts = <String, int>{'All': _allItems.length};
    for (final item in _allItems) {
      counts[item.folder] = (counts[item.folder] ?? 0) + 1;
    }
    return counts;
  }

  List<_ScannedFileEntry> get _filteredAndSorted {
    final q = _search.trim().toLowerCase();
    final list = _allItems.where((e) {
      if (_selectedFolder != 'All' && e.folder != _selectedFolder) return false;
      if (q.isNotEmpty && !e.name.toLowerCase().contains(q) && !e.folder.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();

    switch (_sortOption) {
      case MediaSortOption.newest:
        list.sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));
      case MediaSortOption.oldest:
        list.sort((a, b) => a.modifiedMs.compareTo(b.modifiedMs));
      case MediaSortOption.nameAsc:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case MediaSortOption.largest:
        list.sort((a, b) => b.size.compareTo(a.size));
    }
    return list;
  }

  Widget _buildCategoryTabs(BuildContext context, String active, Color accent, bool isDark) {
    final tabs = [
      (id: 'Videos', icon: Icons.play_arrow_rounded),
      (id: 'Photos', icon: Icons.image_outlined),
      (id: 'Files', icon: Icons.folder_outlined),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in tabs)
            InkWell(
              onTap: () {
                if (active != t.id) _scanDeviceFiles(categoryOverride: t.id);
              },
              borderRadius: BorderRadius.circular(8),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: active == t.id
                      ? Theme.of(context).cardTheme.color
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: active == t.id
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      t.icon,
                      size: 15,
                      color: active == t.id
                          ? accent
                          : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.58),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      t.id,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: active == t.id
                            ? Theme.of(context).colorScheme.onSurface
                            : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openPreviewAt(List<_ScannedFileEntry> items, int index) async {
    final previewItems = items
        .map(
          (f) => PreviewFileItem(
            id: f.path,
            fileName: f.name,
            localPath: f.path,
            fileSize: f.size,
          ),
        )
        .toList();
    await showInAppFileViewer(
      context,
      items: previewItems,
      initialIndex: index,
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

  Widget _buildGrid(
    BuildContext context,
    List<_ScannedFileEntry> items,
    Color accent,
    bool isDark,
    bool isWide,
  ) {
    final onSurf = Theme.of(context).colorScheme.onSurface;
    return GridView.builder(
      padding: EdgeInsets.only(bottom: _selectedPaths.isNotEmpty ? 84 : 20),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: isWide ? 190 : 170,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.92,
      ),
      itemCount: items.length,
      itemBuilder: (ctx, i) {
        final item = items[i];
        final checked = _selectedPaths.contains(item.path);
        final extLabel = item.ext.isEmpty ? 'FILE' : item.ext.toUpperCase();
        return InkWell(
          onTap: () => _openPreviewAt(items, i),
          onLongPress: () => setState(() {
            if (checked) {
              _selectedPaths.remove(item.path);
            } else {
              _selectedPaths.add(item.path);
            }
          }),
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(14),
              border: checked ? Border.all(color: accent, width: 2) : null,
              boxShadow: LocoTheme.softShadow(
                isDark,
                elevated: checked,
                accentGlow: checked ? accent : null,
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
                      Container(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : Colors.black.withValues(alpha: 0.025),
                        child: NativeFileThumbnail(
                          filePath: item.path,
                          fileName: item.name,
                          badgeSize: 46,
                        ),
                      ),
                      Positioned(
                        left: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            extLabel,
                            style: const TextStyle(
                              fontSize: 9.5,
                              letterSpacing: 0.6,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 7,
                        right: 7,
                        child: GestureDetector(
                          onTap: () => setState(() {
                            if (checked) {
                              _selectedPaths.remove(item.path);
                            } else {
                              _selectedPaths.add(item.path);
                            }
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: checked
                                  ? accent
                                  : Colors.black.withValues(alpha: 0.42),
                              border: Border.all(
                                color: checked ? accent : Colors.white.withValues(alpha: 0.7),
                                width: 1.4,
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
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.folder} • ${formatBytes(item.size)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
          ),
        );
      },
    );
  }

  Widget _buildList(
    BuildContext context,
    List<_ScannedFileEntry> items,
    Color accent,
    bool isDark,
  ) {
    final onSurf = Theme.of(context).colorScheme.onSurface;
    return ListView.builder(
      padding: EdgeInsets.only(bottom: _selectedPaths.isNotEmpty ? 84 : 20),
      itemCount: items.length,
      itemBuilder: (ctx, i) {
        final item = items[i];
        final checked = _selectedPaths.contains(item.path);
        return InkWell(
          onTap: () => _openPreviewAt(items, i),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: checked ? accent.withValues(alpha: isDark ? 0.14 : 0.10) : Colors.transparent,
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
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: NativeFileThumbnail(
                      filePath: item.path,
                      fileName: item.name,
                      width: 40,
                      height: 40,
                      badgeSize: 38,
                      showVideoBadge: false,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: Text(
                    item.folder,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.50)),
                  ),
                ),
                SizedBox(
                  width: 74,
                  child: Text(
                    formatBytes(item.size),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12,
                      color: onSurf.withValues(alpha: 0.62),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Checkbox(
                  value: checked,
                  visualDensity: VisualDensity.compact,
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _selectedPaths.add(item.path);
                    } else {
                      _selectedPaths.remove(item.path);
                    }
                  }),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final category = state.mediaBrowserCategory;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onSurf = theme.colorScheme.onSurface;
    final isWide = MediaQuery.of(context).size.width >= 820;
    final items = _filteredAndSorted;
    final counts = _folderCounts;
    final folderNames = counts.keys.toList()
      ..sort((a, b) {
        if (a == 'All') return -1;
        if (b == 'All') return 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });

    final selectedFiles = _allItems
        .where((f) => _selectedPaths.contains(f.path))
        .map((f) => PendingTransferFile(
              id: const Uuid().v4(),
              name: f.name,
              path: f.path,
              size: f.size,
              extension: f.ext,
            ))
        .toList();
    final selectedBytes = selectedFiles.fold<int>(0, (s, f) => s + f.size);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1480),
              child: Padding(
                padding: EdgeInsets.fromLTRB(isWide ? 24 : 14, isWide ? 14 : 10, isWide ? 24 : 14, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Sharp editorial header — zero sloppy gradient pill box!
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          category,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontSize: isWide ? 28 : 22,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (!_loading)
                          Text(
                            '${items.length} items',
                            style: TextStyle(
                              fontSize: 13,
                              color: onSurf.withValues(alpha: 0.48),
                            ),
                          ),
                        const Spacer(),
                        if (isWide) ...[
                          _buildCategoryTabs(context, category, accent, isDark),
                          const SizedBox(width: 12),
                        ],
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _gridMode = !_gridMode),
                          icon: Icon(
                            _gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded,
                            size: 20,
                          ),
                          tooltip: _gridMode ? 'List view' : 'Grid view',
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            setState(() => _showHiddenSystem = !_showHiddenSystem);
                            _scanDeviceFiles();
                          },
                          icon: Icon(
                            _showHiddenSystem
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_outlined,
                            color: _showHiddenSystem ? accent : null,
                            size: 20,
                          ),
                          tooltip: _showHiddenSystem
                              ? 'Hide hidden & system files'
                              : 'Show hidden & system files',
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: _scanDeviceFiles,
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                          tooltip: 'Rescan',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    if (!isWide) ...[
                      _buildCategoryTabs(context, category, accent, isDark),
                      const SizedBox(height: 10),
                    ],

                    // Clean inline filter bar: search + sort
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 38,
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (v) => setState(() => _search = v),
                              style: const TextStyle(fontSize: 13),
                              decoration: InputDecoration(
                                hintText: 'Filter $category by name or folder...',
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
                                fillColor: isDark
                                    ? Colors.white.withValues(alpha: 0.045)
                                    : Colors.black.withValues(alpha: 0.035),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(11),
                                  borderSide: BorderSide(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.08)
                                        : Colors.black.withValues(alpha: 0.08),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(11),
                                  borderSide: BorderSide(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.08)
                                        : Colors.black.withValues(alpha: 0.08),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.045)
                                : Colors.black.withValues(alpha: 0.035),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : Colors.black.withValues(alpha: 0.08),
                            ),
                          ),
                          child: DropdownButton<MediaSortOption>(
                            value: _sortOption,
                            underline: const SizedBox.shrink(),
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12.5,
                              color: onSurf,
                            ),
                            items: const [
                              DropdownMenuItem(value: MediaSortOption.newest, child: Text('Newest')),
                              DropdownMenuItem(value: MediaSortOption.oldest, child: Text('Oldest')),
                              DropdownMenuItem(value: MediaSortOption.nameAsc, child: Text('Name A–Z')),
                              DropdownMenuItem(value: MediaSortOption.largest, child: Text('Largest')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _sortOption = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Subtle hairline separator
                    Container(
                      height: 1,
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.06)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                    const SizedBox(height: 14),

                    // Body: Folder rail + content on wide desktop, chips + content on mobile
                    Expanded(
                      child: _loading
                          ? const Center(child: CircularProgressIndicator())
                          : _error != null
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.error_outline_rounded,
                                          size: 36, color: LocoColors.error),
                                      const SizedBox(height: 10),
                                      Text('Failed to scan $category'),
                                      const SizedBox(height: 4),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 24),
                                        child: Text(
                                          _error!,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: onSurf.withValues(alpha: 0.55),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      ElevatedButton.icon(
                                        onPressed: _scanDeviceFiles,
                                        icon: const Icon(Icons.refresh_rounded, size: 17),
                                        label: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                )
                              : isWide
                                  ? Row(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      children: [
                                        SizedBox(
                                          width: 190,
                                          child: ListView(
                                            children: [
                                              for (final folder in folderNames)
                                                InkWell(
                                                  onTap: () =>
                                                      setState(() => _selectedFolder = folder),
                                                  borderRadius: BorderRadius.circular(10),
                                                  child: Container(
                                                    margin: const EdgeInsets.only(bottom: 3),
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 8,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: _selectedFolder == folder
                                                          ? accent.withValues(
                                                              alpha: isDark ? 0.16 : 0.12)
                                                          : Colors.transparent,
                                                      borderRadius: BorderRadius.circular(10),
                                                    ),
                                                    child: Row(
                                                      children: [
                                                        Icon(
                                                          folder == 'All'
                                                              ? Icons.layers_outlined
                                                              : Icons.folder_outlined,
                                                          size: 16,
                                                          color: _selectedFolder == folder
                                                              ? accent
                                                              : onSurf.withValues(alpha: 0.5),
                                                        ),
                                                        const SizedBox(width: 9),
                                                        Expanded(
                                                          child: Text(
                                                            folder == 'All' ? 'All Folders' : folder,
                                                            maxLines: 1,
                                                            overflow: TextOverflow.ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 12.5,
                                                              color: _selectedFolder == folder
                                                                  ? onSurf
                                                                  : onSurf.withValues(alpha: 0.68),
                                                            ),
                                                          ),
                                                        ),
                                                        Text(
                                                          '${counts[folder] ?? 0}',
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color: onSurf.withValues(alpha: 0.42),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          width: 1,
                                          margin: const EdgeInsets.symmetric(horizontal: 16),
                                          color: isDark
                                              ? Colors.white.withValues(alpha: 0.06)
                                              : Colors.black.withValues(alpha: 0.06),
                                        ),
                                        Expanded(
                                          child: items.isEmpty
                                              ? Center(
                                                  child: Text(
                                                    'No matching $category found.',
                                                    style: TextStyle(
                                                      color: onSurf.withValues(alpha: 0.55),
                                                    ),
                                                  ),
                                                )
                                              : (_gridMode
                                                  ? _buildGrid(context, items, accent, isDark, true)
                                                  : _buildList(context, items, accent, isDark)),
                                        ),
                                      ],
                                    )
                                  : Column(
                                      children: [
                                        if (folderNames.length > 1)
                                          SizedBox(
                                            height: 36,
                                            child: ListView.separated(
                                              scrollDirection: Axis.horizontal,
                                              itemCount: folderNames.length,
                                              separatorBuilder: (_, __) => const SizedBox(width: 8),
                                              itemBuilder: (ctx, idx) {
                                                final f = folderNames[idx];
                                                final sel = _selectedFolder == f;
                                                return ChoiceChip(
                                                  label: Text(
                                                    f == 'All' ? 'All (${counts[f]})' : f,
                                                    style: const TextStyle(fontSize: 12),
                                                  ),
                                                  selected: sel,
                                                  onSelected: (_) =>
                                                      setState(() => _selectedFolder = f),
                                                );
                                              },
                                            ),
                                          ),
                                        if (folderNames.length > 1) const SizedBox(height: 10),
                                        Expanded(
                                          child: items.isEmpty
                                              ? Center(
                                                  child: Text(
                                                    'No matching $category found.',
                                                    style: TextStyle(
                                                      color: onSurf.withValues(alpha: 0.55),
                                                    ),
                                                  ),
                                                )
                                              : (_gridMode
                                                  ? _buildGrid(
                                                      context, items, accent, isDark, false)
                                                  : _buildList(context, items, accent, isDark)),
                                        ),
                                      ],
                                    ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Sleek floating bottom selection dock
          if (selectedFiles.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Color.lerp(Theme.of(context).cardTheme.color!, Colors.white, 0.08)
                        : const Color(0xFF171717),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${selectedFiles.length} selected • ${formatBytes(selectedBytes)}',
                        style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      ),
                      const SizedBox(width: 12),
                      TextButton(
                        onPressed: () => setState(() => _selectedPaths.clear()),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          minimumSize: const Size(0, 34),
                        ),
                        child: const Text('Clear'),
                      ),
                      const SizedBox(width: 6),
                      ElevatedButton.icon(
                        onPressed: () => state.openSend(preselected: selectedFiles),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor:
                              ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
                                  ? Colors.white
                                  : LocoColors.mainText,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                        ),
                        icon: const Icon(Icons.send_rounded, size: 16),
                        label: const Text('Send'),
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
}
