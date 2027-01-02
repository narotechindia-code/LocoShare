import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/models.dart';
import '../services/win32_native_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/in_app_file_viewer.dart';

class TransferStatusScreen extends StatefulWidget {
  final String transferId;
  final TransferRecord? fallbackRecord;

  const TransferStatusScreen({
    super.key,
    required this.transferId,
    this.fallbackRecord,
  });

  /// Opens inside AppShell so the persistent header and sidebar stay visible!
  static void open(
    BuildContext context, {
    required String transferId,
    TransferRecord? fallbackRecord,
  }) {
    context.read<AppState>().openTransferStatus(
          transferId,
          fallbackRecord: fallbackRecord,
        );
  }

  @override
  State<TransferStatusScreen> createState() => _TransferStatusScreenState();
}

class _TransferStatusScreenState extends State<TransferStatusScreen> {
  String? _snippetPath;
  String? _textSnippet;

  static const _photoExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  void _ensureTextSnippet(TransferRecord record) {
    if (_snippetPath == record.filePath) return;
    if (classifyFileKind(record.fileName) != MediaKind.text) return;
    if (record.status != TransferStatus.completed) return;
    _snippetPath = record.filePath;
    _loadSnippet(record.filePath);
  }

  Future<void> _loadSnippet(String filePath) async {
    if (filePath.startsWith('content://')) return;
    try {
      final f = File(filePath);
      if (!f.existsSync()) return;
      final raf = await f.open();
      List<int> bytes;
      try {
        bytes = await raf.read(2048);
      } finally {
        await raf.close();
      }
      final raw = utf8.decode(bytes, allowMalformed: true);
      final lines = raw.split('\n').take(16).join('\n').trimRight();
      if (mounted && _snippetPath == filePath) {
        setState(() => _textSnippet = lines.isEmpty ? '(Empty file)' : lines);
      }
    } catch (_) {}
  }

  String _formatTimestamp(DateTime ts) {
    final now = DateTime.now();
    final h12 = ts.hour == 0 ? 12 : (ts.hour > 12 ? ts.hour - 12 : ts.hour);
    final m = ts.minute.toString().padLeft(2, '0');
    final ap = ts.hour >= 12 ? 'PM' : 'AM';
    final sameDay = ts.year == now.year && ts.month == now.month && ts.day == now.day;
    if (sameDay) return 'Today, $h12:$m $ap';
    return '${_months[ts.month - 1]} ${ts.day}, $h12:$m $ap';
  }

  String _kindLabel(String fileName) {
    final ext = p.extension(fileName).replaceFirst('.', '').toUpperCase();
    final kind = classifyFileKind(fileName);
    final base = switch (kind) {
      MediaKind.photo => 'Image',
      MediaKind.video => 'Video',
      MediaKind.audio => 'Audio',
      MediaKind.pdf => 'PDF Document',
      MediaKind.text => 'Text / Code',
      MediaKind.other => 'File',
    };
    return ext.isEmpty ? base : (kind == MediaKind.pdf ? base : '$ext $base');
  }

  Widget _buildPreviewStage(
    BuildContext context,
    TransferRecord record,
    Color cardColor,
    Color onSurf,
    Color accent,
    bool isDark,
    bool isDone,
    bool isWide,
  ) {
    final ext = p.extension(record.fileName).replaceFirst('.', '').toLowerCase();
    final isDirectPhoto = _photoExts.contains(ext);
    final kind = classifyFileKind(record.fileName);
    final fileExists = record.filePath.isNotEmpty &&
        !record.filePath.startsWith('content://') &&
        File(record.filePath).existsSync();
    final canOpen = isDone && fileExists;

    Widget content;
    if (isDone && fileExists && isDirectPhoto) {
      content = Image.file(
        File(record.filePath),
        fit: BoxFit.contain,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => Center(
          child: FileCategoryBadge(fileName: record.fileName, size: 104),
        ),
      );
    } else if (isDone && fileExists && (kind == MediaKind.video || kind == MediaKind.pdf)) {
      content = Stack(
        fit: StackFit.expand,
        children: [
          NativeFileThumbnail(
            filePath: record.filePath,
            fileName: record.fileName,
            fit: BoxFit.contain,
            badgeSize: 104,
            showVideoBadge: false,
          ),
          if (kind == MediaKind.video)
            Center(
              child: Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.56),
                  shape: BoxShape.circle,
                  boxShadow: LocoTheme.softShadow(true, elevated: true),
                ),
                child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 38),
              ),
            ),
        ],
      );
    } else if (isDone && kind == MediaKind.text && _textSnippet != null) {
      content = Container(
        alignment: Alignment.topLeft,
        padding: const EdgeInsets.all(22),
        color: isDark ? Colors.black.withValues(alpha: 0.25) : onSurf.withValues(alpha: 0.03),
        child: SingleChildScrollView(
          child: Text(
            _textSnippet!,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              height: 1.55,
              color: onSurf.withValues(alpha: 0.86),
            ),
          ),
        ),
      );
    } else {
      content = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FileCategoryBadge(fileName: record.fileName, size: isWide ? 116 : 92),
            const SizedBox(height: 14),
            Text(
              _kindLabel(record.fileName),
              style: TextStyle(fontSize: 13, color: onSurf.withValues(alpha: 0.55)),
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: LocoTheme.elevatedBox(
        color: cardColor,
        isDark: isDark,
        radius: 24,
        elevated: true,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: canOpen
              ? () => showInAppFileViewer(
                    context,
                    filePath: record.filePath,
                    fileName: record.fileName,
                    fileSize: record.fileSize,
                  )
              : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: EdgeInsets.all(isDirectPhoto || kind == MediaKind.video ? 14 : 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(isDirectPhoto || kind == MediaKind.video ? 16 : 0),
                  child: content,
                ),
              ),
              if (canOpen)
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.fullscreen_rounded, size: 16, color: Colors.white),
                        SizedBox(width: 5),
                        Text(
                          'Full Preview',
                          style: TextStyle(fontSize: 12, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              if (ext.isNotEmpty)
                Positioned(
                  left: 16,
                  top: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      ext.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 0.8,
                        color: Colors.white,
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

  Widget _metaRow(
    BuildContext context,
    String label,
    String value,
    Color onSurf, {
    VoidCallback? onTap,
    IconData? trailingIcon,
  }) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: onSurf.withValues(alpha: 0.50)),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                color: onSurf.withValues(alpha: 0.90),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (trailingIcon != null) ...[
            const SizedBox(width: 6),
            Icon(trailingIcon, size: 15, color: onSurf.withValues(alpha: 0.48)),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: row);
  }

  Widget _buildDetailsPanel(
    BuildContext context,
    AppState state,
    TransferRecord record,
    Color accent,
    Color onAccent,
    Color cardColor,
    Color onSurf,
    bool isDark,
    bool isSending,
    bool isInProgress,
    bool isDone,
    bool isFailed,
    double speedBps,
    double progress,
    String pct,
  ) {
    final statusColor = isDone
        ? LocoColors.success
        : (isFailed ? LocoColors.error : accent);
    final statusText = isDone
        ? (isSending ? 'Sent' : 'Received')
        : (record.status == TransferStatus.cancelled
            ? 'Cancelled'
            : (record.status == TransferStatus.failed
                ? 'Failed'
                : (isSending ? 'Sending...' : 'Receiving...')));
    final statusIcon = isDone
        ? Icons.check_circle_rounded
        : (isFailed
            ? Icons.error_rounded
            : (isSending ? Icons.north_east_rounded : Icons.south_west_rounded));
    final folderPath = record.filePath.isNotEmpty && !record.filePath.startsWith('content://')
        ? p.dirname(record.filePath)
        : '';
    final fileExists = record.filePath.isNotEmpty &&
        !record.filePath.startsWith('content://') &&
        File(record.filePath).existsSync();

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: LocoTheme.elevatedBox(
        color: cardColor,
        isDark: isDark,
        radius: 24,
        elevated: true,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Status header badge
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: isDark ? 0.20 : 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(statusIcon, size: 15, color: statusColor),
                    const SizedBox(width: 6),
                    Text(statusText, style: TextStyle(fontSize: 12.5, color: statusColor)),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                _formatTimestamp(record.timestamp),
                style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.48)),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // File Name
          Text(
            record.fileName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontSize: 21,
                  letterSpacing: -0.3,
                ),
          ),
          const SizedBox(height: 4),
          Text(
            _kindLabel(record.fileName),
            style: TextStyle(fontSize: 13, color: onSurf.withValues(alpha: 0.54)),
          ),

          // Live transfer progress bar (only while actively transferring)
          if (isInProgress) ...[
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$pct%', style: Theme.of(context).textTheme.titleLarge),
                Text(
                  '${formatBytes(speedBps.round())}/s',
                  style: TextStyle(fontSize: 14, color: accent),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: progress > 0 ? progress : null,
                minHeight: 9,
                color: accent,
                backgroundColor: onSurf.withValues(alpha: 0.08),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${formatBytes(record.bytesTransferred)} of ${formatBytes(record.fileSize)}',
              style: TextStyle(fontSize: 12, color: onSurf.withValues(alpha: 0.52)),
            ),
          ],

          if (isFailed && record.errorMessage != null && record.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: LocoColors.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                record.errorMessage!,
                style: const TextStyle(color: LocoColors.error, fontSize: 12.5),
              ),
            ),
          ],

          const SizedBox(height: 18),
          Divider(height: 1, color: onSurf.withValues(alpha: 0.07)),

          // Clean metadata table
          _metaRow(
            context,
            isSending ? 'Sent to' : 'From',
            record.peerDeviceName,
            onSurf,
          ),
          Divider(height: 1, color: onSurf.withValues(alpha: 0.05)),
          _metaRow(
            context,
            'Size',
            formatBytes(record.fileSize),
            onSurf,
          ),
          if (folderPath.isNotEmpty) ...[
            Divider(height: 1, color: onSurf.withValues(alpha: 0.05)),
            _metaRow(
              context,
              'Location',
              p.basename(folderPath).isNotEmpty ? p.basename(folderPath) : folderPath,
              onSurf,
              trailingIcon: Icons.copy_rounded,
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: record.filePath));
                state.showResultToast('Copied file path', isSuccess: true);
              },
            ),
          ],
          if (record.sha256 != null && record.sha256!.length >= 12) ...[
            Divider(height: 1, color: onSurf.withValues(alpha: 0.05)),
            _metaRow(
              context,
              'Verified',
              'SHA-256 • ${record.sha256!.substring(0, 10)}…',
              onSurf,
            ),
          ],

          const SizedBox(height: 22),

          // Actions
          if (isInProgress)
            SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                onPressed: () {
                  if (isSending) {
                    state.cancelActiveSend();
                  } else {
                    state.cancelActiveReceive();
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: LocoColors.error,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.close_rounded, size: 18),
                label: const Text('Cancel Transfer'),
              ),
            )
          else if (isDone) ...[
            SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                onPressed: fileExists
                    ? () => showInAppFileViewer(
                          context,
                          filePath: record.filePath,
                          fileName: record.fileName,
                          fileSize: record.fileSize,
                        )
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: onAccent,
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Open File'),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: () => state.openFolder(record.filePath),
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('Go to Folder'),
                    ),
                  ),
                ),
                if (fileExists) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      onPressed: () async {
                        if (Platform.isWindows) {
                          final ok = Win32NativeService.copyFilesToClipboard([record.filePath]);
                          state.showResultToast(
                            ok ? 'Copied "${record.fileName}" — press Ctrl+V to paste.' : 'Copy failed.',
                            isSuccess: ok,
                            isError: !ok,
                          );
                        } else {
                          try {
                            await Share.shareXFiles([XFile(record.filePath)], text: record.fileName);
                          } catch (_) {}
                        }
                      },
                      child: Icon(
                        Platform.isWindows ? Icons.copy_rounded : Icons.share_rounded,
                        size: 18,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ] else ...[
            if (isSending && fileExists) ...[
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: () => state.openSend(preselected: [
                    PendingTransferFile(
                      id: record.id,
                      name: record.fileName,
                      path: record.filePath,
                      size: record.fileSize,
                      extension: record.fileType,
                    ),
                  ]),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: onAccent,
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry Transfer'),
                ),
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              height: 46,
              child: OutlinedButton(
                onPressed: state.goBackToTab,
                child: const Text('Back'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final onAccent = theme.colorScheme.onPrimary;
    final onSurf = theme.colorScheme.onSurface;
    final cardColor = theme.cardTheme.color ?? theme.colorScheme.surface;
    final isWide = MediaQuery.of(context).size.width >= 860;
    final record = state.findTransferById(widget.transferId) ?? widget.fallbackRecord;

    if (record == null) {
      return const Center(child: Text('Transfer record not found.'));
    }

    _ensureTextSnippet(record);

    final isSending = record.direction == TransferDirection.sent;
    final isInProgress = record.status == TransferStatus.inProgress;
    final isDone = record.status == TransferStatus.completed;
    final isFailed =
        record.status == TransferStatus.failed || record.status == TransferStatus.cancelled;
    final speedBps = state.speedForTransfer(record.id);
    final progress = record.fileSize > 0
        ? (record.bytesTransferred / record.fileSize).clamp(0.0, 1.0)
        : (isDone ? 1.0 : 0.0);
    final pct = (progress * 100).toStringAsFixed(0);

    final previewStage = _buildPreviewStage(
      context,
      record,
      cardColor,
      onSurf,
      accent,
      isDark,
      isDone,
      isWide,
    );
    final detailsPanel = _buildDetailsPanel(
      context,
      state,
      record,
      accent,
      onAccent,
      cardColor,
      onSurf,
      isDark,
      isSending,
      isInProgress,
      isDone,
      isFailed,
      speedBps,
      progress,
      pct,
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1220),
        child: Padding(
          padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, 16, isWide ? 28 : 16, 24),
          child: isWide
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 580),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 6, child: previewStage),
                        const SizedBox(width: 24),
                        Expanded(
                          flex: 5,
                          child: Align(
                            alignment: Alignment.center,
                            child: SingleChildScrollView(child: detailsPanel),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 280, child: previewStage),
                      const SizedBox(height: 16),
                      detailsPanel,
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
