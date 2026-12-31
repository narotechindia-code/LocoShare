import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';
import 'common_widgets.dart';

enum _CursorStyle { arrow, ring, crosshair, dot }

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
  final FocusNode _kbFocusNode = FocusNode();
  final TextEditingController _kbCtrl = TextEditingController();
  late final AnimationController _pulseCtrl;

  final bool _remoteControlEnabled = true;
  bool _trackpadMode = true;
  bool _splitPadMode = true; // ergonomic stream + full trackpad on portrait mobile
  bool _landscape = false;
  bool _keyboardOpen = false;
  bool _showCursorPanel = false;
  final bool _maximized = true;
  bool _audioBusy = false;

  // Cursor customization
  _CursorStyle _cursorStyle = _CursorStyle.arrow;
  double _cursorScale = 1.15;
  double _trackpadSensitivity = 1.65;
  Color? _customCursorColor; // null = theme accent

  Size _decodedImageSize = Size.zero;
  Uint8List? _lastFrameRef;

  double _cursorX = 0.5;
  double _cursorY = 0.5;
  int _lastMoveMs = 0;
  int _lastScrollMs = 0;
  bool _tapRipple = false;
  Timer? _rippleTimer;
  String _prevKbText = '';

  static const _cursorSwatches = <Color?>[
    null, // Theme Accent
    Colors.white,
    Color(0xFF22D3EE), // Cyan
    Color(0xFF34D399), // Mint
    Color(0xFFFB7185), // Coral
    Color(0xFFFBBF24), // Amber
  ];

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
    _rippleTimer?.cancel();
    _pulseCtrl.dispose();
    _focusNode.dispose();
    _kbFocusNode.dispose();
    _kbCtrl.dispose();
    if (_landscape) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  Future<void> _toggleLandscape() async {
    final next = !_landscape;
    setState(() => _landscape = next);
    try {
      if (next) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      }
    } catch (_) {}
  }

  void _toggleKeyboard() {
    final next = !_keyboardOpen;
    setState(() {
      _keyboardOpen = next;
      if (next) _showCursorPanel = false;
    });
    if (next) {
      _kbCtrl.clear();
      _prevKbText = '';
      Future.delayed(const Duration(milliseconds: 80), () {
        if (mounted) _kbFocusNode.requestFocus();
      });
    } else {
      _kbFocusNode.unfocus();
    }
  }

  void _handleKbChanged(AppState state, String value) {
    if (value.length < _prevKbText.length) {
      final diff = _prevKbText.length - value.length;
      for (var i = 0; i < diff; i++) {
        state.sendRemoteKey(virtualKey: 0x08);
      }
    } else if (value.length > _prevKbText.length) {
      final added = value.substring(_prevKbText.length);
      for (final rune in added.runes) {
        final ch = String.fromCharCode(rune);
        if (ch == '\n') {
          state.sendRemoteKey(virtualKey: 0x0D);
        } else {
          state.sendRemoteKey(character: ch);
        }
      }
    }
    _prevKbText = value;
  }

  void _triggerRipple() {
    _rippleTimer?.cancel();
    setState(() => _tapRipple = true);
    _rippleTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted) setState(() => _tapRipple = false);
    });
  }

  void _updateFrameAspect(Uint8List frame) {
    if (identical(frame, _lastFrameRef)) return;
    _lastFrameRef = frame;
    ui.decodeImageFromList(frame, (img) {
      if (mounted) {
        final sz = Size(img.width.toDouble(), img.height.toDouble());
        if (sz != _decodedImageSize) {
          setState(() => _decodedImageSize = sz);
        }
      }
      img.dispose();
    });
  }

  Rect _fittedImageRect(Size boxSize) {
    if (_decodedImageSize.width > 0 && _decodedImageSize.height > 0) {
      final fitted = applyBoxFit(BoxFit.contain, _decodedImageSize, boxSize);
      final dest = fitted.destination;
      return Rect.fromLTWH(
        (boxSize.width - dest.width) / 2,
        (boxSize.height - dest.height) / 2,
        dest.width,
        dest.height,
      );
    }
    return Offset.zero & boxSize;
  }

  void _sendMoveThrottled(AppState state, double nx, double ny) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastMoveMs < 20) return; // ~50 Hz smooth gliding
    _lastMoveMs = now;
    state.sendRemoteMouse(nx, ny, 'move');
  }

  void _sendRelativeMove(AppState state, Offset delta, Size refSize) {
    final dx = (delta.dx * _trackpadSensitivity) / refSize.width.clamp(120.0, 9999.0);
    final dy = (delta.dy * _trackpadSensitivity) / refSize.height.clamp(120.0, 9999.0);
    setState(() {
      _cursorX = (_cursorX + dx).clamp(0.0, 1.0);
      _cursorY = (_cursorY + dy).clamp(0.0, 1.0);
    });
    _sendMoveThrottled(state, _cursorX, _cursorY);
  }

  void _clickAtCursor(AppState state, {bool rightClick = false}) {
    if (!_remoteControlEnabled) return;
    _triggerRipple();
    if (rightClick) {
      state.sendRemoteMouse(_cursorX, _cursorY, 'rightClick');
    } else {
      state.sendRemoteMouse(_cursorX, _cursorY, 'down');
      Future.delayed(const Duration(milliseconds: 35), () {
        state.sendRemoteMouse(_cursorX, _cursorY, 'up');
      });
    }
  }

  void _sendAbsolutePointer(
    AppState state,
    Offset localPos,
    Size boxSize,
    String action,
  ) {
    if (!_remoteControlEnabled || boxSize.width <= 0 || boxSize.height <= 0) return;
    final imgRect = _fittedImageRect(boxSize);
    if (!imgRect.contains(localPos) && action != 'up' && action != 'move') return;
    final nx = ((localPos.dx - imgRect.left) / imgRect.width).clamp(0.0, 1.0);
    final ny = ((localPos.dy - imgRect.top) / imgRect.height).clamp(0.0, 1.0);
    setState(() {
      _cursorX = nx;
      _cursorY = ny;
    });
    if (action == 'down' || action == 'rightClick') _triggerRipple();
    state.sendRemoteMouse(nx, ny, action);
  }

  Future<void> _stopAndClose(BuildContext context, AppState state, bool audioActive) async {
    if (audioActive) await state.endVoiceCall();
    await state.stopScreenMirror();
    if (_landscape) {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (context.mounted) Navigator.of(context).pop();
  }

  Widget _buildViewport(AppState state, Uint8List? frame, Color accent, Color cursorColor) {
    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: !_keyboardOpen,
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
      child: frame == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: accent),
                  const SizedBox(height: 12),
                  const Text('Waiting for live stream...', style: TextStyle(color: Colors.white70)),
                ],
              ),
            )
          : LayoutBuilder(
              builder: (ctx, constraints) {
                final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
                final imgRect = _fittedImageRect(boxSize);
                final cursorPos = Offset(
                  imgRect.left + _cursorX * imgRect.width,
                  imgRect.top + _cursorY * imgRect.height,
                );
                final painterExtent = 44.0 * _cursorScale;
                final anchor = painterExtent * 0.36;

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(
                      frame,
                      gaplessPlayback: true,
                      fit: BoxFit.contain,
                      width: double.infinity,
                      height: double.infinity,
                    ),
                    if (_remoteControlEnabled && _trackpadMode)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _clickAtCursor(state),
                        onLongPress: () => _clickAtCursor(state, rightClick: true),
                        onPanUpdate: (d) => _sendRelativeMove(state, d.delta, imgRect.size),
                        child: const SizedBox.expand(),
                      )
                    else
                      Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (e) => _sendAbsolutePointer(
                          state,
                          e.localPosition,
                          boxSize,
                          e.buttons == kSecondaryMouseButton ? 'rightClick' : 'down',
                        ),
                        onPointerUp: (e) => _sendAbsolutePointer(state, e.localPosition, boxSize, 'up'),
                        onPointerMove: (e) => _sendAbsolutePointer(state, e.localPosition, boxSize, 'move'),
                        onPointerSignal: (e) {
                          if (e is PointerScrollEvent) {
                            _sendAbsolutePointer(
                              state,
                              e.localPosition,
                              boxSize,
                              e.scrollDelta.dy < 0 ? 'scrollUp' : 'scrollDown',
                            );
                          }
                        },
                        child: const SizedBox.expand(),
                      ),
                    if (_remoteControlEnabled)
                      Positioned(
                        left: cursorPos.dx - anchor,
                        top: cursorPos.dy - anchor,
                        child: IgnorePointer(
                          child: SizedBox(
                            width: painterExtent,
                            height: painterExtent,
                            child: CustomPaint(
                              painter: _VirtualCursorPainter(
                                style: _cursorStyle,
                                color: cursorColor,
                                accent: accent,
                                scale: _cursorScale,
                                ripple: _tapRipple,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }

  Widget _buildCursorPanel(Color accent) {
    final activeColor = _customCursorColor ?? accent;
    final styles = [
      (id: _CursorStyle.arrow, label: 'Arrow', icon: Icons.near_me_rounded),
      (id: _CursorStyle.ring, label: 'Ring', icon: Icons.radio_button_checked_rounded),
      (id: _CursorStyle.crosshair, label: 'Cross', icon: Icons.add_circle_outline_rounded),
      (id: _CursorStyle.dot, label: 'Dot', icon: Icons.circle),
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF141923),
        borderRadius: BorderRadius.circular(18),
        boxShadow: LocoTheme.softShadow(true, elevated: true),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Cursor Style', style: TextStyle(color: Colors.white, fontSize: 13)),
              const Spacer(),
              // Live cursor preview chip
              Container(
                width: 44,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: SizedBox(
                    width: 28 * _cursorScale.clamp(0.7, 1.4),
                    height: 28 * _cursorScale.clamp(0.7, 1.4),
                    child: CustomPaint(
                      painter: _VirtualCursorPainter(
                        style: _cursorStyle,
                        color: activeColor,
                        accent: accent,
                        scale: (_cursorScale * 0.65).clamp(0.55, 1.25),
                        ripple: false,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final s in styles)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      onTap: () => setState(() => _cursorStyle = s.id),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        height: 34,
                        decoration: BoxDecoration(
                          color: _cursorStyle == s.id
                              ? accent.withValues(alpha: 0.24)
                              : Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(s.icon, size: 14, color: _cursorStyle == s.id ? accent : Colors.white70),
                            const SizedBox(width: 4),
                            Text(
                              s.label,
                              style: TextStyle(
                                fontSize: 11,
                                color: _cursorStyle == s.id ? accent : Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const SizedBox(width: 58, child: Text('Size', style: TextStyle(color: Colors.white70, fontSize: 12))),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(trackHeight: 3),
                  child: Slider(
                    value: _cursorScale,
                    min: 0.6,
                    max: 2.4,
                    activeColor: accent,
                    onChanged: (v) => setState(() => _cursorScale = v),
                  ),
                ),
              ),
              SizedBox(
                width: 38,
                child: Text('${_cursorScale.toStringAsFixed(1)}x', style: const TextStyle(color: Colors.white, fontSize: 11.5)),
              ),
            ],
          ),
          Row(
            children: [
              const SizedBox(width: 58, child: Text('Speed', style: TextStyle(color: Colors.white70, fontSize: 12))),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(trackHeight: 3),
                  child: Slider(
                    value: _trackpadSensitivity,
                    min: 0.7,
                    max: 2.6,
                    activeColor: accent,
                    onChanged: (v) => setState(() => _trackpadSensitivity = v),
                  ),
                ),
              ),
              SizedBox(
                width: 38,
                child: Text('${_trackpadSensitivity.toStringAsFixed(1)}x', style: const TextStyle(color: Colors.white, fontSize: 11.5)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const SizedBox(width: 58, child: Text('Color', style: TextStyle(color: Colors.white70, fontSize: 12))),
              for (final sw in _cursorSwatches)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: GestureDetector(
                    onTap: () => setState(() => _customCursorColor = sw),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: sw ?? accent,
                        border: _customCursorColor == sw
                            ? Border.all(color: Colors.white, width: 2.4)
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Ergonomic full-width dedicated Trackpad + Scroll Strip filling dead portrait space
  Widget _buildSplitTrackpadDeck(AppState state, Color accent) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  // Main multi-touch trackpad surface
                  Expanded(
                    child: LayoutBuilder(
                      builder: (ctx, c) {
                        final padSize = Size(c.maxWidth, c.maxHeight);
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _clickAtCursor(state),
                          onDoubleTap: () {
                            _clickAtCursor(state);
                            Future.delayed(const Duration(milliseconds: 90), () {
                              if (mounted) _clickAtCursor(state);
                            });
                          },
                          onLongPress: () => _clickAtCursor(state, rightClick: true),
                          onPanUpdate: (d) => _sendRelativeMove(state, d.delta, padSize),
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF111620),
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: LocoTheme.softShadow(true, elevated: true),
                            ),
                            child: Stack(
                              children: [
                                CustomPaint(
                                  painter: _TrackpadDotsPainter(accent: accent),
                                  size: Size.infinite,
                                ),
                                Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.mouse_rounded,
                                        size: 28,
                                        color: Colors.white.withValues(alpha: 0.16),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Slide to move  •  Tap to click  •  Hold right-click',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.white.withValues(alpha: 0.30),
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
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Dedicated vertical scroll strip
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (d) {
                      final now = DateTime.now().millisecondsSinceEpoch;
                      if (now - _lastScrollMs < 55) return;
                      _lastScrollMs = now;
                      if (d.delta.dy.abs() > 1.2) {
                        state.sendRemoteMouse(
                          _cursorX,
                          _cursorY,
                          d.delta.dy < 0 ? 'scrollUp' : 'scrollDown',
                        );
                      }
                    },
                    child: Container(
                      width: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFF141925),
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: LocoTheme.softShadow(true),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          Icon(Icons.keyboard_arrow_up_rounded, color: accent.withValues(alpha: 0.8), size: 22),
                          RotatedBox(
                            quarterTurns: 3,
                            child: Text(
                              'SCROLL',
                              style: TextStyle(
                                fontSize: 9.5,
                                letterSpacing: 1.8,
                                color: Colors.white.withValues(alpha: 0.35),
                              ),
                            ),
                          ),
                          Icon(Icons.keyboard_arrow_down_rounded, color: accent.withValues(alpha: 0.8), size: 22),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // Tactile Left / Right Click mouse buttons
            Row(
              children: [
                Expanded(
                  child: Material(
                    color: const Color(0xFF171D2A),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () => _clickAtCursor(state),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        height: 52,
                        alignment: Alignment.center,
                        child: const Text('Left Click', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Material(
                    color: const Color(0xFF171D2A),
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      onTap: () => _clickAtCursor(state, rightClick: true),
                      borderRadius: BorderRadius.circular(16),
                      child: const SizedBox(
                        height: 52,
                        child: Center(
                          child: Text('Right Click', style: TextStyle(color: Colors.white, fontSize: 13.5)),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _dockButton({
    required IconData icon,
    required String label,
    required Color accent,
    bool active = false,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? accent : Colors.white),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, color: active ? accent : Colors.white)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final peer = state.activeScreenViewerPeer;
    final frame = state.liveScreenFrame;
    if (frame != null) _updateFrameAspect(frame);
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final cursorColor = _customCursorColor ?? accent;
    final isCompact = MediaQuery.of(context).size.width < 680;
    final useSplitDeck = isCompact && !_landscape && _splitPadMode && !_keyboardOpen;
    final audioActive = state.activeCallPeer != null &&
        peer != null &&
        state.activeCallPeer!.id == peer.id;

    final streamAspect = (_decodedImageSize.width > 0 && _decodedImageSize.height > 0)
        ? (_decodedImageSize.width / _decodedImageSize.height).clamp(0.45, 2.4)
        : (16 / 9);

    return Dialog(
      backgroundColor: const Color(0xFF07090D),
      insetPadding: (_maximized || isCompact || _landscape)
          ? EdgeInsets.zero
          : const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular((_maximized || isCompact || _landscape) ? 0 : 20),
      ),
      child: ConstrainedBox(
        constraints: (_maximized || isCompact || _landscape)
            ? const BoxConstraints.expand()
            : const BoxConstraints(maxWidth: 1160, maxHeight: 760),
        child: SafeArea(
          child: Column(
            children: [
              // Clean top toolbar
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: _landscape ? 10 : 12,
                  vertical: _landscape ? 5 : 8,
                ),
                color: const Color(0xFF0D1119),
                child: Row(
                  children: [
                    if (peer != null)
                      DeviceBrandLogo.forDevice(peer, width: 22, height: 18, color: Colors.white)
                    else
                      Icon(Icons.screen_share_rounded, color: accent, size: 18),
                    const SizedBox(width: 8),
                    AnimatedBuilder(
                      animation: _pulseCtrl,
                      builder: (_, __) => Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: frame != null ? LocoColors.success : accent,
                          boxShadow: [
                            BoxShadow(
                              color: (frame != null ? LocoColors.success : accent)
                                  .withValues(alpha: 0.3 + 0.4 * _pulseCtrl.value),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        peer != null ? peer.name : 'Disconnected',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                    if (isCompact && !_landscape)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: _splitPadMode ? 'Full Screen Stream' : 'Split Trackpad Mode',
                        onPressed: () => setState(() => _splitPadMode = !_splitPadMode),
                        icon: Icon(
                          _splitPadMode ? Icons.fullscreen_rounded : Icons.view_agenda_outlined,
                          color: _splitPadMode ? accent : Colors.white70,
                          size: 20,
                        ),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Cursor Settings',
                      onPressed: () => setState(() {
                        _showCursorPanel = !_showCursorPanel;
                        if (_showCursorPanel) _keyboardOpen = false;
                      }),
                      icon: Icon(
                        Icons.tune_rounded,
                        color: _showCursorPanel ? accent : Colors.white70,
                        size: 19,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: _landscape ? 'Portrait' : 'Rotate Landscape',
                      onPressed: _toggleLandscape,
                      icon: Icon(
                        _landscape ? Icons.screen_lock_portrait_rounded : Icons.screen_rotation_rounded,
                        color: _landscape ? accent : Colors.white70,
                        size: 19,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Keyboard',
                      onPressed: _toggleKeyboard,
                      icon: Icon(
                        Icons.keyboard_rounded,
                        color: _keyboardOpen ? accent : Colors.white70,
                        size: 19,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'LAN Audio',
                      onPressed: peer == null || _audioBusy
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
                      icon: Icon(
                        audioActive ? Icons.mic_rounded : Icons.mic_off_rounded,
                        color: audioActive ? accent : Colors.white70,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      height: 32,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: LocoColors.error,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                        ),
                        onPressed: () => _stopAndClose(context, state, audioActive),
                        child: const Text('Stop', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ),

              // Mirrored viewport (fitted top region in Split Deck, full Expanded otherwise!)
              if (useSplitDeck)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      color: Colors.black,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.of(context).size.height * 0.42,
                        ),
                        child: AspectRatio(
                          aspectRatio: streamAspect,
                          child: _buildViewport(state, frame, accent, cursorColor),
                        ),
                      ),
                    ),
                  ),
                )
              else
                Expanded(child: _buildViewport(state, frame, accent, cursorColor)),

              // Cursor customization panel when toggled
              if (_showCursorPanel) _buildCursorPanel(accent),

              // Split Trackpad Deck fills all remaining portrait space cleanly!
              if (useSplitDeck && !_showCursorPanel) _buildSplitTrackpadDeck(state, accent),

              // Soft keyboard strip
              if (_keyboardOpen)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  color: const Color(0xFF141923),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _kbCtrl,
                          focusNode: _kbFocusNode,
                          autofocus: true,
                          style: const TextStyle(color: Colors.white, fontSize: 13.5),
                          onChanged: (v) => _handleKbChanged(state, v),
                          onSubmitted: (_) {
                            state.sendRemoteKey(virtualKey: 0x0D);
                            _kbCtrl.clear();
                            _prevKbText = '';
                            _kbFocusNode.requestFocus();
                          },
                          decoration: InputDecoration(
                            hintText: 'Type live to ${peer?.name ?? "PC"}...',
                            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.45)),
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.07),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Enter',
                        onPressed: () => state.sendRemoteKey(virtualKey: 0x0D),
                        icon: Icon(Icons.keyboard_return_rounded, color: accent, size: 20),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Backspace',
                        onPressed: () => state.sendRemoteKey(virtualKey: 0x08),
                        icon: const Icon(Icons.backspace_outlined, color: Colors.white70, size: 18),
                      ),
                    ],
                  ),
                ),

              // Compact bottom action dock
              Container(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: _landscape ? 5 : 8),
                color: const Color(0xFF0D1119),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _dockButton(
                        icon: _trackpadMode ? Icons.mouse_rounded : Icons.touch_app_rounded,
                        label: _trackpadMode ? 'Trackpad' : 'Direct',
                        accent: accent,
                        active: _trackpadMode,
                        onTap: () => setState(() => _trackpadMode = !_trackpadMode),
                      ),
                      const SizedBox(width: 7),
                      _dockButton(
                        icon: Icons.tune_rounded,
                        label: 'Cursor',
                        accent: accent,
                        active: _showCursorPanel,
                        onTap: () => setState(() {
                          _showCursorPanel = !_showCursorPanel;
                          if (_showCursorPanel) _keyboardOpen = false;
                        }),
                      ),
                      const SizedBox(width: 7),
                      _dockButton(
                        icon: Icons.keyboard_rounded,
                        label: 'Keyboard',
                        accent: accent,
                        active: _keyboardOpen,
                        onTap: _toggleKeyboard,
                      ),
                      const SizedBox(width: 7),
                      _dockButton(
                        icon: Icons.screen_rotation_rounded,
                        label: _landscape ? 'Portrait' : 'Landscape',
                        accent: accent,
                        active: _landscape,
                        onTap: _toggleLandscape,
                      ),
                      if (!useSplitDeck) ...[
                        const SizedBox(width: 7),
                        _dockButton(
                          icon: Icons.ads_click_rounded,
                          label: 'Left Click',
                          accent: accent,
                          onTap: () => _clickAtCursor(state),
                        ),
                        const SizedBox(width: 7),
                        _dockButton(
                          icon: Icons.touch_app_outlined,
                          label: 'Right Click',
                          accent: accent,
                          onTap: () => _clickAtCursor(state, rightClick: true),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrackpadDotsPainter extends CustomPainter {
  final Color accent;
  const _TrackpadDotsPainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.045);
    const step = 28.0;
    for (double x = 18; x < size.width - 10; x += step) {
      for (double y = 18; y < size.height - 10; y += step) {
        canvas.drawCircle(Offset(x, y), 1.3, paint);
      }
    }
    // Corner accent ticks
    final tick = Paint()
      ..color = accent.withValues(alpha: 0.35)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const len = 14.0;
    canvas.drawLine(const Offset(14, 14), const Offset(14 + len, 14), tick);
    canvas.drawLine(const Offset(14, 14), const Offset(14, 14 + len), tick);
    canvas.drawLine(Offset(size.width - 14, size.height - 14), Offset(size.width - 14 - len, size.height - 14), tick);
    canvas.drawLine(Offset(size.width - 14, size.height - 14), Offset(size.width - 14, size.height - 14 - len), tick);
  }

  @override
  bool shouldRepaint(covariant _TrackpadDotsPainter old) => old.accent != accent;
}

class _VirtualCursorPainter extends CustomPainter {
  final _CursorStyle style;
  final Color color;
  final Color accent;
  final double scale;
  final bool ripple;

  const _VirtualCursorPainter({
    required this.style,
    required this.color,
    required this.accent,
    required this.scale,
    required this.ripple,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final tip = Offset(size.width * 0.36, size.height * 0.36);

    if (ripple) {
      canvas.drawCircle(
        tip,
        14 * scale,
        Paint()..color = accent.withValues(alpha: 0.30),
      );
      canvas.drawCircle(
        tip,
        14 * scale,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }

    switch (style) {
      case _CursorStyle.arrow:
        final arrow = Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(tip.dx, tip.dy + 19 * scale)
          ..lineTo(tip.dx + 4.8 * scale, tip.dy + 14.5 * scale)
          ..lineTo(tip.dx + 8.6 * scale, tip.dy + 21 * scale)
          ..lineTo(tip.dx + 11.4 * scale, tip.dy + 19.6 * scale)
          ..lineTo(tip.dx + 7.6 * scale, tip.dy + 13.2 * scale)
          ..lineTo(tip.dx + 13.5 * scale, tip.dy + 13.2 * scale)
          ..close();
        canvas.drawPath(
          arrow.shift(const Offset(1, 1.8)),
          Paint()..color = Colors.black.withValues(alpha: 0.48),
        );
        canvas.drawPath(
          arrow,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(arrow, Paint()..color = color == Colors.white ? const Color(0xFF111318) : color);
        break;
      case _CursorStyle.ring:
        canvas.drawCircle(
          tip,
          9 * scale,
          Paint()
            ..color = Colors.black.withValues(alpha: 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.2,
        );
        canvas.drawCircle(
          tip,
          9 * scale,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
        canvas.drawCircle(tip, 2.4 * scale, Paint()..color = color);
        break;
      case _CursorStyle.crosshair:
        final r = 10 * scale;
        final shadow = Paint()
          ..color = Colors.black.withValues(alpha: 0.55)
          ..strokeWidth = 3.6
          ..strokeCap = StrokeCap.round;
        final fg = Paint()
          ..color = color
          ..strokeWidth = 1.9
          ..strokeCap = StrokeCap.round;
        for (final p in [shadow, fg]) {
          canvas.drawLine(Offset(tip.dx - r, tip.dy), Offset(tip.dx + r, tip.dy), p);
          canvas.drawLine(Offset(tip.dx, tip.dy - r), Offset(tip.dx, tip.dy + r), p);
        }
        canvas.drawCircle(tip, 2.2 * scale, Paint()..color = color);
        break;
      case _CursorStyle.dot:
        canvas.drawCircle(tip, 7 * scale, Paint()..color = Colors.black.withValues(alpha: 0.45));
        canvas.drawCircle(tip, 5.5 * scale, Paint()..color = color);
        canvas.drawCircle(
          tip,
          5.5 * scale,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _VirtualCursorPainter old) =>
      old.style != style ||
      old.color != color ||
      old.accent != accent ||
      old.scale != scale ||
      old.ripple != ripple;
}
