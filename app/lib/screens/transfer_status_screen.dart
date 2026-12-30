import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/in_app_file_viewer.dart';

class TransferStatusScreen extends StatelessWidget {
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

  Future<void> _openFolder(BuildContext context, String filePath) async {
    await context.read<AppState>().openFolder(filePath);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final record = state.findTransferById(transferId) ?? fallbackRecord;

    if (record == null) {
      return const Center(child: Text('Transfer record not found.'));
    }

    final isSending = record.direction == TransferDirection.sent;
    final isInProgress = record.status == TransferStatus.inProgress;
    final isDone = record.status == TransferStatus.completed;
    final isFailed = record.status == TransferStatus.failed ||
        record.status == TransferStatus.cancelled;

    final speedBps = state.speedForTransfer(record.id);
    final progress = record.fileSize > 0
        ? (record.bytesTransferred / record.fileSize).clamp(0.0, 1.0)
        : (isDone ? 1.0 : 0.0);
    final pct = (progress * 100).toStringAsFixed(0);

    final statusColor = isDone
        ? LocoColors.success
        : (isFailed ? LocoColors.error : accent);
    final statusLabel = isDone
        ? 'Completed'
        : (record.status == TransferStatus.cancelled
            ? 'Cancelled'
            : (record.status == TransferStatus.failed
                ? 'Failed'
                : (isSending ? 'Sending...' : 'Receiving...')));
    final statusIcon = isDone
        ? Icons.check_rounded
        : (isFailed
            ? Icons.error_outline_rounded
            : (isSending ? Icons.upload_rounded : Icons.download_rounded));

    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : LocoColors.mainText;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 18),
          child: Column(
            children: [
              const Spacer(),
              // Status icon ring
              SizedBox(
                width: 112,
                height: 112,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (isInProgress)
                      SizedBox(
                        width: 112,
                        height: 112,
                        child: CircularProgressIndicator(
                          value: progress > 0 ? progress : null,
                          strokeWidth: 5,
                          color: accent,
                          backgroundColor: soft,
                        ),
                      ),
                    Container(
                      width: 88,
                      height: 88,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isDone
                            ? LocoColors.success.withValues(alpha: 0.14)
                            : (isFailed
                                ? LocoColors.error.withValues(alpha: 0.14)
                                : soft),
                      ),
                      child: Icon(statusIcon, size: 42, color: statusColor),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),

              // Status pill
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(fontSize: 13.5, color: statusColor),
                ),
              ),
              const SizedBox(height: 16),

              // File name
              Text(
                record.fileName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                '${isSending ? "To" : "From"} ${record.peerDeviceName} • ${formatBytes(record.fileSize)}',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 28),

              // Progress & live speed card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardTheme.color,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '$pct%',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          isInProgress
                              ? '${formatBytes(speedBps.round())}/s'
                              : (isDone ? 'Done' : statusLabel),
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                color: statusColor,
                              ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: isDone ? 1.0 : progress,
                        minHeight: 10,
                        color: statusColor,
                        backgroundColor: soft,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${formatBytes(isDone ? record.fileSize : record.bytesTransferred)} / ${formatBytes(record.fileSize)}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          isSending ? 'Sending' : 'Receiving',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                    if (isFailed &&
                        record.errorMessage != null &&
                        record.errorMessage!.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        record.errorMessage!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: LocoColors.error, fontSize: 12.5),
                      ),
                    ],
                  ],
                ),
              ),
              const Spacer(),

              // Bottom uniform full-width actions matching + Connect style
              if (isInProgress)
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      if (isSending) {
                        state.cancelActiveSend();
                      } else {
                        state.cancelActiveReceive();
                      }
                    },
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    label: const Text(
                      'Cancel Transfer',
                      style: TextStyle(fontSize: 15, color: Colors.white),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: LocoColors.error,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                )
              else if (isDone) ...[
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () => _openFolder(context, record.filePath),
                    icon: Icon(Icons.folder_open_rounded, color: onAccent),
                    label: Text(
                      'Go to Folder',
                      style: TextStyle(fontSize: 15, color: onAccent),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: onAccent,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: () => showInAppFileViewer(
                      context,
                      filePath: record.filePath,
                      fileName: record.fileName,
                      fileSize: record.fileSize,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: const Text('Open File'),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ] else
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: OutlinedButton(
                    onPressed: state.goBackToTab,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('Back'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
