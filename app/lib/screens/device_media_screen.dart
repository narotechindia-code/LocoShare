import 'dart:io';
import 'dart:isolate';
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

/// MUST remain top-level so `Isolate.run` NEVER captures a Widget/State `this` reference!
List<Map<String, dynamic>> _scanDeviceFilesTopLevel(
  List<String> dirPaths,
  String category,
  bool includeHidden,
) {
  final results = <Map<String, dynamic>>[];
  final seen = <String>{};
  final visitedDirs = <String>{};
  final maxDepth = includeHidden ? 4 : 3;

  void walk(Directory dir, int depth) {
    if (depth > maxDepth || results.length >= 400) return;
    if (!visitedDirs.add(dir.path)) return;
    List<FileSystemEntity> children;
    try {
      children = dir.listSync(recursive: false, followLinks: false);
    } catch (_) {
      return;
    }
    for (final entity in children) {
      if (results.length >= 400) break;
      final base = p.basename(entity.path);
      if (!includeHidden &&
          (base.startsWith('.') ||
              base == 'Android' ||
              base == 'cache' ||
              base == 'node_modules')) {
        continue;
      }
      if (entity is Directory) {
        walk(entity, depth + 1);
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
          final stat = entity.statSync();
          size = stat.size;
          modMs = stat.modified.millisecondsSinceEpoch;
        } catch (_) {}
        results.add({
          'name': base,
          'path': entity.path,
          'folder': p.basename(p.dirname(entity.path)),
          'size': size,
          'ext': ext,
          'modifiedMs': modMs,
        });
      }
    }
  }

  for (final path in dirPaths) {
    walk(Directory(path), 0);
  }
  return results;
}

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final cat = context.read<AppState>().mediaBrowserCategory;
    if (_loadedCategory != null && _loadedCategory != cat) {
      _scanDeviceFiles();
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
          if (Directory(path).existsSync()) dirs.add(path);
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

  Future<void> _scanDeviceFiles() async {
    final category = context.read<AppState>().mediaBrowserCategory;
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
                _loading = false;
              });
              return;
            }
          }
        } catch (_) {}
      }

      // Copy into pure local primitives so the isolate closure NEVER captures `this`.
      final dirPaths = List<String>.from(await _candidateDirPaths(category, includeHidden));
      final cat = category;
      final hidden = includeHidden;
      final rawMaps = await Isolate.run<List<Map<String, dynamic>>>(
        () => _scanDeviceFilesTopLevel(dirPaths, cat, hidden),
      ).timeout(const Duration(seconds: 10));

      final entries = rawMaps
          .map((m) => _ScannedFileEntry(
                name: (m['name'] as String?) ?? '',
                path: (m['path'] as String?) ?? '',
                folder: (m['folder'] as String?) ?? '',
                size: (m['size'] as int?) ?? 0,
                ext: (m['ext'] as String?) ?? '',
                modifiedMs: (m['modifiedMs'] as int?) ?? 0,
              ))
          .toList();

      if (mounted) {
        setState(() {
          _allItems = entries;
          _selectedFolder = 'All';
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not load $category right now. Please try again.';
          _loading = false;
        });
      }
    }
  }

  List<String> get _folders {
    final set = <String>{};
    for (final item in _allItems) {
      set.add(item.folder);
    }
    final list = set.toList()..sort();
    return ['All', ...list];
  }

  List<_ScannedFileEntry> get _filteredAndSorted {
    final list = _selectedFolder == 'All'
        ? List<_ScannedFileEntry>.from(_allItems)
        : _allItems.where((e) => e.folder == _selectedFolder).toList();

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

  (IconData icon, Color bg, Color fg) _categoryVisual(String category) {
    return switch (category) {
      'Videos' => (Icons.play_circle_filled_rounded, LocoColors.videoTileBg, LocoColors.videoTileAccent),
      'Photos' => (Icons.image_rounded, LocoColors.photoTileBg, LocoColors.photoTileAccent),
      _ => (Icons.folder_rounded, LocoColors.filesTileBg, LocoColors.filesTileAccent),
    };
  }

  Widget _buildMediaGrid(
    BuildContext context,
    List<_ScannedFileEntry> items,
    String category,
    Color accent,
    Color soft,
    bool isWide,
  ) {
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 72),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: isWide ? 185 : 165,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.9,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isChecked = _selectedPaths.contains(item.path);
        final isPhoto = _kPhotoExts.contains(item.ext);
        return InkWell(
          onTap: () => showInAppFileViewer(
            context,
            filePath: item.path,
            fileName: item.name,
            fileSize: item.size,
          ),
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: isChecked ? soft : Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isChecked ? accent : Theme.of(context).dividerColor,
                width: isChecked ? 1.7 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: isPhoto
                            ? Image.file(
                                File(item.path),
                                fit: BoxFit.cover,
                                cacheWidth: 260,
                                errorBuilder: (_, __, ___) => Center(
                                  child: FileCategoryBadge(fileName: item.name, size: 52),
                                ),
                              )
                            : Container(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withValues(alpha: 0.045),
                                child: Center(
                                  child: FileCategoryBadge(fileName: item.name, size: 52),
                                ),
                              ),
                      ),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: GestureDetector(
                          onTap: () => setState(() {
                            if (isChecked) {
                              _selectedPaths.remove(item.path);
                            } else {
                              _selectedPaths.add(item.path);
                            }
                          }),
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isChecked ? accent : Colors.black45,
                              border: Border.all(
                                color: isChecked ? accent : Colors.white70,
                                width: 1.4,
                              ),
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: isChecked ? LocoColors.mainText : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5),
                ),
                Text(
                  '${item.folder} • ${formatBytes(item.size)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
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
    final soft = theme.colorScheme.secondary;
    final isWide = MediaQuery.of(context).size.width >= 720;
    final (catIcon, catBg, catFg) = _categoryVisual(category);
    final items = _filteredAndSorted;
    final folders = _folders;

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

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: selectedFiles.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => state.openSend(preselected: selectedFiles),
              backgroundColor: accent,
              foregroundColor: LocoColors.mainText,
              icon: const Icon(Icons.send_rounded),
              label: Text('Send (${selectedFiles.length})'),
            ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1480),
          child: Padding(
            padding: EdgeInsets.all(isWide ? 22 : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Creative gradient category hero header
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isWide ? 20 : 14,
                    vertical: isWide ? 16 : 12,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isDark
                          ? [
                              Color.lerp(const Color(0xFF131823), catFg, 0.16)!,
                              const Color(0xFF0E121A),
                            ]
                          : [
                              Color.lerp(Colors.white, catBg, 0.85)!,
                              Colors.white,
                            ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: catFg.withValues(alpha: isDark ? 0.30 : 0.22),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: isWide ? 50 : 42,
                        height: isWide ? 50 : 42,
                        decoration: BoxDecoration(
                          color: catFg.withValues(alpha: isDark ? 0.20 : 0.14),
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Icon(catIcon, color: catFg, size: isWide ? 26 : 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  category,
                                  style: theme.textTheme.headlineSmall?.copyWith(
                                    fontSize: isWide ? 24 : 20,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                if (!_loading)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 2.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: catFg.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      '${items.length}',
                                      style: TextStyle(fontSize: 12, color: catFg),
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              _showHiddenSystem
                                  ? 'Showing hidden & system folders'
                                  : 'Tap any item to preview • Select to send',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      if (isWide) ...[
                        DropdownButton<MediaSortOption>(
                          value: _sortOption,
                          underline: const SizedBox.shrink(),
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
                        const SizedBox(width: 6),
                      ],
                      IconButton(
                        onPressed: () => setState(() => _gridMode = !_gridMode),
                        icon: Icon(
                          _gridMode ? Icons.view_list_rounded : Icons.grid_view_rounded,
                          size: 20,
                        ),
                        tooltip: _gridMode ? 'List view' : 'Grid view',
                      ),
                      IconButton(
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
                        onPressed: _scanDeviceFiles,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        tooltip: 'Rescan',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Folder Filter Chips (+ sort on mobile)
                if (!_loading && (folders.length > 1 || !isWide))
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        if (!isWide) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: theme.cardTheme.color,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: theme.dividerColor),
                            ),
                            child: DropdownButton<MediaSortOption>(
                              value: _sortOption,
                              underline: const SizedBox.shrink(),
                              isDense: true,
                              items: const [
                                DropdownMenuItem(value: MediaSortOption.newest, child: Text('Newest', style: TextStyle(fontSize: 12.5))),
                                DropdownMenuItem(value: MediaSortOption.oldest, child: Text('Oldest', style: TextStyle(fontSize: 12.5))),
                                DropdownMenuItem(value: MediaSortOption.nameAsc, child: Text('A–Z', style: TextStyle(fontSize: 12.5))),
                                DropdownMenuItem(value: MediaSortOption.largest, child: Text('Largest', style: TextStyle(fontSize: 12.5))),
                              ],
                              onChanged: (v) {
                                if (v != null) setState(() => _sortOption = v);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        for (final folder in folders) ...[
                          ChoiceChip(
                            label: Text(
                              folder == 'All' ? 'All Folders' : folder,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            selected: _selectedFolder == folder,
                            selectedColor: soft,
                            onSelected: (_) => setState(() => _selectedFolder = folder),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 12),

                Expanded(
                  child: _loading
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(color: catFg),
                              const SizedBox(height: 12),
                              Text('Scanning $category...', style: theme.textTheme.bodyMedium),
                            ],
                          ),
                        )
                      : _error != null
                          ? Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 380),
                                child: Card(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.folder_off_outlined,
                                          size: 40,
                                          color: LocoColors.error,
                                        ),
                                        const SizedBox(height: 10),
                                        Text(_error!, textAlign: TextAlign.center),
                                        const SizedBox(height: 14),
                                        ElevatedButton.icon(
                                          onPressed: _scanDeviceFiles,
                                          icon: const Icon(Icons.refresh_rounded, size: 18),
                                          label: const Text('Try Again'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : items.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        catIcon,
                                        size: 44,
                                        color: catFg.withValues(alpha: 0.45),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        'No $category found in device folders.',
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                      const SizedBox(height: 10),
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          setState(() => _showHiddenSystem = true);
                                          _scanDeviceFiles();
                                        },
                                        icon: const Icon(Icons.visibility_rounded, size: 17),
                                        label: const Text('Include Hidden & System Folders'),
                                      ),
                                    ],
                                  ),
                                )
                              : _gridMode
                                  ? _buildMediaGrid(context, items, category, accent, soft, isWide)
                                  : ListView.separated(
                                      padding: const EdgeInsets.only(bottom: 72),
                                      itemCount: items.length,
                                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                                      itemBuilder: (context, index) {
                                        final item = items[index];
                                        final isChecked = _selectedPaths.contains(item.path);
                                        final isPhoto = _kPhotoExts.contains(item.ext);
                                        return Card(
                                          child: ListTile(
                                            contentPadding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 6,
                                            ),
                                            onTap: () => showInAppFileViewer(
                                              context,
                                              filePath: item.path,
                                              fileName: item.name,
                                              fileSize: item.size,
                                            ),
                                            leading: isPhoto
                                                ? ClipRRect(
                                                    borderRadius: BorderRadius.circular(10),
                                                    child: Image.file(
                                                      File(item.path),
                                                      width: 46,
                                                      height: 46,
                                                      fit: BoxFit.cover,
                                                      cacheWidth: 120,
                                                      errorBuilder: (_, __, ___) =>
                                                          FileCategoryBadge(fileName: item.name),
                                                    ),
                                                  )
                                                : FileCategoryBadge(fileName: item.name),
                                            title: Text(
                                              item.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            subtitle: Text('${item.folder} • ${formatBytes(item.size)}'),
                                            trailing: IconButton(
                                              tooltip: isChecked ? 'Deselect' : 'Select for transfer',
                                              onPressed: () {
                                                setState(() {
                                                  if (isChecked) {
                                                    _selectedPaths.remove(item.path);
                                                  } else {
                                                    _selectedPaths.add(item.path);
                                                  }
                                                });
                                              },
                                              icon: Container(
                                                width: 26,
                                                height: 26,
                                                decoration: BoxDecoration(
                                                  color: isChecked ? accent : soft,
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(
                                                    color: isChecked ? accent : theme.dividerColor,
                                                  ),
                                                ),
                                                child: isChecked
                                                    ? const Icon(
                                                        Icons.check_rounded,
                                                        size: 18,
                                                        color: LocoColors.mainText,
                                                      )
                                                    : null,
                                              ),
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
      ),
    );
  }
}
