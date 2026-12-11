import 'dart:ui';
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../theme/loco_theme.dart';

class LocoLogo extends StatelessWidget {
  final double size;
  const LocoLogo({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/images/logo.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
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

class FileCategoryBadge extends StatelessWidget {
  final String fileName;
  final double size;
  const FileCategoryBadge({super.key, required this.fileName, this.size = 40});

  @override
  Widget build(BuildContext context) {
    final ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    Color bg = LocoColors.filesTileBg;
    Color fg = LocoColors.filesTileAccent;
    IconData icon = Icons.insert_drive_file_rounded;

    if (['mp4', 'mkv', 'mov', 'avi', 'webm'].contains(ext)) {
      bg = LocoColors.videoTileBg;
      fg = LocoColors.videoTileAccent;
      icon = Icons.play_circle_filled_rounded;
    } else if (['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'].contains(ext)) {
      bg = LocoColors.photoTileBg;
      fg = LocoColors.photoTileAccent;
      icon = Icons.image_rounded;
    } else if (['zip', 'rar', '7z', 'tar', 'gz'].contains(ext)) {
      bg = LocoColors.filesTileBg;
      fg = LocoColors.filesTileAccent;
      icon = Icons.folder_zip_rounded;
    } else if (['pdf', 'doc', 'docx', 'txt', 'md'].contains(ext)) {
      bg = LocoColors.historyTileBg;
      fg = LocoColors.historyTileAccent;
      icon = Icons.description_rounded;
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: fg, size: size * 0.55),
    );
  }
}
