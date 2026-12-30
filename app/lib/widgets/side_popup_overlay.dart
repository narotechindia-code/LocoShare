import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';

/// Renders:
/// 1) Compact rounded-rectangle result toasts in the **top-left** corner
///    (never stretched across the bottom).
/// 2) Theme-matched side pop-up cards in the bottom-right corner.
class SidePopupOverlay extends StatelessWidget {
  const SidePopupOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final toasts = state.topLeftToasts;
    final popups = state.sidePopups;
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final isDesktop = MediaQuery.of(context).size.width >= 840;

    return Stack(
      children: [
        if (toasts.isNotEmpty)
          Positioned(
            left: isDesktop ? 98 : 14,
            top: isDesktop ? 16 : 62,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final t in toasts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: Theme.of(context).cardTheme.color,
                        elevation: 10,
                        shadowColor: Colors.black.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
                          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: t.isError
                                  ? LocoColors.error.withValues(alpha: 0.65)
                                  : (t.isSuccess
                                      ? LocoColors.success.withValues(alpha: 0.65)
                                      : accent.withValues(alpha: 0.55)),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: (t.isError
                                          ? LocoColors.error
                                          : (t.isSuccess ? LocoColors.success : accent))
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(
                                  t.isError
                                      ? Icons.error_outline_rounded
                                      : (t.isSuccess
                                          ? Icons.check_circle_outline_rounded
                                          : Icons.info_outline_rounded),
                                  size: 16,
                                  color: t.isError
                                      ? LocoColors.error
                                      : (t.isSuccess ? LocoColors.success : accent),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  t.message,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                        color: Theme.of(context).colorScheme.onSurface,
                                      ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                onPressed: () => state.dismissResultToast(t.id),
                                icon: const Icon(Icons.close_rounded, size: 16),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        if (popups.isNotEmpty)
          Positioned(
            right: 20,
            bottom: 20,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final item in popups)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Material(
                        color: Theme.of(context).cardTheme.color,
                        elevation: 10,
                        shadowColor: Colors.black.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          width: 340,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: item.kind == 'call'
                                  ? accent
                                  : Theme.of(context).dividerColor,
                              width: item.kind == 'call' ? 1.6 : 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(
                                      color: soft,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      _iconFor(item.kind),
                                      size: 18,
                                      color: Theme.of(context).colorScheme.onSurface,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.titleMedium,
                                    ),
                                  ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => state.dismissSidePopup(item.id),
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                  ),
                                ],
                              ),
                              if (item.body.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  item.body,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ],
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  TextButton(
                                    onPressed: () => state.updateShowSidePopups(false),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(
                                      'Turn off pop-ups',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Theme.of(context).textTheme.bodyMedium?.color,
                                      ),
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (item.secondaryLabel != null)
                                        TextButton(
                                          onPressed: item.onSecondary,
                                          child: Text(
                                            item.secondaryLabel!,
                                            style: const TextStyle(color: LocoColors.error),
                                          ),
                                        ),
                                      if (item.primaryLabel != null) ...[
                                        const SizedBox(width: 6),
                                        ElevatedButton(
                                          onPressed: item.onPrimary,
                                          style: ElevatedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 8,
                                            ),
                                          ),
                                          child: Text(item.primaryLabel!),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  IconData _iconFor(String kind) {
    return switch (kind) {
      'call' => Icons.call_rounded,
      'clipboard' => Icons.content_paste_rounded,
      'file' => Icons.file_present_rounded,
      'device' => Icons.notifications_active_rounded,
      _ => Icons.info_outline_rounded,
    };
  }
}
