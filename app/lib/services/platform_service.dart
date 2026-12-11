import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';

class PlatformService {
  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  bool _notificationsReady = false;

  Future<void> initNotifications() async {
    if (_notificationsReady) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(
        android: androidInit,
      );
      if (Platform.isAndroid) {
        await _notifications.initialize(initSettings);
      }
      _notificationsReady = true;
    } catch (_) {
      // Notifications optional if platform plugin unavailable in test mode
    }
  }

  Future<void> showNotification({
    required String title,
    required String body,
    required bool enabled,
  }) async {
    if (!enabled || !_notificationsReady || !Platform.isAndroid) return;
    try {
      const androidDetails = AndroidNotificationDetails(
        'locoshare_transfers',
        'File Transfers',
        channelDescription: 'Notifications for LocoShare file transfers',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );
      const details = NotificationDetails(
        android: androidDetails,
      );
      await _notifications.show(
        DateTime.now().millisecondsSinceEpoch.remainder(100000),
        title,
        body,
        details,
      );
    } catch (_) {}
  }

  Future<String> getDefaultReceiveLocation() async {
    if (Platform.isWindows) {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) {
        final dir = Directory(p.join(downloads.path, 'LocoShare'));
        if (!dir.existsSync()) dir.createSync(recursive: true);
        return dir.path;
      }
    }
    if (Platform.isAndroid) {
      const publicDownloads = '/storage/emulated/0/Download/LocoShare';
      final dir = Directory(publicDownloads);
      try {
        if (!dir.existsSync()) dir.createSync(recursive: true);
        return dir.path;
      } catch (_) {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final fallback = Directory(p.join(ext.path, 'LocoShare'));
          if (!fallback.existsSync()) fallback.createSync(recursive: true);
          return fallback.path;
        }
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'LocoShare'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  Future<(String name, String platform, String deviceType)> getLocalDeviceMetadata() async {
    final deviceInfo = DeviceInfoPlugin();
    if (Platform.isWindows) {
      final info = await deviceInfo.windowsInfo;
      final name = info.computerName.isNotEmpty ? info.computerName : 'Windows PC';
      return (name, 'Windows', 'Desktop');
    }
    if (Platform.isAndroid) {
      final info = await deviceInfo.androidInfo;
      final model = info.model.isNotEmpty ? info.model : 'Android Phone';
      return (model, 'Android', 'Phone');
    }
    return ('LocoShare Device', Platform.operatingSystem, 'Desktop');
  }

  Future<String> getLocalIpAddress() async {
    try {
      final info = NetworkInfo();
      final wifiIp = await info.getWifiIP();
      if (wifiIp != null && wifiIp.isNotEmpty && !wifiIp.startsWith('127.')) {
        return wifiIp;
      }
    } catch (_) {}
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            return addr.address;
          }
        }
      }
    } catch (_) {}
    return '127.0.0.1';
  }

  Future<void> configureWindowsStartup(bool enabled) async {
    if (!Platform.isWindows) return;
    try {
      launchAtStartup.setup(
        appName: 'LocoShare',
        appPath: Platform.resolvedExecutable,
      );
      if (enabled) {
        await launchAtStartup.enable();
      } else {
        await launchAtStartup.disable();
      }
    } catch (_) {}
  }

  Future<void> initWindowsTray({
    required void Function() onShow,
    required void Function() onExit,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await windowManager.ensureInitialized();
      await windowManager.setPreventClose(true);

      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final bundledIco = p.join(
        exeDir,
        'data',
        'flutter_assets',
        'assets',
        'images',
        'app_icon.ico',
      );
      final icoFallback = p.join(exeDir, 'app_icon.ico');
      final chosenIcon = File(bundledIco).existsSync()
          ? bundledIco
          : (File(icoFallback).existsSync() ? icoFallback : '');
      if (chosenIcon.isNotEmpty) {
        await trayManager.setIcon(chosenIcon);
      }
      await trayManager.setToolTip('LocoShare — Narotech India');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show', label: 'Open LocoShare'),
            MenuItem.separator(),
            MenuItem(key: 'exit', label: 'Quit LocoShare'),
          ],
        ),
      );
    } catch (_) {}
  }

  Future<bool> requestCameraPermission() async {
    if (!Platform.isAndroid) return true;
    final status = await Permission.camera.request();
    return status.isGranted;
  }

  Future<bool> requestNotificationPermission() async {
    if (!Platform.isAndroid) return true;
    final status = await Permission.notification.request();
    return status.isGranted;
  }

  /// Requests nearby devices, notifications, background run (battery optimization
  /// exemption), and media permissions when entering the mobile app.
  Future<void> requestStartupMobilePermissions() async {
    if (!Platform.isAndroid) return;
    try {
      await [
        Permission.nearbyWifiDevices,
        Permission.notification,
        Permission.ignoreBatteryOptimizations,
        Permission.photos,
        Permission.videos,
        Permission.audio,
        Permission.storage,
      ].request();
    } catch (_) {}
  }

  /// Updates the undismissable ongoing notification on Android showing
  /// connection status and (when expanded) the list of connected devices.
  Future<void> updateOngoingStatusNotification({
    required List<DeviceInfoModel> connectedDevices,
  }) async {
    if (!Platform.isAndroid || !_notificationsReady) return;
    try {
      final online = connectedDevices.where((d) => d.isOnline).toList();
      final count = online.length;
      final title = count == 0
          ? 'LocoShare • Ready for Transfers'
          : 'LocoShare • $count Device${count == 1 ? '' : 's'} Connected';
      final summary = count == 0
          ? 'Listening on local network for nearby devices'
          : online.map((d) => d.name).join(', ');
      final expandedLines = count == 0
          ? 'No devices currently connected.\nOpen LocoShare to pair via QR or 4-digit code.'
          : online
              .map((d) => '• ${d.name} (${d.platform}) — ${d.ipAddress}')
              .join('\n');

      final androidDetails = AndroidNotificationDetails(
        'locoshare_ongoing_status',
        'Connection Status',
        channelDescription: 'Persistent LocoShare connection status',
        importance: Importance.low,
        priority: Priority.low,
        ongoing: true,
        autoCancel: false,
        onlyAlertOnce: true,
        playSound: false,
        enableVibration: false,
        styleInformation: BigTextStyleInformation(
          expandedLines,
          contentTitle: title,
          summaryText: count == 0 ? 'Idle' : '$count connected',
        ),
      );

      await _notifications.show(
        1001,
        title,
        summary,
        NotificationDetails(android: androidDetails),
      );
    } catch (_) {}
  }
}
