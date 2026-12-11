import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/loco_theme.dart';
import '../widgets/common_widgets.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const Map<String, int> _speedPresets = {
    'Unlimited': 0,
    '100 KB/s': 100 * 1024,
    '250 KB/s': 250 * 1024,
    '500 KB/s': 500 * 1024,
    '1 MB/s': 1024 * 1024,
    '2 MB/s': 2 * 1024 * 1024,
    '5 MB/s': 5 * 1024 * 1024,
  };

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

  void _pickCustomAccent(BuildContext context, AppState state) {
    final controller = TextEditingController(
      text: state.settings.accentColorValue
          .toRadixString(16)
          .padLeft(8, '0')
          .substring(2)
          .toUpperCase(),
    );
    showLocoBlurDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom Accent Colour (Hex)'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: '6-digit Hex (e.g. FFD54F)',
            prefixText: '#',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final hex = controller.text.trim().replaceAll('#', '');
              final val = int.tryParse('FF$hex', radix: 16);
              if (val != null && hex.length == 6) {
                await state.updateAccentColor(Color(val));
              }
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

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final s = state.settings;
    final isDesktop = MediaQuery.of(context).size.width >= 840;

    final mainCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // A. Device Name
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.laptop_windows_rounded),
              title: const Text('Device Name'),
              trailing: InkWell(
                onTap: () => _editDeviceName(context, state),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(s.deviceName),
                      const SizedBox(width: 8),
                      const Icon(Icons.edit_outlined, size: 16),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(),

            // B. Speed Control
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.speed_rounded),
              title: const Text('Speed Control'),
              trailing: DropdownButton<int>(
                value: _speedPresets.containsValue(s.speedLimitBps)
                    ? s.speedLimitBps
                    : -1,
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
            const Divider(),

            // C. Appearance
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.dark_mode_outlined),
              title: const Text('Appearance'),
              trailing: DropdownButton<AppearanceMode>(
                value: s.appearanceMode,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: AppearanceMode.light, child: Text('Light')),
                  DropdownMenuItem(value: AppearanceMode.dark, child: Text('Dark')),
                  DropdownMenuItem(value: AppearanceMode.system, child: Text('System Default')),
                ],
                onChanged: (mode) {
                  if (mode != null) state.updateAppearance(mode);
                },
              ),
            ),
            const Divider(),

            // D. Accent Colour
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Accent Colour'),
              trailing: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final color in LocoColors.accentPresets)
                    GestureDetector(
                      onTap: () => state.updateAccentColor(color),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: s.accentColorValue == color.toARGB32()
                                ? LocoColors.mainText
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: s.accentColorValue == color.toARGB32()
                            ? const Icon(Icons.check, size: 15, color: LocoColors.mainText)
                            : null,
                      ),
                    ),
                  IconButton(
                    icon: const Icon(Icons.colorize_rounded, size: 20),
                    tooltip: 'Custom Hex Colour',
                    onPressed: () => _pickCustomAccent(context, state),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final aboutCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const LocoLogo(size: 56),
            const SizedBox(height: 10),
            Text('LocoShare', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 2),
            Text('v26.11.12.1 • Narotech India', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 8),
            Text(
              'Encrypted LAN file sharing (X25519 + ChaCha20-Poly1305). No cloud uploads.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
            ),
          ],
        ),
      ),
    );

    final otherOptionsCard = Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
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
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.bolt_rounded),
              title: const Text('One Click Share'),
              subtitle: const Text(
                'Automatically send files shared via Android Share Sheet to whitelisted devices',
              ),
              value: s.oneClickShare,
              onChanged: state.updateOneClickShare,
            ),
            if (s.oneClickShare) ...[
              const SizedBox(height: 6),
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
                    Text(
                      'Whitelist Devices',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Only whitelisted devices will receive automatic One Click Share transfers.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12.5),
                    ),
                    const SizedBox(height: 8),
                    if (state.devices.isEmpty)
                      Text(
                        'No paired/discovered devices yet.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      )
                    else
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
              const SizedBox(height: 8),
            ],
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.download_done_rounded),
              title: const Text('Auto Receive Files'),
              subtitle: const Text('Only from explicitly trusted & paired devices'),
              value: s.autoReceiveTrustedOnly,
              onChanged: state.updateAutoReceiveTrusted,
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.notifications_none_rounded),
              title: const Text('Show Transfer Notifications'),
              value: s.showTransferNotifications,
              onChanged: state.updateShowNotifications,
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: const Text('Receive Location'),
              subtitle: Text(
                s.receiveLocation,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: OutlinedButton(
                onPressed: () => _pickReceiveFolder(context, state),
                child: const Text('Change'),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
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
              contentPadding: EdgeInsets.zero,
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
            if (Platform.isWindows) ...[
              const Divider(height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.minimize_rounded),
                title: const Text('Minimize to System Tray'),
                value: s.minimizeToTray,
                onChanged: state.updateMinimizeToTray,
              ),
            ],
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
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
          ],
        ),
      ),
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 16),
          if (isDesktop)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: mainCard),
                const SizedBox(width: 16),
                Expanded(flex: 1, child: aboutCard),
              ],
            )
          else
            mainCard,
          const SizedBox(height: 18),
          Text('Other Options', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          otherOptionsCard,
          if (!isDesktop) ...[
            const SizedBox(height: 16),
            aboutCard,
          ],
        ],
          ),
        ),
      ),
    );
  }
}
