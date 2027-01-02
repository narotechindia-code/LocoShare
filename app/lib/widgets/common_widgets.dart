import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/models.dart';
import '../services/win32_native_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';

class LocoLogo extends StatelessWidget {
  final double size;
  const LocoLogo({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: ClipRect(
        child: Transform.scale(
          scale: 1.0,
          child: Image.asset(
            'assets/images/logo.png',
            width: size,
            height: size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
        ),
      ),
    );
  }
}

/// Button with built-in asynchronous loading state that preserves dimensions
/// and prevents duplicate submissions.
class LocoLoadingButton extends StatelessWidget {
  final String label;
  final String loadingLabel;
  final IconData? icon;
  final bool isLoading;
  final bool enabled;
  final VoidCallback? onPressed;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final bool outlined;
  final double? width;
  final double height;

  const LocoLoadingButton({
    super.key,
    required this.label,
    required this.loadingLabel,
    this.icon,
    this.isLoading = false,
    this.enabled = true,
    this.onPressed,
    this.backgroundColor,
    this.foregroundColor,
    this.outlined = false,
    this.width,
    this.height = 48,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final fg = foregroundColor ??
        (outlined ? Theme.of(context).colorScheme.onSurface : LocoColors.mainText);
    final bg = backgroundColor ?? (outlined ? Colors.transparent : accent);

    final child = AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: isLoading
          ? Row(
              key: const ValueKey('loading'),
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation<Color>(fg),
                  ),
                ),
                const SizedBox(width: 10),
                Text(loadingLabel, style: TextStyle(color: fg)),
              ],
            )
          : Row(
              key: const ValueKey('idle'),
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 8),
                ],
                Text(label, style: TextStyle(color: fg)),
              ],
            ),
    );

    final effectiveOnPressed = (enabled && !isLoading) ? onPressed : null;

    return SizedBox(
      width: width,
      height: height,
      child: outlined
          ? OutlinedButton(
              onPressed: effectiveOnPressed,
              style: OutlinedButton.styleFrom(
                foregroundColor: fg,
                side: BorderSide(color: Theme.of(context).dividerColor),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: child,
            )
          : ElevatedButton(
              onPressed: effectiveOnPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: bg,
                foregroundColor: fg,
                disabledBackgroundColor: bg.withValues(alpha: 0.55),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: child,
            ),
    );
  }
}

/// Shows a modal dialog with subtle depth-of-field background blur,
/// respecting reduced-motion preferences.
Future<T?> showLocoBlurDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: 'Dismiss',
    barrierColor: Colors.black.withValues(alpha: 0.25),
    transitionDuration:
        reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
    pageBuilder: (ctx, anim, secondaryAnim) => builder(ctx),
    transitionBuilder: (ctx, anim, secondaryAnim, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: 6 * curved.value,
          sigmaY: 6 * curved.value,
        ),
        child: FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
            child: child,
          ),
        ),
      );
    },
  );
}

class DeviceStatusDot extends StatelessWidget {
  final DeviceConnectionStatus status;
  const DeviceStatusDot({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    Color color;
    String text;
    switch (status) {
      case DeviceConnectionStatus.connected:
        color = LocoColors.success;
        text = 'Connected';
      case DeviceConnectionStatus.connecting:
        color = Colors.amber.shade700;
        text = 'Connecting...';
      case DeviceConnectionStatus.waitingForApproval:
        color = Colors.orange.shade700;
        text = 'Waiting for Approval';
      case DeviceConnectionStatus.failed:
        color = LocoColors.error;
        text = 'Failed';
      case DeviceConnectionStatus.offline:
        color = LocoColors.secondaryText;
        text = 'Offline';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: TextStyle(fontSize: 12.5, color: color, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

IconData deviceTypeIcon(String deviceType, String platform) {
  final lower = deviceType.toLowerCase();
  if (lower.contains('phone') || platform.toLowerCase() == 'android') {
    return Icons.smartphone_rounded;
  }
  if (lower.contains('tablet')) return Icons.tablet_android_rounded;
  if (lower.contains('laptop')) return Icons.laptop_mac_rounded;
  return Icons.desktop_windows_rounded;
}

class _ExtBadgeSpec {
  final Color color;
  final IconData icon;
  final String tag;
  const _ExtBadgeSpec(this.color, this.icon, this.tag);
}

_ExtBadgeSpec _resolveExtBadgeSpec(String fileName) {
  final dot = fileName.lastIndexOf('.');
  final ext = dot >= 0 && dot < fileName.length - 1
      ? fileName.substring(dot + 1).toLowerCase()
      : '';
  final shortTag = ext.isEmpty
      ? 'FILE'
      : (ext.length > 4 ? ext.substring(0, 4).toUpperCase() : ext.toUpperCase());

  return switch (ext) {
    // Documents
    'pdf' => const _ExtBadgeSpec(Color(0xFFE53935), Icons.picture_as_pdf_rounded, 'PDF'),
    'doc' || 'docx' || 'odt' => _ExtBadgeSpec(const Color(0xFF2563EB), Icons.article_rounded, shortTag),
    'xls' || 'xlsx' || 'ods' => _ExtBadgeSpec(const Color(0xFF16A34A), Icons.table_chart_rounded, shortTag),
    'csv' || 'tsv' => _ExtBadgeSpec(const Color(0xFF0D9488), Icons.grid_on_rounded, shortTag),
    'ppt' || 'pptx' || 'odp' => _ExtBadgeSpec(const Color(0xFFEA580C), Icons.slideshow_rounded, shortTag),
    'txt' => const _ExtBadgeSpec(Color(0xFF64748B), Icons.notes_rounded, 'TXT'),
    'md' || 'markdown' => const _ExtBadgeSpec(Color(0xFF4F46E5), Icons.menu_book_rounded, 'MD'),
    'rtf' => const _ExtBadgeSpec(Color(0xFF6366F1), Icons.text_snippet_rounded, 'RTF'),
    'log' => const _ExtBadgeSpec(Color(0xFF78716C), Icons.receipt_long_rounded, 'LOG'),
    'epub' || 'mobi' => _ExtBadgeSpec(const Color(0xFFB45309), Icons.auto_stories_rounded, shortTag),

    // Code & Markup
    'json' => const _ExtBadgeSpec(Color(0xFFF59E0B), Icons.data_object_rounded, 'JSON'),
    'xml' => const _ExtBadgeSpec(Color(0xFFF97316), Icons.code_rounded, 'XML'),
    'yaml' || 'yml' || 'toml' || 'ini' || 'cfg' || 'conf' || 'env' =>
      _ExtBadgeSpec(const Color(0xFF0891B2), Icons.tune_rounded, shortTag),
    'html' || 'htm' => _ExtBadgeSpec(const Color(0xFFEF4444), Icons.language_rounded, 'HTML'),
    'css' || 'scss' => _ExtBadgeSpec(const Color(0xFF0284C7), Icons.style_rounded, shortTag),
    'js' || 'mjs' || 'jsx' => _ExtBadgeSpec(const Color(0xFFEAB308), Icons.javascript_rounded, shortTag),
    'ts' || 'tsx' => _ExtBadgeSpec(const Color(0xFF3B82F6), Icons.integration_instructions_rounded, shortTag),
    'dart' => const _ExtBadgeSpec(Color(0xFF00B4D8), Icons.flutter_dash_rounded, 'DART'),
    'kt' || 'kts' => _ExtBadgeSpec(const Color(0xFF9333EA), Icons.developer_mode_rounded, shortTag),
    'java' => const _ExtBadgeSpec(Color(0xFFDC2626), Icons.coffee_rounded, 'JAVA'),
    'py' => const _ExtBadgeSpec(Color(0xFF2563EB), Icons.terminal_rounded, 'PY'),
    'rs' => const _ExtBadgeSpec(Color(0xFFC2410C), Icons.memory_rounded, 'RS'),
    'go' => const _ExtBadgeSpec(Color(0xFF06B6D4), Icons.speed_rounded, 'GO'),
    'c' || 'cpp' || 'h' || 'hpp' || 'cs' =>
      _ExtBadgeSpec(const Color(0xFF475569), Icons.code_off_rounded, shortTag),
    'sql' => const _ExtBadgeSpec(Color(0xFF7C3AED), Icons.storage_rounded, 'SQL'),
    'sh' || 'bat' || 'ps1' || 'cmd' =>
      _ExtBadgeSpec(const Color(0xFF10B981), Icons.terminal_rounded, shortTag),

    // Video
    'mp4' || 'm4v' => _ExtBadgeSpec(const Color(0xFFE11D48), Icons.play_circle_filled_rounded, shortTag),
    'mkv' => const _ExtBadgeSpec(Color(0xFFDB2777), Icons.movie_rounded, 'MKV'),
    'mov' => const _ExtBadgeSpec(Color(0xFF9333EA), Icons.videocam_rounded, 'MOV'),
    'avi' => const _ExtBadgeSpec(Color(0xFFD946EF), Icons.local_movies_rounded, 'AVI'),
    'webm' => const _ExtBadgeSpec(Color(0xFFF43F5E), Icons.ondemand_video_rounded, 'WEBM'),
    '3gp' => const _ExtBadgeSpec(Color(0xFFEC4899), Icons.video_file_rounded, '3GP'),

    // Photos & Design
    'jpg' || 'jpeg' => _ExtBadgeSpec(const Color(0xFF2563EB), Icons.photo_rounded, shortTag),
    'png' => const _ExtBadgeSpec(Color(0xFF0EA5E9), Icons.image_rounded, 'PNG'),
    'webp' => const _ExtBadgeSpec(Color(0xFF14B8A6), Icons.burst_mode_rounded, 'WEBP'),
    'gif' => const _ExtBadgeSpec(Color(0xFF8B5CF6), Icons.gif_box_rounded, 'GIF'),
    'svg' => const _ExtBadgeSpec(Color(0xFFF59E0B), Icons.draw_rounded, 'SVG'),
    'heic' || 'heif' => _ExtBadgeSpec(const Color(0xFF3B82F6), Icons.photo_camera_rounded, shortTag),
    'bmp' || 'raw' || 'dng' => _ExtBadgeSpec(const Color(0xFF6366F1), Icons.raw_on_rounded, shortTag),
    'psd' || 'ai' || 'fig' => _ExtBadgeSpec(const Color(0xFFEC4899), Icons.palette_rounded, shortTag),

    // Audio
    'mp3' => const _ExtBadgeSpec(Color(0xFF8B5CF6), Icons.music_note_rounded, 'MP3'),
    'm4a' || 'aac' => _ExtBadgeSpec(const Color(0xFFA855F7), Icons.audiotrack_rounded, shortTag),
    'wav' => const _ExtBadgeSpec(Color(0xFF06B6D4), Icons.graphic_eq_rounded, 'WAV'),
    'flac' => const _ExtBadgeSpec(Color(0xFF10B981), Icons.spatial_audio_off_rounded, 'FLAC'),
    'ogg' || 'opus' || 'wma' => _ExtBadgeSpec(const Color(0xFFEC4899), Icons.headphones_rounded, shortTag),

    // Archives & Installers
    'zip' => const _ExtBadgeSpec(Color(0xFFD97706), Icons.folder_zip_rounded, 'ZIP'),
    'rar' => const _ExtBadgeSpec(Color(0xFF7C3AED), Icons.archive_rounded, 'RAR'),
    '7z' => const _ExtBadgeSpec(Color(0xFFCA8A04), Icons.inventory_2_rounded, '7Z'),
    'tar' || 'gz' || 'xz' => _ExtBadgeSpec(const Color(0xFFB45309), Icons.unarchive_rounded, shortTag),
    'apk' || 'xapk' || 'aab' => _ExtBadgeSpec(const Color(0xFF22C55E), Icons.android_rounded, shortTag),
    'exe' || 'msi' || 'dll' => _ExtBadgeSpec(const Color(0xFF0284C7), Icons.window_rounded, shortTag),
    'iso' || 'dmg' || 'img' => _ExtBadgeSpec(const Color(0xFF4F46E5), Icons.album_rounded, shortTag),
    'ttf' || 'otf' || 'woff' || 'woff2' =>
      _ExtBadgeSpec(const Color(0xFFE11D48), Icons.font_download_rounded, shortTag),
    'torrent' => const _ExtBadgeSpec(Color(0xFF16A34A), Icons.hub_rounded, 'TOR'),

    _ => _ExtBadgeSpec(const Color(0xFF64748B), Icons.insert_drive_file_rounded, shortTag),
  };
}

class FileCategoryBadge extends StatelessWidget {
  final String fileName;
  final double size;
  const FileCategoryBadge({super.key, required this.fileName, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final spec = _resolveExtBadgeSpec(fileName);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = spec.color.withValues(alpha: isDark ? 0.20 : 0.12);
    final showTag = size >= 34;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular((size * 0.27).clamp(8, 16)),
      ),
      child: showTag
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(spec.icon, color: spec.color, size: size * 0.44),
                const SizedBox(height: 1),
                Text(
                  spec.tag,
                  maxLines: 1,
                  style: TextStyle(
                    color: spec.color,
                    fontSize: (size * 0.20).clamp(7.5, 11.5),
                    letterSpacing: 0.3,
                    height: 1.0,
                  ),
                ),
              ],
            )
          : Center(
              child: Icon(spec.icon, color: spec.color, size: size * 0.56),
            ),
    );
  }
}

/// Shows a phone dialer dialog on PC that places a real call via the connected phone.
Future<void> showDialPhoneDialog(
  BuildContext context,
  AppState state,
  DeviceInfoModel peer,
) async {
  final controller = TextEditingController();
  bool dialing = false;
  await showLocoBlurDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Row(
          children: [
            const Icon(Icons.call_rounded, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Call via ${peer.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enter a phone number to dial on ${peer.name}:',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  hintText: '+91 98765 43210',
                  prefixIcon: Icon(Icons.dialpad_rounded),
                ),
                onSubmitted: (_) async {
                  if (dialing || controller.text.trim().isEmpty) return;
                  setState(() => dialing = true);
                  final ok = await state.dialPhoneViaPeer(peer, controller.text);
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(ok ? 'Dialing ${controller.text.trim()} on ${peer.name}...' : 'Could not start call on ${peer.name}.'),
                        backgroundColor: ok ? LocoColors.success : LocoColors.error,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: dialing ? null : () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: dialing
                ? null
                : () async {
                    final numText = controller.text.trim();
                    if (numText.isEmpty) return;
                    setState(() => dialing = true);
                    final ok = await state.dialPhoneViaPeer(peer, numText);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok ? 'Dialing $numText on ${peer.name}...' : 'Could not start call on ${peer.name}.'),
                          backgroundColor: ok ? LocoColors.success : LocoColors.error,
                        ),
                      );
                    }
                  },
            icon: dialing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.call_rounded, size: 17),
            label: Text(dialing ? 'Dialing...' : 'Dial'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
}

/// Confirms and forgets a paired device without deleting any files.
Future<void> confirmAndForgetDevice(
  BuildContext context,
  AppState state,
  DeviceInfoModel peer,
) async {
  final ok = await showLocoBlurDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('Forget ${peer.name}?'),
      content: const Text(
        'This revokes pairing credentials and removes the device from your paired list. No files on either device will be deleted.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: LocoColors.error, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Forget Device'),
        ),
      ],
    ),
  );
  if (ok == true) {
    await state.forgetDevice(peer.id);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Forgot ${peer.name}')),
      );
    }
  }
}

/// Shared native thumbnail extractor & cache for photos, videos, and PDFs
/// across Windows (IShellItemImageFactory) and Android (ThumbnailUtils / PdfRenderer).
class NativeFileThumbnail extends StatefulWidget {
  final String filePath;
  final String fileName;
  final double? width;
  final double? height;
  final BoxFit fit;
  final double badgeSize;
  final bool showVideoBadge;

  const NativeFileThumbnail({
    super.key,
    required this.filePath,
    required this.fileName,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.badgeSize = 42,
    this.showVideoBadge = true,
  });

  @override
  State<NativeFileThumbnail> createState() => _NativeFileThumbnailState();
}

class _NativeFileThumbnailState extends State<NativeFileThumbnail> {
  static const _mediaChannel = MethodChannel('com.narotech.locoshare/live_media');
  static final Map<String, Uint8List?> _cache = {};
  static const _photoExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'heic', 'heif'};
  static const _videoExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp', 'm4v'};

  Uint8List? _bytes;
  bool _loaded = false;

  String get _ext {
    final dot = widget.fileName.lastIndexOf('.');
    return dot >= 0 ? widget.fileName.substring(dot + 1).toLowerCase() : '';
  }

  bool get _isPhoto => _photoExts.contains(_ext);
  bool get _isVideo => _videoExts.contains(_ext);
  bool get _isPdf => _ext == 'pdf';

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant NativeFileThumbnail old) {
    super.didUpdateWidget(old);
    if (old.filePath != widget.filePath) {
      _bytes = null;
      _loaded = false;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final path = widget.filePath;
    if (path.isEmpty || path.startsWith('content://')) return;
    // Fast direct Image.file for standard photos on both platforms
    if (_isPhoto && _ext != 'heic' && _ext != 'heif') {
      return;
    }
    if (!_isVideo && !_isPdf && !_isPhoto) {
      return;
    }
    if (_cache.containsKey(path)) {
      _bytes = _cache[path];
      _loaded = true;
      return;
    }
    Uint8List? data;
    try {
      if (Platform.isWindows) {
        data = await Win32NativeService.getFileThumbnail(path, size: 256);
      } else if (Platform.isAndroid) {
        data = await _mediaChannel.invokeMethod<Uint8List>('getMediaThumbnail', {
          'path': path,
          'isVideo': _isVideo,
        });
      }
    } catch (_) {}
    if (_cache.length > 260) {
      _cache.remove(_cache.keys.first);
    }
    _cache[path] = data;
    if (mounted && widget.filePath == path) {
      setState(() {
        _bytes = data;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (widget.filePath.startsWith('content://')) {
      content = Center(
        child: FileCategoryBadge(fileName: widget.fileName, size: widget.badgeSize),
      );
    } else if (_isPhoto && _ext != 'heic' && _ext != 'heif') {
      content = Image.file(
        File(widget.filePath),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: 320,
        errorBuilder: (_, __, ___) => Center(
          child: FileCategoryBadge(fileName: widget.fileName, size: widget.badgeSize),
        ),
      );
    } else if (_bytes != null && _bytes!.isNotEmpty) {
      content = Image.memory(
        _bytes!,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => Center(
          child: FileCategoryBadge(fileName: widget.fileName, size: widget.badgeSize),
        ),
      );
    } else {
      content = Center(
        child: FileCategoryBadge(fileName: widget.fileName, size: widget.badgeSize),
      );
    }

    if (_isVideo && widget.showVideoBadge && _loaded && _bytes != null && _bytes!.isNotEmpty) {
      return Stack(
        fit: StackFit.expand,
        children: [
          content,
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
        ],
      );
    }
    return content;
  }
}
