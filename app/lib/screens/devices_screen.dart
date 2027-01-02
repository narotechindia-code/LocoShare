import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';
import '../widgets/common_widgets.dart';
import '../widgets/screen_mirror_dialog.dart';

/// Ambient accent wallpaper painter with subtle geometric mesh & glowing aura.
class _AmbientWallpaperPainter extends CustomPainter {
  final Color accent;
  final bool isDark;
  final double seed;

  const _AmbientWallpaperPainter({
    required this.accent,
    required this.isDark,
    this.seed = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bg1 = isDark
        ? Color.lerp(const Color(0xFF0A0C12), accent, 0.14)!
        : Color.lerp(const Color(0xFFF3F5FA), accent, 0.18)!;
    final bg2 = isDark
        ? Color.lerp(const Color(0xFF05060A), accent, 0.04)!
        : Color.lerp(const Color(0xFFFFFFFF), accent, 0.06)!;

    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          colors: [bg1, bg2],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(rect),
    );

    // Primary glowing orb
    final orb1Center = Offset(
      size.width * (0.28 + 0.12 * math.sin(seed)),
      size.height * (0.25 + 0.08 * math.cos(seed)),
    );
    canvas.drawCircle(
      orb1Center,
      size.shortestSide * 0.65,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: isDark ? 0.28 : 0.24),
            accent.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: orb1Center, radius: size.shortestSide * 0.65)),
    );

    // Secondary soft aura
    final orb2Center = Offset(
      size.width * 0.82,
      size.height * 0.78,
    );
    final secondary = isDark ? const Color(0xFF5B8DEF) : accent;
    canvas.drawCircle(
      orb2Center,
      size.shortestSide * 0.55,
      Paint()
        ..shader = RadialGradient(
          colors: [
            secondary.withValues(alpha: isDark ? 0.18 : 0.14),
            secondary.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: orb2Center, radius: size.shortestSide * 0.55)),
    );

    // Subtle precision dot grid
    final dotPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: isDark ? 0.055 : 0.045);
    const step = 28.0;
    for (double x = 14; x < size.width; x += step) {
      for (double y = 14; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 1.15, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AmbientWallpaperPainter oldDelegate) =>
      oldDelegate.accent != accent || oldDelegate.isDark != isDark || oldDelegate.seed != seed;
}

class DevicesScreen extends StatelessWidget {
  final VoidCallback onAddDevice;
  const DevicesScreen({super.key, required this.onAddDevice});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final devices = state.devices;
    final accent = Theme.of(context).colorScheme.primary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        onPressed: onAddDevice,
        backgroundColor: accent,
        foregroundColor: onAccent,
        child: const Icon(Icons.add_rounded),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1480),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Connected Devices', style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 2),
                        Text(
                          '${state.connectedDevices.length} online • ${devices.length} paired',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                    ElevatedButton.icon(
                      onPressed: onAddDevice,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Device'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Expanded(
                  child: devices.isEmpty
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(26),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: _AmbientWallpaperPainter(
                                  accent: accent,
                                  isDark: isDark,
                                  seed: 1.2,
                                ),
                              ),
                              Positioned(
                                right: -30,
                                bottom: -30,
                                child: Opacity(
                                  opacity: isDark ? 0.08 : 0.07,
                                  child: const LocoLogo(size: 260),
                                ),
                              ),
                              Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const LocoLogo(size: 62),
                                    const SizedBox(height: 16),
                                    Text(
                                      'No paired devices yet',
                                      style: Theme.of(context).textTheme.titleLarge,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Tap Add Device to pair via QR code, 4-digit PIN, or Nearby LAN.',
                                      style: Theme.of(context).textTheme.bodyMedium,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 18),
                                    ElevatedButton.icon(
                                      onPressed: onAddDevice,
                                      icon: const Icon(Icons.add_rounded),
                                      label: const Text('Connect Device'),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: devices.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 14),
                          itemBuilder: (context, index) {
                            final d = devices[index];
                            final statusColor = d.isOnline
                                ? LocoColors.success
                                : (Theme.of(context).textTheme.bodyMedium?.color ?? Colors.grey);
                            return InkWell(
                              onTap: () => state.openDeviceDetails(d.id),
                              borderRadius: BorderRadius.circular(24),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(24),
                                child: Container(
                                  height: 122,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: d.isOnline
                                          ? accent.withValues(alpha: 0.45)
                                          : Theme.of(context).dividerColor,
                                      width: d.isOnline ? 1.4 : 1,
                                    ),
                                  ),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      CustomPaint(
                                        painter: _AmbientWallpaperPainter(
                                          accent: accent,
                                          isDark: isDark,
                                          seed: index * 1.7 + 0.4,
                                        ),
                                      ),
                                      // Translucent company logo watermark
                                      Positioned(
                                        right: 54,
                                        top: -18,
                                        child: Opacity(
                                          opacity: isDark ? 0.09 : 0.08,
                                          child: const LocoLogo(size: 158),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 22),
                                        child: Builder(
                                          builder: (_) {
                                            final resolved = resolveBrandForDevice(d);
                                            final logoColor = isDark ? Colors.white : LocoColors.mainText;
                                            return Row(
                                              children: [
                                                Container(
                                                  width: 78,
                                                  height: 62,
                                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                                  decoration: BoxDecoration(
                                                    color: (isDark ? Colors.black : Colors.white)
                                                        .withValues(alpha: 0.56),
                                                    borderRadius: BorderRadius.circular(18),
                                                    border: Border.all(
                                                      color: accent.withValues(alpha: 0.35),
                                                    ),
                                                  ),
                                                  child: DeviceBrandLogo(
                                                    brand: resolved,
                                                    width: 58,
                                                    height: 44,
                                                    color: logoColor,
                                                    fallbackDeviceType: d.deviceType,
                                                    fallbackPlatform: d.platform,
                                                  ),
                                                ),
                                                const SizedBox(width: 18),
                                                Expanded(
                                                  child: Column(
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              d.name,
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: Theme.of(context).textTheme.titleLarge,
                                                            ),
                                                          ),
                                                          const SizedBox(width: 10),
                                                          Container(
                                                            padding: const EdgeInsets.symmetric(
                                                              horizontal: 10,
                                                              vertical: 3,
                                                            ),
                                                            decoration: BoxDecoration(
                                                              color: statusColor.withValues(alpha: 0.16),
                                                              borderRadius: BorderRadius.circular(999),
                                                            ),
                                                            child: Text(
                                                              d.isOnline ? 'Online' : 'Offline',
                                                              style: TextStyle(
                                                                fontSize: 11.5,
                                                                color: statusColor,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      const SizedBox(height: 4),
                                                      Text(
                                                        '${resolved.displayName} • ${d.platform} ${d.deviceType} • ${d.ipAddress}:${d.port}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: Theme.of(context).textTheme.bodyMedium,
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        '${d.connectionMethod} • Last active ${formatRelativeTime(d.lastActive)}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: Theme.of(context).textTheme.bodySmall,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Container(
                                                  width: 40,
                                                  height: 40,
                                                  decoration: BoxDecoration(
                                                    shape: BoxShape.circle,
                                                    color: (isDark ? Colors.white : Colors.black)
                                                        .withValues(alpha: 0.08),
                                                  ),
                                                  child: const Icon(Icons.chevron_right_rounded),
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                    ],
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

class DeviceDetailsScreen extends StatefulWidget {
  const DeviceDetailsScreen({super.key});

  @override
  State<DeviceDetailsScreen> createState() => _DeviceDetailsScreenState();
}

class _DeviceDetailsScreenState extends State<DeviceDetailsScreen> {
  bool _reconnecting = false;
  // Interactive live phone mockup state
  String _phonePage = 'home'; // home, alerts, dial, send, files, mirror
  bool _shadeOpen = false;
  String _phoneDialDigits = '';
  bool _phoneDialing = false;
  String? _phoneDialErr;
  String _clockText = '';
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    _clockText = _clockNow();
    _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      final next = _clockNow();
      if (mounted && next != _clockText) {
        setState(() => _clockText = next);
      }
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  Future<void> _reconnect(AppState state, DeviceInfoModel device) async {
    setState(() => _reconnecting = true);
    try {
      await state.reconnectDevice(device.id);
      if (mounted) {
        state.showResultToast('Connected to ${device.name}', isSuccess: true);
      }
    } catch (e) {
      if (mounted) {
        state.showResultToast('Reconnect failed: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _reconnecting = false);
    }
  }

  void _confirmForget(BuildContext context, AppState state, DeviceInfoModel device) {
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget Device?'),
        content: Text(
          'This will revoke pairing credentials from both devices for "${device.name}". Your transferred files will not be deleted.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: LocoColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await state.forgetDevice(device.id);
            },
            child: const Text('Forget Device'),
          ),
        ],
      ),
    );
  }

  void _showDeviceInfoDialog(BuildContext context, DeviceInfoModel device) {
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(device.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow('Platform', device.platform),
            _InfoRow('Device Type', device.deviceType),
            _InfoRow('IP Address', '${device.ipAddress}:${device.port}'),
            _InfoRow('Method', device.connectionMethod),
            _InfoRow('Fingerprint', device.fingerprint),
            _InfoRow('Trusted', device.isTrusted ? 'Yes' : 'No'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  void _showDialPadDialog(BuildContext context, AppState state, DeviceInfoModel device) {
    final ctrl = TextEditingController();
    final fieldFocus = FocusNode();
    final keyFocus = FocusNode();
    bool dialing = false;
    String? err;

    void appendDigit(String ch, StateSetter setLocal) {
      final sel = ctrl.selection;
      final text = ctrl.text;
      final start = sel.isValid ? sel.start : text.length;
      final end = sel.isValid ? sel.end : text.length;
      final next = text.replaceRange(start, end, ch);
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start + ch.length),
      );
      setLocal(() => err = null);
    }

    void backspaceDigit(StateSetter setLocal) {
      final text = ctrl.text;
      if (text.isEmpty) return;
      final sel = ctrl.selection;
      if (sel.isValid && sel.start != sel.end) {
        final next = text.replaceRange(sel.start, sel.end, '');
        ctrl.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: sel.start),
        );
      } else {
        final pos = (sel.isValid && sel.start > 0) ? sel.start : text.length;
        if (pos == 0) return;
        final next = text.replaceRange(pos - 1, pos, '');
        ctrl.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: pos - 1),
        );
      }
      setLocal(() => err = null);
    }

    showLocoBlurDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          Future<void> submitCall() async {
            final num = ctrl.text.trim();
            if (num.isEmpty || dialing) return;
            setLocal(() {
              dialing = true;
              err = null;
            });
            final ok = await state.dialPhoneViaPeer(device, num);
            if (!ctx.mounted) return;
            if (ok) {
              Navigator.pop(ctx);
            } else {
              setLocal(() {
                dialing = false;
                err = 'Could not place call. Check Phone & Call permissions on ${device.name}.';
              });
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: Row(
              children: [
                const Icon(Icons.dialpad_rounded),
                const SizedBox(width: 10),
                Expanded(child: Text('Dial via ${device.name}')),
              ],
            ),
            content: SizedBox(
              width: 300,
              child: KeyboardListener(
                focusNode: keyFocus,
                onKeyEvent: (event) {
                  if (event is! KeyDownEvent) return;
                  // Skip if TextField itself already handles focused keystrokes
                  if (fieldFocus.hasFocus) {
                    if (event.logicalKey == LogicalKeyboardKey.numpadEnter) {
                      submitCall();
                    }
                    return;
                  }
                  final lk = event.logicalKey;
                  final ch = switch (lk) {
                    LogicalKeyboardKey.numpad0 || LogicalKeyboardKey.digit0 => '0',
                    LogicalKeyboardKey.numpad1 || LogicalKeyboardKey.digit1 => '1',
                    LogicalKeyboardKey.numpad2 || LogicalKeyboardKey.digit2 => '2',
                    LogicalKeyboardKey.numpad3 || LogicalKeyboardKey.digit3 => '3',
                    LogicalKeyboardKey.numpad4 || LogicalKeyboardKey.digit4 => '4',
                    LogicalKeyboardKey.numpad5 || LogicalKeyboardKey.digit5 => '5',
                    LogicalKeyboardKey.numpad6 || LogicalKeyboardKey.digit6 => '6',
                    LogicalKeyboardKey.numpad7 || LogicalKeyboardKey.digit7 => '7',
                    LogicalKeyboardKey.numpad8 || LogicalKeyboardKey.digit8 => '8',
                    LogicalKeyboardKey.numpad9 || LogicalKeyboardKey.digit9 => '9',
                    LogicalKeyboardKey.numpadAdd => '+',
                    LogicalKeyboardKey.numpadMultiply => '*',
                    LogicalKeyboardKey.asterisk => '*',
                    LogicalKeyboardKey.numberSign => '#',
                    _ => '',
                  };
                  if (ch.isNotEmpty) {
                    appendDigit(ch, setLocal);
                  } else if (lk == LogicalKeyboardKey.backspace) {
                    backspaceDigit(setLocal);
                  } else if (lk == LogicalKeyboardKey.enter ||
                      lk == LogicalKeyboardKey.numpadEnter) {
                    submitCall();
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: ctrl,
                      focusNode: fieldFocus,
                      autofocus: true,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9+*#\s-]')),
                      ],
                      onSubmitted: (_) => submitCall(),
                      onChanged: (_) {
                        if (err != null) setLocal(() => err = null);
                      },
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 22, letterSpacing: 1.5),
                      decoration: InputDecoration(
                        hintText: 'Type or tap number',
                        suffixIcon: IconButton(
                          tooltip: 'Backspace',
                          icon: const Icon(Icons.backspace_outlined, size: 18),
                          onPressed: () => backspaceDigit(setLocal),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    for (final row in [
                      ['1', '2', '3'],
                      ['4', '5', '6'],
                      ['7', '8', '9'],
                      ['*', '0', '#'],
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            for (var i = 0; i < 3; i++) ...[
                              if (i > 0) const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => appendDigit(row[i], setLocal),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 50),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  child: Text(row[i], style: const TextStyle(fontSize: 19)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => appendDigit('+', setLocal),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 42),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text('+ Country Code', style: TextStyle(fontSize: 12.5)),
                          ),
                        ),
                      ],
                    ),
                    if (err != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        err!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: LocoColors.error, fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: LocoColors.success,
                  foregroundColor: Colors.white,
                ),
                onPressed: dialing ? null : submitCall,
                icon: const Icon(Icons.call_rounded, size: 18),
                label: Text(dialing ? 'Dialing...' : 'Call'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      ctrl.dispose();
      fieldFocus.dispose();
      keyFocus.dispose();
    });
  }

  String _clockNow() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  Widget _stackedActionRow({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String subtitle,
    required Color iconBg,
    required Color iconFg,
    VoidCallback? onTap,
    Widget? trailing,
    bool highlight = false,
    bool destructive = false,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    final disabled = onTap == null && trailing == null;
    final titleColor = destructive ? LocoColors.error : Theme.of(context).colorScheme.onSurface;
    return Opacity(
      opacity: disabled ? 0.45 : 1.0,
      child: Material(
        color: highlight
            ? accent.withValues(alpha: 0.14)
            : Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: highlight
                    ? accent.withValues(alpha: 0.55)
                    : Theme.of(context).dividerColor,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: iconFg),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: titleColor),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (trailing != null)
                  trailing
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: destructive ? LocoColors.error : Theme.of(context).textTheme.bodyMedium?.color,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShowcaseStage(
    BuildContext context,
    AppState state,
    DeviceInfoModel device, {
    required bool isAndroidPeer,
    required VoidCallback openMirror,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final statusColor = device.isOnline
        ? LocoColors.success
        : (Theme.of(context).textTheme.bodyMedium?.color ?? Colors.grey);
    final alerts = state.activeAlertsForDevice(device.id);
    final resolvedBrand = resolveBrandForDevice(device);
    final lowerType = device.deviceType.toLowerCase();
    final isTablet = lowerType.contains('tablet');
    final isLaptop = lowerType.contains('laptop');
    final isPhone = !isTablet && !isLaptop && isAndroidPeer;
    final screenLogoColor = isDark ? Colors.white : LocoColors.mainText;

    Widget buildScreenWallpaper() => Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _AmbientWallpaperPainter(
                accent: accent,
                isDark: isDark,
                seed: isPhone ? 3.4 : 1.1,
              ),
            ),
            // Diagonal glass reflection
            Positioned(
              left: -80,
              top: -60,
              child: Transform.rotate(
                angle: -0.45,
                child: Container(
                  width: 260,
                  height: 360,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: isDark ? 0.06 : 0.24),
                        Colors.white.withValues(alpha: 0),
                      ],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );

    Widget buildHardwareFrame() {
      if (isPhone) {
        return SizedBox(
          width: 356,
          height: 672,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Physical volume buttons (left edge)
              Positioned(
                left: 0,
                top: 148,
                child: Container(
                  width: 4,
                  height: 54,
                  decoration: BoxDecoration(
                    color: const Color(0xFF474C58),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 214,
                child: Container(
                  width: 4,
                  height: 54,
                  decoration: BoxDecoration(
                    color: const Color(0xFF474C58),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              // Physical power button (right edge)
              Positioned(
                right: 0,
                top: 184,
                child: Container(
                  width: 4,
                  height: 76,
                  decoration: BoxDecoration(
                    color: const Color(0xFF474C58),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              // Titanium outer frame
              Container(
                width: 346,
                height: 672,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF3E424D), Color(0xFF191B21), Color(0xFF2B2E38)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(52),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.24),
                    width: 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: device.isOnline ? 0.30 : 0.10),
                      blurRadius: 56,
                      spreadRadius: 2,
                      offset: const Offset(0, 18),
                    ),
                    const BoxShadow(
                      color: Colors.black54,
                      blurRadius: 34,
                      offset: Offset(0, 22),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(42),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      buildScreenWallpaper(),
                      Column(
                        children: [
                          // Interactive pull-down Status Bar (tap or drag down to open Notification Shade!)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              final next = !_shadeOpen;
                              setState(() => _shadeOpen = next);
                              if (next && device.isOnline) {
                                state.syncActiveNotificationsFromConnectedDevices();
                                state.refreshRemoteDeviceStatus(device, showErrors: true);
                              }
                            },
                            onVerticalDragEnd: (d) {
                              if ((d.primaryVelocity ?? 0) > 120) {
                                setState(() => _shadeOpen = true);
                                if (device.isOnline) {
                                  state.syncActiveNotificationsFromConnectedDevices();
                                  state.refreshRemoteDeviceStatus(device);
                                }
                              } else if ((d.primaryVelocity ?? 0) < -120) {
                                setState(() => _shadeOpen = false);
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      SizedBox(
                                        width: 58,
                                        child: Text(
                                          _clockText.isNotEmpty ? _clockText : _clockNow(),
                                          style: TextStyle(fontSize: 13.5, color: screenLogoColor),
                                        ),
                                      ),
                                      const Spacer(),
                                      Container(
                                        width: 15,
                                        height: 15,
                                        decoration: BoxDecoration(
                                          color: Colors.black,
                                          shape: BoxShape.circle,
                                          border: Border.all(color: Colors.white24, width: 1.2),
                                        ),
                                      ),
                                      const Spacer(),
                                      SizedBox(
                                        width: 58,
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.end,
                                          children: [
                                            Icon(
                                              device.isOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                                              size: 16,
                                              color: statusColor,
                                            ),
                                            const SizedBox(width: 6),
                                            Icon(
                                              Icons.lock_rounded,
                                              size: 14.5,
                                              color: device.isOnline ? LocoColors.success : Colors.grey,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  // Subtle pull indicator pill
                                  Container(
                                    width: 34,
                                    height: 3,
                                    decoration: BoxDecoration(
                                      color: screenLogoColor.withValues(alpha: 0.25),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Live interactive inner phone pages
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                child: _buildInPhonePage(
                                  context,
                                  state,
                                  device,
                                  alerts: alerts,
                                  resolvedBrand: resolvedBrand,
                                  accent: accent,
                                  soft: soft,
                                  isDark: isDark,
                                  statusColor: statusColor,
                                  screenLogoColor: screenLogoColor,
                                  openMirror: openMirror,
                                ),
                              ),
                            ),
                          ),
                          // Interactive Home Gesture Bar (tap returns to phone home & closes shade)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() {
                              _shadeOpen = false;
                              _phonePage = 'home';
                            }),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
                              child: Center(
                                child: Container(
                                  width: 126,
                                  height: 4.5,
                                  decoration: BoxDecoration(
                                    color: isDark ? Colors.white38 : Colors.black38,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      // Enhanced Pull-Down Android Notification Shade & Control Center Overlay
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        left: 0,
                        right: 0,
                        top: _shadeOpen ? 0 : -670,
                        height: 652,
                        child: GestureDetector(
                          onVerticalDragEnd: (d) {
                            if ((d.primaryVelocity ?? 0) < -150) {
                              setState(() => _shadeOpen = false);
                            }
                          },
                          child: Builder(
                            builder: (ctx) {
                              final st = state.remoteDeviceStatuses[device.id] ?? const <String, dynamic>{};
                              final battPct = (st['batteryPct'] as num?)?.toInt() ?? -1;
                              final charging = st['charging'] == true;
                              final battHealth = (st['batteryHealth'] as String?) ?? '';
                              final simReady = st['simReady'] == true;
                              final carrier = (st['carrierName'] as String?) ?? (simReady ? 'SIM Ready' : 'No SIM');
                              final dataOn = st['mobileDataEnabled'] == true;
                              final wifiOn = st['wifiConnected'] == true;
                              final ringer = (st['ringerMode'] as String?) ?? 'normal';
                              final dndOn = st['dndEnabled'] == true;
                              final speakerOn = st['speakerphoneOn'] == true;
                              final shadeBg = Color.lerp(
                                Theme.of(context).cardTheme.color ?? const Color(0xFF0E1118),
                                Theme.of(context).scaffoldBackgroundColor,
                                0.35,
                              )!;
                              final onSurf = Theme.of(context).colorScheme.onSurface;
                              final ringerLabel = ringer == 'silent'
                                  ? 'Silent'
                                  : (ringer == 'vibrate' ? 'Vibrate' : 'Ring');
                              final ringerIcon = ringer == 'silent'
                                  ? Icons.notifications_off_rounded
                                  : (ringer == 'vibrate'
                                      ? Icons.vibration_rounded
                                      : Icons.notifications_active_rounded);
                              final nextRinger = ringer == 'normal'
                                  ? 'vibrate'
                                  : (ringer == 'vibrate' ? 'silent' : 'normal');

                              return Container(
                                padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                                decoration: BoxDecoration(
                                  color: shadeBg.withValues(alpha: 0.97),
                                  borderRadius: const BorderRadius.vertical(bottom: Radius.circular(34)),
                                  boxShadow: LocoTheme.softShadow(isDark, elevated: true),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Live Android Status Bar row (Carrier / SIM + Wi-Fi + Signal + Battery % + Health)
                                    Row(
                                      children: [
                                        Icon(
                                          simReady ? Icons.sim_card_rounded : Icons.sim_card_alert_outlined,
                                          size: 13,
                                          color: simReady ? LocoColors.success : onSurf.withValues(alpha: 0.48),
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            carrier,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 11.5, color: onSurf.withValues(alpha: 0.78)),
                                          ),
                                        ),
                                        const Spacer(),
                                        Icon(
                                          wifiOn ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                                          size: 14,
                                          color: wifiOn ? accent : onSurf.withValues(alpha: 0.42),
                                        ),
                                        const SizedBox(width: 6),
                                        Icon(
                                          dataOn ? Icons.signal_cellular_alt_rounded : Icons.signal_cellular_off_rounded,
                                          size: 14,
                                          color: dataOn ? LocoColors.success : onSurf.withValues(alpha: 0.42),
                                        ),
                                        if (battPct >= 0) ...[
                                          const SizedBox(width: 7),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: (charging ? LocoColors.success : onSurf)
                                                  .withValues(alpha: charging ? 0.18 : 0.08),
                                              borderRadius: BorderRadius.circular(999),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  charging ? Icons.battery_charging_full_rounded : Icons.battery_std_rounded,
                                                  size: 12.5,
                                                  color: charging ? LocoColors.success : (battPct <= 20 ? LocoColors.error : onSurf),
                                                ),
                                                const SizedBox(width: 2),
                                                Text(
                                                  '$battPct%',
                                                  style: TextStyle(fontSize: 10.5, color: onSurf),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    // Clock + Health Badge + Sync + Collapse
                                    Row(
                                      children: [
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _clockText.isNotEmpty ? _clockText : _clockNow(),
                                              style: Theme.of(context).textTheme.headlineMedium?.copyWith(height: 1.05),
                                            ),
                                            if (battHealth.isNotEmpty)
                                              Text(
                                                'Battery: $battHealth${charging ? " • Charging" : ""}',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  color: battHealth == 'Good'
                                                      ? LocoColors.success
                                                      : onSurf.withValues(alpha: 0.58),
                                                ),
                                              ),
                                          ],
                                        ),
                                        const Spacer(),
                                        IconButton(
                                          tooltip: 'Refresh Live Status & Alerts',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () {
                                            state.syncActiveNotificationsFromConnectedDevices();
                                            state.refreshRemoteDeviceStatus(device, showErrors: true);
                                            state.showResultToast('Syncing live status from ${device.name}...');
                                          },
                                          icon: const Icon(Icons.sync_rounded, size: 19),
                                        ),
                                        IconButton(
                                          tooltip: 'Close Shade',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => setState(() => _shadeOpen = false),
                                          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 22),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    // Row 1: Real Android Quick Control Toggles (Data, Sound, DND, Speaker)
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _shadeTile(
                                            icon: dataOn ? Icons.cell_tower_rounded : Icons.signal_cellular_off_rounded,
                                            label: dataOn ? 'Data ON' : 'Data Panel',
                                            active: dataOn,
                                            accent: accent,
                                            onTap: device.isOnline
                                                ? () => state.openRemoteSystemPanel(device, 'data')
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: _shadeTile(
                                            icon: ringerIcon,
                                            label: ringerLabel,
                                            active: ringer != 'normal',
                                            accent: accent,
                                            onTap: device.isOnline
                                                ? () => state.setRemoteRingerMode(device, nextRinger)
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: _shadeTile(
                                            icon: Icons.do_not_disturb_on_rounded,
                                            label: 'DND',
                                            active: dndOn,
                                            accent: accent,
                                            onTap: device.isOnline
                                                ? () => state.setRemoteRingerMode(device, dndOn ? 'dnd_off' : 'dnd')
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: _shadeTile(
                                            icon: speakerOn ? Icons.volume_up_rounded : Icons.hearing_rounded,
                                            label: speakerOn ? 'Speaker' : 'Earpiece',
                                            active: speakerOn,
                                            accent: accent,
                                            onTap: device.isOnline
                                                ? () => state.setRemoteCallSpeaker(device, !speakerOn)
                                                : null,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 7),
                                    // Row 2: Device Actions (Mirror, Dial, Files, Send)
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _shadeTile(
                                            icon: Icons.screen_share_rounded,
                                            label: 'Mirror',
                                            active: state.activeScreenViewerPeer?.id == device.id,
                                            accent: accent,
                                            onTap: device.isOnline
                                                ? () {
                                                    setState(() {
                                                      _shadeOpen = false;
                                                      _phonePage = 'mirror';
                                                    });
                                                    openMirror();
                                                  }
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: _shadeTile(
                                            icon: Icons.dialpad_rounded,
                                            label: 'Dial',
                                            active: false,
                                            accent: accent,
                                            onTap: () => setState(() {
                                              _shadeOpen = false;
                                              _phonePage = 'dial';
                                            }),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: _shadeTile(
                                            icon: Icons.folder_open_rounded,
                                            label: 'Files',
                                            active: false,
                                            accent: accent,
                                            onTap: () => setState(() {
                                              _shadeOpen = false;
                                              _phonePage = 'files';
                                            }),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: _shadeTile(
                                            icon: Icons.send_rounded,
                                            label: 'Send',
                                            active: false,
                                            accent: accent,
                                            onTap: () => setState(() {
                                              _shadeOpen = false;
                                              _phonePage = 'send';
                                            }),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Active Alerts (${alerts.length})',
                                          style: const TextStyle(fontSize: 12.5),
                                        ),
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            minimumSize: Size.zero,
                                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                          ),
                                          onPressed: () {
                                            setState(() => _shadeOpen = false);
                                            state.openNotifications(deviceId: device.id);
                                          },
                                          child: const Text('Open Full', style: TextStyle(fontSize: 12)),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Expanded(
                                      child: alerts.isEmpty
                                          ? Center(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.notifications_none_rounded,
                                                    size: 32,
                                                    color: onSurf.withValues(alpha: 0.30),
                                                  ),
                                                  const SizedBox(height: 6),
                                                  Text(
                                                    'No active notifications',
                                                    style: Theme.of(context).textTheme.bodySmall,
                                                  ),
                                                  const SizedBox(height: 8),
                                                  OutlinedButton.icon(
                                                    style: OutlinedButton.styleFrom(
                                                      minimumSize: const Size(0, 34),
                                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                                    ),
                                                    onPressed: device.isOnline
                                                        ? () {
                                                            state.syncActiveNotificationsFromConnectedDevices();
                                                            state.refreshRemoteDeviceStatus(device);
                                                          }
                                                        : null,
                                                    icon: const Icon(Icons.sync_rounded, size: 14),
                                                    label: const Text('Sync Now', style: TextStyle(fontSize: 11.5)),
                                                  ),
                                                ],
                                              ),
                                            )
                                          : ListView.separated(
                                              itemCount: alerts.length,
                                              separatorBuilder: (_, __) => const SizedBox(height: 7),
                                              itemBuilder: (_, i) {
                                                final n = alerts[i];
                                                Uint8List? iconBytes;
                                                if (n.appIconBase64.isNotEmpty) {
                                                  try {
                                                    iconBytes = base64Decode(n.appIconBase64);
                                                  } catch (_) {}
                                                }
                                                return Container(
                                                  padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
                                                  decoration: LocoTheme.elevatedBox(
                                                    color: Theme.of(context).cardTheme.color ?? shadeBg,
                                                    isDark: isDark,
                                                    radius: 14,
                                                  ),
                                                  child: Row(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      if (iconBytes != null)
                                                        ClipRRect(
                                                          borderRadius: BorderRadius.circular(7),
                                                          child: Image.memory(iconBytes, width: 26, height: 26, fit: BoxFit.cover),
                                                        )
                                                      else
                                                        Container(
                                                          width: 26,
                                                          height: 26,
                                                          decoration: BoxDecoration(
                                                            color: accent.withValues(alpha: 0.16),
                                                            borderRadius: BorderRadius.circular(7),
                                                          ),
                                                          child: Icon(Icons.notifications_rounded, size: 15, color: accent),
                                                        ),
                                                      const SizedBox(width: 9),
                                                      Expanded(
                                                        child: Column(
                                                          crossAxisAlignment: CrossAxisAlignment.start,
                                                          children: [
                                                            Text(
                                                              n.appName.isNotEmpty ? n.appName : device.name,
                                                              style: TextStyle(fontSize: 10, color: accent),
                                                            ),
                                                            Text(
                                                              n.title,
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: const TextStyle(fontSize: 12),
                                                            ),
                                                            if (n.body.isNotEmpty)
                                                              Text(
                                                                n.body,
                                                                maxLines: 2,
                                                                overflow: TextOverflow.ellipsis,
                                                                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
                                                              ),
                                                          ],
                                                        ),
                                                      ),
                                                      if (n.notifKey.isNotEmpty)
                                                        IconButton(
                                                          tooltip: 'Dismiss on phone',
                                                          visualDensity: VisualDensity.compact,
                                                          padding: EdgeInsets.zero,
                                                          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                                          onPressed: () => state.dismissRemoteNotification(device, n.notifKey),
                                                          icon: Icon(Icons.close_rounded, size: 15, color: onSurf.withValues(alpha: 0.55)),
                                                        ),
                                                    ],
                                                  ),
                                                );
                                              },
                                            ),
                                    ),
                                    const SizedBox(height: 4),
                                    Center(
                                      child: GestureDetector(
                                        onTap: () => setState(() => _shadeOpen = false),
                                        child: Container(
                                          width: 64,
                                          height: 4,
                                          margin: const EdgeInsets.only(top: 6, bottom: 2),
                                          decoration: BoxDecoration(
                                            color: onSurf.withValues(alpha: 0.28),
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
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

      if (isTablet) {
        return Container(
          width: 468,
          height: 350,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF3E424D), Color(0xFF191B21)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(36),
            border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1.5),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: device.isOnline ? 0.26 : 0.08),
                blurRadius: 48,
                offset: const Offset(0, 18),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(
              fit: StackFit.expand,
              children: [
                buildScreenWallpaper(),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DeviceBrandLogo(
                        brand: resolvedBrand,
                        width: 210,
                        height: 82,
                        color: screenLogoColor,
                        fallbackDeviceType: device.deviceType,
                        fallbackPlatform: device.platform,
                      ),
                      const SizedBox(height: 18),
                      Text(device.name, style: Theme.of(context).textTheme.headlineMedium),
                      const SizedBox(height: 4),
                      Text(
                        '${resolvedBrand.displayName} • Tablet • ${device.isOnline ? "Connected" : "Offline"}',
                        style: TextStyle(color: statusColor),
                      ),
                      const SizedBox(height: 4),
                      Text('${device.ipAddress}:${device.port}', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }

      // Laptop or Desktop PC hardware frame with real manufacturer brand logo
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 472,
            height: 306,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF3E424D), Color(0xFF191B21)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: device.isOnline ? 0.26 : 0.08),
                  blurRadius: 48,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  buildScreenWallpaper(),
                  // Webcam dot
                  Positioned(
                    top: 8,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      ),
                    ),
                  ),
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 240,
                          height: 98,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                          decoration: BoxDecoration(
                            color: (isDark ? Colors.black : Colors.white)
                                .withValues(alpha: isDark ? 0.36 : 0.65),
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.14),
                            ),
                          ),
                          child: DeviceBrandLogo(
                            brand: resolvedBrand,
                            width: 192,
                            height: 64,
                            color: screenLogoColor,
                            fallbackDeviceType: device.deviceType,
                            fallbackPlatform: device.platform,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Text(device.name, style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 4),
                        Text(
                          '${resolvedBrand.displayName} • ${device.deviceType} • ${device.isOnline ? "Connected" : "Offline"}',
                          style: TextStyle(color: statusColor),
                        ),
                        const SizedBox(height: 4),
                        Text('${device.ipAddress}:${device.port}', style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isLaptop)
            Container(
              width: 536,
              height: 18,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF4A4F5B), Color(0xFF23262E), Color(0xFF4A4F5B)],
                ),
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(3),
                  bottom: Radius.circular(14),
                ),
              ),
              child: Center(
                child: Container(
                  width: 74,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            )
          else ...[
            Container(
              width: 84,
              height: 42,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF23262E), Color(0xFF3E424D), Color(0xFF23262E)],
                ),
              ),
            ),
            Container(
              width: 196,
              height: 10,
              decoration: BoxDecoration(
                color: const Color(0xFF3A3E48),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ],
        ],
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Full-bleed Ambient Wallpaper
            CustomPaint(
              painter: _AmbientWallpaperPainter(
                accent: accent,
                isDark: isDark,
                seed: 2.1,
              ),
            ),
            // Large subtle company logo watermark behind the device
            Positioned(
              right: -54,
              bottom: -44,
              child: Opacity(
                opacity: isDark ? 0.09 : 0.075,
                child: const LocoLogo(size: 310),
              ),
            ),
            // Top-left brand chip
            Positioned(
              left: 20,
              top: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.12)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LocoLogo(size: 20),
                    const SizedBox(width: 8),
                    Text('LocoShare • ${resolvedBrand.displayName}', style: const TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
            ),
            // Centered Big Device Mockup
            Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 56, 20, 36),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: buildHardwareFrame(),
                ),
              ),
            ),
            // Subtle bottom watermark text
            Positioned(
              left: 20,
              bottom: 18,
              child: Text(
                'Narotech India • Encrypted LAN',
                style: TextStyle(
                  fontSize: 11.5,
                  color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.42),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _shadeTile({
    required IconData icon,
    required String label,
    required bool active,
    required Color accent,
    VoidCallback? onTap,
  }) {
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 62,
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: 0.28)
                : Theme.of(context).cardTheme.color,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active ? accent : Theme.of(context).dividerColor,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 19, color: active ? accent : null),
              const SizedBox(height: 4),
              Text(label, style: const TextStyle(fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inPhoneHeader(String title, {Widget? trailing}) {
    return Row(
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          onPressed: () => setState(() => _phonePage = 'home'),
          icon: const Icon(Icons.arrow_back_rounded, size: 19),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15),
          ),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _buildInPhonePage(
    BuildContext context,
    AppState state,
    DeviceInfoModel device, {
    required List<PhoneNotificationRecord> alerts,
    required dynamic resolvedBrand,
    required Color accent,
    required Color soft,
    required bool isDark,
    required Color statusColor,
    required Color screenLogoColor,
    required VoidCallback openMirror,
  }) {
    if (_phonePage == 'alerts') {
      return Column(
        key: const ValueKey('phone_alerts'),
        children: [
          _inPhoneHeader(
            'Live Alerts (${alerts.length})',
            trailing: IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Sync',
              onPressed: () => state.syncActiveNotificationsFromConnectedDevices(),
              icon: const Icon(Icons.sync_rounded, size: 17),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: alerts.isEmpty
                ? Center(
                    child: Text(
                      'No active notifications\non ${device.name}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.separated(
                    itemCount: alerts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final n = alerts[i];
                      return Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.black : Colors.white)
                              .withValues(alpha: isDark ? 0.45 : 0.78),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Theme.of(context).dividerColor),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              n.appName.isNotEmpty ? n.appName : device.name,
                              style: TextStyle(fontSize: 10.5, color: accent),
                            ),
                            Text(
                              n.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            Text(
                              n.body,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: ElevatedButton.icon(
              onPressed: () => state.openNotifications(deviceId: device.id),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Go to Alerts Page', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      );
    }

    if (_phonePage == 'dial') {
      return Column(
        key: const ValueKey('phone_dial'),
        children: [
          _inPhoneHeader('Phone Dialpad'),
          const Spacer(),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _phoneDialDigits.isEmpty ? 'Enter number' : _phoneDialDigits,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: _phoneDialDigits.isEmpty ? 15 : 22,
                      color: _phoneDialDigits.isEmpty ? Colors.grey : screenLogoColor,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                if (_phoneDialDigits.isNotEmpty)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _phoneDialDigits = _phoneDialDigits.substring(0, _phoneDialDigits.length - 1);
                      _phoneDialErr = null;
                    }),
                    icon: const Icon(Icons.backspace_outlined, size: 18),
                  ),
              ],
            ),
          ),
          if (_phoneDialErr != null) ...[
            const SizedBox(height: 6),
            Text(_phoneDialErr!, style: const TextStyle(color: LocoColors.error, fontSize: 11)),
          ],
          const SizedBox(height: 14),
          for (final row in [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
            ['*', '0', '#'],
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() {
                          _phoneDialDigits += row[i];
                          _phoneDialErr = null;
                        }),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          height: 50,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: Text(row[i], style: const TextStyle(fontSize: 20)),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: () => setState(() => _phoneDialDigits += '+'),
                child: const Text('+'),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 64,
                height: 64,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: LocoColors.success,
                    foregroundColor: Colors.white,
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: _phoneDialing || _phoneDialDigits.isEmpty || !device.isOnline
                      ? null
                      : () async {
                          setState(() {
                            _phoneDialing = true;
                            _phoneDialErr = null;
                          });
                          final ok = await state.dialPhoneViaPeer(device, _phoneDialDigits);
                          if (!mounted) return;
                          setState(() {
                            _phoneDialing = false;
                            if (ok) {
                              state.showResultToast('Dialing $_phoneDialDigits via ${device.name}', isSuccess: true);
                              _phonePage = 'home';
                            } else {
                              _phoneDialErr = 'Failed to place call';
                            }
                          });
                        },
                  child: Icon(_phoneDialing ? Icons.hourglass_top_rounded : Icons.call_rounded, size: 26),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
          const Spacer(),
        ],
      );
    }

    if (_phonePage == 'send') {
      return Column(
        key: const ValueKey('phone_send'),
        children: [
          _inPhoneHeader('Quick Send'),
          const Spacer(),
          Icon(Icons.cloud_upload_outlined, size: 46, color: accent),
          const SizedBox(height: 10),
          Text('Send to ${device.name}', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Pick any files to transmit over encrypted LAN',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              onPressed: !device.isOnline
                  ? null
                  : () async {
                      final res = await FilePicker.platform.pickFiles(allowMultiple: true);
                      if (res == null || res.files.isEmpty) return;
                      final picked = <PendingTransferFile>[];
                      for (final f in res.files) {
                        if (f.path == null) continue;
                        final io = File(f.path!);
                        if (!io.existsSync()) continue;
                        picked.add(PendingTransferFile(
                          id: const Uuid().v4(),
                          name: f.name,
                          path: f.path!,
                          size: io.lengthSync(),
                          extension: p.extension(f.name).replaceFirst('.', ''),
                        ));
                      }
                      if (picked.isEmpty) return;
                      state.addPendingFiles(picked);
                      await state.sendPendingFilesTo([device]);
                      state.showResultToast('Sending ${picked.length} file(s) to ${device.name}', isSuccess: true);
                    },
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: const Text('Pick & Send Files'),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: OutlinedButton(
              onPressed: () => state.openSend(),
              child: const Text('Open Full Send Page'),
            ),
          ),
          const Spacer(),
        ],
      );
    }

    if (_phonePage == 'mirror') {
      final isMirroring = state.activeScreenViewerPeer?.id == device.id;
      return Column(
        key: const ValueKey('phone_mirror'),
        children: [
          _inPhoneHeader('Screen Mirror'),
          const Spacer(),
          Icon(
            isMirroring ? Icons.cast_connected_rounded : Icons.screen_share_rounded,
            size: 52,
            color: isMirroring ? LocoColors.success : accent,
          ),
          const SizedBox(height: 12),
          Text(
            isMirroring ? 'Live Window Active' : 'Mirror ${device.name}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            isMirroring
                ? 'Streaming in separate desktop window'
                : 'Opens in a standalone OS window on PC',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: isMirroring ? LocoColors.error : accent,
                foregroundColor: isMirroring ? Colors.white : LocoColors.mainText,
              ),
              onPressed: !device.isOnline
                  ? null
                  : () async {
                      if (isMirroring) {
                        await state.stopScreenMirror();
                      } else {
                        openMirror();
                      }
                    },
              icon: Icon(isMirroring ? Icons.stop_screen_share_rounded : Icons.open_in_new_rounded, size: 18),
              label: Text(isMirroring ? 'Stop Mirror' : 'Start Mirror Window'),
            ),
          ),
          const Spacer(),
        ],
      );
    }

    if (_phonePage == 'files') {
      return Column(
        key: const ValueKey('phone_files'),
        children: [
          _inPhoneHeader('Device Files'),
          const Spacer(),
          Icon(Icons.folder_copy_rounded, size: 50, color: LocoColors.filesTileAccent),
          const SizedBox(height: 12),
          Text('Browse ${device.name}', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Single-click copy, double-click open,\nor drag files straight out to Windows.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              onPressed: device.isOnline ? () => state.openFileManager() : null,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('Open File Manager'),
            ),
          ),
          const Spacer(),
        ],
      );
    }

    // Default: sleek real-time Home Screen inside the phone
    return Column(
      key: const ValueKey('phone_home'),
      children: [
        const Spacer(flex: 2),
        Container(
          width: 236,
          height: 118,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          decoration: BoxDecoration(
            color: (isDark ? Colors.black : Colors.white)
                .withValues(alpha: isDark ? 0.34 : 0.62),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(
              color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.14),
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.16),
                blurRadius: 26,
              ),
            ],
          ),
          child: DeviceBrandLogo(
            brand: resolvedBrand,
            width: 180,
            height: 76,
            color: screenLogoColor,
            fallbackDeviceType: device.deviceType,
            fallbackPlatform: device.platform,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          device.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(fontSize: 28),
        ),
        const SizedBox(height: 4),
        Text(
          '${resolvedBrand.displayName} • ${device.platform} Phone',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: statusColor.withValues(alpha: 0.38)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                device.isOnline ? 'Connected • Live' : 'Offline',
                style: TextStyle(fontSize: 12, color: statusColor),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '${device.ipAddress}:${device.port}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const Spacer(flex: 2),
        // Tapping Live Alerts opens the Alerts page RIGHT INSIDE the phone!
        InkWell(
          onTap: () => setState(() => _phonePage = 'alerts'),
          borderRadius: BorderRadius.circular(22),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: (isDark ? Colors.black : Colors.white)
                  .withValues(alpha: isDark ? 0.42 : 0.72),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.12),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.notifications_active_outlined, size: 16, color: accent),
                    const SizedBox(width: 7),
                    Text('Live Alerts (${alerts.length})', style: const TextStyle(fontSize: 12.5)),
                    const Spacer(),
                    const Icon(Icons.chevron_right_rounded, size: 18),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  alerts.isEmpty
                      ? 'Tap to view alerts or pull down status bar'
                      : '${alerts.first.title}: ${alerts.first.body}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Dock actions all open RIGHT INSIDE the phone!
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          decoration: BoxDecoration(
            color: (isDark ? Colors.black : Colors.white)
                .withValues(alpha: isDark ? 0.36 : 0.64),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.10),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _dockCircle(
                icon: Icons.send_rounded,
                label: 'Send',
                bg: accent.withValues(alpha: 0.24),
                fg: accent,
                onTap: () => setState(() => _phonePage = 'send'),
              ),
              _dockCircle(
                icon: Icons.screen_share_rounded,
                label: 'Mirror',
                bg: soft,
                fg: Theme.of(context).colorScheme.onSurface,
                onTap: () => setState(() => _phonePage = 'mirror'),
              ),
              _dockCircle(
                icon: Icons.folder_open_rounded,
                label: 'Files',
                bg: LocoColors.filesTileBg.withValues(alpha: isDark ? 0.20 : 1),
                fg: LocoColors.filesTileAccent,
                onTap: () => setState(() => _phonePage = 'files'),
              ),
              _dockCircle(
                icon: Icons.dialpad_rounded,
                label: 'Dial',
                bg: LocoColors.historyTileBg.withValues(alpha: isDark ? 0.20 : 1),
                fg: LocoColors.success,
                onTap: () => setState(() => _phonePage = 'dial'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _dockCircle({
    required IconData icon,
    required String label,
    required Color bg,
    required Color fg,
    required VoidCallback? onTap,
  }) {
    return Opacity(
      opacity: onTap == null ? 0.38 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                child: Icon(icon, size: 21, color: fg),
              ),
              const SizedBox(height: 5),
              Text(label, style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final device = state.selectedDevice;
    if (device == null) {
      return Center(
        child: TextButton(
          onPressed: () => state.navigateToTab(2),
          child: const Text('Back to Devices'),
        ),
      );
    }
    final isAndroidPeer = device.platform.toLowerCase() == 'android';
    final isWide = MediaQuery.of(context).size.width >= 960;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;
    final alertsCount = state.activeAlertsForDevice(device.id).length;

    Future<void> openMirror() async {
      final ok = await state.startViewingScreen(device);
      if (!context.mounted) return;
      if (ok) {
        if (!Platform.isWindows) {
          await showScreenMirrorDialog(context);
        }
      } else {
        state.showResultToast(
          state.lastScreenMirrorError ?? 'Screen mirror declined or unavailable.',
          isError: true,
        );
      }
    }

    Future<void> startLanCall() async {
      final ok = await state.startVoiceCall(device);
      if (!context.mounted || ok) return;
      state.showResultToast('Call declined or unreachable.', isError: true);
    }

    List<Widget> buildStackedItems() => [
      _stackedActionRow(
          context: context,
          icon: Icons.send_rounded,
          title: 'Send Files',
          subtitle: 'Unlimited full-speed encrypted LAN transfer',
          iconBg: accent.withValues(alpha: 0.22),
          iconFg: accent,
          highlight: true,
          onTap: () => state.openSend(),
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.screen_share_rounded,
          title: isAndroidPeer ? 'Screen Mirror' : 'Remote Desktop',
          subtitle: isAndroidPeer
              ? 'Live view over encrypted LAN'
              : 'View & control remote mouse and keyboard',
          iconBg: LocoColors.photoTileBg.withValues(alpha: isDark ? 0.16 : 1),
          iconFg: LocoColors.photoTileAccent,
          onTap: device.isOnline ? openMirror : null,
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.folder_open_rounded,
          title: 'File Manager',
          subtitle: 'Browse, copy, double-click open & drag out to PC',
          iconBg: LocoColors.filesTileBg.withValues(alpha: isDark ? 0.16 : 1),
          iconFg: LocoColors.filesTileAccent,
          onTap: device.isOnline ? () => state.openFileManager() : null,
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.call_rounded,
          title: 'LAN Voice Call',
          subtitle: 'Two-way Wi-Fi mic & speaker call',
          iconBg: LocoColors.historyTileBg.withValues(alpha: isDark ? 0.16 : 1),
          iconFg: LocoColors.success,
          onTap: device.isOnline ? startLanCall : null,
        ),
        if (isAndroidPeer) ...[
          const SizedBox(height: 10),
          _stackedActionRow(
            context: context,
            icon: Icons.dialpad_rounded,
            title: 'Dial Phone Call',
            subtitle: 'Place SIM calls through ${device.name}',
            iconBg: LocoColors.videoTileBg.withValues(alpha: isDark ? 0.16 : 1),
            iconFg: LocoColors.videoTileAccent,
            onTap: device.isOnline ? () => _showDialPadDialog(context, state, device) : null,
          ),
          const SizedBox(height: 10),
          _stackedActionRow(
            context: context,
            icon: Icons.notifications_active_outlined,
            title: 'Device Alerts',
            subtitle: '$alertsCount active notification(s) from ${device.name}',
            iconBg: accent.withValues(alpha: 0.16),
            iconFg: accent,
            onTap: () => state.openNotifications(deviceId: device.id),
          ),
        ],
        const SizedBox(height: 16),
        Text('Connection & Preferences', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 8),
        _stackedActionRow(
          context: context,
          icon: Icons.link_rounded,
          title: device.isOnline ? 'Connected • ${device.ipAddress}:${device.port}' : 'Offline • ${device.ipAddress}:${device.port}',
          subtitle: 'Last speed: ${device.lastSpeedBps > 0 ? "${formatBytes(device.lastSpeedBps.round())}/s" : "Ready"} • ${device.connectionMethod}',
          iconBg: (device.isOnline ? LocoColors.success : LocoColors.error).withValues(alpha: 0.14),
          iconFg: device.isOnline ? LocoColors.success : LocoColors.error,
          trailing: _reconnecting
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : TextButton(onPressed: () => _reconnect(state, device), child: const Text('Reconnect')),
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.download_done_rounded,
          title: 'Trusted for Auto-Receive',
          subtitle: 'Auto-accept incoming files from this device',
          iconBg: Theme.of(context).colorScheme.secondary,
          iconFg: Theme.of(context).colorScheme.onSurface,
          trailing: Switch(
            value: device.isTrusted,
            onChanged: (v) => state.toggleDeviceTrusted(device.id, v),
          ),
        ),
        if (isAndroidPeer) ...[
          const SizedBox(height: 10),
          _stackedActionRow(
            context: context,
            icon: Icons.bolt_rounded,
            title: 'One Click Share',
            subtitle: 'Auto-send when shared from Android',
            iconBg: Theme.of(context).colorScheme.secondary,
            iconFg: Theme.of(context).colorScheme.onSurface,
            trailing: Switch(
              value: device.isWhitelisted,
              onChanged: (v) => state.toggleDeviceWhitelisted(device.id, v),
            ),
          ),
        ],
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.content_paste_rounded,
          title: 'Clipboard Sync',
          subtitle: 'Allow encrypted clipboard sharing',
          iconBg: Theme.of(context).colorScheme.secondary,
          iconFg: Theme.of(context).colorScheme.onSurface,
          trailing: Switch(
            value: device.clipboardAllowed,
            onChanged: (v) => state.toggleDeviceClipboardAllowed(device.id, v),
          ),
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.info_outline_rounded,
          title: 'Device Info & Fingerprint',
          subtitle: '${device.platform} • ${device.deviceType}',
          iconBg: Theme.of(context).colorScheme.secondary,
          iconFg: Theme.of(context).colorScheme.onSurface,
          onTap: () => _showDeviceInfoDialog(context, device),
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.link_off_rounded,
          title: 'Disconnect',
          subtitle: 'Pause session on both devices without unpairing',
          iconBg: Theme.of(context).colorScheme.secondary,
          iconFg: Theme.of(context).colorScheme.onSurface,
          onTap: device.isOnline ? () => state.disconnectDevice(device.id) : null,
        ),
        const SizedBox(height: 10),
        _stackedActionRow(
          context: context,
          icon: Icons.delete_outline_rounded,
          title: 'Forget Device',
          subtitle: 'Remove pairing from both devices (keeps files)',
          iconBg: LocoColors.error.withValues(alpha: 0.14),
          iconFg: LocoColors.error,
          destructive: true,
          onTap: () => _confirmForget(context, state, device),
        ),
    ];

    if (isWide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
        child: Row(
          children: [
            Expanded(
              flex: 6,
              child: _buildShowcaseStage(
                context,
                state,
                device,
                isAndroidPeer: isAndroidPeer,
                openMirror: openMirror,
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              flex: 6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(device.name, style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 2),
                  Text(
                    'All controls & live settings stacked cleanly for this device',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(right: 4, bottom: 20),
                      children: buildStackedItems(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 540,
            child: _buildShowcaseStage(
              context,
              state,
              device,
              isAndroidPeer: isAndroidPeer,
              openMirror: openMirror,
            ),
          ),
          const SizedBox(height: 16),
          Text(device.name, style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 2),
          Text(
            'All controls & live settings stacked cleanly for this device',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          ...buildStackedItems(),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}
