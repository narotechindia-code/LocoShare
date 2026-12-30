import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_player/video_player.dart';
import '../models/models.dart';
import '../theme/loco_theme.dart';
import 'common_widgets.dart';

enum MediaKind { video, photo, audio, document }

MediaKind classifyFileKind(String fileName) {
  final ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
  if (['mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'].contains(ext)) {
    return MediaKind.video;
  }
  if (['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'].contains(ext)) {
    return MediaKind.photo;
  }
  if (['mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac'].contains(ext)) {
    return MediaKind.audio;
  }
  return MediaKind.document;
}

Future<void> showInAppFileViewer(
  BuildContext context, {
  required String filePath,
  required String fileName,
  int? fileSize,
}) async {
  // Documents (PDF, DOC, XLS, PPT, TXT, ZIP, APK, etc.) open natively in the
  // device's viewer app instead of showing a dead placeholder preview dialog.
  if (classifyFileKind(fileName) == MediaKind.document) {
    final file = File(filePath);
    if (!file.existsSync()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(
              content: Text('File not found on this device.'),
              backgroundColor: LocoColors.error,
              duration: Duration(seconds: 4),
              showCloseIcon: true,
            ),
          );
      }
      return;
    }
    final res = await OpenFilex.open(filePath);
    if (res.type != ResultType.done && context.mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(res.message.isNotEmpty
                ? 'Could not open $fileName: ${res.message}'
                : 'No app installed to open $fileName.'),
            backgroundColor: LocoColors.error,
            duration: const Duration(seconds: 4),
            showCloseIcon: true,
          ),
        );
    }
    return;
  }

  return showLocoBlurDialog(
    context: context,
    builder: (ctx) => _InAppFileViewerDialog(
      filePath: filePath,
      fileName: fileName,
      fileSize: fileSize,
    ),
  );
}

class _InAppFileViewerDialog extends StatefulWidget {
  final String filePath;
  final String fileName;
  final int? fileSize;

  const _InAppFileViewerDialog({
    required this.filePath,
    required this.fileName,
    this.fileSize,
  });

  @override
  State<_InAppFileViewerDialog> createState() => _InAppFileViewerDialogState();
}

class _InAppFileViewerDialogState extends State<_InAppFileViewerDialog> {
  late final MediaKind _kind;
  VideoPlayerController? _videoCtrl;
  AudioPlayer? _audioPlayer;
  bool _audioPlaying = false;
  Duration _audioDuration = Duration.zero;
  Duration _audioPosition = Duration.zero;
  String? _mediaError;

  @override
  void initState() {
    super.initState();
    _kind = classifyFileKind(widget.fileName);
    _initMedia();
  }

  Future<void> _initMedia() async {
    final file = File(widget.filePath);
    if (!file.existsSync()) {
      setState(() => _mediaError = 'File not found on this device.');
      return;
    }

    if (_kind == MediaKind.video) {
      try {
        final ctrl = VideoPlayerController.file(file);
        await ctrl.initialize();
        if (!mounted) {
          await ctrl.dispose();
          return;
        }
        setState(() => _videoCtrl = ctrl);
        await ctrl.play();
      } catch (e) {
        if (mounted) setState(() => _mediaError = 'Unable to play video: $e');
      }
    } else if (_kind == MediaKind.audio) {
      try {
        final player = AudioPlayer();
        _audioPlayer = player;
        player.onDurationChanged.listen((d) {
          if (mounted) setState(() => _audioDuration = d);
        });
        player.onPositionChanged.listen((p) {
          if (mounted) setState(() => _audioPosition = p);
        });
        player.onPlayerStateChanged.listen((s) {
          if (mounted) setState(() => _audioPlaying = s == PlayerState.playing);
        });
        await player.play(DeviceFileSource(widget.filePath));
      } catch (e) {
        if (mounted) setState(() => _mediaError = 'Unable to play audio: $e');
      }
    }
  }

  @override
  void dispose() {
    _videoCtrl?.dispose();
    _audioPlayer?.dispose();
    super.dispose();
  }

  String _fmtDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                children: [
                  FileCategoryBadge(fileName: widget.fileName, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (widget.fileSize != null)
                          Text(
                            formatBytes(widget.fileSize!),
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Body by MediaKind
              if (_mediaError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Column(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 42, color: LocoColors.error),
                      const SizedBox(height: 10),
                      Text(_mediaError!, textAlign: TextAlign.center),
                    ],
                  ),
                )
              else if (_kind == MediaKind.photo)
                Flexible(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 4.0,
                      child: Image.file(
                        File(widget.filePath),
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Unable to render image.'),
                        ),
                      ),
                    ),
                  ),
                )
              else if (_kind == MediaKind.video)
                _videoCtrl == null
                    ? const Padding(
                        padding: EdgeInsets.all(40),
                        child: CircularProgressIndicator(),
                      )
                    : Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: AspectRatio(
                                  aspectRatio: _videoCtrl!.value.aspectRatio,
                                  child: VideoPlayer(_videoCtrl!),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            VideoProgressIndicator(
                              _videoCtrl!,
                              allowScrubbing: true,
                              colors: VideoProgressColors(
                                playedColor: accent,
                                bufferedColor: soft,
                                backgroundColor: Theme.of(context).dividerColor,
                              ),
                            ),
                            const SizedBox(height: 6),
                            ValueListenableBuilder<VideoPlayerValue>(
                              valueListenable: _videoCtrl!,
                              builder: (_, val, __) => Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(_fmtDuration(val.position), style: const TextStyle(fontSize: 12)),
                                  IconButton.filled(
                                    style: IconButton.styleFrom(
                                      backgroundColor: accent,
                                      foregroundColor: LocoColors.mainText,
                                    ),
                                    onPressed: () {
                                      val.isPlaying ? _videoCtrl!.pause() : _videoCtrl!.play();
                                    },
                                    icon: Icon(
                                      val.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                    ),
                                  ),
                                  Text(_fmtDuration(val.duration), style: const TextStyle(fontSize: 12)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
              else if (_kind == MediaKind.audio)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    children: [
                      Container(
                        width: 78,
                        height: 78,
                        decoration: BoxDecoration(
                          color: soft,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Icon(Icons.music_note_rounded, size: 40, color: accent),
                      ),
                      const SizedBox(height: 16),
                      Slider(
                        value: _audioPosition.inMilliseconds
                            .clamp(0, _audioDuration.inMilliseconds > 0 ? _audioDuration.inMilliseconds : 1)
                            .toDouble(),
                        max: (_audioDuration.inMilliseconds > 0 ? _audioDuration.inMilliseconds : 1)
                            .toDouble(),
                        activeColor: accent,
                        onChanged: (v) async {
                          await _audioPlayer?.seek(Duration(milliseconds: v.round()));
                        },
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(_fmtDuration(_audioPosition), style: const TextStyle(fontSize: 12)),
                          IconButton.filled(
                            style: IconButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: LocoColors.mainText,
                            ),
                            onPressed: () async {
                              if (_audioPlaying) {
                                await _audioPlayer?.pause();
                              } else {
                                await _audioPlayer?.resume();
                              }
                            },
                            icon: Icon(_audioPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                          ),
                          Text(_fmtDuration(_audioDuration), style: const TextStyle(fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                )
              else
                // Fallback button to open document in system viewer
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                  child: Column(
                    children: [
                      FileCategoryBadge(fileName: widget.fileName, size: 72),
                      const SizedBox(height: 16),
                      Text(
                        widget.fileName,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () async {
                          await OpenFilex.open(widget.filePath);
                        },
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text('Open in Default App'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
