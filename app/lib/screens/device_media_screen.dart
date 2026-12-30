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
  bool _loading = true;
  bool _showHiddenSystem = false;
  String? _loadedCategory;
  String? _error;
  List<_ScannedFileEntry> _allItems = [];
  String _selectedFolder = 'All';
  MediaSortOption _sortOption = MediaSortOption.newest;
  final Set<String> _selectedPaths = {};

  static const _videoExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'};
  static const _photoExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};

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

  Future<List<String>> _candidateDirPaths(String category) async {
    final dirs = <String>[];
    if (Platform.isAndroid) {
      final roots = _showHiddenSystem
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

    final dl = await getDownloadsDirectory();
    if (dl != null && dl.existsSync() && !dirs.contains(dl.path)) {
      dirs.add(dl.path);
    }
    return dirs;
  }

  static const _mediaChannel = MethodChannel('com.narotech.locoshare/live_media');

  Future<void> _scanDeviceFiles() async {
    final category = context.read<AppState>().mediaBrowserCategory;
    final includeHidden = _showHiddenSystem;
    _loadedCategory = category;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      // Fast path on Android: query indexed MediaStore SQLite with strict timeout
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
              final size = (r['size'] as num?)?.toInt() ?? 0;
              final modMs = (r['modified'] as num?)?.toInt() ?? 0;
              fastItems.add(_ScannedFileEntry(
                name: name,
                path: path,
                folder: p.basename(p.dirname(path)),
                size: size,
                ext: ext,
                modifiedMs: modMs,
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
        } catch (_) {
          // Fall back cleanly to direct directory traversal below
        }
      }

      final dirPaths = await _candidateDirPaths(category);
      final scanned = await Isolate.run(
        () => _scanInBackground(dirPaths, category, includeHidden),
      ).timeout(const Duration(seconds: 10));

      if (mounted) {
        setState(() {
          _allItems = scanned;
          _selectedFolder = 'All';
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not scan $category: $e';
          _loading = false;
        });
      }
    }
  }

  static List<_ScannedFileEntry> _scanInBackground(
    List<String> dirPaths,
    String category,
    bool includeHidden,
  ) {
    final results = <_ScannedFileEntry>[];
    final seen = <String>{};
    final visitedDirs = <String>{};

    void walk(Directory dir, int depth) {
      if (depth > (includeHidden ? 4 : 3) || results.length >= 400) return;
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
          final matches = includeHidden && category == 'Files'
              ? true
              : switch (category) {
                  'Videos' => _videoExts.contains(ext),
                  'Photos' => _photoExts.contains(ext),
                  _ => !_videoExts.contains(ext) && !_photoExts.contains(ext),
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
    }

    for (final path in dirPaths) {
      walk(Directory(path), 0);
    }
    return results;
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final category = state.mediaBrowserCategory;
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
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
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(category, style: Theme.of(context).textTheme.headlineMedium),
                    const Spacer(),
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
                      ),
                      tooltip: _showHiddenSystem
                          ? 'Showing hidden & system files'
                          : 'Show hidden & system files',
                    ),
                    IconButton(
                      onPressed: _scanDeviceFiles,
                      icon: const Icon(Icons.refresh_rounded),
                      tooltip: 'Rescan device files',
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Folder Filter Chips
                if (!_loading && folders.length > 1)
                  SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: folders.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (context, idx) {
                        final folder = folders[idx];
                        final selected = _selectedFolder == folder;
                        return ChoiceChip(
                          label: Text(folder == 'All' ? 'All Folders' : folder),
                          selected: selected,
                          selectedColor: soft,
                          onSelected: (_) => setState(() => _selectedFolder = folder),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),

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
                                  const SizedBox(height: 8),
                                  Text(_error!, textAlign: TextAlign.center),
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: _scanDeviceFiles,
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text('Retry'),
                                  ),
                                ],
                              ),
                            )
                          : items.isEmpty
                          ? Center(
                              child: Text(
                                'No $category found in standard device folders.',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            )
                          : ListView.separated(
                              itemCount: items.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final item = items[index];
                                final isChecked = _selectedPaths.contains(item.path);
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
                                    leading: category == 'Photos'
                                        ? ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: Image.file(
                                              File(item.path),
                                              width: 44,
                                              height: 44,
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
                                            color: isChecked
                                                ? accent
                                                : Theme.of(context).dividerColor,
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
