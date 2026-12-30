import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../services/update_service.dart';
import '../services/win32_native_service.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/color_wheel_dialog.dart';
import '../widgets/common_widgets.dart';

enum _SettingsSection {
  general,
  appearance,
  transfers,
  clipboardHandoff,
  screenMirror,
  audioCalls,
  permissions,
  about,
}

class _SectionMeta {
  final _SettingsSection id;
  final String title;
  final String subtitle;
  final IconData icon;
  const _SectionMeta(this.id, this.title, this.subtitle, this.icon);
}

Future<void> showSettingsModal(BuildContext context) {
  return showLocoBlurDialog(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => const Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.all(24),
      child: SettingsScreen(isModal: true),
    ),
  );
}

class SettingsScreen extends StatefulWidget {
  final bool isModal;
  const SettingsScreen({super.key, this.isModal = false});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  _SettingsSection _selected = _SettingsSection.general;
  _SettingsSection? _mobileOpenSection;

  static const Map<String, int> _speedPresets = {
    'Unlimited': 0,
    '100 KB/s': 100 * 1024,
    '250 KB/s': 250 * 1024,
    '500 KB/s': 500 * 1024,
    '1 MB/s': 1024 * 1024,
    '2 MB/s': 2 * 1024 * 1024,
    '5 MB/s': 5 * 1024 * 1024,
  };

  List<_SectionMeta> get _sections => [
        const _SectionMeta(
          _SettingsSection.general,
          'General',
          'Device name, language & startup',
          Icons.tune_rounded,
        ),
        const _SectionMeta(
          _SettingsSection.appearance,
          'Appearance',
          'Theme mode & accent colour',
          Icons.palette_outlined,
        ),
        const _SectionMeta(
          _SettingsSection.transfers,
          'Transfers & Storage',
          'Speed limit, folder, conflicts & auto-receive',
          Icons.swap_horiz_rounded,
        ),
        const _SectionMeta(
          _SettingsSection.clipboardHandoff,
          'Clipboard & Notifications',
          'Clipboard sync, pop-ups & handoff',
          Icons.notifications_active_outlined,
        ),
        const _SectionMeta(
          _SettingsSection.screenMirror,
          'Screen Mirror',
          'FPS (up to 120), resolution & audio',
          Icons.screen_share_outlined,
        ),
        if (Platform.isWindows)
          const _SectionMeta(
            _SettingsSection.audioCalls,
            'Audio & Calls',
            'Microphone, speaker & call handoff',
            Icons.mic_none_rounded,
          ),
        _SectionMeta(
          _SettingsSection.permissions,
          'System Permissions',
          Platform.isWindows
              ? 'Firewall, mic, notifications & startup'
              : 'All files, notification access & battery',
          Icons.verified_user_outlined,
        ),
        const _SectionMeta(
          _SettingsSection.about,
          'About LocoShare',
          'Version 26.12.30E • Narotech India',
          Icons.info_outline_rounded,
        ),
      ];

  String _speedLabel(int bps) {
    for (final e in _speedPresets.entries) {
      if (e.value == bps) return e.key;
    }
    return 'Custom (${formatBytes(bps)}/s)';
  }

  void _editDeviceName(BuildContext context, AppState state) {
    final controller = TextEditingController(text: state.settings.deviceName);
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Edit Device Name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Device Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) return;
              await state.updateDeviceName(name);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _pickCustomSpeed(BuildContext context, AppState state) {
    final controller = TextEditingController(
      text: state.settings.speedLimitBps > 0
          ? (state.settings.speedLimitBps ~/ 1024).toString()
          : '',
    );
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Custom Speed Limit (KB/s)'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Speed in KB/s (0 = Unlimited)',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final kb = int.tryParse(controller.text.trim());
              if (kb == null || kb < 0) return;
              await state.updateSpeedLimit(kb * 1024);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickReceiveFolder(BuildContext context, AppState state) async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir != null && dir.isNotEmpty) {
      await state.updateReceiveLocation(dir);
    }
  }

  Widget _buildSectionContent(
    BuildContext context,
    AppState state,
    _SettingsSection section,
  ) {
    final s = state.settings;
    switch (section) {
      case _SettingsSection.general:
        return Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.laptop_windows_rounded),
              title: const Text('Device Name'),
              subtitle: Text(s.deviceName),
              trailing: OutlinedButton.icon(
                onPressed: () => _editDeviceName(context, state),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit'),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.language_rounded),
              title: const Text('Language'),
              trailing: DropdownButton<String>(
                value: s.language,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'English', child: Text('English')),
                  DropdownMenuItem(value: 'Hindi', child: Text('Hindi')),
                ],
                onChanged: (val) {
                  if (val != null) state.updateLanguage(val);
                },
              ),
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.power_settings_new_rounded),
              title: const Text('Start on System Boot'),
              subtitle: Text(
                Platform.isWindows
                    ? 'Launch LocoShare automatically when Windows starts'
                    : 'Android restricts automatic background startup',
              ),
              value: s.startOnBoot,
              onChanged: Platform.isWindows ? state.updateStartOnBoot : null,
            ),
            if (Platform.isAndroid) ...[
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                secondary: const Icon(Icons.sync_lock_rounded),
                title: const Text('Background Run'),
                subtitle: Text(
                  state.backgroundWorkEnabled
                      ? 'Active — keeps LocoShare running in background for files, calls & alerts'
                      : 'Off — stops when app is closed (stays alive when minimized or transferring)',
                ),
                value: state.backgroundWorkEnabled,
                onChanged: (val) => state.setBackgroundRunEnabled(val),
              ),
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                secondary: const Icon(Icons.wifi_find_rounded),
                title: const Text('Background Run (Discovery & Clipboard)'),
                subtitle: Text(
                  state.backgroundWorkEnabled && state.backgroundDiscoveryEnabled
                      ? 'Keeps LAN discovery & clipboard sync running while minimized'
                      : 'Paused when minimized to save battery and prevent background activity',
                ),
                value: state.backgroundWorkEnabled && state.backgroundDiscoveryEnabled,
                onChanged: state.backgroundWorkEnabled
                    ? (val) => state.setBackgroundDiscoveryEnabled(val)
                    : null,
              ),
            ],
            if (Platform.isWindows) ...[
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                secondary: const Icon(Icons.minimize_rounded),
                title: const Text('Minimize to System Tray'),
                subtitle: const Text('Keep LocoShare running in the tray when closed'),
                value: s.minimizeToTray,
                onChanged: state.updateMinimizeToTray,
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('Default Launch Mode'),
                subtitle: const Text('How LocoShare opens when started'),
                trailing: DropdownButton<LaunchMode>(
                  value: s.defaultLaunchMode,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final m in LaunchMode.values)
                      DropdownMenuItem(value: m, child: Text(m.label)),
                  ],
                  onChanged: (val) {
                    if (val != null) state.updateDefaultLaunchMode(val);
                  },
                ),
              ),
            ],
          ],
        );

      case _SettingsSection.appearance:
        final lightPresets = [
          LocoThemePreset.snowWhite,
          LocoThemePreset.goldenWhite,
          LocoThemePreset.mildWhite,
        ];
        final darkPresets = [
          LocoThemePreset.githubDark,
          LocoThemePreset.pureDark,
          LocoThemePreset.draculaDark,
        ];
        Widget presetCard(LocoThemePreset p) {
          final pal = LocoTheme.paletteFor(p);
          final selected = s.themePreset == p;
          final accent = Color(s.accentColorValue);
          return InkWell(
            onTap: () => state.updateThemePreset(p),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: 148,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: pal.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? accent : pal.border,
                  width: selected ? 2.2 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 36,
                    decoration: BoxDecoration(
                      color: pal.bg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: pal.border),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 8),
                        CircleAvatar(radius: 6, backgroundColor: accent),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            height: 6,
                            margin: const EdgeInsets.only(right: 14),
                            decoration: BoxDecoration(
                              color: pal.subText.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          p.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: pal.text),
                        ),
                      ),
                      if (selected)
                        Icon(Icons.check_circle_rounded, size: 16, color: accent),
                    ],
                  ),
                ],
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Light Themes', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [for (final p in lightPresets) presetCard(p)],
            ),
            const SizedBox(height: 18),
            Text('Dark Themes', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [for (final p in darkPresets) presetCard(p)],
            ),
            const SizedBox(height: 18),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.palette_outlined),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('Accent Colour', style: Theme.of(context).textTheme.titleMedium),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await showColorWheelDialog(
                            context,
                            Color(s.accentColorValue),
                          );
                          if (picked != null) {
                            await state.updateAccentColor(picked);
                          }
                        },
                        icon: const Icon(Icons.colorize_rounded, size: 16),
                        label: const Text('Colour Wheel'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final color in LocoColors.accentPresets)
                        GestureDetector(
                          onTap: () => state.updateAccentColor(color),
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: s.accentColorValue == color.toARGB32()
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                            ),
                            child: s.accentColorValue == color.toARGB32()
                                ? Icon(
                                    Icons.check,
                                    size: 17,
                                    color: ThemeData.estimateBrightnessForColor(color) == Brightness.dark
                                        ? Colors.white
                                        : LocoColors.mainText,
                                  )
                                : null,
                          ),
                        ),
                      GestureDetector(
                        onTap: () async {
                          final picked = await showColorWheelDialog(
                            context,
                            Color(s.accentColorValue),
                          );
                          if (picked != null) {
                            await state.updateAccentColor(picked);
                          }
                        },
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const SweepGradient(
                              colors: [
                                Colors.red,
                                Colors.yellow,
                                Colors.green,
                                Colors.cyan,
                                Colors.blue,
                                Colors.purple,
                                Colors.red,
                              ],
                            ),
                            border: Border.all(
                              color: Theme.of(context).dividerColor,
                              width: 1.5,
                            ),
                          ),
                          child: const Icon(Icons.add_rounded, size: 18, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );

      case _SettingsSection.transfers:
        return Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.speed_rounded),
              title: const Text('Speed Control'),
              trailing: DropdownButton<int>(
                value: _speedPresets.containsValue(s.speedLimitBps) ? s.speedLimitBps : -1,
                underline: const SizedBox.shrink(),
                items: [
                  for (final entry in _speedPresets.entries)
                    DropdownMenuItem(value: entry.value, child: Text(entry.key)),
                  DropdownMenuItem(
                    value: -1,
                    child: Text(
                      _speedPresets.containsValue(s.speedLimitBps)
                          ? 'Custom...'
                          : _speedLabel(s.speedLimitBps),
                    ),
                  ),
                ],
                onChanged: (val) {
                  if (val == null) return;
                  if (val == -1) {
                    _pickCustomSpeed(context, state);
                  } else {
                    state.updateSpeedLimit(val);
                  }
                },
              ),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.folder_outlined),
              title: const Text('Receive Location'),
              subtitle: Text(
                s.receiveLocation,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: OutlinedButton(
                onPressed: () => _pickReceiveFolder(context, state),
                child: const Text('Change'),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.copy_all_rounded),
              title: const Text('File Conflict Action'),
              trailing: DropdownButton<FileConflictAction>(
                value: s.fileConflictAction,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: FileConflictAction.ask, child: Text('Ask Every Time')),
                  DropdownMenuItem(value: FileConflictAction.rename, child: Text('Rename')),
                  DropdownMenuItem(value: FileConflictAction.skip, child: Text('Skip')),
                  DropdownMenuItem(value: FileConflictAction.replace, child: Text('Replace')),
                ],
                onChanged: (val) {
                  if (val != null) state.updateFileConflictAction(val);
                },
              ),
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.download_done_rounded),
              title: const Text('Auto Receive Files'),
              subtitle: const Text('Only from explicitly trusted & paired devices'),
              value: s.autoReceiveTrustedOnly,
              onChanged: state.updateAutoReceiveTrusted,
            ),
            if (s.autoReceiveTrustedOnly && state.devices.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Trusted Devices:', style: Theme.of(context).textTheme.bodySmall),
                    for (final d in state.devices)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: d.isTrusted || d.isWhitelisted || d.isPaired,
                        title: Text(d.name),
                        subtitle: Text(d.isOnline ? 'Online' : 'Offline'),
                        onChanged: (v) => state.toggleDeviceTrusted(d.id, v ?? false),
                      ),
                  ],
                ),
              ),
            ],
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.bolt_rounded),
              title: const Text('One Click Share'),
              subtitle: const Text(
                'Auto-send files shared via Android Share Sheet to whitelisted devices',
              ),
              value: s.oneClickShare,
              onChanged: state.updateOneClickShare,
            ),
            if (s.oneClickShare && state.devices.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Theme.of(context).dividerColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Whitelist Devices:', style: Theme.of(context).textTheme.bodySmall),
                    for (final d in state.devices)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: d.isWhitelisted,
                        title: Text(d.name),
                        subtitle: Text('${d.platform} • ${d.isOnline ? "Online" : "Offline"}'),
                        onChanged: (v) => state.toggleDeviceWhitelisted(d.id, v ?? false),
                      ),
                  ],
                ),
              ),
            ],
          ],
        );

      case _SettingsSection.clipboardHandoff:
        return Column(
          children: [
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.content_paste_rounded),
              title: const Text('Clipboard Sync'),
              subtitle: const Text('Requires explicit permission on Clipboard page'),
              value: s.clipboardSyncEnabled && s.clipboardPermissionGranted,
              onChanged: (v) {
                if (v) {
                  state.navigateToTab(4);
                } else {
                  state.setClipboardSyncEnabled(enabled: false, permissionGranted: false);
                }
              },
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.notifications_none_rounded),
              title: const Text('Show Transfer Notifications'),
              value: s.showTransferNotifications,
              onChanged: state.updateShowNotifications,
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.picture_in_picture_alt_rounded),
              title: const Text('Floating Desktop Pop-ups'),
              subtitle: const Text('Show native pop-ups for calls, OTPs, screenshots & alerts'),
              value: s.showSidePopups,
              onChanged: state.updateShowSidePopups,
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.notifications_active_outlined),
              title: const Text('Notification Handoff'),
              subtitle: const Text('Mirror phone notifications & screenshots to PC'),
              value: s.notificationHandoffEnabled,
              onChanged: state.updateNotificationHandoff,
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.call_rounded),
              title: const Text('Call Handoff'),
              subtitle: const Text('Show incoming phone calls and answer/decline from PC'),
              value: s.callHandoffEnabled,
              onChanged: state.updateCallHandoff,
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.ring_volume_rounded),
              title: const Text('Incoming Call Ringtone'),
              subtitle: const Text('Play audible ringtone on incoming LAN voice calls'),
              value: s.callRingtoneEnabled,
              onChanged: state.updateCallRingtone,
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.timer_outlined),
              title: const Text('Notification Cooldown'),
              subtitle: const Text('Suppress repeat pop-ups from the same app & title'),
              trailing: DropdownButton<int>(
                value: const [0, 5, 15, 30, 60, 300].contains(s.notificationCooldownSeconds)
                    ? s.notificationCooldownSeconds
                    : 0,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Instant (Off)')),
                  DropdownMenuItem(value: 5, child: Text('5 seconds')),
                  DropdownMenuItem(value: 15, child: Text('15 seconds')),
                  DropdownMenuItem(value: 30, child: Text('30 seconds')),
                  DropdownMenuItem(value: 60, child: Text('1 minute')),
                  DropdownMenuItem(value: 300, child: Text('5 minutes')),
                ],
                onChanged: (val) {
                  if (val != null) state.updateNotificationCooldown(val);
                },
              ),
            ),
          ],
        );

      case _SettingsSection.screenMirror:
        return Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.speed_rounded),
              title: const Text('Target Frame Rate (FPS)'),
              subtitle: const Text('Higher FPS uses more Wi-Fi bandwidth and CPU'),
              trailing: DropdownButton<int>(
                value: const [30, 60, 90, 120].contains(s.mirrorTargetFps) ? s.mirrorTargetFps : 60,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 30, child: Text('30 FPS')),
                  DropdownMenuItem(value: 60, child: Text('60 FPS')),
                  DropdownMenuItem(value: 90, child: Text('90 FPS')),
                  DropdownMenuItem(value: 120, child: Text('120 FPS (Max)')),
                ],
                onChanged: (v) {
                  if (v != null) state.updateMirrorTargetFps(v);
                },
              ),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.high_quality_rounded),
              title: const Text('Mirror Resolution'),
              subtitle: const Text('Applies cleanly to both portrait and landscape'),
              trailing: DropdownButton<int>(
                value: const [480, 720, 1080, 0].contains(s.mirrorMaxResolution)
                    ? s.mirrorMaxResolution
                    : 720,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 480, child: Text('480p (Fast)')),
                  DropdownMenuItem(value: 720, child: Text('720p (Balanced)')),
                  DropdownMenuItem(value: 1080, child: Text('1080p (Sharp)')),
                  DropdownMenuItem(value: 0, child: Text('Native (Max)')),
                ],
                onChanged: (v) {
                  if (v != null) state.updateMirrorMaxResolution(v);
                },
              ),
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              secondary: const Icon(Icons.volume_up_outlined),
              title: const Text('Mirror Audio (LAN)'),
              subtitle: const Text(
                'Enable two-way LAN audio during Screen Mirror. Note: Android blocks system/game audio capture for non-OEM apps that opt out; use Bluetooth HFP for phone calls.',
              ),
              value: s.mirrorAudioEnabled,
              onChanged: state.updateMirrorAudioEnabled,
            ),
          ],
        );

      case _SettingsSection.audioCalls:
        final mics = Win32NativeService.listMicrophones();
        final speakers = Win32NativeService.listSpeakers();
        return Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.mic_none_rounded),
              title: const Text('Default Microphone'),
              trailing: DropdownButton<int>(
                value: mics.any((m) => m.index == s.defaultMicIndex) ? s.defaultMicIndex : -1,
                underline: const SizedBox.shrink(),
                items: [
                  const DropdownMenuItem(value: -1, child: Text('System Default')),
                  for (final m in mics)
                    DropdownMenuItem(
                      value: m.index,
                      child: SizedBox(width: 190, child: Text(m.name, overflow: TextOverflow.ellipsis)),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) state.updateDefaultMic(v);
                },
              ),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.volume_up_outlined),
              title: const Text('Default Speaker'),
              trailing: DropdownButton<int>(
                value: speakers.any((sp) => sp.index == s.defaultSpeakerIndex)
                    ? s.defaultSpeakerIndex
                    : -1,
                underline: const SizedBox.shrink(),
                items: [
                  const DropdownMenuItem(value: -1, child: Text('System Default')),
                  for (final sp in speakers)
                    DropdownMenuItem(
                      value: sp.index,
                      child: SizedBox(width: 190, child: Text(sp.name, overflow: TextOverflow.ellipsis)),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) state.updateDefaultSpeaker(v);
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bluetooth_audio_rounded),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Built-In Bluetooth Hands-Free (No Phone Link Needed)'),
                            Text(
                              state.btHfpStatus,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh Paired Phones',
                        onPressed: () => state.refreshBtPhones(),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (state.btPhones.isEmpty)
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'No Bluetooth phone paired yet. Pair once in Windows Bluetooth Settings.',
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: () => state.openWindowsSettingsUri('ms-settings:bluetooth'),
                          child: const Text('Pair'),
                        ),
                      ],
                    )
                  else
                    for (final phone in state.btPhones)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Icon(
                              Icons.smartphone_rounded,
                              size: 18,
                              color: phone.connected ? LocoColors.success : null,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${phone.name} (${phone.connected ? "Connected" : "Paired"})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (state.connectedBtPhoneName == phone.name &&
                                (state.btHfpConnected || state.btAudioActive))
                              OutlinedButton(
                                onPressed: () => state.disconnectBtPhone(),
                                child: const Text('Disconnect'),
                              )
                            else
                              ElevatedButton(
                                onPressed: () => state.connectBtPhone(phone),
                                style: ElevatedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                ),
                                child: const Text('Connect BT Audio'),
                              ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ],
        );

      case _SettingsSection.permissions:
        if (Platform.isAndroid) {
          return Column(
            children: [
              _PermRow(
                title: 'All Files Access',
                subtitle: 'Required to browse & send ZIPs, PDFs, and folders',
                granted: state.androidPermissions['allFiles'] == true,
                onGrant: state.openAllFilesPermissionSettings,
              ),
              const Divider(height: 1),
              _PermRow(
                title: 'Notification Access (Handoff)',
                subtitle: state.androidPermissions['notificationListenerConnected'] == true
                    ? 'Active & bound — mirroring WhatsApp, SMS, calls & alerts'
                    : (state.androidPermissions['notificationListener'] == true
                        ? 'Enabled — tap to re-open if not receiving alerts'
                        : 'Required to read & mirror phone notifications to PC'),
                granted: state.androidPermissions['notificationListener'] == true,
                onGrant: state.openNotificationListenerSettings,
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                leading: const Icon(Icons.send_to_mobile_rounded),
                title: const Text('Send Test Notification to PC'),
                subtitle: const Text('Verifies Phone → PC popup immediately'),
                trailing: OutlinedButton(
                  onPressed: () async {
                    final n = await state.sendTestNotificationToPc();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            n > 0 ? 'Sent test notification to $n device(s)!' : 'No connected PC online.',
                          ),
                        ),
                      );
                    }
                  },
                  child: const Text('Send'),
                ),
              ),
              const Divider(height: 1),
              _PermRow(
                title: 'Unrestricted Background Run',
                subtitle: 'Keeps discovery & transfers alive in background',
                granted: state.androidPermissions['batteryOptimization'] == true,
                onGrant: state.openBatteryOptimizationSettings,
              ),
              const Divider(height: 1),
              _PermRow(
                title: 'Phone & Call Control',
                subtitle: 'Required to detect calls & answer/decline from PC',
                granted: (state.androidPermissions['phone'] == true) &&
                    (state.androidPermissions['answerPhoneCalls'] == true) &&
                    (state.androidPermissions['callPhone'] == true) &&
                    (state.androidPermissions['callLog'] == true),
                onGrant: state.requestAllAndroidRuntimePermissions,
              ),
              const Divider(height: 1),
              _PermRow(
                title: 'Nearby Wi-Fi, Mic & Notifications',
                subtitle: 'For LAN discovery, voice calls, and OS alerts',
                granted: (state.androidPermissions['nearbyWifi'] == true) &&
                    (state.androidPermissions['microphone'] == true) &&
                    (state.androidPermissions['notifications'] == true),
                onGrant: state.requestAllAndroidRuntimePermissions,
              ),
              const Divider(height: 1),
              _PermRow(
                title: 'Remote Control (Accessibility) • Optional',
                subtitle: 'Optional — lets your paired PC tap, scroll & swipe during Screen Mirror',
                granted: state.androidPermissions['remoteControl'] == true,
                onGrant: state.openAccessibilitySettings,
              ),
            ],
          );
        }
        return Column(
          children: [
            _PermRow(
              title: 'Local Network Firewall',
              subtitle: 'Allows incoming LAN discovery, transfers & screen mirror',
              granted: state.windowsPermissions['firewall'] == true,
              onGrant: state.requestWindowsFirewallRule,
            ),
            const Divider(height: 1),
            _PermRow(
              title: 'Microphone Privacy Access',
              subtitle: 'Required for hands-free voice calls on PC',
              granted: state.windowsPermissions['microphone'] == true,
              onGrant: () => state.openWindowsSettingsUri('ms-settings:privacy-microphone'),
            ),
            const Divider(height: 1),
            _PermRow(
              title: 'Desktop Toast Notifications',
              subtitle: 'Enables native floating pop-ups matching your theme',
              granted: state.windowsPermissions['notifications'] == true,
              onGrant: state.enableWindowsToastNotifications,
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('Test Desktop Notification'),
              subtitle: const Text('Shows a floating native desktop popup outside the app'),
              trailing: OutlinedButton(
                onPressed: () => state.enableWindowsToastNotifications(),
                child: const Text('Send Test'),
              ),
            ),
            const Divider(height: 1),
            _PermRow(
              title: 'Windows Startup Apps',
              subtitle: 'Controls automatic launch when signing into Windows',
              granted: state.windowsPermissions['startup'] == true,
              onGrant: () async {
                await state.updateStartOnBoot(true);
                await state.refreshWindowsPermissions();
                await state.openWindowsSettingsUri('ms-settings:startupapps');
              },
            ),
          ],
        );

      case _SettingsSection.about:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LocoLogo(size: 72),
                const SizedBox(height: 14),
                Text('LocoShare', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  'Version 26.12.30E • Narotech India',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Text(
                    'Encrypted local-network file sharing (X25519 + ChaCha20-Poly1305). No cloud uploads, no tracking.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  onPressed: () => UpdateService.checkAndPrompt(context, silent: false),
                  icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                  label: const Text('Check for Updates'),
                ),
              ],
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isDesktop = MediaQuery.of(context).size.width >= 820;
    final sections = _sections;
    final soft = Theme.of(context).colorScheme.secondary;
    final accent = Theme.of(context).colorScheme.primary;
    final currentMeta = sections.firstWhere(
      (s) => s.id == _selected,
      orElse: () => sections.first,
    );

    if (isDesktop) {
      // Modal-style centered two-pane Settings window on PC
      final card = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180, maxHeight: 760),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardTheme.color,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Theme.of(context).dividerColor),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Left section rail with fluid sliding active indicator (matches main sidebar!)
              Container(
                width: 268,
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
                decoration: BoxDecoration(
                  border: Border(
                    right: BorderSide(color: Theme.of(context).dividerColor),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text('Settings', style: Theme.of(context).textTheme.headlineSmall),
                    ),
                    const SizedBox(height: 18),
                    Expanded(
                      child: SingleChildScrollView(
                        child: Builder(
                          builder: (_) {
                            const rowH = 52.0;
                            const rowGap = 6.0;
                            final selIdx = sections.indexWhere((s) => s.id == _selected);
                            final activeIdx = selIdx >= 0 ? selIdx : 0;
                            return SizedBox(
                              height: sections.length * (rowH + rowGap),
                              child: Stack(
                                children: [
                                  // Fluid sliding highlight pill
                                  AnimatedPositioned(
                                    duration: const Duration(milliseconds: 260),
                                    curve: Curves.easeOutCubic,
                                    left: 0,
                                    right: 0,
                                    top: activeIdx * (rowH + rowGap),
                                    height: rowH,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: soft,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: accent.withValues(alpha: 0.35),
                                        ),
                                      ),
                                    ),
                                  ),
                                  // Active accent left pip
                                  AnimatedPositioned(
                                    duration: const Duration(milliseconds: 280),
                                    curve: Curves.easeOutCubic,
                                    left: 0,
                                    top: activeIdx * (rowH + rowGap) + 12,
                                    width: 3.5,
                                    height: rowH - 24,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: accent,
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                    ),
                                  ),
                                  // Interactive rows layered cleanly above the sliding pill
                                  Column(
                                    children: [
                                      for (final sec in sections) ...[
                                        SizedBox(
                                          height: rowH,
                                          child: Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              onTap: () => setState(() => _selected = sec.id),
                                              borderRadius: BorderRadius.circular(14),
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                                child: Row(
                                                  children: [
                                                    AnimatedScale(
                                                      duration: const Duration(milliseconds: 200),
                                                      scale: _selected == sec.id ? 1.12 : 1.0,
                                                      child: Icon(
                                                        sec.icon,
                                                        size: 20,
                                                        color: _selected == sec.id
                                                            ? accent
                                                            : Theme.of(context)
                                                                .colorScheme
                                                                .onSurface
                                                                .withValues(alpha: 0.72),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 13),
                                                    Expanded(
                                                      child: Text(
                                                        sec.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .bodyMedium
                                                            ?.copyWith(
                                                              fontSize: 14,
                                                              color: Theme.of(context)
                                                                  .colorScheme
                                                                  .onSurface,
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: rowGap),
                                      ],
                                    ],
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
              // Right settings pane with smooth entry/exit AnimatedSwitcher
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(30, 22, 18, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 200),
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  ...previous,
                                  if (current != null) current,
                                ],
                              ),
                              transitionBuilder: (child, anim) => FadeTransition(
                                opacity: anim,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.14),
                                    end: Offset.zero,
                                  ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                                  child: child,
                                ),
                              ),
                              child: Column(
                                key: ValueKey(currentMeta.id),
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(currentMeta.title, style: Theme.of(context).textTheme.titleLarge),
                                  const SizedBox(height: 2),
                                  Text(currentMeta.subtitle, style: Theme.of(context).textTheme.bodyMedium),
                                ],
                              ),
                            ),
                          ),
                          if (widget.isModal)
                            IconButton(
                              tooltip: 'Close Settings',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.close_rounded, size: 22),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 230),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.topLeft,
                          children: [
                            ...previous,
                            if (current != null) current,
                          ],
                        ),
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0.02, 0.025),
                              end: Offset.zero,
                            ).animate(anim),
                            child: child,
                          ),
                        ),
                        child: Align(
                          key: ValueKey('body_${currentMeta.id}'),
                          alignment: Alignment.topLeft,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(30, 14, 30, 28),
                            child: _buildSectionContent(context, state, currentMeta.id),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      if (widget.isModal) return card;
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: card));
    }

    // Mobile ChatGPT-style grouped settings list -> focused section view
    if (_mobileOpenSection != null) {
      final meta = sections.firstWhere(
        (s) => s.id == _mobileOpenSection,
        orElse: () => sections.first,
      );
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 4),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => setState(() => _mobileOpenSection = null),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(meta.title, style: Theme.of(context).textTheme.titleLarge),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: _buildSectionContent(context, state, meta.id),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 14),
              child: Text('Settings', style: Theme.of(context).textTheme.headlineMedium),
            ),
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < sections.length; i++) ...[
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: soft,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(sections[i].icon, size: 20, color: accent),
                      ),
                      title: Text(sections[i].title),
                      subtitle: Text(
                        sections[i].subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => setState(() => _mobileOpenSection = sections[i].id),
                    ),
                    if (i < sections.length - 1) const Divider(height: 1, indent: 68),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool granted;
  final VoidCallback onGrant;

  const _PermRow({
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.onGrant,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      leading: Icon(
        granted ? Icons.verified_rounded : Icons.warning_amber_rounded,
        color: granted ? LocoColors.success : Theme.of(context).colorScheme.primary,
      ),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: granted
          ? const Text('Granted', style: TextStyle(color: LocoColors.success))
          : OutlinedButton(
              onPressed: onGrant,
              child: const Text('Grant'),
            ),
    );
  }
}
