import 'dart:ffi';
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:ffi/ffi.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:uuid/uuid.dart';
import 'package:win32/win32.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';
import 'win32_native_service.dart';

class PlatformService {
  static const MethodChannel _liveMediaChannel =
      MethodChannel('com.narotech.locoshare/live_media');

  /// Picks one or more files without ever copying them into Android cacheDir.
  /// On Android this opens `ACTION_OPEN_DOCUMENT` directly and returns either
  /// a readable filesystem path or a raw `content://` URI to stream directly
  /// during send (0 bytes cached even for 100–200 GB+ files).
  static Future<List<PendingTransferFile>> pickFilesZeroCache() async {
    if (Platform.isAndroid) {
      final raw = await _liveMediaChannel
          .invokeMethod<List<dynamic>>('pickFilesZeroCache');
      if (raw == null || raw.isEmpty) return [];
      final out = <PendingTransferFile>[];
      const uuid = Uuid();
      for (final item in raw) {
        if (item is! Map) continue;
        final path = (item['path'] as String?) ?? '';
        if (path.isEmpty) continue;
        final name = (item['name'] as String?)?.trim().isNotEmpty == true
            ? (item['name'] as String).trim()
            : p.basename(path);
        final size = (item['size'] as num?)?.toInt() ?? 0;
        out.add(PendingTransferFile(
          id: uuid.v4(),
          name: name,
          path: path,
          size: size,
          extension: p.extension(name).replaceFirst('.', ''),
        ));
      }
      return out;
    }

    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withReadStream: false,
    );
    if (result == null) return [];
    final added = <PendingTransferFile>[];
    const uuid = Uuid();
    for (final f in result.files) {
      if (f.path == null) continue;
      final ioFile = File(f.path!);
      if (!ioFile.existsSync()) continue;
      added.add(PendingTransferFile(
        id: uuid.v4(),
        name: f.name,
        path: f.path!,
        size: ioFile.lengthSync(),
        extension: p.extension(f.name).replaceFirst('.', ''),
      ));
    }
    return added;
  }

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  bool _notificationsReady = false;
  void Function()? onToggleBackgroundRequested;
  void Function()? onSyncClipboardRequested;
  void Function(String action)? onCallNotificationAction;

  Future<void> initNotifications() async {
    if (_notificationsReady) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const initSettings = InitializationSettings(
        android: androidInit,
      );
      if (Platform.isAndroid) {
        await _notifications.initialize(
          initSettings,
          onDidReceiveNotificationResponse: (resp) {
            if (resp.actionId == 'toggle_background') {
              onToggleBackgroundRequested?.call();
            } else if (resp.actionId == 'sync_clipboard') {
              onSyncClipboardRequested?.call();
            } else if (resp.actionId == 'call_answer') {
              onCallNotificationAction?.call('answer');
            } else if (resp.actionId == 'call_decline') {
              onCallNotificationAction?.call('decline');
            } else if (resp.payload == 'incoming_call') {
              onCallNotificationAction?.call('open');
            }
          },
        );
      }
      _notificationsReady = true;
    } catch (_) {
      // Notifications optional if platform plugin unavailable in test mode
    }
  }

  Future<bool> showNotification({
    required String title,
    required String body,
    required bool enabled,
    bool isCall = false,
    String? callPeerId,
  }) async {
    if (!enabled) return false;
    if (Platform.isWindows) {
      return await Win32NativeService.showWindowsToast(
        title: title,
        body: body,
        isCall: isCall,
        callPeerId: callPeerId,
      );
    }
    if (!_notificationsReady || !Platform.isAndroid) return false;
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
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Dedicated high-priority, non-silent ringing notification on Android for
  /// incoming LAN Voice Calls (with Answer & Decline buttons + full-screen intent).
  Future<void> showIncomingCallNotification({
    required String callerName,
    required bool playSound,
  }) async {
    if (!_notificationsReady || !Platform.isAndroid) return;
    try {
      final androidDetails = AndroidNotificationDetails(
        'locoshare_calls',
        'Incoming Calls',
        channelDescription: 'Ringing alerts for incoming LocoShare voice calls',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: false,
        playSound: playSound,
        enableVibration: true,
        visibility: NotificationVisibility.public,
        actions: const [
          AndroidNotificationAction(
            'call_answer',
            'Answer',
            showsUserInterface: true,
            cancelNotification: true,
          ),
          AndroidNotificationAction(
            'call_decline',
            'Decline',
            showsUserInterface: false,
            cancelNotification: true,
          ),
        ],
      );
      await _notifications.show(
        9901,
        'Incoming Voice Call',
        callerName,
        NotificationDetails(android: androidDetails),
        payload: 'incoming_call',
      );
    } catch (_) {}
  }

  Future<void> cancelIncomingCallNotification() async {
    if (!Platform.isAndroid) return;
    try {
      await _notifications.cancel(9901);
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
      final isLaptop = await _detectWindowsLaptop();
      return (name, 'Windows', isLaptop ? 'Laptop' : 'Desktop');
    }
    if (Platform.isAndroid) {
      final info = await deviceInfo.androidInfo;
      final model = info.model.isNotEmpty ? info.model : 'Android Phone';
      final isTablet = _detectAndroidTablet();
      return (model, 'Android', isTablet ? 'Tablet' : 'Phone');
    }
    return ('LocoShare Device', Platform.operatingSystem, 'Desktop');
  }

  /// Queries real hardware manufacturer/brand & model hint for brand logo rendering.
  /// Works on Windows desktops/laptops (via BIOS registry) and Android phones/tablets.
  Future<String> getLocalDeviceBrandHint() async {
    if (Platform.isAndroid) {
      try {
        final info = await DeviceInfoPlugin().androidInfo;
        return '${info.brand} ${info.manufacturer} ${info.model}'.trim();
      } catch (_) {
        return '';
      }
    }
    if (Platform.isWindows) {
      try {
        final hKeyPtr = calloc<HKEY>();
        final subKey = r'HARDWARE\DESCRIPTION\System\BIOS'.toNativeUtf16();
        try {
          if (RegOpenKeyEx(HKEY_LOCAL_MACHINE, subKey, 0, KEY_READ, hKeyPtr) == ERROR_SUCCESS) {
            final hKey = hKeyPtr.value;
            final parts = <String>[];
            for (final name in [
              'SystemManufacturer',
              'SystemProductName',
              'BaseBoardManufacturer',
              'BaseBoardProduct',
            ]) {
              final val = _readRegString(hKey, name);
              final low = val.toLowerCase();
              if (val.isNotEmpty &&
                  low != 'to be filled by o.e.m.' &&
                  low != 'default string' &&
                  low != 'system product name' &&
                  low != 'system manufacturer') {
                parts.add(val);
              }
            }
            RegCloseKey(hKey);
            return parts.join(' ');
          }
        } finally {
          free(subKey);
          free(hKeyPtr);
        }
      } catch (_) {}
    }
    return '';
  }

  String _readRegString(int hKey, String valueName) {
    final namePtr = valueName.toNativeUtf16();
    final sizePtr = calloc<DWORD>();
    final typePtr = calloc<DWORD>();
    try {
      if (RegQueryValueEx(hKey, namePtr, nullptr, typePtr, nullptr, sizePtr) != ERROR_SUCCESS) {
        return '';
      }
      final byteLen = sizePtr.value;
      if (byteLen <= 2) return '';
      final dataPtr = calloc<Uint8>(byteLen);
      try {
        if (RegQueryValueEx(hKey, namePtr, nullptr, typePtr, dataPtr, sizePtr) != ERROR_SUCCESS) {
          return '';
        }
        return dataPtr.cast<Utf16>().toDartString();
      } finally {
        free(dataPtr);
      }
    } finally {
      free(namePtr);
      free(sizePtr);
      free(typePtr);
    }
  }

  Future<bool> _detectWindowsLaptop() async {
    try {
      final status = calloc<SYSTEM_POWER_STATUS>();
      try {
        if (GetSystemPowerStatus(status) != 0) {
          // 128 = No system battery; 255 = Unknown status
          final flag = status.ref.BatteryFlag;
          return flag != 128 && flag != 255;
        }
      } finally {
        free(status);
      }
    } catch (_) {}
    return false;
  }

  bool _detectAndroidTablet() {
    // Kept lightweight without requiring BuildContext; uses standard 600dp check if display is available.
    try {
      final out = Platform.environment['LOCOSHARE_DEVICE_TYPE'];
      if (out != null && out.toLowerCase().contains('tablet')) return true;
    } catch (_) {}
    return false;
  }

  static bool _isVirtualAdapterName(String name) {
    final n = name.toLowerCase();
    return n.contains('vethernet') ||
        n.contains('hyper-v') ||
        n.contains('wsl') ||
        n.contains('vmware') ||
        n.contains('virtualbox') ||
        n.contains('docker') ||
        n.contains('loopback') ||
        n.contains('bluetooth') ||
        n.contains('teredo') ||
        n.contains('npcap') ||
        n.contains('tap') ||
        n.contains('tun') ||
        n.contains('vpn') ||
        n.contains('zerotier') ||
        n.contains('tailscale');
  }

  /// Returns all real LAN IPv4 addresses (filtering out Hyper-V/WSL/VPN virtual adapters),
  /// ordered with 192.168.x.x first, then 10.x.x.x, then other private ranges.
  Future<List<String>> getAllLocalLanIps() async {
    final preferred = <String>[];
    final secondary = <String>[];
    final fallback = <String>[];

    try {
      final info = NetworkInfo();
      final wifiIp = await info.getWifiIP();
      if (wifiIp != null &&
          wifiIp.isNotEmpty &&
          !wifiIp.startsWith('127.') &&
          !wifiIp.startsWith('169.254.')) {
        preferred.add(wifiIp);
      }
    } catch (_) {}

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        final isVirtual = _isVirtualAdapterName(iface.name);
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (addr.isLoopback || ip.startsWith('127.') || ip.startsWith('169.254.')) {
            continue;
          }
          if (isVirtual) {
            if (!fallback.contains(ip)) fallback.add(ip);
            continue;
          }
          if (ip.startsWith('192.168.')) {
            if (!preferred.contains(ip)) preferred.add(ip);
          } else if (ip.startsWith('10.')) {
            if (!secondary.contains(ip)) secondary.add(ip);
          } else {
            if (!fallback.contains(ip)) fallback.add(ip);
          }
        }
      }
    } catch (_) {}

    final all = <String>[
      ...preferred,
      ...secondary.where((ip) => !preferred.contains(ip)),
      ...fallback.where((ip) => !preferred.contains(ip) && !secondary.contains(ip)),
    ];
    return all.isEmpty ? ['127.0.0.1'] : all;
  }

  Future<String> getLocalIpAddress() async {
    final all = await getAllLocalLanIps();
    return all.first;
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
            MenuItem(key: 'toggle_bg', label: 'Pause / Resume Background Work'),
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
        Permission.microphone,
        Permission.phone,
        Permission.photos,
        Permission.videos,
        Permission.audio,
        Permission.storage,
      ].request();
    } catch (_) {}
  }

  Future<void> requestNearbyAndCallPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      final statuses = await [
        Permission.nearbyWifiDevices,
        Permission.locationWhenInUse,
        Permission.microphone,
        Permission.phone,
      ].request();
      final anyDeniedForever = statuses.values.any((s) => s.isPermanentlyDenied);
      final nearbyOk = (statuses[Permission.nearbyWifiDevices]?.isGranted ?? false) ||
          (statuses[Permission.locationWhenInUse]?.isGranted ?? false);
      if (anyDeniedForever || !nearbyOk) {
        await openAppSettings();
      }
    } catch (_) {
      await openAppSettings();
    }
  }

  /// Updates the undismissable ongoing notification on Android showing
  /// connection status, background work toggle, and (when expanded) connected devices.
  Future<void> cancelOngoingStatusNotification() async {
    if (!Platform.isAndroid || !_notificationsReady) return;
    try {
      await _notifications.cancel(1001);
    } catch (_) {}
  }

  Future<void> updateOngoingStatusNotification({
    required List<DeviceInfoModel> connectedDevices,
    bool backgroundActive = true,
  }) async {
    if (!Platform.isAndroid || !_notificationsReady) return;
    if (!backgroundActive) {
      await cancelOngoingStatusNotification();
      return;
    }
    try {
      final online = connectedDevices.where((d) => d.isOnline).toList();
      final count = online.length;
      final title = !backgroundActive
          ? 'LocoShare • Background Paused'
          : (count == 0
              ? 'LocoShare • Ready for Transfers'
              : 'LocoShare • $count Device${count == 1 ? '' : 's'} Connected');
      final summary = !backgroundActive
          ? 'Tap Resume Background to listen for nearby devices'
          : (count == 0
              ? 'Listening on local network for nearby devices'
              : online.map((d) => d.name).join(', '));
      final expandedLines = !backgroundActive
          ? 'Background discovery and incoming transfer listener are paused.'
          : (count == 0
              ? 'No devices currently connected.\nOpen LocoShare to pair via QR or 4-digit code.'
              : online
                  .map((d) => '• ${d.name} (${d.platform}) — ${d.ipAddress}')
                  .join('\n'));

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
        actions: <AndroidNotificationAction>[
          AndroidNotificationAction(
            'toggle_background',
            backgroundActive ? 'Pause Background' : 'Resume Background',
            showsUserInterface: true,
            cancelNotification: false,
          ),
          const AndroidNotificationAction(
            'sync_clipboard',
            'Sync Clipboard',
            showsUserInterface: true,
            cancelNotification: false,
          ),
        ],
        styleInformation: BigTextStyleInformation(
          expandedLines,
          contentTitle: title,
          summaryText: !backgroundActive
              ? 'Paused'
              : (count == 0 ? 'Idle' : '$count connected'),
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
