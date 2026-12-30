import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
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

class _ScreenMirrorDialogState extends State<_ScreenMirrorDialog> {
  final FocusNode _focusNode = FocusNode();
  bool _remoteControlEnabled = true;
  bool _maximized = true;
  bool _audioBusy = false;
  Size _decodedImageSize = Size.zero;
  Uint8List? _lastFrameRef;

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final peer = state.activeScreenViewerPeer;
    final frame = state.liveScreenFrame;
    if (frame != null) _updateFrameAspect(frame);
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final audioActive = state.activeCallPeer != null &&
        peer != null &&
        state.activeCallPeer!.id == peer.id;

    return Dialog(
      insetPadding: _maximized ? EdgeInsets.zero : const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_maximized ? 0 : 22),
      ),
      child: ConstrainedBox(
        constraints: _maximized
            ? const BoxConstraints.expand()
            : const BoxConstraints(maxWidth: 1120, maxHeight: 740),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.screen_share_rounded, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          peer != null
                              ? 'Screen Mirror • ${peer.name}'
                              : 'Screen Mirror Disconnected',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          peer?.platform.toLowerCase() == 'android'
                              ? 'Viewing via encrypted LAN • Android blocks touch injection without Accessibility Service'
                              : (_remoteControlEnabled
                                  ? 'Remote mouse & keyboard control active'
                                  : 'View-only mode'),
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  FilterChip(
                    selected: audioActive,
                    avatar: Icon(
                      audioActive ? Icons.mic_rounded : Icons.mic_off_rounded,
                      size: 16,
                    ),
                    label: Text(_audioBusy ? '...' : 'LAN Audio'),
                    selectedColor: soft,
                    onSelected: peer == null || _audioBusy
                        ? null
                        : (v) async {
                            setState(() => _audioBusy = true);
                            try {
                              if (v) {
                                await state.startVoiceCall(peer);
                              } else {
                                await state.endVoiceCall();
                              }
                            } finally {
                              if (mounted) setState(() => _audioBusy = false);
                            }
                          },
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    selected: _remoteControlEnabled,
                    label: const Text('Remote Control'),
                    selectedColor: soft,
                    onSelected: (v) => setState(() => _remoteControlEnabled = v),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _maximized ? 'Restore Window' : 'Maximize',
                    onPressed: () => setState(() => _maximized = !_maximized),
                    icon: Icon(
                      _maximized
                          ? Icons.close_fullscreen_rounded
                          : Icons.open_in_full_rounded,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: LocoColors.error,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () async {
                      if (audioActive) await state.endVoiceCall();
                      await state.stopScreenMirror();
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.stop_screen_share_rounded, size: 18),
                    label: const Text('Stop'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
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
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Theme.of(context).dividerColor),
                    ),
                    child: frame == null
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(height: 12),
                                Text(
                                  'Waiting for remote screen stream...',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ],
                            ),
                          )
                        : LayoutBuilder(
                            builder: (ctx, constraints) {
                              final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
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
                                  borderRadius: BorderRadius.circular(15),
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
    );
  }
}
