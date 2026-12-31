import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import '../models/models.dart';
import '../services/win32_native_service.dart';
import '../theme/loco_theme.dart';
import 'common_widgets.dart';

enum MediaKind { video, photo, audio, pdf, text, other }

const Set<String> _kVideoExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp', 'm4v'};
const Set<String> _kPhotoExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'heic', 'heif'};
const Set<String> _kAudioExts = {'mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac', 'opus', 'wma'};
const Set<String> _kTextExts = {
  'txt',
  'md',
  'markdown',
  'log',
  'json',
  'csv',
  'tsv',
  'xml',
  'yaml',
  'yml',
  'ini',
  'cfg',
  'conf',
  'properties',
  'env',
  'html',
  'htm',
  'css',
  'scss',
  'js',
  'mjs',
  'jsx',
  'ts',
  'tsx',
  'dart',
  'kt',
  'kts',
  'java',
  'py',
  'rs',
  'go',
  'c',
  'h',
  'cpp',
  'hpp',
  'cs',
  'sh',
  'bat',
  'ps1',
  'sql',
  'toml',
  'gradle',
  'gitignore',
  'rtf',
};

MediaKind classifyFileKind(String fileName) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot >= 0 && dot < fileName.length - 1
      ? fileName.substring(dot + 1).toLowerCase()
      : '';
  final upper = fileName.toUpperCase();
  if (_kVideoExts.contains(ext)) return MediaKind.video;
  if (_kPhotoExts.contains(ext)) return MediaKind.photo;
  if (_kAudioExts.contains(ext)) return MediaKind.audio;
  if (ext == 'pdf') return MediaKind.pdf;
  if (_kTextExts.contains(ext)) return MediaKind.text;
  if (ext.isEmpty &&
      (upper == 'README' || upper == 'LICENSE' || upper == 'CHANGELOG' || upper == 'NOTICE')) {
    return MediaKind.text;
  }
  return MediaKind.other;
}

class PreviewFileItem {
  final String id;
  final String fileName;
  final String? localPath;
  final int? fileSize;
  final Uint8List? thumbnailBytes;
  final bool isRemote;
  final Future<String?> Function()? resolveLocalPath;
  final Future<String?> Function()? onImport;

  const PreviewFileItem({
    required this.id,
    required this.fileName,
    this.localPath,
    this.fileSize,
    this.thumbnailBytes,
    this.isRemote = false,
    this.resolveLocalPath,
    this.onImport,
  });
}

Future<void> showInAppFileViewer(
  BuildContext context, {
  String? filePath,
  String? fileName,
  int? fileSize,
  List<PreviewFileItem>? items,
  int initialIndex = 0,
  Set<String>? selectedIds,
  bool Function(PreviewFileItem item)? isSelected,
  ValueChanged<PreviewFileItem>? onToggleSelect,
}) async {
  final resolvedItems = (items != null && items.isNotEmpty)
      ? items
      : [
          PreviewFileItem(
            id: filePath ?? fileName ?? 'file',
            fileName: fileName ?? 'file',
            localPath: filePath,
            fileSize: fileSize,
          ),
        ];
  final clampedIndex = initialIndex.clamp(0, resolvedItems.length - 1);

  await Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 240),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, _, __) => _FullScreenFileViewer(
        items: resolvedItems,
        initialIndex: clampedIndex,
        initialSelectedIds: selectedIds != null ? Set<String>.from(selectedIds) : <String>{},
        isSelectedCallback: isSelected,
        onToggleSelect: onToggleSelect,
      ),
      transitionsBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    ),
  );
}

class _FullScreenFileViewer extends StatefulWidget {
  final List<PreviewFileItem> items;
  final int initialIndex;
  final Set<String> initialSelectedIds;
  final bool Function(PreviewFileItem item)? isSelectedCallback;
  final ValueChanged<PreviewFileItem>? onToggleSelect;

  const _FullScreenFileViewer({
    required this.items,
    required this.initialIndex,
    required this.initialSelectedIds,
    this.isSelectedCallback,
    this.onToggleSelect,
  });

  @override
  State<_FullScreenFileViewer> createState() => _FullScreenFileViewerState();
}

class _FullScreenFileViewerState extends State<_FullScreenFileViewer> {
  late final PageController _pageCtrl;
  late int _currentIndex;
  late final Set<String> _selectedIds;
  final Map<String, String> _resolvedPaths = {};
  final Set<String> _importedIds = {};
  final Set<String> _importingIds = {};
  final Set<String> _loadingIds = {};
  final Map<String, String> _loadErrors = {};
  final FocusNode _kbFocus = FocusNode();

  bool _showChrome = true;
  bool _pageLockedByZoom = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _selectedIds = Set<String>.from(widget.initialSelectedIds);
    for (final item in widget.items) {
      if (item.localPath != null && item.localPath!.isNotEmpty) {
        _resolvedPaths[item.id] = item.localPath!;
      }
      if (widget.isSelectedCallback != null && widget.isSelectedCallback!(item)) {
        _selectedIds.add(item.id);
      }
    }
    _pageCtrl = PageController(initialPage: _currentIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _kbFocus.requestFocus();
        _maybeAutoResolve(_currentIndex);
      }
    });
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    _kbFocus.dispose();
    super.dispose();
  }

  bool _shouldAutoResolve(PreviewFileItem item) {
    if (!item.isRemote || item.resolveLocalPath == null) return false;
    final sz = item.fileSize ?? 0;
    final kind = classifyFileKind(item.fileName);
    if (kind == MediaKind.photo) return sz <= 35 * 1024 * 1024;
    if (kind == MediaKind.text) return sz <= 10 * 1024 * 1024;
    if (kind == MediaKind.pdf) return sz <= 25 * 1024 * 1024;
    if (kind == MediaKind.audio) return sz <= 25 * 1024 * 1024;
    if (kind == MediaKind.video) return sz <= 30 * 1024 * 1024;
    return false;
  }

  void _maybeAutoResolve(int index) {
    if (index < 0 || index >= widget.items.length) return;
    final item = widget.items[index];
    if (_resolvedPaths.containsKey(item.id)) return;
    if (_shouldAutoResolve(item)) {
      _resolveItem(item);
    }
  }

  Future<void> _resolveItem(PreviewFileItem item) async {
    if (item.resolveLocalPath == null ||
        _resolvedPaths.containsKey(item.id) ||
        _loadingIds.contains(item.id)) {
      return;
    }
    setState(() {
      _loadingIds.add(item.id);
      _loadErrors.remove(item.id);
    });
    try {
      final path = await item.resolveLocalPath!();
      if (!mounted) return;
      setState(() {
        _loadingIds.remove(item.id);
        if (path != null && path.isNotEmpty && File(path).existsSync()) {
          _resolvedPaths[item.id] = path;
        } else {
          _loadErrors[item.id] = 'Preview unavailable for this file.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingIds.remove(item.id);
        _loadErrors[item.id] = 'Could not load preview: $e';
      });
    }
  }

  void _flashStatus(String msg) {
    setState(() => _statusMessage = msg);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _statusMessage == msg) {
        setState(() => _statusMessage = null);
      }
    });
  }

  Future<void> _handleImport(PreviewFileItem item) async {
    if (item.onImport == null || _importingIds.contains(item.id)) return;
    setState(() {
      _importingIds.add(item.id);
      _loadErrors.remove(item.id);
    });
    try {
      final savedPath = await item.onImport!();
      if (!mounted) return;
      setState(() {
        _importingIds.remove(item.id);
        if (savedPath != null && savedPath.isNotEmpty) {
          _resolvedPaths[item.id] = savedPath;
          _importedIds.add(item.id);
        }
      });
      if (savedPath != null && savedPath.isNotEmpty) {
        _flashStatus('Imported "${item.fileName}"');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _importingIds.remove(item.id));
      _flashStatus('Import failed: $e');
    }
  }

  void _handleToggleSelect(PreviewFileItem item) {
    setState(() {
      if (_selectedIds.contains(item.id)) {
        _selectedIds.remove(item.id);
      } else {
        _selectedIds.add(item.id);
      }
    });
    widget.onToggleSelect?.call(item);
  }

  Future<void> _openExternally(PreviewFileItem item) async {
    var path = _resolvedPaths[item.id];
    if (path == null && item.resolveLocalPath != null) {
      await _resolveItem(item);
      path = _resolvedPaths[item.id];
    }
    if (path == null || !File(path).existsSync()) {
      _flashStatus('Import the file first to open externally.');
      return;
    }
    final res = await OpenFilex.open(path);
    if (res.type != ResultType.done && mounted) {
      _flashStatus(res.message.isNotEmpty ? res.message : 'No app installed to open this file.');
    }
  }

  Future<void> _shareFile(PreviewFileItem item) async {
    final path = _resolvedPaths[item.id];
    if (path == null || !File(path).existsSync()) {
      _flashStatus('Import the file first to share.');
      return;
    }
    try {
      await Share.shareXFiles([XFile(path)], text: item.fileName);
    } catch (e) {
      if (mounted) _flashStatus('Could not share: $e');
    }
  }

  void _copyToClipboardWin(PreviewFileItem item) {
    final path = _resolvedPaths[item.id];
    if (path == null || !File(path).existsSync()) {
      _flashStatus('Import the file first to copy.');
      return;
    }
    final ok = Win32NativeService.copyFilesToClipboard([path]);
    _flashStatus(ok ? 'Copied "${item.fileName}" — press Ctrl+V to paste.' : 'Copy failed.');
  }

  void _stepPage(int delta) {
    final target = (_currentIndex + delta).clamp(0, widget.items.length - 1);
    if (target == _currentIndex) return;
    _pageCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildBarAction({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    Color? bg,
    Color? fg,
    bool busy = false,
  }) {
    return Material(
      color: bg ?? Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: fg ?? Colors.white,
                  ),
                )
              else
                Icon(icon, size: 18, color: fg ?? Colors.white),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: fg ?? Colors.white,
                    height: 1.1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;
    final item = widget.items[_currentIndex];
    final localPath = _resolvedPaths[item.id];
    final isSelected = _selectedIds.contains(item.id);
    final isImported = _importedIds.contains(item.id);
    final isImporting = _importingIds.contains(item.id);
    final canSelect = widget.onToggleSelect != null;
    final canImport = item.onImport != null;
    final isWide = MediaQuery.of(context).size.width >= 720;

    return Scaffold(
      backgroundColor: const Color(0xFF06080C),
      body: KeyboardListener(
        focusNode: _kbFocus,
        onKeyEvent: (event) {
          if (event is! KeyDownEvent) return;
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).pop();
          } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _stepPage(1);
          } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _stepPage(-1);
          } else if (event.logicalKey == LogicalKeyboardKey.keyS && canSelect) {
            _handleToggleSelect(item);
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Fluid swipeable PageView
            PageView.builder(
              controller: _pageCtrl,
              physics: _pageLockedByZoom
                  ? const NeverScrollableScrollPhysics()
                  : const BouncingScrollPhysics(),
              itemCount: widget.items.length,
              onPageChanged: (idx) {
                setState(() {
                  _currentIndex = idx;
                  _pageLockedByZoom = false;
                });
                _maybeAutoResolve(idx);
              },
              itemBuilder: (ctx, idx) {
                final pgItem = widget.items[idx];
                final pgPath = _resolvedPaths[pgItem.id];
                final isLoading = _loadingIds.contains(pgItem.id);
                final loadErr = _loadErrors[pgItem.id];

                return _PreviewPageHost(
                  key: ValueKey('${pgItem.id}::${pgPath ?? "pending"}'),
                  item: pgItem,
                  localPath: pgPath,
                  isActive: idx == _currentIndex,
                  isLoadingRemote: isLoading,
                  remoteError: loadErr,
                  accent: accent,
                  onTapCanvas: () => setState(() => _showChrome = !_showChrome),
                  onZoomChanged: (zoomed) {
                    if (_pageLockedByZoom != zoomed && idx == _currentIndex) {
                      setState(() => _pageLockedByZoom = zoomed);
                    }
                  },
                  onRequestLoad: () => _resolveItem(pgItem),
                  onRequestOpenExternal: () => _openExternally(pgItem),
                  onFlashStatus: _flashStatus,
                );
              },
            ),

            // Desktop prev/next floating arrows
            if (isWide && widget.items.length > 1 && _showChrome) ...[
              if (_currentIndex > 0)
                Positioned(
                  left: 18,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _NavArrowButton(
                      icon: Icons.chevron_left_rounded,
                      onTap: () => _stepPage(-1),
                    ),
                  ),
                ),
              if (_currentIndex < widget.items.length - 1)
                Positioned(
                  right: 18,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _NavArrowButton(
                      icon: Icons.chevron_right_rounded,
                      onTap: () => _stepPage(1),
                    ),
                  ),
                ),
            ],

            // Translucent Top Bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showChrome,
                child: AnimatedOpacity(
                  opacity: _showChrome ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      MediaQuery.of(context).padding.top + 8,
                      10,
                      18,
                    ),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xD906080C), Color(0x0006080C)],
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                item.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  height: 1.2,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  if (widget.items.length > 1)
                                    '${_currentIndex + 1} / ${widget.items.length}',
                                  if (item.fileSize != null) formatBytes(item.fileSize!),
                                  if (item.isRemote && localPath == null) 'Remote',
                                ].join('  •  '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.68),
                                  fontSize: 12,
                                  height: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (localPath != null && !Platform.isWindows)
                          IconButton(
                            tooltip: 'Share',
                            onPressed: () => _shareFile(item),
                            icon: const Icon(Icons.share_rounded, color: Colors.white, size: 20),
                          ),
                        if (localPath != null)
                          IconButton(
                            tooltip: 'Open in default app',
                            onPressed: () => _openExternally(item),
                            icon: const Icon(Icons.open_in_new_rounded, color: Colors.white, size: 20),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Transient toast pill inside viewer
            if (_statusMessage != null)
              Positioned(
                bottom: MediaQuery.of(context).padding.bottom + 90,
                left: 24,
                right: 24,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xE6141923),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                    ),
                    child: Text(
                      _statusMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    ),
                  ),
                ),
              ),

            // Translucent Bottom Action Dock (Select, Import, Copy, Open)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showChrome,
                child: AnimatedOpacity(
                  opacity: _showChrome ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      22,
                      14,
                      MediaQuery.of(context).padding.bottom + 14,
                    ),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xE606080C), Color(0x0006080C)],
                      ),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: Row(
                          children: [
                            if (canSelect) ...[
                              Expanded(
                                child: _buildBarAction(
                                  icon: isSelected
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  label: isSelected ? 'Selected' : 'Select',
                                  bg: isSelected
                                      ? accent
                                      : Colors.white.withValues(alpha: 0.14),
                                  fg: isSelected ? onAccent : Colors.white,
                                  onTap: () => _handleToggleSelect(item),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            if (canImport) ...[
                              Expanded(
                                flex: 2,
                                child: _buildBarAction(
                                  icon: isImported
                                      ? Icons.check_rounded
                                      : Icons.download_rounded,
                                  label: isImporting
                                      ? 'Importing...'
                                      : (isImported
                                          ? 'Imported'
                                          : (Platform.isWindows ? 'Import to PC' : 'Import')),
                                  busy: isImporting,
                                  bg: isImported
                                      ? LocoColors.success
                                      : (canSelect
                                          ? Colors.white.withValues(alpha: 0.16)
                                          : accent),
                                  fg: isImported
                                      ? Colors.white
                                      : (canSelect ? Colors.white : onAccent),
                                  onTap: () => _handleImport(item),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            if (Platform.isWindows && localPath != null) ...[
                              Expanded(
                                child: _buildBarAction(
                                  icon: Icons.copy_rounded,
                                  label: 'Copy',
                                  onTap: () => _copyToClipboardWin(item),
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            if (!canImport && localPath != null)
                              Expanded(
                                child: _buildBarAction(
                                  icon: Icons.open_in_new_rounded,
                                  label: 'Open',
                                  bg: canSelect
                                      ? Colors.white.withValues(alpha: 0.14)
                                      : accent,
                                  fg: canSelect ? Colors.white : onAccent,
                                  onTap: () => _openExternally(item),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavArrowButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _NavArrowButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x9912161E),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
          ),
          child: Icon(icon, color: Colors.white, size: 28),
        ),
      ),
    );
  }
}

class _PreviewPageHost extends StatelessWidget {
  final PreviewFileItem item;
  final String? localPath;
  final bool isActive;
  final bool isLoadingRemote;
  final String? remoteError;
  final Color accent;
  final VoidCallback onTapCanvas;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback onRequestLoad;
  final VoidCallback onRequestOpenExternal;
  final ValueChanged<String> onFlashStatus;

  const _PreviewPageHost({
    super.key,
    required this.item,
    required this.localPath,
    required this.isActive,
    required this.isLoadingRemote,
    required this.remoteError,
    required this.accent,
    required this.onTapCanvas,
    required this.onZoomChanged,
    required this.onRequestLoad,
    required this.onRequestOpenExternal,
    required this.onFlashStatus,
  });

  @override
  Widget build(BuildContext context) {
    final kind = classifyFileKind(item.fileName);

    // Remote file not yet downloaded locally
    if (localPath == null || !File(localPath!).existsSync()) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTapCanvas,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.thumbnailBytes != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360, maxWidth: 420),
                      child: Image.memory(item.thumbnailBytes!, fit: BoxFit.contain),
                    ),
                  )
                else
                  FileCategoryBadge(fileName: item.fileName, size: 84),
                const SizedBox(height: 18),
                Text(
                  item.fileName,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
                if (item.fileSize != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    formatBytes(item.fileSize!),
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
                  ),
                ],
                const SizedBox(height: 18),
                if (isLoadingRemote)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: accent),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Loading preview...',
                        style: TextStyle(color: Colors.white70, fontSize: 13.5),
                      ),
                    ],
                  )
                else if (remoteError != null) ...[
                  Text(
                    remoteError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: LocoColors.error, fontSize: 12.5),
                  ),
                  const SizedBox(height: 12),
                  if (item.resolveLocalPath != null)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                        minimumSize: const Size(0, 42),
                      ),
                      onPressed: onRequestLoad,
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Retry Preview'),
                    ),
                ] else if (item.resolveLocalPath != null)
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: onRequestLoad,
                    icon: Icon(
                      kind == MediaKind.video
                          ? Icons.play_arrow_rounded
                          : Icons.visibility_outlined,
                      size: 19,
                    ),
                    label: Text(kind == MediaKind.video ? 'Load & Play Video' : 'Load Preview'),
                  )
                else
                  const Text(
                    'File not found on this device.',
                    style: TextStyle(color: Colors.white54, fontSize: 13),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    switch (kind) {
      case MediaKind.photo:
        return _PhotoPage(
          filePath: localPath!,
          onTap: onTapCanvas,
          onZoomChanged: onZoomChanged,
        );
      case MediaKind.video:
        return _VideoPage(
          filePath: localPath!,
          isActive: isActive,
          accent: accent,
          onTapChrome: onTapCanvas,
          onOpenExternal: onRequestOpenExternal,
        );
      case MediaKind.audio:
        return _AudioPage(
          filePath: localPath!,
          fileName: item.fileName,
          isActive: isActive,
          accent: accent,
          onTap: onTapCanvas,
        );
      case MediaKind.pdf:
        return _PdfPage(
          filePath: localPath!,
          fileName: item.fileName,
          fileSize: item.fileSize,
          accent: accent,
          onTap: onTapCanvas,
          onOpenExternal: onRequestOpenExternal,
        );
      case MediaKind.text:
        return _TextPage(
          filePath: localPath!,
          fileName: item.fileName,
          accent: accent,
          onFlashStatus: onFlashStatus,
          onOpenExternal: onRequestOpenExternal,
        );
      case MediaKind.other:
        return _GenericFilePage(
          filePath: localPath!,
          fileName: item.fileName,
          fileSize: item.fileSize,
          onTap: onTapCanvas,
          onOpenExternal: onRequestOpenExternal,
        );
    }
  }
}

class _PhotoPage extends StatefulWidget {
  final String filePath;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;
  const _PhotoPage({
    required this.filePath,
    required this.onTap,
    required this.onZoomChanged,
  });

  @override
  State<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<_PhotoPage> {
  final TransformationController _txCtrl = TransformationController();
  Offset _doubleTapPos = Offset.zero;

  @override
  void initState() {
    super.initState();
    _txCtrl.addListener(_checkScale);
  }

  void _checkScale() {
    final zoomed = _txCtrl.value.getMaxScaleOnAxis() > 1.06;
    widget.onZoomChanged(zoomed);
  }

  void _handleDoubleTap() {
    if (_txCtrl.value.getMaxScaleOnAxis() > 1.06) {
      _txCtrl.value = Matrix4.identity();
    } else {
      final pos = _doubleTapPos;
      _txCtrl.value = Matrix4.identity()
        ..translateByDouble(-pos.dx * 1.4, -pos.dy * 1.4, 0, 1)
        ..scaleByDouble(2.4, 2.4, 1, 1);
    }
  }

  @override
  void dispose() {
    _txCtrl.removeListener(_checkScale);
    _txCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
      onDoubleTap: _handleDoubleTap,
      child: Center(
        child: InteractiveViewer(
          transformationController: _txCtrl,
          minScale: 0.9,
          maxScale: 5.0,
          clipBehavior: Clip.none,
          child: Image.file(
            File(widget.filePath),
            fit: BoxFit.contain,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, __, ___) => const Center(
              child: Text('Unable to render image.', style: TextStyle(color: Colors.white70)),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoPage extends StatefulWidget {
  final String filePath;
  final bool isActive;
  final Color accent;
  final VoidCallback onTapChrome;
  final VoidCallback onOpenExternal;

  const _VideoPage({
    required this.filePath,
    required this.isActive,
    required this.accent,
    required this.onTapChrome,
    required this.onOpenExternal,
  });

  @override
  State<_VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<_VideoPage> {
  VideoPlayerController? _ctrl;
  String? _error;
  bool _muted = false;

  @override
  void initState() {
    super.initState();
    _initVideo();
  }

  Future<void> _initVideo() async {
    try {
      final ctrl = VideoPlayerController.file(File(widget.filePath));
      await ctrl.initialize();
      await ctrl.setLooping(true);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => _ctrl = ctrl);
      if (widget.isActive) await ctrl.play();
    } catch (e) {
      if (mounted) setState(() => _error = 'Unable to play video: $e');
    }
  }

  @override
  void didUpdateWidget(covariant _VideoPage old) {
    super.didUpdateWidget(old);
    if (_ctrl != null && old.isActive != widget.isActive) {
      if (widget.isActive) {
        _ctrl!.play();
      } else {
        _ctrl!.pause();
      }
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_rounded, size: 46, color: LocoColors.error),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: widget.onOpenExternal,
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('Open in Video Player'),
              ),
            ],
          ),
        ),
      );
    }

    if (_ctrl == null) {
      return Center(child: CircularProgressIndicator(color: widget.accent));
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_ctrl!.value.isPlaying) {
              _ctrl!.pause();
            } else {
              _ctrl!.play();
            }
            widget.onTapChrome();
          },
          child: Center(
            child: AspectRatio(
              aspectRatio: _ctrl!.value.aspectRatio > 0 ? _ctrl!.value.aspectRatio : 16 / 9,
              child: VideoPlayer(_ctrl!),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(context).padding.bottom + 82,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: _ctrl!,
            builder: (_, val, __) {
              final durMs = val.duration.inMilliseconds.clamp(1, 1 << 30).toDouble();
              final posMs = val.position.inMilliseconds.clamp(0, durMs.toInt()).toDouble();
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xCC0D1017),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                      ),
                      child: Slider(
                        value: posMs,
                        max: durMs,
                        activeColor: widget.accent,
                        inactiveColor: Colors.white24,
                        onChanged: (v) => _ctrl!.seekTo(Duration(milliseconds: v.round())),
                      ),
                    ),
                    Row(
                      children: [
                        Text(_fmt(val.position), style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                        const Spacer(),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            final next = val.position - const Duration(seconds: 10);
                            _ctrl!.seekTo(next < Duration.zero ? Duration.zero : next);
                          },
                          icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 22),
                        ),
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: widget.accent,
                            foregroundColor: ThemeData.estimateBrightnessForColor(widget.accent) ==
                                    Brightness.dark
                                ? Colors.white
                                : LocoColors.mainText,
                          ),
                          onPressed: () => val.isPlaying ? _ctrl!.pause() : _ctrl!.play(),
                          icon: Icon(
                            val.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 24,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            final next = val.position + const Duration(seconds: 10);
                            _ctrl!.seekTo(next > val.duration ? val.duration : next);
                          },
                          icon: const Icon(Icons.forward_10_rounded, color: Colors.white, size: 22),
                        ),
                        const Spacer(),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            _muted = !_muted;
                            await _ctrl!.setVolume(_muted ? 0 : 1);
                            if (mounted) setState(() {});
                          },
                          icon: Icon(
                            _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                            color: Colors.white70,
                            size: 20,
                          ),
                        ),
                        Text(_fmt(val.duration), style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AudioPage extends StatefulWidget {
  final String filePath;
  final String fileName;
  final bool isActive;
  final Color accent;
  final VoidCallback onTap;

  const _AudioPage({
    required this.filePath,
    required this.fileName,
    required this.isActive,
    required this.accent,
    required this.onTap,
  });

  @override
  State<_AudioPage> createState() => _AudioPageState();
}

class _AudioPageState extends State<_AudioPage> {
  AudioPlayer? _player;
  bool _playing = false;
  Duration _dur = Duration.zero;
  Duration _pos = Duration.zero;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initAudio();
  }

  Future<void> _initAudio() async {
    try {
      final p = AudioPlayer();
      _player = p;
      p.onDurationChanged.listen((d) {
        if (mounted) setState(() => _dur = d);
      });
      p.onPositionChanged.listen((pos) {
        if (mounted) setState(() => _pos = pos);
      });
      p.onPlayerStateChanged.listen((s) {
        if (mounted) setState(() => _playing = s == PlayerState.playing);
      });
      await p.setSource(DeviceFileSource(widget.filePath));
      if (widget.isActive) await p.resume();
    } catch (e) {
      if (mounted) setState(() => _error = 'Unable to play audio: $e');
    }
  }

  @override
  void didUpdateWidget(covariant _AudioPage old) {
    super.didUpdateWidget(old);
    if (_player != null && old.isActive != widget.isActive) {
      if (widget.isActive) {
        _player!.resume();
      } else {
        _player!.pause();
      }
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 148,
                  height: 148,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.accent.withValues(alpha: 0.14),
                    border: Border.all(color: widget.accent.withValues(alpha: 0.4), width: 2),
                  ),
                  child: Icon(Icons.graphic_eq_rounded, size: 68, color: widget.accent),
                ),
                const SizedBox(height: 28),
                Text(
                  widget.fileName,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
                const SizedBox(height: 22),
                if (_error != null)
                  Text(_error!, style: const TextStyle(color: LocoColors.error))
                else ...[
                  Slider(
                    value: _pos.inMilliseconds
                        .clamp(0, _dur.inMilliseconds > 0 ? _dur.inMilliseconds : 1)
                        .toDouble(),
                    max: (_dur.inMilliseconds > 0 ? _dur.inMilliseconds : 1).toDouble(),
                    activeColor: widget.accent,
                    inactiveColor: Colors.white24,
                    onChanged: (v) => _player?.seek(Duration(milliseconds: v.round())),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_fmt(_pos), style: const TextStyle(color: Colors.white60, fontSize: 12)),
                      Text(_fmt(_dur), style: const TextStyle(color: Colors.white60, fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: () {
                          final n = _pos - const Duration(seconds: 10);
                          _player?.seek(n < Duration.zero ? Duration.zero : n);
                        },
                        icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 28),
                      ),
                      const SizedBox(width: 14),
                      SizedBox(
                        width: 60,
                        height: 60,
                        child: IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: widget.accent,
                            foregroundColor: ThemeData.estimateBrightnessForColor(widget.accent) ==
                                    Brightness.dark
                                ? Colors.white
                                : LocoColors.mainText,
                          ),
                          onPressed: () async {
                            if (_playing) {
                              await _player?.pause();
                            } else {
                              await _player?.resume();
                            }
                          },
                          icon: Icon(
                            _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 32,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      IconButton(
                        onPressed: () {
                          final n = _pos + const Duration(seconds: 10);
                          _player?.seek(n > _dur ? _dur : n);
                        },
                        icon: const Icon(Icons.forward_10_rounded, color: Colors.white, size: 28),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TextPage extends StatefulWidget {
  final String filePath;
  final String fileName;
  final Color accent;
  final ValueChanged<String> onFlashStatus;
  final VoidCallback onOpenExternal;

  const _TextPage({
    required this.filePath,
    required this.fileName,
    required this.accent,
    required this.onFlashStatus,
    required this.onOpenExternal,
  });

  @override
  State<_TextPage> createState() => _TextPageState();
}

class _TextPageState extends State<_TextPage> {
  static const int _maxPreviewBytes = 1024 * 1024; // 1 MB safe reader limit
  String? _content;
  String? _error;
  bool _truncated = false;
  int _lines = 0;

  @override
  void initState() {
    super.initState();
    _loadText();
  }

  Future<void> _loadText() async {
    try {
      final file = File(widget.filePath);
      final len = await file.length();
      List<int> bytes;
      if (len > _maxPreviewBytes) {
        final raf = await file.open();
        try {
          bytes = await raf.read(_maxPreviewBytes);
        } finally {
          await raf.close();
        }
        _truncated = true;
      } else {
        bytes = await file.readAsBytes();
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      if (mounted) {
        setState(() {
          _content = text;
          _lines = '\n'.allMatches(text).length + 1;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Unable to read text file: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top + 68;
    final botPad = MediaQuery.of(context).padding.bottom + 84;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: widget.onOpenExternal,
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('Open in Default App'),
              ),
            ],
          ),
        ),
      );
    }

    if (_content == null) {
      return Center(child: CircularProgressIndicator(color: widget.accent));
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(16, topPad, 16, botPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: const Color(0xFF0E1219),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '$_lines lines${_truncated ? " (first 1 MB shown)" : ""}',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.58), fontSize: 12),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: widget.accent,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _content!));
                          widget.onFlashStatus('Copied text to clipboard');
                        },
                        icon: const Icon(Icons.copy_all_rounded, size: 16),
                        label: const Text('Copy All', style: TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Scrollbar(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: SelectableText(
                        _content!.isEmpty ? '(Empty file)' : _content!,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                          height: 1.55,
                          color: Color(0xFFE6EDF3),
                        ),
                      ),
                    ),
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

class _PdfPage extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int? fileSize;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback onOpenExternal;

  const _PdfPage({
    required this.filePath,
    required this.fileName,
    this.fileSize,
    required this.accent,
    required this.onTap,
    required this.onOpenExternal,
  });

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  static const _mediaChannel = MethodChannel('com.narotech.locoshare/live_media');
  int _pageCount = 0;
  bool _loadingCount = true;
  final Map<int, Uint8List> _pageCache = {};
  final Set<int> _loadingPages = {};
  int _visiblePage = 1;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _loadPageCount();
    } else {
      _loadingCount = false;
    }
  }

  Future<void> _loadPageCount() async {
    try {
      final count = await _mediaChannel.invokeMethod<int>('getPdfPageCount', widget.filePath) ?? 0;
      if (mounted) {
        setState(() {
          _pageCount = count;
          _loadingCount = false;
        });
        if (count > 0) _loadPage(0);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingCount = false);
    }
  }

  Future<void> _loadPage(int index) async {
    if (_pageCache.containsKey(index) || _loadingPages.contains(index)) return;
    _loadingPages.add(index);
    try {
      final bytes = await _mediaChannel.invokeMethod<Uint8List>('renderPdfPage', {
        'path': widget.filePath,
        'page': index,
        'maxWidth': 1280,
      });
      if (mounted && bytes != null && bytes.isNotEmpty) {
        setState(() {
          if (_pageCache.length >= 12) {
            _pageCache.remove(_pageCache.keys.first);
          }
          _pageCache[index] = bytes;
        });
      }
    } catch (_) {
    } finally {
      _loadingPages.remove(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid || (!_loadingCount && _pageCount <= 0)) {
      return _GenericFilePage(
        filePath: widget.filePath,
        fileName: widget.fileName,
        fileSize: widget.fileSize,
        subtitle: Platform.isAndroid
            ? 'Could not render this PDF in-app. Open it in your PDF reader.'
            : 'PDF preview opens with full fidelity in your system PDF viewer.',
        onTap: widget.onTap,
        onOpenExternal: widget.onOpenExternal,
      );
    }

    if (_loadingCount) {
      return Center(child: CircularProgressIndicator(color: widget.accent));
    }

    final topPad = MediaQuery.of(context).padding.top + 68;
    final botPad = MediaQuery.of(context).padding.bottom + 88;
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.maxScrollExtent > 0) {
              final approx =
                  ((n.metrics.pixels / n.metrics.maxScrollExtent) * (_pageCount - 1)).round() + 1;
              if (approx != _visiblePage && approx >= 1 && approx <= _pageCount) {
                setState(() => _visiblePage = approx);
              }
            }
            return false;
          },
          child: InteractiveViewer(
            minScale: 1.0,
            maxScale: 3.5,
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(12, topPad, 12, botPad),
              itemCount: _pageCount,
              itemBuilder: (_, idx) {
                _loadPage(idx);
                final bytes = _pageCache[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: bytes != null
                        ? Image.memory(bytes, fit: BoxFit.fitWidth, gaplessPlayback: true)
                        : Container(
                            height: 440,
                            color: Colors.white.withValues(alpha: 0.06),
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: widget.accent,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Page ${idx + 1}',
                                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                  ),
                );
              },
            ),
          ),
        ),
        Positioned(
          top: MediaQuery.of(context).padding.top + 66,
          right: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xCC0D1017),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            child: Text(
              'Page $_visiblePage / $_pageCount',
              style: const TextStyle(color: Colors.white, fontSize: 11.5),
            ),
          ),
        ),
      ],
    );
  }
}

class _GenericFilePage extends StatelessWidget {
  final String filePath;
  final String fileName;
  final int? fileSize;
  final String? subtitle;
  final VoidCallback onTap;
  final VoidCallback onOpenExternal;

  const _GenericFilePage({
    required this.filePath,
    required this.fileName,
    this.fileSize,
    this.subtitle,
    required this.onTap,
    required this.onOpenExternal,
  });

  @override
  Widget build(BuildContext context) {
    final ext = fileName.contains('.') ? fileName.split('.').last.toUpperCase() : 'FILE';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: const Color(0xFF10141C),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FileCategoryBadge(fileName: fileName, size: 78),
                  const SizedBox(height: 18),
                  Text(
                    fileName,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 17),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    [
                      ext,
                      if (fileSize != null) formatBytes(fileSize!),
                    ].join('  •  '),
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.58), fontSize: 13),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.52), fontSize: 12.5),
                    ),
                  ],
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    onPressed: onOpenExternal,
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Open in Default App'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
