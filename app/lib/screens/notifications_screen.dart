import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/brand_logo.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  int _tab = 0; // 0 = Active, 1 = History
  bool _syncing = false;
  final Map<String, TextEditingController> _replyCtrls = {};
  final Set<String> _sendingIds = {};
  final Map<String, ({bool ok, String msg})> _replyResults = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncNow();
    });
  }

  @override
  void dispose() {
    for (final c in _replyCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await context.read<AppState>().syncActiveNotificationsFromConnectedDevices();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _sendReply(PhoneNotificationRecord item) async {
    final ctrl = _replyCtrls[item.id];
    final text = ctrl?.text.trim() ?? '';
    if (text.isEmpty || _sendingIds.contains(item.id)) return;
    setState(() {
      _sendingIds.add(item.id);
      _replyResults.remove(item.id);
    });
    final res = await context.read<AppState>().replyToPhoneNotification(item, text);
    if (!mounted) return;
    setState(() {
      _sendingIds.remove(item.id);
      _replyResults[item.id] = (
        ok: res.ok,
        msg: res.ok ? 'Reply sent' : (res.error.isNotEmpty ? res.error : 'Reply failed'),
      );
      if (res.ok) ctrl?.clear();
    });
  }

  Widget _buildAppIcon(PhoneNotificationRecord item, Color soft, Color accent) {
    if (item.appIconBase64.isNotEmpty) {
      try {
        final bytes = base64Decode(item.appIconBase64);
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.memory(
            bytes,
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _fallbackIcon(soft, accent),
          ),
        );
      } catch (_) {}
    }
    return _fallbackIcon(soft, accent);
  }

  Widget _fallbackIcon(Color soft, Color accent) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: soft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.notifications_rounded, size: 20, color: accent),
    );
  }

  String _formatTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '${dt.day}/${dt.month} $h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final soft = Theme.of(context).colorScheme.secondary;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : LocoColors.mainText;

    final allActive = state.activePhoneNotifications;
    final allHistory = state.phoneNotificationHistory;
    final selectedDevId = state.alertsFilterDeviceId;

    // Build device filter list from paired devices + any device seen in alerts (stable sort)
    final deviceMap = <String, String>{};
    for (final d in state.devices) {
      if (d.platform.toLowerCase() == 'android') deviceMap[d.id] = d.name;
    }
    for (final n in allHistory) {
      deviceMap.putIfAbsent(n.peerId, () => n.peerName);
    }
    final deviceEntries = deviceMap.entries.toList()
      ..sort((a, b) {
        final nameCmp = a.value.toLowerCase().compareTo(b.value.toLowerCase());
        if (nameCmp != 0) return nameCmp;
        return a.key.compareTo(b.key);
      });

    final activeList = selectedDevId == null
        ? allActive
        : allActive.where((n) => n.peerId == selectedDevId).toList();
    final historyList = selectedDevId == null
        ? allHistory
        : allHistory.where((n) => n.peerId == selectedDevId).toList();
    final items = _tab == 0 ? activeList : historyList;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Notifications', style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 2),
                        Text(
                          'Live phone notifications & history synced over encrypted LAN',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 42,
                    child: OutlinedButton.icon(
                      onPressed: _syncing ? null : _syncNow,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: _syncing
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded, size: 17),
                      label: Text(_syncing ? 'Syncing...' : 'Sync Active'),
                    ),
                  ),
                  if (historyList.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 42,
                      child: OutlinedButton.icon(
                        onPressed: () => state.clearPhoneNotificationHistory(),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          foregroundColor: LocoColors.error,
                          side: BorderSide(color: LocoColors.error.withValues(alpha: 0.4)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        icon: const Icon(Icons.delete_outline_rounded, size: 17),
                        label: const Text('Clear History'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              // Single unified aligned control bar: Active/History segment + brand-logo device filter pills
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardTheme.color,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Row(
                  children: [
                    // Segmented Active / History switch
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (idx, label, count) in [
                            (0, 'Active', activeList.length),
                            (1, 'History', historyList.length),
                          ])
                            InkWell(
                              onTap: () => setState(() => _tab = idx),
                              borderRadius: BorderRadius.circular(9),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                height: 34,
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _tab == idx ? accent : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  '$label ($count)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _tab == idx
                                        ? onAccent
                                        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.78),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (deviceMap.isNotEmpty) ...[
                      Container(
                        width: 1,
                        height: 24,
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        color: Theme.of(context).dividerColor,
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              InkWell(
                                onTap: () => state.setAlertsFilterDevice(null),
                                borderRadius: BorderRadius.circular(10),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  height: 34,
                                  padding: const EdgeInsets.symmetric(horizontal: 13),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: selectedDevId == null
                                        ? soft
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: selectedDevId == null
                                          ? accent.withValues(alpha: 0.6)
                                          : Theme.of(context).dividerColor,
                                    ),
                                  ),
                                  child: const Text('All Devices', style: TextStyle(fontSize: 12.5)),
                                ),
                              ),
                              for (final entry in deviceEntries) ...[
                                const SizedBox(width: 8),
                                InkWell(
                                  onTap: () => state.setAlertsFilterDevice(entry.key),
                                  borderRadius: BorderRadius.circular(10),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    height: 34,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: selectedDevId == entry.key
                                          ? soft
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: selectedDevId == entry.key
                                            ? accent.withValues(alpha: 0.6)
                                            : Theme.of(context).dividerColor,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        DeviceBrandLogo(
                                          brand: resolveDeviceBrand(
                                            name: entry.value,
                                            platform: 'Android',
                                            deviceType: 'Phone',
                                          ),
                                          width: 30,
                                          height: 14,
                                          color: Theme.of(context).colorScheme.onSurface,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(entry.value, style: const TextStyle(fontSize: 12.5)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.notifications_none_rounded, size: 48, color: accent),
                            const SizedBox(height: 10),
                            Text(
                              _tab == 0
                                  ? 'No active phone notifications right now.'
                                  : 'No notification history yet.',
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Ensure Notification Access is enabled on your connected phone.',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final item = items[i];
                          final ctrl = _replyCtrls.putIfAbsent(
                            item.id,
                            () => TextEditingController(),
                          );
                          final isSending = _sendingIds.contains(item.id);
                          final replyRes = _replyResults[item.id];
                          final header = item.appName.isNotEmpty
                              ? '${item.appName} • ${item.peerName}'
                              : item.peerName;

                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      _buildAppIcon(item, soft, accent),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              header,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context).textTheme.bodySmall,
                                            ),
                                            Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context).textTheme.titleMedium,
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        _formatTime(item.timestamp),
                                        style: Theme.of(context).textTheme.bodySmall,
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        tooltip: 'Dismiss',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => state.dismissPhoneNotification(item.id),
                                        icon: const Icon(Icons.close_rounded, size: 18),
                                      ),
                                    ],
                                  ),
                                  if (item.body.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      item.body,
                                      style: Theme.of(context).textTheme.bodyMedium,
                                    ),
                                  ],
                                  if (item.otpCode.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    ElevatedButton.icon(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: accent,
                                        foregroundColor: onAccent,
                                        minimumSize: const Size(0, 40),
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      ),
                                      onPressed: () async {
                                        await Clipboard.setData(ClipboardData(text: item.otpCode));
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                            ..clearSnackBars()
                                            ..showSnackBar(
                                              SnackBar(
                                                content: Text('Copied OTP ${item.otpCode}'),
                                                backgroundColor: LocoColors.success,
                                                duration: const Duration(seconds: 3),
                                                showCloseIcon: true,
                                              ),
                                            );
                                        }
                                      },
                                      icon: const Icon(Icons.copy_rounded, size: 16),
                                      label: Text('Copy OTP: ${item.otpCode}'),
                                    ),
                                  ],
                                  if (item.canReply && item.notifKey.isNotEmpty && item.isActive) ...[
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: ctrl,
                                            enabled: !isSending,
                                            decoration: const InputDecoration(
                                              hintText: 'Write a reply...',
                                              isDense: true,
                                              contentPadding: EdgeInsets.symmetric(
                                                horizontal: 14,
                                                vertical: 12,
                                              ),
                                            ),
                                            onSubmitted: (_) => _sendReply(item),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        ElevatedButton(
                                          onPressed: isSending ? null : () => _sendReply(item),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: accent,
                                            foregroundColor: onAccent,
                                            minimumSize: const Size(0, 44),
                                          ),
                                          child: Text(isSending ? 'Sending...' : 'Send'),
                                        ),
                                      ],
                                    ),
                                  ],
                                  if (replyRes != null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      replyRes.msg,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: replyRes.ok ? LocoColors.success : LocoColors.error,
                                      ),
                                    ),
                                  ],
                                ],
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
    );
  }
}
