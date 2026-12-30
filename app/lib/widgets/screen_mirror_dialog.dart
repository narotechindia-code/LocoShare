import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';
import 'common_widgets.dart';

Future<void> showScreenMirrorDialog(BuildContext context) {
  return showLocoBlurDialog(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => const _ScreenMirrorDialog(),
  );
}

class _ScreenMirrorDialog extends StatefulWidget {
  const _ScreenMirrorDialog();

  @override
  State<_ScreenMirrorDialog> createState() => _ScreenMirrorDialogState();
}

class _ScreenMirrorDialogState extends State<_ScreenMirrorDialog>
    with SingleTickerProviderStateMixin {
  final FocusNode _focusNode = FocusNode();
  late final AnimationController _pulseCtrl;
  bool _remoteControlEnabled = true;
  bool _maximized = true;
  bool _audioBusy = false;
  Size _decodedImageSize = Size.zero;
  Uint8List? _lastFrameRef;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _updateFrameAspect(Uint8List frame) {
    if (identical(frame, _lastFrameRef)) return;
    _lastFrameRef = frame;
    ui.decodeImageFromList(frame, (img) {
      if (mounted) {
        final sz = Size(img.width.toDouble(), img.height.toDouble());
        if (sz != _decodedImageSize) {
          _decodedImageSize = sz;
        }
      }
      img.dispose();
    });
  }

  /// Maps pointer coordinates strictly inside the rendered BoxFit.contain image
  /// rect (excluding black letterbox bars) so remote mouse clicks hit accurately!
  void _sendPointer(
    AppState state,
    Offset localPos,
    Size boxSize,
    String action,
  ) {
    if (!_remoteControlEnabled || boxSize.width <= 0 || boxSize.height <= 0) return;
    Rect imgRect = Offset.zero & boxSize;
    if (_decodedImageSize.width > 0 && _decodedImageSize.height > 0) {
      final fitted = applyBoxFit(BoxFit.contain, _decodedImageSize, boxSize);
      final destSize = fitted.destination;
      final dx = (boxSize.width - destSize.width) / 2;
      final dy = (boxSize.height - destSize.height) / 2;
      imgRect = Rect.fromLTWH(dx, dy, destSize.width, destSize.height);
    }
    if (!imgRect.contains(localPos) && action != 'up' && action != 'move') return;
    final nx = ((localPos.dx - imgRect.left) / imgRect.width).clamp(0.0, 1.0);
    final ny = ((localPos.dy - imgRect.top) / imgRect.height).clamp(0.0, 1.0);
    state.sendRemoteMouse(nx, ny, action);
  }

  Widget _buildTogglePill({
    required BuildContext context,
    required bool active,
    required IconData icon,
    required String label,
    required Color accent,
    required VoidCallback? onTap,
    bool expand = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;
    final pill = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: active
                ? accent.withValues(alpha: isDark ? 0.22 : 0.18)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.black.withValues(alpha: 0.04)),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active
                  ? accent.withValues(alpha: 0.72)
                  : Theme.of(context).dividerColor,
              width: active ? 1.4 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: active
                    ? (isDark ? accent : onAccent)
                    : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.72),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: active
                        ? (isDark ? accent : LocoColors.mainText)
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return expand ? Expanded(child: pill) : pill;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final peer = state.activeScreenViewerPeer;
    final frame = state.liveScreenFrame;
    if (frame != null) _updateFrameAspect(frame);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final isCompact = MediaQuery.of(context).size.width < 680;
    final audioActive = state.activeCallPeer != null &&
        peer != null &&
        state.activeCallPeer!.id == peer.id;

    final statusDot = AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, __) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: frame != null ? LocoColors.success : accent,
          boxShadow: [
            BoxShadow(
              color: (frame != null ? LocoColors.success : accent)
                  .withValues(alpha: 0.35 + 0.4 * _pulseCtrl.value),
              blurRadius: 8,
            ),
          ],
        ),
      ),
    );

    final stopAction = () async {
      if (audioActive) await state.endVoiceCall();
      await state.stopScreenMirror();
      if (context.mounted) Navigator.of(context).pop();
    };

    final brandBadge = Container(
      width: 42,
      height: 42,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.16 : 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: peer != null
          ? DeviceBrandLogo.forDevice(
              peer,
              width: 26,
              height: 26,
              color: isDark ? Colors.white : LocoColors.mainText,
            )
          : Icon(Icons.screen_share_rounded, color: accent, size: 22),
    );

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF0A0D13) : theme.scaffoldBackgroundColor,
      insetPadding: (_maximized || isCompact) ? EdgeInsets.zero : const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular((_maximized || isCompact) ? 0 : 24),
      ),
      child: ConstrainedBox(
        constraints: (_maximized || isCompact)
            ? const BoxConstraints.expand()
            : const BoxConstraints(maxWidth: 1160, maxHeight: 760),
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              isCompact ? 12 : 18,
              isCompact ? 10 : 14,
              isCompact ? 12 : 18,
              isCompact ? 12 : 16,
            ),
            child: Column(
              children: [
                // Creative sleek header card (2-row on mobile so title never wraps vertically!)
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 12 : 16,
                    vertical: isCompact ? 11 : 12,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isDark
                          ? [
                              Color.lerp(const Color(0xFF111621), accent, 0.12)!,
                              const Color(0xFF0E121B),
                            ]
                          : [
                              Color.lerp(Colors.white, accent, 0.14)!,
                              Colors.white,
                            ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: accent.withValues(alpha: 0.28)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          brandBadge,
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    statusDot,
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        peer != null ? 'Screen Mirror' : 'Disconnected',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium?.copyWith(fontSize: 16),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  peer != null
                                      ? '${peer.name} • ${_remoteControlEnabled ? "Control active" : "View only"}'
                                      : 'Waiting for connection',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                          if (!isCompact) ...[
                            _buildTogglePill(
                              context: context,
                              active: audioActive,
                              icon: audioActive ? Icons.mic_rounded : Icons.mic_off_rounded,
                              label: _audioBusy ? '...' : 'LAN Audio',
                              accent: accent,
                              onTap: peer == null || _audioBusy
                                  ? null
                                  : () async {
                                      setState(() => _audioBusy = true);
                                      try {
                                        if (audioActive) {
                                          await state.endVoiceCall();
                                        } else {
                                          await state.startVoiceCall(peer);
                                        }
                                      } finally {
                                        if (mounted) setState(() => _audioBusy = false);
                                      }
                                    },
                            ),
                            const SizedBox(width: 8),
                            _buildTogglePill(
                              context: context,
                              active: _remoteControlEnabled,
                              icon: _remoteControlEnabled
                                  ? Icons.touch_app_rounded
                                  : Icons.visibility_rounded,
                              label: _remoteControlEnabled ? 'Control ON' : 'View Only',
                              accent: accent,
                              onTap: () => setState(
                                () => _remoteControlEnabled = !_remoteControlEnabled,
                              ),
                            ),
                            const SizedBox(width: 6),
                            IconButton(
                              tooltip: _maximized ? 'Restore' : 'Maximize',
                              onPressed: () => setState(() => _maximized = !_maximized),
                              icon: Icon(
                                _maximized
                                    ? Icons.close_fullscreen_rounded
                                    : Icons.open_in_full_rounded,
                                size: 19,
                              ),
                            ),
                          ],
                          const SizedBox(width: 4),
                          SizedBox(
                            height: 38,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: LocoColors.error,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 16),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: stopAction,
                              icon: const Icon(Icons.stop_rounded, size: 18),
                              label: const Text('Stop', style: TextStyle(fontSize: 13)),
                            ),
                          ),
                        ],
                      ),
                      if (isCompact) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            _buildTogglePill(
                              context: context,
                              expand: true,
                              active: audioActive,
                              icon: audioActive ? Icons.mic_rounded : Icons.mic_off_rounded,
                              label: _audioBusy ? 'Connecting...' : 'LAN Audio',
                              accent: accent,
                              onTap: peer == null || _audioBusy
                                  ? null
                                  : () async {
                                      setState(() => _audioBusy = true);
                                      try {
                                        if (audioActive) {
                                          await state.endVoiceCall();
                                        } else {
                                          await state.startVoiceCall(peer);
                                        }
                                      } finally {
                                        if (mounted) setState(() => _audioBusy = false);
                                      }
                                    },
                            ),
                            const SizedBox(width: 8),
                            _buildTogglePill(
                              context: context,
                              expand: true,
                              active: _remoteControlEnabled,
                              icon: _remoteControlEnabled
                                  ? Icons.touch_app_rounded
                                  : Icons.visibility_rounded,
                              label: _remoteControlEnabled ? 'Control ON' : 'View Only',
                              accent: accent,
                              onTap: () => setState(
                                () => _remoteControlEnabled = !_remoteControlEnabled,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Viewport frame with glowing accent edge
                Expanded(
                  child: KeyboardListener(
                    focusNode: _focusNode,
                    autofocus: true,
                    onKeyEvent: (event) {
                      if (!_remoteControlEnabled || event is! KeyDownEvent) return;
                      final ch = event.character;
                      if (ch != null && ch.isNotEmpty) {
                        state.sendRemoteKey(character: ch);
                      } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
                        state.sendRemoteKey(virtualKey: 0x08);
                      } else if (event.logicalKey == LogicalKeyboardKey.enter) {
                        state.sendRemoteKey(virtualKey: 0x0D);
                      } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                        state.sendRemoteKey(virtualKey: 0x1B);
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: frame != null
                              ? accent.withValues(alpha: 0.35)
                              : theme.dividerColor,
                          width: 1.3,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: isDark ? 0.12 : 0.08),
                            blurRadius: 24,
                            spreadRadius: -6,
                          ),
                        ],
                      ),
                      child: frame == null
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedBuilder(
                                    animation: _pulseCtrl,
                                    builder: (_, __) => Container(
                                      width: 68,
                                      height: 68,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: accent.withValues(alpha: 0.12 + 0.08 * _pulseCtrl.value),
                                        border: Border.all(
                                          color: accent.withValues(alpha: 0.45),
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.cast_connected_rounded,
                                        size: 30,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  const Text(
                                    'Waiting for live screen stream...',
                                    style: TextStyle(color: Colors.white70, fontSize: 14),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Encrypted direct LAN connection',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.45),
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : LayoutBuilder(
                              builder: (ctx, constraints) {
                                final boxSize =
                                    Size(constraints.maxWidth, constraints.maxHeight);
                                return Listener(
                                  onPointerDown: (e) => _sendPointer(
                                    state,
                                    e.localPosition,
                                    boxSize,
                                    e.buttons == kSecondaryMouseButton ? 'rightClick' : 'down',
                                  ),
                                  onPointerUp: (e) => _sendPointer(
                                    state,
                                    e.localPosition,
                                    boxSize,
                                    'up',
                                  ),
                                  onPointerMove: (e) => _sendPointer(
                                    state,
                                    e.localPosition,
                                    boxSize,
                                    'move',
                                  ),
                                  onPointerSignal: (e) {
                                    if (e is PointerScrollEvent) {
                                      _sendPointer(
                                        state,
                                        e.localPosition,
                                        boxSize,
                                        e.scrollDelta.dy < 0 ? 'scrollUp' : 'scrollDown',
                                      );
                                    }
                                  },
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(19),
                                    child: Image.memory(
                                      frame,
                                      gaplessPlayback: true,
                                      fit: BoxFit.contain,
                                      width: double.infinity,
                                      height: double.infinity,
                                    ),
                                  ),
                                );
                              },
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
