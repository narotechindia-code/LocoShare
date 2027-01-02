import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:window_manager/window_manager.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/network_service.dart';
import '../services/platform_service.dart';
import '../services/security_service.dart';
import '../services/win32_audio_service.dart';
import '../services/win32_native_service.dart';
import '../theme/loco_theme.dart';

class SidePopupNotice {
  final String id;
  final String title;
  final String body;
  final String kind; // call, file, clipboard, device, info
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const SidePopupNotice({
    required this.id,
    required this.title,
    required this.body,
    this.kind = 'info',
    this.primaryLabel,
    this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });
}

enum AppRoute {
  home,
  history,
  devices,
  hub,
  clipboard,
  settings,
  send,
  receive,
  deviceDetails,
  mediaBrowser,
  fileManager,
  transferStatus,
  notifications,
}

class ResultToastNotice {
  final String id;
  final String message;
  final bool isError;
  final bool isSuccess;
  const ResultToastNotice({
    required this.id,
    required this.message,
    this.isError = false,
    this.isSuccess = false,
  });
}

class AppState extends ChangeNotifier {
  final DatabaseService db = DatabaseService();
  late final SecurityService security;
  late final NetworkService network;
  final PlatformService platform = PlatformService();

  bool isInitialized = false;
  bool isExiting = false;
  bool permissionGatePassed = false;
  String loadingStatus = 'Initializing LocoShare...';

  bool get hasAllRequiredPermissions {
    if (Platform.isAndroid) {
      return (androidPermissions['allFiles'] == true) &&
          (androidPermissions['notificationListener'] == true) &&
          (androidPermissions['batteryOptimization'] == true) &&
          (androidPermissions['phone'] == true) &&
          (androidPermissions['answerPhoneCalls'] == true) &&
          (androidPermissions['callPhone'] == true) &&
          (androidPermissions['callLog'] == true) &&
          (androidPermissions['nearbyWifi'] == true) &&
          (androidPermissions['microphone'] == true) &&
          (androidPermissions['notifications'] == true) &&
          (androidPermissions['camera'] == true);
    }
    if (Platform.isWindows) {
      return (windowsPermissions['firewall'] == true) &&
          (windowsPermissions['microphone'] == true) &&
          (windowsPermissions['notifications'] == true) &&
          (windowsPermissions['startup'] == true);
    }
    return true;
  }

  void markPermissionGatePassed() {
    if (!hasAllRequiredPermissions) return;
    permissionGatePassed = true;
    notifyListeners();
  }

  AppRoute currentRoute = AppRoute.home;
  int navIndex = 0; // 0:Home, 1:History, 2:Devices, 3:Hub, 4:Clipboard, 5:Settings
  String? historyCategoryFilter; // null=All, Videos, Photos, Files, Sent, Received, Failed
  String mediaBrowserCategory = 'Videos';
  String? selectedDeviceId;
  String? activeTransferStatusId;
  TransferRecord? activeTransferFallback;
  final List<(AppRoute, int)> _routeHistory = [];
  String? oneClickNotice;

  late AppSettings settings;
  String localPlatform = 'Windows';
  String localDeviceType = 'Desktop';
  String localDeviceBrand = '';

  final Map<String, DeviceInfoModel> _devices = {};
  // Tracks latest UDP/LAN discovery metadata (IP, port, 4-digit PIN) even for
  // forgotten devices so re-pairing by PIN works instantaneously.
  final Map<String, DeviceInfoModel> _nearbyCache = {};
  final Set<String> _forgottenDeviceIds = {};
  final Set<String> _disconnectedDeviceIds = {};
  final Map<String, int> _pingMissCount = {};
  final Map<String, DateTime> _lastPopupByKey = {};
  int _presenceTick = 0;
  final List<TransferRecord> _history = [];
  final List<PendingTransferFile> _pendingFiles = [];
  final List<ClipboardEntry> _clipboardHistory = [];
  final Map<String, HubRecipientProgress> _hubProgress = {};

  // Active send transfer state
  bool isSending = false;
  bool _cancelSendRequested = false;
  double sendProgress = 0;
  double currentSpeedBps = 0;
  String sendStatusText = '';
  bool autoSendOnDrop = false;

  static const _shareChannel = MethodChannel('com.narotech.locoshare/share_intent');
  static const _liveMediaChannel = MethodChannel('com.narotech.locoshare/live_media');
  static const _permChannel = MethodChannel('com.narotech.locoshare/permissions');

  Map<String, bool> androidPermissions = {};
  Map<String, bool> windowsPermissions = {};
  ServerSocket? _winControlServer;

  // Clipboard monitoring
  Timer? _clipboardTimer;
  Timer? _presenceTimer;
  String _lastClipboardText = '';
  String _pendingClipboardText = '';
  int _lastWinClipSeq = -1;
  bool _ignoreNextClipboardChange = false;
  String clipboardStatusText = 'Ready';

  // Remote device live telemetry (battery health, SIM, carrier, ringer, DND)
  final Map<String, Map<String, dynamic>> remoteDeviceStatuses = {};

  // Duplicate call RINGING guard (BUG-001)
  String _lastRingPeerId = '';
  String _lastRingNumber = '';
  DateTime? _lastRingAt;

  // Screen Mirror & Remote Control
  DeviceInfoModel? activeScreenViewerPeer;
  DeviceInfoModel? activeScreenHostPeer;
  Uint8List? liveScreenFrame;
  String? lastScreenMirrorError;
  Timer? _screenCaptureTimer;

  bool get hasOngoingSession =>
      activeScreenHostPeer != null ||
      activeScreenViewerPeer != null ||
      activeCallPeer != null ||
      hasOngoingTransfer;

  // Popup action state (latest replyable notification / screenshot)
  String _latestPopupNotifKey = '';
  String _latestPopupOtp = '';
  String _latestScreenshotPeerId = '';
  String _latestScreenshotPath = '';
  Uint8List? _latestScreenshotThumb;

  // Phone Notifications (Active + History) & Active Phone Call Display
  final List<PhoneNotificationRecord> _phoneNotifications = [];
  String? alertsFilterDeviceId;
  ActivePhoneCall? activePhoneCall;
  // Built-in Windows Bluetooth Hands-Free (HFP) + WASAPI audio bridge
  List<BtPhoneInfo> btPhones = const [];
  String btHfpStatus = 'Not connected';
  String connectedBtPhoneName = '';
  bool btHfpConnected = false;
  bool btAudioActive = false;
  bool btAudioMuted = false;
  Future<bool> Function(DeviceInfoModel peer)? uiIncomingCallPrompt;
  List<PhoneNotificationRecord> get activePhoneNotifications =>
      _phoneNotifications.where((n) => n.isActive).toList();
  List<PhoneNotificationRecord> activeAlertsForDevice(String deviceId) =>
      _phoneNotifications.where((n) => n.isActive && n.peerId == deviceId).toList();
  List<PhoneNotificationRecord> get phoneNotificationHistory =>
      List.unmodifiable(_phoneNotifications);

  // Hands-Free Voice Call
  final Win32AudioService _winAudio = Win32AudioService();
  DeviceInfoModel? activeCallPeer;
  bool isCallMuted = false;
  DateTime? callStartedAt;

  // Side Pop-up Notifications
  final List<SidePopupNotice> sidePopups = [];
  final List<ResultToastNotice> topLeftToasts = [];
  DeviceInfoModel? incomingCallPeer;
  Completer<bool>? _incomingCallCompleter;
  bool backgroundWorkEnabled = true;
  bool backgroundDiscoveryEnabled = true;
  bool _networkPausedForBackground = false;
  bool _pendingCloseShutdown = false;

  bool get hasOngoingTransfer => isSending || activeTransfers.isNotEmpty;

  // Incoming prompts queued for UI
  Future<bool> Function(IncomingTransferPrompt)? uiIncomingTransferPrompt;
  Future<FileConflictAction> Function(FileConflictPrompt)? uiFileConflictPrompt;
  void Function(TransferRecord record)? uiIncomingAccepted;

  final Map<String, double> _transferSpeeds = {};

  void openTransferStatus(String transferId, {TransferRecord? fallbackRecord}) {
    _pushCurrentToHistory();
    activeTransferStatusId = transferId;
    activeTransferFallback = fallbackRecord;
    currentRoute = AppRoute.transferStatus;
    notifyListeners();
  }

  List<TransferRecord> get activeTransfers => _history
      .where((r) => r.status == TransferStatus.inProgress)
      .toList();

  int get activeTransferCount => activeTransfers.length;

  TransferRecord? findTransferById(String id) {
    for (final r in _history) {
      if (r.id == id) return r;
    }
    return null;
  }

  double speedForTransfer(String id) => _transferSpeeds[id] ?? currentSpeedBps;

  AppState() {
    security = SecurityService(db);
    network = NetworkService(security);
  }

  static int _compareDevicesStable(DeviceInfoModel a, DeviceInfoModel b) {
    final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (nameCmp != 0) return nameCmp;
    return a.id.compareTo(b.id);
  }

  List<DeviceInfoModel> get devices => _devices.values.where((d) => d.isPaired).toList()
    ..sort((a, b) {
      if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
      return _compareDevicesStable(a, b);
    });

  List<DeviceInfoModel> get connectedDevices =>
      _devices.values.where((d) => d.isPaired && d.isOnline).toList()
        ..sort(_compareDevicesStable);

  /// Nearby unpaired devices discovered on LAN (shown in Add Device -> Nearby,
  /// never falsely displayed as "Connected").
  List<DeviceInfoModel> get nearbyDevices => _nearbyCache.values
      .where((d) => !_devices.containsKey(d.id))
      .toList()
    ..sort(_compareDevicesStable);

  List<TransferRecord> get history => List.unmodifiable(_history);
  List<PendingTransferFile> get pendingFiles => List.unmodifiable(_pendingFiles);
  List<ClipboardEntry> get clipboardHistory => List.unmodifiable(_clipboardHistory);
  Map<String, HubRecipientProgress> get hubProgress => Map.unmodifiable(_hubProgress);

  DeviceInfoModel? get selectedDevice =>
      selectedDeviceId != null ? _devices[selectedDeviceId] : null;

  int get totalPendingBytes =>
      _pendingFiles.fold(0, (sum, f) => sum + f.size);

  Future<void> init({List<String> launchArgs = const []}) async {
    loadingStatus = 'Opening local database...';
    notifyListeners();
    await db.init();

    loadingStatus = 'Initializing secure identity...';
    notifyListeners();
    await security.init();

    loadingStatus = 'Loading preferences & paired devices...';
    notifyListeners();
    final (defaultName, plat, devType) = await platform.getLocalDeviceMetadata();
    localPlatform = plat;
    localDeviceType = devType;
    localDeviceBrand = await platform.getLocalDeviceBrandHint();
    final defaultReceive = await platform.getDefaultReceiveLocation();

    final saved = await db.loadSettingsMap();
    final savedPresetName = saved['theme_preset'];
    final savedAppearance = AppearanceMode.values.byName(saved['appearance'] ?? 'light');
    final initialPreset = savedPresetName != null
        ? LocoThemePreset.values.firstWhere(
            (e) => e.name == savedPresetName,
            orElse: () => savedAppearance == AppearanceMode.dark
                ? LocoThemePreset.githubDark
                : LocoThemePreset.goldenWhite,
          )
        : (savedAppearance == AppearanceMode.dark
            ? LocoThemePreset.githubDark
            : LocoThemePreset.goldenWhite);
    settings = AppSettings(
      deviceName: saved['device_name'] ?? defaultName,
      speedLimitBps: int.tryParse(saved['speed_limit_bps'] ?? '0') ?? 0,
      appearanceMode: savedAppearance,
      themePreset: initialPreset,
      accentColorValue: int.tryParse(saved['accent_color'] ?? '') ?? 0xFFFFD54F,
      clipboardSyncEnabled: saved['clipboard_sync'] == 'true',
      clipboardPermissionGranted: saved['clipboard_permission'] == 'true',
      clipboardPaused: saved['clipboard_paused'] == 'true',
      autoReceiveTrustedOnly: saved['auto_receive_trusted'] == 'true',
      showTransferNotifications: saved['show_notifications'] != 'false',
      receiveLocation: saved['receive_location'] ?? defaultReceive,
      fileConflictAction: FileConflictAction.values.byName(
        saved['file_conflict'] ?? 'ask',
      ),
      startOnBoot: saved['start_on_boot'] == 'true',
      minimizeToTray: saved['minimize_to_tray'] != 'false',
      oneClickShare: saved['one_click_share'] == 'true',
      showSidePopups: saved['show_side_popups'] != 'false',
      callHandoffEnabled: saved['call_handoff'] != 'false',
      notificationHandoffEnabled: saved['notification_handoff'] != 'false',
      notificationCooldownSeconds:
          int.tryParse(saved['notification_cooldown_sec'] ?? '0') ?? 0,
      defaultLaunchMode: LaunchMode.values.firstWhere(
        (m) => m.name == (saved['default_launch_mode'] ?? 'windowed'),
        orElse: () => LaunchMode.windowed,
      ),
      callRingtoneEnabled: saved['call_ringtone_enabled'] != 'false',
      defaultMicIndex: int.tryParse(saved['default_mic_index'] ?? '-1') ?? -1,
      defaultSpeakerIndex: int.tryParse(saved['default_speaker_index'] ?? '-1') ?? -1,
      mirrorTargetFps: int.tryParse(saved['mirror_target_fps'] ?? '60') ?? 60,
      mirrorMaxResolution: int.tryParse(saved['mirror_max_res'] ?? '720') ?? 720,
      mirrorAudioEnabled: saved['mirror_audio_enabled'] != 'false',
      language: saved['language'] ?? 'English',
    );
    backgroundWorkEnabled = saved['background_run_enabled'] != 'false';
    backgroundDiscoveryEnabled = saved['background_discovery_enabled'] != 'false';

    final paired = await db.loadPairedDevices();
    for (final d in paired) {
      // Never assume a saved device is online until confirmed by a live beacon/ping
      _devices[d.id] = d.copyWith(status: DeviceConnectionStatus.offline);
    }

    final hist = await db.loadHistory();
    _history
      ..clear()
      ..addAll(hist);

    await platform.initNotifications();
    platform.onToggleBackgroundRequested = toggleBackgroundWork;
    platform.onSyncClipboardRequested = () => checkClipboardOnForeground();
    platform.onCallNotificationAction = (action) {
      if (action == 'answer') {
        respondToIncomingCall(true);
      } else if (action == 'decline') {
        respondToIncomingCall(false);
      } else if (action == 'open' && incomingCallPeer != null) {
        notifyListeners();
      }
    };
    await platform.requestStartupMobilePermissions();
    if (Platform.isAndroid) {
      // Clean any orphaned temp cache copies from previous share/picker sessions
      unawaited(_liveMediaChannel.invokeMethod('clearTempShareCache').catchError((_) {}));
    }

    loadingStatus = 'Starting discovery & encrypted transfer engine...';
    notifyListeners();
    _wireNetworkCallbacks();
    final allIps = await platform.getAllLocalLanIps();
    await network.start(ip: allIps.first, allIps: allIps);
    _startPresenceReaper();
    await platform.updateOngoingStatusNotification(
      connectedDevices: devices,
      backgroundActive: backgroundWorkEnabled,
    );
    if (Platform.isAndroid) {
      try {
        await _liveMediaChannel.invokeMethod('setKeepAliveEnabled', backgroundWorkEnabled);
      } catch (_) {}
    }

    if (settings.clipboardSyncEnabled && settings.clipboardPermissionGranted) {
      _startClipboardMonitor();
    }

    if (Platform.isWindows) {
      Win32NativeService.setMirrorWindowCallbacks(
        onInput: (input) {
          final peer = activeScreenViewerPeer;
          if (peer == null) return;
          network.sendRemoteInput(peer.id, input);
        },
        onClosed: () {
          if (activeScreenViewerPeer != null) {
            stopScreenMirror();
          }
        },
      );
      try {
        await windowManager.ensureInitialized();
        await windowManager.setPreventClose(true);
        final desiredMode = settings.defaultLaunchMode;
        await windowManager.waitUntilReadyToShow(null, () async {
          if (desiredMode == LaunchMode.minimized) {
            await windowManager.show();
            await windowManager.minimize();
          } else if (desiredMode == LaunchMode.maximized) {
            await windowManager.show();
            await windowManager.maximize();
            await windowManager.focus();
          } else {
            await windowManager.show();
            await windowManager.focus();
          }
        });
      } catch (_) {}
    }

    autoSendOnDrop = saved['auto_send_on_drop'] == 'true';

    if (Platform.isAndroid) {
      _initShareIntentChannel();
      _initLiveMediaChannel();
      await refreshAndroidPermissions();
    } else if (Platform.isWindows) {
      _initWindowsCallControl();
      Win32NativeService.setDesktopPopupActionHandler((action, peerId, extra, notifKey) async {
        final peer = _devices[peerId];
        if (action == 'answer' || action == 'end') {
          if (peer != null) {
            network.sendPhoneCallAction(peer, action).catchError((_) {});
            Win32NativeService.hideCallPopup(peer.id);
            dismissSidePopup('phone_call_${peer.id}');
            if (action == 'end') {
              activePhoneCall = null;
              notifyListeners();
            }
          }
        } else if (action == 'copy_otp') {
          final code = extra.isNotEmpty ? extra : _latestPopupOtp;
          if (code.isNotEmpty) {
            await Clipboard.setData(ClipboardData(text: code));
          }
        } else if (action == 'reply') {
          final replyText = extra.trim();
          final keyToUse = notifKey.isNotEmpty ? notifKey : _latestPopupNotifKey;
          final target = peer ?? _devices.values.where((d) => d.isOnline).firstOrNull;
          if (target == null || replyText.isEmpty || keyToUse.isEmpty) {
            await Win32NativeService.updateDesktopPopupFeedback(
              ok: false,
              message: 'No active reply target',
            );
            return;
          }
          final res = await network.sendNotificationReply(target, keyToUse, replyText);
          await Win32NativeService.updateDesktopPopupFeedback(
            ok: res.ok,
            message: res.ok
                ? '\u2713 Reply sent'
                : (res.error.isNotEmpty ? res.error : 'Reply failed'),
          );
        } else if (action == 'copy_screenshot') {
          final target = _devices[_latestScreenshotPeerId] ?? peer;
          Uint8List? imgBytes = _latestScreenshotThumb;
          if (target != null && _latestScreenshotPath.isNotEmpty) {
            try {
              final pulled = await network.pullRemoteFile(target, _latestScreenshotPath);
              imgBytes = await pulled.readAsBytes();
            } catch (_) {}
          }
          if (imgBytes != null && imgBytes.isNotEmpty) {
            Win32NativeService.copyImageToClipboard(imgBytes);
          }
        } else if (action == 'save_screenshot') {
          final target = _devices[_latestScreenshotPeerId] ?? peer;
          if (target != null && _latestScreenshotPath.isNotEmpty) {
            try {
              final saved = await network.pullRemoteFile(target, _latestScreenshotPath);
              await Win32NativeService.showDesktopPopup(
                title: 'Screenshot Saved',
                body: p.basename(saved.path),
                appName: 'LocoShare',
                kind: 'device',
                accentRgb: settings.accentColorValue & 0xFFFFFF,
                isDark: settings.appearanceMode != AppearanceMode.light,
              );
            } catch (_) {}
          }
        }
      });
      await refreshWindowsPermissions();
      _initWindowsBtHfp();
    }

    if (launchArgs.isNotEmpty) {
      _consumeSharedPaths(launchArgs, fromShareSheet: false);
    }

    isInitialized = true;
    notifyListeners();
  }

  Future<void> setAutoSendOnDrop(bool value) async {
    autoSendOnDrop = value;
    await db.setSetting('auto_send_on_drop', value.toString());
    notifyListeners();
  }

  void _initShareIntentChannel() {
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFiles' && call.arguments is List) {
        _consumeSharedPaths((call.arguments as List).cast<String>(), fromShareSheet: true);
      }
    });
    _shareChannel.invokeMethod<List<dynamic>>('getHeadlessSharedFiles').then((headless) async {
      if (headless != null && headless.isNotEmpty) {
        await _handleHeadlessShare(headless.cast<String>());
        return;
      }
      final list = await _shareChannel.invokeMethod<List<dynamic>>('getInitialSharedFiles');
      if (list != null && list.isNotEmpty) {
        await _consumeSharedPaths(list.cast<String>(), fromShareSheet: true);
      }
    }).catchError((_) {});
  }

  Future<void> _handleHeadlessShare(List<String> paths) async {
    if (!settings.oneClickShare) {
      await _shareChannel.invokeMethod('openMainWithFiles');
      return;
    }

    final added = _pathsToPendingFiles(paths);
    if (added.isEmpty) {
      await _shareChannel.invokeMethod('headlessDone', 'No valid files to send.');
      return;
    }

    final whitelistedOnline = await _resolveOnlineWhitelisted();
    if (whitelistedOnline.isEmpty) {
      await _shareChannel.invokeMethod('openMainWithFiles');
      return;
    }

    addPendingFiles(added);
    final results = await sendPendingFilesTo(whitelistedOnline);
    final ok = results.where((r) => r.status == TransferStatus.completed).length;
    final names = whitelistedOnline.map((d) => d.name).join(', ');
    await _shareChannel.invokeMethod(
      'headlessDone',
      'LocoShare: Sent $ok/${results.length} file(s) to $names',
    );
  }

  List<PendingTransferFile> _pathsToPendingFiles(List<String> paths) {
    final added = <PendingTransferFile>[];
    final seen = <String>{};
    for (final path in paths) {
      if (!seen.add(path)) continue;
      final f = File(path);
      if (!f.existsSync()) continue;
      final name = p.basename(path);
      added.add(PendingTransferFile(
        id: const Uuid().v4(),
        name: name,
        path: path,
        size: f.lengthSync(),
        extension: p.extension(name).replaceFirst('.', ''),
      ));
    }
    return added;
  }

  Future<List<DeviceInfoModel>> _resolveOnlineWhitelisted() async {
    var whitelistedOnline = connectedDevices
        .where((d) => d.isOnline && d.isWhitelisted)
        .toList();
    if (whitelistedOnline.isEmpty) {
      final whitelisted = _devices.values.where((d) => d.isWhitelisted).toList();
      if (whitelisted.isNotEmpty) {
        await Future.wait(whitelisted.map((d) async {
          try {
            final updated = await network.pairWithHost(
              d.ipAddress,
              d.port,
              method: d.connectionMethod,
            );
            _devices[d.id] = updated.copyWith(isWhitelisted: true);
          } catch (_) {}
        }));
        if (!connectedDevices.any((d) => d.isOnline && d.isWhitelisted)) {
          await Future.delayed(const Duration(milliseconds: 1800));
        }
        whitelistedOnline = connectedDevices
            .where((d) => d.isOnline && d.isWhitelisted)
            .toList();
      }
    }
    return whitelistedOnline;
  }

  Future<void> _consumeSharedPaths(List<String> paths, {bool fromShareSheet = true}) async {
    final added = _pathsToPendingFiles(paths);
    if (added.isEmpty) return;

    if (fromShareSheet && settings.oneClickShare) {
      final whitelistedOnline = await _resolveOnlineWhitelisted();
      if (whitelistedOnline.isNotEmpty) {
        addPendingFiles(added);
        openSend();
        oneClickNotice =
            'One Click Share: Sending ${added.length} file(s) to ${whitelistedOnline.length} whitelisted device(s)...';
        notifyListeners();
        final results = await sendPendingFilesTo(whitelistedOnline);
        final ok = results.where((r) => r.status == TransferStatus.completed).length;
        oneClickNotice =
            'One Click Share: Sent $ok/${results.length} file(s) to whitelisted devices.';
        notifyListeners();
        return;
      } else {
        oneClickNotice =
            'One Click Share is enabled, but no whitelisted device is online. Select a recipient below.';
      }
    }

    openSend(preselected: added);
  }

  void _wireNetworkCallbacks() {
    network.getDeviceName = () => settings.deviceName;
    network.getPlatform = () => localPlatform;
    network.getDeviceType = () => localDeviceType;
    network.getDeviceBrand = () => localDeviceBrand;
    network.getReceiveLocation = () => settings.receiveLocation;
    network.getConflictAction = () => settings.fileConflictAction;
    network.isAutoReceiveTrustedOnly = () => settings.autoReceiveTrustedOnly;
    network.isDeviceTrusted = (id) =>
        (_devices[id]?.isTrusted ?? false) ||
        (_devices[id]?.isWhitelisted ?? false) ||
        (_devices[id]?.isPaired ?? false);
    network.isClipboardAllowedForDevice = (id) => _devices[id]?.clipboardAllowed ?? true;
    network.isClipboardSyncEnabled = () =>
        settings.clipboardSyncEnabled &&
        settings.clipboardPermissionGranted &&
        !settings.clipboardPaused;
    network.getSpeedLimitBps = () => settings.speedLimitBps;

    network.onDeviceDiscovered = (discovered) {
      _nearbyCache[discovered.id] = discovered;
      // NEVER auto-add an unpaired LAN beacon into "Connected Devices"!
      // Only already-paired devices (not forgotten/disconnected) transition online.
      final existing = _devices[discovered.id];
      if (existing == null || !existing.isPaired) {
        notifyListeners();
        return;
      }
      if (_forgottenDeviceIds.contains(discovered.id) ||
          _disconnectedDeviceIds.contains(discovered.id)) {
        return;
      }
      _devices[discovered.id] = existing.copyWith(
        name: discovered.name,
        ipAddress: discovered.ipAddress,
        port: discovered.port,
        fingerprint: discovered.fingerprint,
        discoveryCode: discovered.discoveryCode,
        brand: discovered.brand.isNotEmpty ? discovered.brand : existing.brand,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
      );
      notifyListeners();
      platform.updateOngoingStatusNotification(connectedDevices: connectedDevices);
    };

    network.onDisconnectRequested = (deviceId) async {
      final d = _devices[deviceId];
      if (d == null) return;
      _disconnectedDeviceIds.add(deviceId);
      final updated = d.copyWith(status: DeviceConnectionStatus.offline);
      _devices[deviceId] = updated;
      await db.upsertDevice(updated);
      notifyListeners();
      platform.updateOngoingStatusNotification(
        connectedDevices: connectedDevices,
        backgroundActive: backgroundWorkEnabled,
      );
    };

    network.onUnpairRequested = (deviceId) async {
      _forgottenDeviceIds.add(deviceId);
      _disconnectedDeviceIds.remove(deviceId);
      _devices.remove(deviceId);
      await db.deleteDevice(deviceId);
      if (selectedDeviceId == deviceId) {
        selectedDeviceId = null;
        if (currentRoute == AppRoute.deviceDetails) {
          currentRoute = AppRoute.devices;
        }
      }
      notifyListeners();
      platform.updateOngoingStatusNotification(
        connectedDevices: connectedDevices,
        backgroundActive: backgroundWorkEnabled,
      );
    };

    network.onDeviceOffline = (deviceId) {
      final d = _devices[deviceId];
      if (d == null) return;
      if (d.isPaired) {
        _devices[deviceId] = d.copyWith(status: DeviceConnectionStatus.offline);
      } else {
        _devices.remove(deviceId);
      }
      notifyListeners();
      platform.updateOngoingStatusNotification(
        connectedDevices: devices,
        backgroundActive: backgroundWorkEnabled,
      );
    };

    network.onDevicePaired = (paired) async {
      _forgottenDeviceIds.remove(paired.id);
      _disconnectedDeviceIds.remove(paired.id);
      _devices[paired.id] = paired;
      _nearbyCache[paired.id] = paired;
      await db.upsertDevice(paired);
      notifyListeners();
      platform.updateOngoingStatusNotification(connectedDevices: devices);
      if (settings.clipboardSyncEnabled &&
          settings.clipboardPermissionGranted &&
          _pendingClipboardText.isNotEmpty) {
        final pending = _pendingClipboardText;
        _pendingClipboardText = '';
        syncClipboardNow(pending).catchError((_) {});
      }
    };

    network.onIncomingTransferPrompt = (prompt) async {
      if (uiIncomingTransferPrompt != null) {
        return uiIncomingTransferPrompt!(prompt);
      }
      return false;
    };

    network.onFileConflictPrompt = (prompt) async {
      if (uiFileConflictPrompt != null) {
        return uiFileConflictPrompt!(prompt);
      }
      return FileConflictAction.rename;
    };

    network.onTransferSpeed = (transferId, speedBps) {
      _transferSpeeds[transferId] = speedBps;
    };

    network.onIncomingAccepted = (record) {
      uiIncomingAccepted?.call(record);
    };

    network.onTransferUpdated = (record) async {
      final idx = _history.indexWhere((r) => r.id == record.id);
      if (idx >= 0) {
        _history[idx] = record;
      } else {
        _history.insert(0, record);
      }
      if (record.status == TransferStatus.completed ||
          record.status == TransferStatus.failed ||
          record.status == TransferStatus.cancelled) {
        _transferSpeeds.remove(record.id);
        await db.upsertHistory(record);
        if (record.status == TransferStatus.completed) {
          if (Platform.isAndroid &&
              record.direction == TransferDirection.received &&
              record.filePath.isNotEmpty) {
            try {
              await _liveMediaChannel.invokeMethod('scanMediaFile', record.filePath);
            } catch (_) {}
          }
          await platform.showNotification(
            title: 'File Received',
            body: '${record.fileName} (${formatBytes(record.fileSize)}) from ${record.peerDeviceName}',
            enabled: settings.showTransferNotifications,
          );
        }
        if (_pendingCloseShutdown && !backgroundWorkEnabled && !hasOngoingTransfer) {
          unawaited(_performBackgroundShutdownNow());
        }
      }
      notifyListeners();
    };

    network.onClipboardReceived = (senderName, text) async {
      _ignoreNextClipboardChange = true;
      _lastClipboardText = text;
      await Clipboard.setData(ClipboardData(text: text));
      if (Platform.isWindows) {
        _lastWinClipSeq = Win32NativeService.getClipboardSequenceNumber();
      }
      _clipboardHistory.insert(
        0,
        ClipboardEntry(
          id: const Uuid().v4(),
          content: text,
          timestamp: DateTime.now(),
          sourceDeviceName: senderName,
          isIncoming: true,
        ),
      );
      if (_clipboardHistory.length > 30) {
        _clipboardHistory.removeLast();
      }
      clipboardStatusText = 'Received clipboard from $senderName';
      pushSidePopup(SidePopupNotice(
        id: const Uuid().v4(),
        title: 'Clipboard from $senderName',
        body: text.length > 80 ? '${text.substring(0, 80)}...' : text,
        kind: 'clipboard',
      ));
      notifyListeners();
    };

    network.onScreenFrameReceived = (peer, jpegBytes) {
      liveScreenFrame = jpegBytes;
      if (Platform.isWindows) {
        Win32NativeService.updateMirrorFrame(jpegBytes);
      } else {
        notifyListeners();
      }
    };

    String? lastHostScreenErr;
    network.getLastScreenShareError = () => lastHostScreenErr;

    network.onScreenShareRequested = (peer, maxFps, maxRes) async {
      lastHostScreenErr = null;
      if (Platform.isAndroid) {
        final ok = await _liveMediaChannel.invokeMethod<bool>('startScreenCapture', {
              'maxFps': maxFps,
              'maxRes': maxRes,
            }) ??
            false;
        if (!ok) {
          try {
            lastHostScreenErr =
                await _liveMediaChannel.invokeMethod<String>('getLastScreenCaptureError');
          } catch (_) {}
        } else {
          activeScreenHostPeer = peer;
        }
        notifyListeners();
        return ok;
      }
      activeScreenHostPeer = peer;
      notifyListeners();
      return Platform.isWindows;
    };

    network.onScreenLockStateChanged = (peer, locked) {
      if (Platform.isWindows && activeScreenViewerPeer?.id == peer.id) {
        Win32NativeService.setMirrorLocked(locked);
      }
    };

    network.onScreenShareStarted = (peer) {
      if (Platform.isWindows) {
        _startWindowsScreenLoop(peer);
      }
    };

    DateTime? lastRemoteErrSent;
    network.onRemoteInputReceived = (peer, event) async {
      if (Platform.isAndroid) {
        try {
          final res = await _liveMediaChannel.invokeMethod<dynamic>('dispatchRemoteInput', event);
          if (res is Map && res['ok'] != true) {
            final err = (res['error'] as String?) ?? '';
            final now = DateTime.now();
            if (err.isNotEmpty &&
                (lastRemoteErrSent == null ||
                    now.difference(lastRemoteErrSent!).inSeconds >= 4)) {
              lastRemoteErrSent = now;
              unawaited(network.sendRemoteInputError(peer.id, err));
            }
          }
        } catch (_) {}
        return;
      }
      if (!Platform.isWindows) return;
      final kind = event['inputKind'] as String? ?? '';
      if (kind == 'mouse') {
        Win32NativeService.injectRemoteMouse(
          normX: (event['x'] as num?)?.toDouble() ?? 0.5,
          normY: (event['y'] as num?)?.toDouble() ?? 0.5,
          action: (event['action'] as String?) ?? 'move',
        );
      } else if (kind == 'key') {
        Win32NativeService.injectRemoteKey(
          virtualKey: event['vk'] as int?,
          character: event['char'] as String?,
        );
      }
    };

    network.onRemoteInputError = (peer, error) {
      showResultToast('${peer.name}: $error', isError: true);
    };

    network.onScreenShareStopped = (peer) {
      if (activeScreenViewerPeer?.id == peer.id) {
        activeScreenViewerPeer = null;
        liveScreenFrame = null;
        if (Platform.isWindows) Win32NativeService.closeMirrorWindow();
      }
      if (activeScreenHostPeer?.id == peer.id) {
        _stopHostingScreen();
      }
      notifyListeners();
    };

    network.onIncomingCall = (peer) async {
      if (!settings.callHandoffEnabled) return false;
      final completer = Completer<bool>();
      _incomingCallCompleter = completer;
      incomingCallPeer = peer;
      notifyListeners();

      if (Platform.isAndroid) {
        await platform.showIncomingCallNotification(
          callerName: peer.name,
          playSound: settings.callRingtoneEnabled,
        );
        if (settings.callRingtoneEnabled) {
          _liveMediaChannel.invokeMethod('startIncomingRingtone').catchError((_) {});
        }
      }

      if (uiIncomingCallPrompt != null) {
        uiIncomingCallPrompt!(peer).then((res) {
          if (!completer.isCompleted) completer.complete(res);
        }).catchError((_) {
          if (!completer.isCompleted) completer.complete(false);
        });
      }

      final accepted = await completer.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => false,
      );
      _incomingCallCompleter = null;
      incomingCallPeer = null;
      if (Platform.isAndroid) {
        _liveMediaChannel.invokeMethod('stopIncomingRingtone').catchError((_) {});
        await platform.cancelIncomingCallNotification();
      }
      notifyListeners();
      if (accepted) {
        await _beginCallAudio(peer);
      }
      return accepted;
    };

    network.onCallAudioReceived = (peer, pcm) {
      if (activeCallPeer == null) return;
      if (Platform.isWindows) {
        _winAudio.playPcmChunk(pcm);
      } else if (Platform.isAndroid) {
        _liveMediaChannel.invokeMethod('playCallAudio', pcm).catchError((_) {});
      }
    };

    network.onCallEnded = (peer) {
      _stopCallAudio();
    };

    network.onDialPhoneRequested = (number) async {
      if (!Platform.isAndroid) return false;
      return await _liveMediaChannel.invokeMethod<bool>('dialPhoneNumber', number) ?? false;
    };

    network.onRemoteNotification = (
      peer,
      title,
      body,
      senderName, {
      String pkg = '',
      String appName = '',
      String appIconBase64 = '',
      String notifKey = '',
      bool canReply = false,
      int timestampMs = 0,
    }) {
      if (!settings.notificationHandoffEnabled) return;
      // BUG-001 belt-and-suspenders guard: ignore dialer/incallui/phone duplicates while call popup is active
      final pkgLower = pkg.toLowerCase();
      final isDialerAlert = pkgLower.contains('dialer') ||
          pkgLower.contains('telecom') ||
          pkgLower.contains('incallui') ||
          pkgLower.contains('callui') ||
          pkgLower == 'com.android.phone';
      if (isDialerAlert && activePhoneCall != null && activePhoneCall!.peerId == peer.id) {
        return;
      }
      final otp = _extractOtpCode('$title $body');
      _latestPopupOtp = otp;
      if (notifKey.isNotEmpty) _latestPopupNotifKey = notifKey;
      final displayApp = appName.isNotEmpty ? '$appName • $senderName' : senderName;

      // Record in Active + History (dedupe/update by notifKey when active)
      final record = PhoneNotificationRecord(
        id: const Uuid().v4(),
        notifKey: notifKey,
        peerId: peer.id,
        peerName: senderName,
        pkg: pkg,
        appName: appName,
        title: title,
        body: body,
        otpCode: otp,
        canReply: canReply && notifKey.isNotEmpty,
        isActive: true,
        timestamp: timestampMs > 0
            ? DateTime.fromMillisecondsSinceEpoch(timestampMs)
            : DateTime.now(),
        appIconBase64: appIconBase64,
      );
      if (notifKey.isNotEmpty) {
        _phoneNotifications.removeWhere((n) => n.isActive && n.notifKey == notifKey && n.peerId == peer.id);
      }
      _phoneNotifications.insert(0, record);
      if (_phoneNotifications.length > 150) {
        _phoneNotifications.removeRange(150, _phoneNotifications.length);
      }
      notifyListeners();

      Uint8List? iconBytes;
      if (appIconBase64.isNotEmpty) {
        try {
          iconBytes = base64Decode(appIconBase64);
        } catch (_) {}
      }

      if (Platform.isWindows) {
        final cooldown = settings.notificationCooldownSeconds;
        if (cooldown > 0) {
          final ck = '${peer.id}|$displayApp|$title';
          final last = _lastPopupByKey[ck];
          if (last != null && DateTime.now().difference(last).inSeconds < cooldown) {
            return;
          }
          _lastPopupByKey[ck] = DateTime.now();
        }
        Win32NativeService.showDesktopPopup(
          title: title,
          body: body,
          kind: 'notification',
          callPeerId: peer.id,
          appName: displayApp,
          otpCode: otp,
          canReply: canReply && notifKey.isNotEmpty,
          notifKey: notifKey,
          appIconBytes: iconBytes,
          accentRgb: settings.accentColorValue & 0xFFFFFF,
          isDark: _resolvedIsDark,
        );
        return;
      }
      pushSidePopup(SidePopupNotice(
        id: const Uuid().v4(),
        title: '$displayApp • $title',
        body: body,
        kind: 'device',
      ));
    };

    network.onRemoteNotificationRemoved = (peer, notifKey) {
      var changed = false;
      for (var i = 0; i < _phoneNotifications.length; i++) {
        final n = _phoneNotifications[i];
        if (n.isActive && n.peerId == peer.id && n.notifKey == notifKey) {
          _phoneNotifications[i] = n.copyWith(isActive: false);
          changed = true;
        }
      }
      if (changed) notifyListeners();
    };

    network.onGetActiveNotificationsRequested = () async {
      if (!Platform.isAndroid) return <Map<String, dynamic>>[];
      try {
        final raw = await _liveMediaChannel.invokeMethod<List<dynamic>>('getActiveNotifications');
        if (raw == null) return <Map<String, dynamic>>[];
        return raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      } catch (_) {
        return <Map<String, dynamic>>[];
      }
    };

    network.onDismissNotificationRequested = (notifKey) async {
      if (!Platform.isAndroid || notifKey.isEmpty) return false;
      try {
        return await _liveMediaChannel.invokeMethod<bool>('dismissNotification', notifKey) ?? false;
      } catch (_) {
        return false;
      }
    };

    network.onGetDeviceStatusRequested = () async {
      if (!Platform.isAndroid) return <String, dynamic>{};
      try {
        final raw = await _liveMediaChannel.invokeMethod<Map<dynamic, dynamic>>('getDeviceStatus');
        return raw != null ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      } catch (_) {
        return <String, dynamic>{};
      }
    };

    network.onSetRingerModeRequested = (mode) async {
      if (!Platform.isAndroid) return (ok: false, error: 'Android only');
      try {
        final raw = await _liveMediaChannel.invokeMethod<Map<dynamic, dynamic>>('setRingerMode', mode);
        if (raw != null) {
          return (ok: raw['ok'] == true, error: (raw['error'] as String?) ?? '');
        }
        return (ok: false, error: 'No response from phone');
      } catch (e) {
        return (ok: false, error: e.toString());
      }
    };

    network.onSetCallSpeakerRequested = (on) async {
      if (!Platform.isAndroid) return false;
      try {
        return await _liveMediaChannel.invokeMethod<bool>('setCallSpeakerphone', on) ?? false;
      } catch (_) {
        return false;
      }
    };

    network.onOpenSystemPanelRequested = (panel) async {
      if (!Platform.isAndroid) return false;
      try {
        return await _liveMediaChannel.invokeMethod<bool>('openSystemPanel', panel) ?? false;
      } catch (_) {
        return false;
      }
    };

    network.onNotificationReplyRequested = (notifKey, replyText) async {
      if (!Platform.isAndroid) return (ok: false, error: 'Replies only supported on Android');
      try {
        final res = await _liveMediaChannel.invokeMethod<Map<dynamic, dynamic>>('replyToNotification', {
          'notifKey': notifKey,
          'replyText': replyText,
        });
        if (res == null) return (ok: false, error: 'No response from Android notification service');
        return (
          ok: res['ok'] == true,
          error: (res['error'] as String?) ?? '',
        );
      } catch (e) {
        return (ok: false, error: e.toString());
      }
    };

    network.onScreenshotTaken = (peer, remotePath, fileName, thumbBase64) async {
      if (!settings.notificationHandoffEnabled) return;
      Uint8List? thumbBytes;
      if (thumbBase64.isNotEmpty) {
        try {
          thumbBytes = base64Decode(thumbBase64);
        } catch (_) {}
      }
      _latestScreenshotPeerId = peer.id;
      _latestScreenshotPath = remotePath;
      _latestScreenshotThumb = thumbBytes;
      if (Platform.isWindows) {
        await Win32NativeService.showDesktopPopup(
          title: fileName,
          body: 'New screenshot from ${peer.name}',
          kind: 'screenshot',
          callPeerId: peer.id,
          appName: 'Screenshot • ${peer.name}',
          thumbnailBytes: thumbBytes,
          accentRgb: settings.accentColorValue & 0xFFFFFF,
          isDark: settings.appearanceMode != AppearanceMode.light,
        );
      }
    };

    network.onRemotePhoneCallState = (peer, number, callState) {
      if (!settings.callHandoffEnabled) return;
      if (callState == 'RINGING') {
        final now = DateTime.now();
        final isDupRing = _lastRingPeerId == peer.id &&
            _lastRingAt != null &&
            now.difference(_lastRingAt!).inSeconds < 4 &&
            (number == _lastRingNumber ||
                (number == 'Incoming Call' && _lastRingNumber.isNotEmpty && _lastRingNumber != 'Incoming Call'));
        if (isDupRing) return;
        _lastRingPeerId = peer.id;
        _lastRingNumber = number;
        _lastRingAt = now;

        activePhoneCall = ActivePhoneCall(
          peerId: peer.id,
          peerName: peer.name,
          number: number,
          status: 'Ringing',
          startedAt: DateTime.now(),
          isOutgoing: false,
        );
        notifyListeners();
        if (Platform.isWindows) {
          Win32NativeService.startBtAudioBridge(
            connectedBtPhoneName.isNotEmpty ? connectedBtPhoneName : peer.name,
          ).catchError((_) => (ok: false, status: ''));
        }
        final pid = 'phone_call_${peer.id}';
        pushSidePopup(
          SidePopupNotice(
            id: pid,
            title: 'Phone Call • ${peer.name}',
            body: 'Incoming call from $number',
            kind: 'call',
            primaryLabel: 'Answer on Phone',
            onPrimary: () {
              dismissSidePopup(pid);
              network.sendPhoneCallAction(peer, 'answer').catchError((_) {});
            },
            secondaryLabel: 'Decline',
            onSecondary: () {
              dismissSidePopup(pid);
              network.sendPhoneCallAction(peer, 'end').catchError((_) {});
            },
          ),
          forceShow: true,
        );
      } else if (callState == 'OFFHOOK') {
        _lastRingAt = null;
        activePhoneCall = ActivePhoneCall(
          peerId: peer.id,
          peerName: peer.name,
          number: number.isNotEmpty ? number : (activePhoneCall?.number ?? 'Active Call'),
          status: 'Active on Phone',
          startedAt: activePhoneCall?.startedAt ?? DateTime.now(),
          isOutgoing: activePhoneCall?.isOutgoing ?? false,
        );
        dismissSidePopup('phone_call_${peer.id}');
        if (Platform.isWindows) {
          Win32NativeService.hideCallPopup(peer.id);
          if (!btAudioActive) {
            Win32NativeService.startBtAudioBridge(
              connectedBtPhoneName.isNotEmpty ? connectedBtPhoneName : peer.name,
            ).catchError((_) => (ok: false, status: ''));
          }
        }
        notifyListeners();
      } else {
        activePhoneCall = null;
        if (Platform.isWindows) {
          Win32NativeService.hideCallPopup(peer.id);
          Win32NativeService.stopBtAudioBridge();
        }
        dismissSidePopup('phone_call_${peer.id}');
        notifyListeners();
      }
    };

    network.onPhoneCallActionRequested = (action) async {
      if (!Platform.isAndroid) return;
      if (action == 'answer') {
        await _liveMediaChannel.invokeMethod('answerPhoneCall').catchError((_) {});
      } else if (action == 'end') {
        await _liveMediaChannel.invokeMethod('endPhoneCall').catchError((_) {});
      }
    };
  }

  // Navigation
  void _pushCurrentToHistory() {
    if (_routeHistory.isEmpty || _routeHistory.last != (currentRoute, navIndex)) {
      _routeHistory.add((currentRoute, navIndex));
      if (_routeHistory.length > 20) _routeHistory.removeAt(0);
    }
  }

  void navigateToTab(int index, {String? historyFilter, bool recordHistory = true}) {
    if (recordHistory && (navIndex != index || currentRoute != AppRoute.home)) {
      _pushCurrentToHistory();
    }
    navIndex = index;
    historyCategoryFilter = historyFilter;
    switch (index) {
      case 0:
        currentRoute = AppRoute.home;
      case 1:
        currentRoute = AppRoute.history;
      case 2:
        currentRoute = AppRoute.devices;
      case 3:
        currentRoute = AppRoute.hub;
      case 4:
        currentRoute = AppRoute.clipboard;
      case 5:
        currentRoute = AppRoute.settings;
    }
    notifyListeners();
  }

  void openSend({List<PendingTransferFile>? preselected}) {
    _pushCurrentToHistory();
    if (preselected != null) {
      _pendingFiles.addAll(preselected);
    }
    currentRoute = AppRoute.send;
    notifyListeners();
  }

  void openReceive() {
    _pushCurrentToHistory();
    currentRoute = AppRoute.receive;
    notifyListeners();
  }

  void openDeviceDetails(String deviceId) {
    _pushCurrentToHistory();
    selectedDeviceId = deviceId;
    currentRoute = AppRoute.deviceDetails;
    notifyListeners();
  }

  void openMediaBrowser(String category) {
    _pushCurrentToHistory();
    mediaBrowserCategory = category;
    currentRoute = AppRoute.mediaBrowser;
    notifyListeners();
  }

  void openFileManager() {
    _pushCurrentToHistory();
    currentRoute = AppRoute.fileManager;
    notifyListeners();
  }

  void openNotifications({String? deviceId}) {
    _pushCurrentToHistory();
    alertsFilterDeviceId = deviceId;
    currentRoute = AppRoute.notifications;
    notifyListeners();
  }

  void setAlertsFilterDevice(String? deviceId) {
    alertsFilterDeviceId = deviceId;
    notifyListeners();
  }

  Future<void> updateThemePreset(LocoThemePreset preset) async {
    final mode = preset.isDark ? AppearanceMode.dark : AppearanceMode.light;
    settings = settings.copyWith(themePreset: preset, appearanceMode: mode);
    await db.setSetting('theme_preset', preset.name);
    await db.setSetting('appearance', mode.name);
    notifyListeners();
  }

  Future<void> openFolder(String filePath) async {
    final dir = p.dirname(filePath);
    if (Platform.isWindows) {
      await Process.run('explorer.exe', [dir]);
      return;
    }
    if (Platform.isAndroid) {
      try {
        await _liveMediaChannel.invokeMethod<bool>('openFolder', dir);
        return;
      } catch (_) {}
    }
  }

  Future<void> refreshRemoteDeviceStatus(DeviceInfoModel peer, {bool showErrors = false}) async {
    if (!peer.isOnline || peer.platform.toLowerCase() != 'android') return;
    try {
      final st = await network.fetchRemoteDeviceStatus(peer);
      if (st.isNotEmpty) {
        remoteDeviceStatuses[peer.id] = st;
        notifyListeners();
      } else if (showErrors) {
        showResultToast(
          'Update LocoShare on ${peer.name} to enable live status & controls.',
          isError: true,
        );
      }
    } catch (e) {
      if (showErrors) {
        showResultToast('Could not read status from ${peer.name}: $e', isError: true);
      }
    }
  }

  Future<bool> dismissRemoteNotification(DeviceInfoModel peer, String notifKey) async {
    if (notifKey.isEmpty) return false;
    var ok = false;
    try {
      ok = await network.dismissRemoteNotification(peer, notifKey);
    } catch (_) {}
    for (var i = 0; i < _phoneNotifications.length; i++) {
      final n = _phoneNotifications[i];
      if (n.isActive && n.peerId == peer.id && n.notifKey == notifKey) {
        _phoneNotifications[i] = n.copyWith(isActive: false);
      }
    }
    notifyListeners();
    return ok;
  }

  Future<void> setRemoteRingerMode(DeviceInfoModel peer, String mode) async {
    try {
      final res = await network.setRemoteRingerMode(peer, mode);
      if (res.ok) {
        await refreshRemoteDeviceStatus(peer);
        showResultToast('Updated sound mode on ${peer.name}', isSuccess: true);
      } else {
        showResultToast(
          res.error.isNotEmpty
              ? res.error
              : 'Update LocoShare on ${peer.name} to control sound mode.',
          isError: true,
        );
      }
    } catch (e) {
      showResultToast('Sound mode control failed: $e', isError: true);
    }
  }

  Future<void> setRemoteCallSpeaker(DeviceInfoModel peer, bool on) async {
    try {
      final ok = await network.setRemoteCallSpeaker(peer, on);
      if (ok) {
        final cur = Map<String, dynamic>.from(remoteDeviceStatuses[peer.id] ?? {});
        cur['speakerphoneOn'] = on;
        remoteDeviceStatuses[peer.id] = cur;
        notifyListeners();
        showResultToast(on ? 'Phone audio routed to Speaker' : 'Phone audio routed to Earpiece',
            isSuccess: true);
      } else {
        showResultToast(
          'Update LocoShare on ${peer.name} to toggle Speaker/Earpiece.',
          isError: true,
        );
      }
    } catch (e) {
      showResultToast('Could not switch audio output: $e', isError: true);
    }
  }

  Future<void> openRemoteSystemPanel(DeviceInfoModel peer, String panel) async {
    try {
      final ok = await network.openRemoteSystemPanel(peer, panel);
      showResultToast(
        ok
            ? 'Opened ${panel.toUpperCase()} panel on ${peer.name}'
            : 'Update LocoShare on ${peer.name} to open system panels remotely.',
        isSuccess: ok,
        isError: !ok,
      );
    } catch (e) {
      showResultToast('Failed to open panel on ${peer.name}: $e', isError: true);
    }
  }

  Future<void> syncActiveNotificationsFromConnectedDevices() async {
    final peers = connectedDevices.where((d) => d.isOnline).toList();
    if (peers.isEmpty) return;
    for (final peer in peers) {
      try {
        final items = await network.fetchActiveNotifications(peer);
        // Mark previous active items from this peer inactive, then refresh with live set
        final seenKeys = <String>{};
        for (final m in items) {
          final nKey = (m['notifKey'] as String?) ?? '';
          if (nKey.isNotEmpty) seenKeys.add(nKey);
          final title = (m['title'] as String?) ?? peer.name;
          final body = (m['text'] as String?) ?? (m['body'] as String?) ?? '';
          final appName = (m['appName'] as String?) ?? '';
          final pkg = (m['pkg'] as String?) ?? '';
          final iconB64 = (m['appIconBase64'] as String?) ?? '';
          final canReply = m['canReply'] == true;
          final ts = (m['timestampMs'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
          final otp = _extractOtpCode('$title $body');
          final rec = PhoneNotificationRecord(
            id: const Uuid().v4(),
            notifKey: nKey,
            peerId: peer.id,
            peerName: peer.name,
            pkg: pkg,
            appName: appName,
            title: title,
            body: body,
            otpCode: otp,
            canReply: canReply && nKey.isNotEmpty,
            isActive: true,
            timestamp: DateTime.fromMillisecondsSinceEpoch(ts),
            appIconBase64: iconB64,
          );
          if (nKey.isNotEmpty) {
            _phoneNotifications.removeWhere(
                (n) => n.isActive && n.peerId == peer.id && n.notifKey == nKey);
          }
          _phoneNotifications.insert(0, rec);
        }
        for (var i = 0; i < _phoneNotifications.length; i++) {
          final n = _phoneNotifications[i];
          if (n.isActive && n.peerId == peer.id && !seenKeys.contains(n.notifKey)) {
            _phoneNotifications[i] = n.copyWith(isActive: false);
          }
        }
        _phoneNotifications.sort((a, b) => b.timestamp.compareTo(a.timestamp));
        if (_phoneNotifications.length > 150) {
          _phoneNotifications.removeRange(150, _phoneNotifications.length);
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<({bool ok, String error})> replyToPhoneNotification(
    PhoneNotificationRecord record,
    String replyText,
  ) async {
    final peer = _devices[record.peerId];
    if (peer == null || !peer.isOnline) {
      return (ok: false, error: 'Device is offline');
    }
    return network.sendNotificationReply(peer, record.notifKey, replyText);
  }

  void dismissPhoneNotification(String id) {
    final idx = _phoneNotifications.indexWhere((n) => n.id == id);
    if (idx >= 0) {
      _phoneNotifications[idx] = _phoneNotifications[idx].copyWith(isActive: false);
      notifyListeners();
    }
  }

  void clearPhoneNotificationHistory() {
    _phoneNotifications.clear();
    notifyListeners();
  }

  void goBackToTab() {
    if (_routeHistory.isNotEmpty) {
      final (prevRoute, prevIdx) = _routeHistory.removeLast();
      currentRoute = prevRoute;
      navIndex = prevIdx;
      notifyListeners();
    } else {
      navigateToTab(0, recordHistory: false);
    }
  }

  // Pending files
  void addPendingFiles(List<PendingTransferFile> files) {
    for (final f in files) {
      if (!_pendingFiles.any((existing) => existing.path == f.path)) {
        _pendingFiles.add(f);
      }
    }
    notifyListeners();
  }

  void removePendingFile(String id) {
    _pendingFiles.removeWhere((f) => f.id == id);
    notifyListeners();
  }

  void clearPendingFiles() {
    _pendingFiles.clear();
    notifyListeners();
  }

  // Discovery & Pairing
  DeviceInfoModel? findByDiscoveryCode(String code) {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return null;
    for (final d in _devices.values) {
      if (d.discoveryCode == trimmed) return d;
    }
    for (final d in _nearbyCache.values) {
      if (d.discoveryCode == trimmed) return d;
    }
    return null;
  }

  /// Resolves a 4-digit PIN reliably: checks cache first, sends a fresh UDP
  /// discovery burst, and falls back to a fast parallel TCP `/24` subnet scan
  /// if UDP multicast/broadcast is blocked or the device was just forgotten.
  Future<DeviceInfoModel?> resolveDeviceByDiscoveryCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.length != 4) return null;
    final cached = findByDiscoveryCode(trimmed);
    if (cached != null) return cached;

    network.triggerDiscoveryBurst();
    await Future<void>.delayed(const Duration(milliseconds: 650));
    final afterBurst = findByDiscoveryCode(trimmed);
    if (afterBurst != null) return afterBurst;

    return network.scanLanForDiscoveryCode(trimmed);
  }

  Future<DeviceInfoModel> connectAndPair({
    required String ip,
    required int port,
    String method = 'Manual IP',
  }) async {
    final paired = await network.pairWithHost(ip, port, method: method);
    _forgottenDeviceIds.remove(paired.id);
    _disconnectedDeviceIds.remove(paired.id);
    _devices[paired.id] = paired;
    _nearbyCache[paired.id] = paired;
    await db.upsertDevice(paired);
    notifyListeners();
    platform.updateOngoingStatusNotification(connectedDevices: devices);
    return paired;
  }

  Future<DeviceInfoModel> connectFromQrPayload(String rawJson) async {
    final map = jsonDecode(rawJson) as Map<String, dynamic>;
    if (map['app'] != 'locoshare') {
      throw const FormatException('Not a valid LocoShare QR code');
    }
    final ip = map['ip'] as String;
    final port = map['port'] as int;
    return connectAndPair(ip: ip, port: port, method: 'QR Code');
  }

  Future<void> reconnectDevice(String deviceId) async {
    final dev = _devices[deviceId];
    if (dev == null) return;
    _disconnectedDeviceIds.remove(deviceId);
    _forgottenDeviceIds.remove(deviceId);
    _devices[deviceId] = dev.copyWith(status: DeviceConnectionStatus.connecting);
    notifyListeners();
    try {
      final updated = await network.pairWithHost(
        dev.ipAddress,
        dev.port,
        method: dev.connectionMethod,
      );
      _devices[deviceId] = updated;
      await db.upsertDevice(updated);
    } catch (_) {
      _devices[deviceId] = dev.copyWith(status: DeviceConnectionStatus.failed);
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  Future<void> disconnectDevice(String deviceId) async {
    final dev = _devices[deviceId];
    if (dev == null) return;
    _disconnectedDeviceIds.add(deviceId);
    final updated = dev.copyWith(status: DeviceConnectionStatus.offline);
    _devices[deviceId] = updated;
    await db.upsertDevice(updated);
    notifyListeners();
    platform.updateOngoingStatusNotification(connectedDevices: connectedDevices);
    await network.sendDisconnect(dev).catchError((_) {});
  }

  Future<void> forgetDevice(String deviceId) async {
    final dev = _devices[deviceId] ?? _nearbyCache[deviceId];
    _forgottenDeviceIds.add(deviceId);
    _disconnectedDeviceIds.remove(deviceId);
    _devices.remove(deviceId);
    await db.deleteDevice(deviceId);
    if (selectedDeviceId == deviceId) {
      selectedDeviceId = null;
      currentRoute = AppRoute.devices;
    }
    notifyListeners();
    platform.updateOngoingStatusNotification(connectedDevices: devices);
    // Symmetrically notify the peer so it immediately drops our "Connected" status too
    if (dev != null) {
      await network.sendUnpair(dev).catchError((_) {});
    }
  }

  Future<void> toggleDeviceClipboardAllowed(String deviceId, bool allowed) async {
    final dev = _devices[deviceId];
    if (dev == null) return;
    final updated = dev.copyWith(clipboardAllowed: allowed);
    _devices[deviceId] = updated;
    await db.upsertDevice(updated);
    notifyListeners();
  }

  Future<void> toggleDeviceTrusted(String deviceId, bool trusted) async {
    final dev = _devices[deviceId];
    if (dev == null) return;
    final updated = dev.copyWith(isTrusted: trusted);
    _devices[deviceId] = updated;
    await db.upsertDevice(updated);
    notifyListeners();
  }

  Future<void> refreshAndroidPermissions() async {
    if (!Platform.isAndroid) return;
    try {
      final raw = await _permChannel.invokeMethod<Map<dynamic, dynamic>>('getPermissionStatus');
      if (raw != null) {
        androidPermissions = raw.map((k, v) => MapEntry(k.toString(), v == true));
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> requestAllAndroidRuntimePermissions() async {
    if (!Platform.isAndroid) return;
    try {
      final raw = await _permChannel.invokeMethod<Map<dynamic, dynamic>>('requestAllRuntimePermissions');
      if (raw != null) {
        androidPermissions = raw.map((k, v) => MapEntry(k.toString(), v == true));
        notifyListeners();
      }
      final allOk = (androidPermissions['nearbyWifi'] == true) &&
          (androidPermissions['microphone'] == true) &&
          (androidPermissions['phone'] == true) &&
          (androidPermissions['answerPhoneCalls'] == true) &&
          (androidPermissions['callPhone'] == true);
      if (!allOk) {
        await platform.requestNearbyAndCallPermissions();
        await refreshAndroidPermissions();
      }
    } catch (_) {}
  }

  Future<void> refreshWindowsPermissions() async {
    if (!Platform.isWindows) return;
    windowsPermissions = await Win32NativeService.checkWindowsPermissions();
    notifyListeners();
  }

  Future<void> openWindowsSettingsUri(String uri) async {
    await Win32NativeService.openWindowsSettingsUri(uri);
  }

  bool get _resolvedIsDark {
    if (settings.appearanceMode == AppearanceMode.dark) return true;
    if (settings.appearanceMode == AppearanceMode.light) return false;
    return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
  }

  Future<void> enableWindowsToastNotifications() async {
    await Win32NativeService.enableWindowsToastNotifications(
      accentRgb: settings.accentColorValue & 0xFFFFFF,
      isDark: _resolvedIsDark,
    );
    await refreshWindowsPermissions();
  }

  Future<void> requestWindowsFirewallRule() async {
    await Win32NativeService.requestWindowsFirewallRule();
    await refreshWindowsPermissions();
  }

  Future<void> _initWindowsCallControl() async {
    if (!Platform.isWindows) return;
    try {
      await _winControlServer?.close();
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _winControlServer = server;
      final portFile = File(Win32NativeService.getWindowsControlPortFilePath());
      portFile.parent.createSync(recursive: true);
      portFile.writeAsStringSync(server.port.toString());
      server.listen((client) {
        client.cast<List<int>>().transform(utf8.decoder).listen((data) {
          for (final line in data.split('\n')) {
            final trimmed = line.trim();
            if (trimmed.startsWith('locoshare://call/')) {
              final parts = trimmed.substring('locoshare://call/'.length).split('/');
              if (parts.length >= 2) {
                final action = parts[0];
                final peerId = parts.sublist(1).join('/');
                final peer = _devices[peerId];
                if (peer != null && (action == 'answer' || action == 'end')) {
                  network.sendPhoneCallAction(peer, action).catchError((_) {});
                }
              }
            }
          }
          client.close();
        });
      });
    } catch (_) {}
  }

  Future<void> openAllFilesPermissionSettings() async {
    if (!Platform.isAndroid) return;
    await _permChannel.invokeMethod('openAllFilesSettings').catchError((_) {});
  }

  Future<void> openNotificationListenerSettings() async {
    if (!Platform.isAndroid) return;
    await _permChannel.invokeMethod('openNotificationListenerSettings').catchError((_) {});
  }

  Future<void> openBatteryOptimizationSettings() async {
    if (!Platform.isAndroid) return;
    await _permChannel.invokeMethod('openBatterySettings').catchError((_) {});
  }

  Future<void> openAccessibilitySettings() async {
    if (!Platform.isAndroid) return;
    await _permChannel.invokeMethod('openAccessibilitySettings').catchError((_) {});
    await Future.delayed(const Duration(milliseconds: 500));
    await refreshAndroidPermissions();
  }

  Future<void> toggleDeviceWhitelisted(String deviceId, bool whitelisted) async {
    final dev = _devices[deviceId];
    if (dev == null) return;
    final updated = dev.copyWith(isWhitelisted: whitelisted);
    _devices[deviceId] = updated;
    await db.upsertDevice(updated);
    notifyListeners();
  }

  Future<void> updateOneClickShare(bool value) async {
    settings = settings.copyWith(oneClickShare: value);
    await db.setSetting('one_click_share', value.toString());
    notifyListeners();
  }

  // Send files to one or multiple recipients
  Future<List<TransferRecord>> sendPendingFilesTo(
    List<DeviceInfoModel> recipients, {
    List<PendingTransferFile>? overrideFiles,
  }) async {
    final files = overrideFiles != null
        ? List<PendingTransferFile>.from(overrideFiles)
        : List<PendingTransferFile>.from(_pendingFiles);
    if (files.isEmpty || recipients.isEmpty) return [];
    isSending = true;
    _cancelSendRequested = false;
    sendProgress = 0;
    currentSpeedBps = 0;
    final results = <TransferRecord>[];
    final totalBytes = files.fold<int>(0, (s, f) => s + f.size) * recipients.length;
    int completedBytes = 0;

    notifyListeners();

    try {
      for (final target in recipients) {
        for (final file in files) {
          if (_cancelSendRequested) break;
          sendStatusText = 'Sending ${file.name} to ${target.name}...';
          final liveId = const Uuid().v4();
          final liveRecord = TransferRecord(
            id: liveId,
            fileName: file.name,
            filePath: file.path,
            fileType: file.extension,
            fileSize: file.size,
            direction: TransferDirection.sent,
            status: TransferStatus.inProgress,
            peerDeviceId: target.id,
            peerDeviceName: target.name,
            timestamp: DateTime.now(),
          );
          _history.insert(0, liveRecord);
          notifyListeners();

          final progressWatch = Stopwatch()..start();
          int lastNotifyMs = 0;
          try {
            final record = await network.sendFile(
              target: target,
              file: file,
              isCancelled: () => _cancelSendRequested,
              onProgress: (sent, speed) {
                currentSpeedBps = speed;
                _transferSpeeds[liveId] = speed;
                if (totalBytes > 0) {
                  sendProgress = ((completedBytes + sent) / totalBytes).clamp(0.0, 1.0);
                }
                final idx = _history.indexWhere((r) => r.id == liveId);
                if (idx >= 0) {
                  _history[idx] = _history[idx].copyWith(bytesTransferred: sent);
                }
                final nowMs = progressWatch.elapsedMilliseconds;
                if (nowMs - lastNotifyMs >= 300 || (file.size > 0 && sent >= file.size)) {
                  lastNotifyMs = nowMs;
                  notifyListeners();
                }
              },
            );
            final finalRecord = TransferRecord(
              id: liveId,
              fileName: record.fileName,
              filePath: record.filePath,
              fileType: record.fileType,
              fileSize: record.fileSize,
              direction: record.direction,
              status: record.status,
              peerDeviceId: record.peerDeviceId,
              peerDeviceName: record.peerDeviceName,
              timestamp: record.timestamp,
              sha256: record.sha256,
              bytesTransferred: record.bytesTransferred,
              errorMessage: record.errorMessage,
            );
            _transferSpeeds.remove(liveId);
            final idx = _history.indexWhere((r) => r.id == liveId);
            if (idx >= 0) {
              _history[idx] = finalRecord;
            } else {
              _history.insert(0, finalRecord);
            }
            results.add(finalRecord);
            await db.upsertHistory(finalRecord);
            if (finalRecord.status == TransferStatus.completed) {
              completedBytes += file.size;
              final dev = _devices[target.id];
              if (dev != null) {
                _devices[target.id] = dev.copyWith(
                  lastSpeedBps: currentSpeedBps,
                  lastActive: DateTime.now(),
                );
                await db.upsertDevice(_devices[target.id]!);
              }
            }
          } catch (e) {
            _transferSpeeds.remove(liveId);
            final failed = TransferRecord(
              id: liveId,
              fileName: file.name,
              filePath: file.path,
              fileType: file.extension,
              fileSize: file.size,
              direction: TransferDirection.sent,
              status: _cancelSendRequested ? TransferStatus.cancelled : TransferStatus.failed,
              peerDeviceId: target.id,
              peerDeviceName: target.name,
              timestamp: DateTime.now(),
              errorMessage: e.toString(),
            );
            final idx = _history.indexWhere((r) => r.id == liveId);
            if (idx >= 0) {
              _history[idx] = failed;
            } else {
              _history.insert(0, failed);
            }
            results.add(failed);
            await db.upsertHistory(failed);
          }
        }
      }

      final allOk = results.every((r) => r.status == TransferStatus.completed);
      if (allOk && results.isNotEmpty) {
        if (overrideFiles == null) _pendingFiles.clear();
        await platform.showNotification(
          title: 'Transfer Complete',
          body: 'Sent ${files.length} file(s) to ${recipients.length} device(s)',
          enabled: settings.showTransferNotifications,
        );
      }
      return results;
    } finally {
      isSending = false;
      if (Platform.isAndroid && files.isNotEmpty) {
        final paths = files
            .map((f) => f.path)
            .where((path) => !path.startsWith('content://'))
            .toList();
        if (paths.isNotEmpty) {
          unawaited(_liveMediaChannel.invokeMethod('clearTempShareCache', paths).catchError((_) {}));
        }
      }
      notifyListeners();
      if (_pendingCloseShutdown && !backgroundWorkEnabled && !hasOngoingTransfer) {
        unawaited(_performBackgroundShutdownNow());
      }
    }
  }

  void cancelActiveSend() {
    _cancelSendRequested = true;
    network.abortActiveSend();
    sendStatusText = 'Cancelling...';
    notifyListeners();
  }

  void cancelActiveReceive() {
    network.abortActiveReceive();
    notifyListeners();
  }

  // Hub multi-device parallel distribution
  Future<void> startHubDistribution({
    required List<PendingTransferFile> files,
    required List<DeviceInfoModel> recipients,
  }) async {
    _hubProgress.clear();
    for (final r in recipients) {
      _hubProgress[r.id] = HubRecipientProgress(
        deviceId: r.id,
        deviceName: r.name,
        status: TransferStatus.inProgress,
      );
    }
    notifyListeners();

    final totalPerDevice = files.fold<int>(0, (s, f) => s + f.size);

    await Future.wait(recipients.map((target) async {
      int doneBytes = 0;
      final hubWatch = Stopwatch()..start();
      int lastHubNotifyMs = 0;
      try {
        for (final file in files) {
          final record = await network.sendFile(
            target: target,
            file: file,
            onProgress: (sent, speed) {
              final prog = totalPerDevice > 0
                  ? ((doneBytes + sent) / totalPerDevice).clamp(0.0, 1.0)
                  : 0.0;
              _hubProgress[target.id] = _hubProgress[target.id]!.copyWith(
                progress: prog,
                speedBps: speed,
              );
              final nowMs = hubWatch.elapsedMilliseconds;
              if (nowMs - lastHubNotifyMs >= 300 || (file.size > 0 && sent >= file.size)) {
                lastHubNotifyMs = nowMs;
                notifyListeners();
              }
            },
          );
          _history.insert(0, record);
          await db.upsertHistory(record);
          if (record.status != TransferStatus.completed) {
            throw StateError(record.errorMessage ?? 'Transfer failed');
          }
          doneBytes += file.size;
        }
        _hubProgress[target.id] = _hubProgress[target.id]!.copyWith(
          progress: 1.0,
          status: TransferStatus.completed,
        );
      } catch (e) {
        _hubProgress[target.id] = _hubProgress[target.id]!.copyWith(
          status: TransferStatus.failed,
          error: e.toString(),
        );
      }
      notifyListeners();
    }));
  }

  // History actions
  Future<void> removeHistoryEntry(String id) async {
    _history.removeWhere((r) => r.id == id);
    await db.deleteHistory(id);
    notifyListeners();
  }

  Future<void> clearAllHistory() async {
    _history.clear();
    await db.clearAllHistory();
    notifyListeners();
  }

  Future<void> setBackgroundRunEnabled(bool enabled) async {
    backgroundWorkEnabled = enabled;
    await db.setSetting('background_run_enabled', enabled ? 'true' : 'false');
    if (Platform.isAndroid) {
      try {
        await _liveMediaChannel.invokeMethod('setKeepAliveEnabled', enabled);
      } catch (_) {}
    }
    if (enabled) {
      if (_networkPausedForBackground) {
        _networkPausedForBackground = false;
        final allIps = await platform.getAllLocalLanIps();
        await network.start(ip: allIps.first, allIps: allIps);
      }
      _startPresenceReaper();
      if (settings.clipboardSyncEnabled && settings.clipboardPermissionGranted) {
        _startClipboardMonitor();
      }
    } else {
      _clipboardTimer?.cancel();
      await platform.cancelOngoingStatusNotification();
    }
    await platform.updateOngoingStatusNotification(
      connectedDevices: devices,
      backgroundActive: backgroundWorkEnabled,
    );
    notifyListeners();
  }

  Future<void> setBackgroundDiscoveryEnabled(bool enabled) async {
    backgroundDiscoveryEnabled = enabled;
    await db.setSetting('background_discovery_enabled', enabled ? 'true' : 'false');
    if (enabled && backgroundWorkEnabled) {
      _startPresenceReaper();
      if (settings.clipboardSyncEnabled && settings.clipboardPermissionGranted) {
        _startClipboardMonitor();
      }
    } else if (!enabled) {
      _clipboardTimer?.cancel();
    }
    notifyListeners();
  }

  Future<void> _performBackgroundShutdownNow() async {
    _pendingCloseShutdown = false;
    _presenceTimer?.cancel();
    _clipboardTimer?.cancel();
    await platform.cancelOngoingStatusNotification();
    if (Platform.isAndroid) {
      try {
        await _liveMediaChannel.invokeMethod('setKeepAliveEnabled', false);
      } catch (_) {}
    }
    if (!_networkPausedForBackground && !hasOngoingTransfer) {
      _networkPausedForBackground = true;
      await network.dispose();
      for (final id in _devices.keys.toList()) {
        final d = _devices[id]!;
        if (d.isPaired) {
          _devices[id] = d.copyWith(status: DeviceConnectionStatus.offline);
        } else {
          _devices.remove(id);
        }
      }
      notifyListeners();
    }
  }

  Future<void> handleAppLifecycleChange(AppLifecycleState lifecycleState) async {
    if (!Platform.isAndroid) return;
    if (lifecycleState == AppLifecycleState.paused) {
      // App is only minimized / user switched apps — DO NOT kill the app or stop transfers.
      if (!backgroundDiscoveryEnabled && !hasOngoingTransfer) {
        _presenceTimer?.cancel();
        _clipboardTimer?.cancel();
      }
      if (!backgroundWorkEnabled && !hasOngoingTransfer) {
        _clipboardTimer?.cancel();
      }
    } else if (lifecycleState == AppLifecycleState.detached) {
      // App is actually being closed / swiped away.
      if (!backgroundWorkEnabled) {
        if (hasOngoingTransfer) {
          // Protect active transfer; tear down right after it completes.
          _pendingCloseShutdown = true;
        } else {
          await _performBackgroundShutdownNow();
        }
      }
    } else if (lifecycleState == AppLifecycleState.resumed) {
      _pendingCloseShutdown = false;
      if (_networkPausedForBackground) {
        _networkPausedForBackground = false;
        final allIps = await platform.getAllLocalLanIps();
        await network.start(ip: allIps.first, allIps: allIps);
      }
      if (backgroundWorkEnabled) {
        try {
          await _liveMediaChannel.invokeMethod('setKeepAliveEnabled', true);
        } catch (_) {}
      }
      _startPresenceReaper();
      if (settings.clipboardSyncEnabled && settings.clipboardPermissionGranted) {
        _startClipboardMonitor();
      }
      await platform.updateOngoingStatusNotification(
        connectedDevices: devices,
        backgroundActive: backgroundWorkEnabled,
      );
      notifyListeners();
    }
  }

  Future<void> toggleBackgroundWork() async {
    await setBackgroundRunEnabled(!backgroundWorkEnabled);
  }

  Future<void> checkClipboardOnForeground() async {
    if (!settings.clipboardSyncEnabled ||
        !settings.clipboardPermissionGranted ||
        settings.clipboardPaused) {
      return;
    }
    try {
      String text = '';
      if (Platform.isWindows) {
        text = Win32NativeService.readClipboardText() ?? '';
      }
      if (text.isEmpty && !Platform.isWindows) {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        text = data?.text ?? '';
      }
      if (text.isEmpty || text == _lastClipboardText) return;
      if (_ignoreNextClipboardChange) {
        _ignoreNextClipboardChange = false;
        _lastClipboardText = text;
        return;
      }
      await syncClipboardNow(text);
    } catch (_) {}
  }

  // Clipboard Sync
  void _startClipboardMonitor() {
    _clipboardTimer?.cancel();
    if (Platform.isWindows) {
      _lastWinClipSeq = Win32NativeService.getClipboardSequenceNumber();
    }
    _clipboardTimer = Timer.periodic(
      Duration(milliseconds: Platform.isWindows ? 250 : 800),
      (_) async {
        if (!settings.clipboardSyncEnabled ||
            !settings.clipboardPermissionGranted ||
            settings.clipboardPaused) {
          return;
        }
        try {
          if (Platform.isWindows) {
            final seq = Win32NativeService.getClipboardSequenceNumber();
            if (seq == _lastWinClipSeq) return;
            final clipText = Win32NativeService.readClipboardText();
            // If another app briefly holds the Windows clipboard lock, retry on next tick.
            if (clipText == null) return;
            _lastWinClipSeq = seq;
            if (clipText.isEmpty || clipText == _lastClipboardText) return;
            if (_ignoreNextClipboardChange) {
              _ignoreNextClipboardChange = false;
              _lastClipboardText = clipText;
              return;
            }
            await syncClipboardNow(clipText);
            return;
          }
          await checkClipboardOnForeground();
        } catch (_) {}
      },
    );
  }

  Future<void> syncClipboardNow(String text) async {
    if (!settings.clipboardSyncEnabled || !settings.clipboardPermissionGranted) return;
    if (text.isEmpty) return;
    final targets = connectedDevices
        .where((d) => d.isOnline && d.clipboardAllowed)
        .toList();
    if (targets.isEmpty) {
      _pendingClipboardText = text;
      clipboardStatusText = 'Waiting for online device to sync';
      notifyListeners();
      return;
    }
    int sentCount = 0;
    for (final t in targets) {
      try {
        await network.sendClipboardText(t, text);
        sentCount++;
      } catch (_) {}
    }
    if (sentCount > 0) {
      _lastClipboardText = text;
      _pendingClipboardText = '';
    } else {
      _pendingClipboardText = text;
    }
    clipboardStatusText = sentCount > 0
        ? 'Synced to $sentCount device(s)'
        : 'Sync failed — will retry when device responds';
    _clipboardHistory.insert(
      0,
      ClipboardEntry(
        id: const Uuid().v4(),
        content: text,
        timestamp: DateTime.now(),
        sourceDeviceName: settings.deviceName,
        isIncoming: false,
      ),
    );
    if (_clipboardHistory.length > 30) {
      _clipboardHistory.removeLast();
    }
    notifyListeners();
  }

  // --- Side Popups ---
  Future<void> pushSidePopup(SidePopupNotice notice, {bool forceShow = false}) async {
    if (!settings.showSidePopups && !forceShow) return;
    final String? callPeerId = notice.id.startsWith('phone_call_')
        ? notice.id.substring('phone_call_'.length)
        : null;
    if (Platform.isWindows) {
      await Win32NativeService.showDesktopPopup(
        title: notice.title,
        body: notice.body,
        kind: notice.kind,
        callPeerId: callPeerId,
        accentRgb: settings.accentColorValue & 0xFFFFFF,
        isDark: _resolvedIsDark,
      );
      return;
    }
    await platform.showNotification(
      title: notice.title,
      body: notice.body,
      enabled: settings.showTransferNotifications || forceShow,
      isCall: notice.kind == 'call',
      callPeerId: callPeerId,
    );
  }

  Future<int> sendTestNotificationToPc() async {
    int sent = 0;
    for (final d in connectedDevices) {
      try {
        await network.sendNotificationPush(
          d,
          'LocoShare Test',
          'Phone notification handoff is working!',
        );
        sent++;
      } catch (_) {}
    }
    return sent;
  }

  void _initWindowsBtHfp() {
    Win32NativeService.setBtHfpEventHandler((ev) {
      final type = (ev['type'] as String?) ?? '';
      final st = (ev['state'] as String?) ?? '';
      final num = (ev['number'] as String?) ?? '';
      final statusText = (ev['statusText'] as String?) ?? '';
      final active = ev['active'] == true;
      final rfcomm = ev['rfcommConnected'] == true;

      btHfpConnected = rfcomm || btHfpConnected;
      if (type == 'rfcomm_state') {
        btHfpConnected = rfcomm;
        btHfpStatus = statusText.isNotEmpty ? statusText : st;
      } else if (type == 'audio_state') {
        btAudioActive = active;
        btHfpStatus = statusText.isNotEmpty ? statusText : st;
      } else if (type == 'call_state') {
        if (st == 'IDLE') {
          activePhoneCall = null;
          Win32NativeService.stopBtAudioBridge();
        } else {
          activePhoneCall = ActivePhoneCall(
            peerId: activePhoneCall?.peerId ?? '',
            peerName: connectedBtPhoneName.isNotEmpty ? connectedBtPhoneName : 'Bluetooth Phone',
            number: num.isNotEmpty ? num : (activePhoneCall?.number ?? 'Phone Call'),
            status: st == 'RINGING'
                ? 'Ringing'
                : (st == 'DIALING' ? 'Dialing' : 'Active (BT HFP)'),
            startedAt: activePhoneCall?.startedAt ?? DateTime.now(),
            isOutgoing: st == 'DIALING',
          );
          if (!btAudioActive) {
            Win32NativeService.startBtAudioBridge(connectedBtPhoneName);
          }
        }
      }
      notifyListeners();
    });
    refreshBtPhones();
  }

  Future<void> refreshBtPhones() async {
    if (!Platform.isWindows) return;
    btPhones = await Win32NativeService.listBtPhones();
    if (connectedBtPhoneName.isEmpty) {
      final first = btPhones.where((p) => p.connected || p.authenticated).firstOrNull;
      if (first != null) {
        connectedBtPhoneName = first.name;
        btHfpStatus = first.connected ? '${first.name} paired & connected' : '${first.name} paired';
      }
    }
    notifyListeners();
  }

  Future<void> connectBtPhone(BtPhoneInfo phone) async {
    if (!Platform.isWindows) return;
    btHfpStatus = 'Connecting ${phone.name}...';
    connectedBtPhoneName = phone.name;
    notifyListeners();
    final res = await Win32NativeService.connectBtHfp(phone.address);
    btHfpConnected = res.rfcommConnected;
    btHfpStatus = res.status.isNotEmpty ? res.status : (res.ok ? 'Connected' : 'Failed');
    // Start standby WASAPI bridge listener so call audio engages automatically
    await Win32NativeService.startBtAudioBridge(phone.name);
    notifyListeners();
  }

  Future<void> disconnectBtPhone() async {
    if (!Platform.isWindows) return;
    await Win32NativeService.disconnectBtHfp();
    btHfpConnected = false;
    btAudioActive = false;
    btAudioMuted = false;
    btHfpStatus = 'Disconnected';
    notifyListeners();
  }

  void toggleBtAudioMute() {
    btAudioMuted = !btAudioMuted;
    Win32NativeService.setBtAudioMuted(btAudioMuted);
    notifyListeners();
  }

  Future<bool> dialPhoneViaPeer(DeviceInfoModel peer, String number) async {
    try {
      // Prefer direct built-in Bluetooth HFP ATD command when connected; else LAN RPC
      bool ok = false;
      if (Platform.isWindows && btHfpConnected) {
        ok = await Win32NativeService.btHfpDial(number);
      }
      if (!ok) {
        ok = await network.dialPhoneNumber(peer, number);
      }
      if (ok) {
        activePhoneCall = ActivePhoneCall(
          peerId: peer.id,
          peerName: peer.name,
          number: number,
          status: 'Dialing...',
          startedAt: DateTime.now(),
          isOutgoing: true,
        );
        if (Platform.isWindows) {
          Win32NativeService.startBtAudioBridge(
            connectedBtPhoneName.isNotEmpty ? connectedBtPhoneName : peer.name,
          );
        }
        notifyListeners();
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<void> endActivePhoneCall() async {
    final call = activePhoneCall;
    activePhoneCall = null;
    if (Platform.isWindows) {
      await Win32NativeService.btHfpHangup();
      await Win32NativeService.stopBtAudioBridge();
    }
    notifyListeners();
    if (call != null && call.peerId.isNotEmpty) {
      final peer = _devices[call.peerId];
      if (peer != null) {
        await network.sendPhoneCallAction(peer, 'end').catchError((_) {});
      }
    }
  }

  Future<void> answerActivePhoneCall() async {
    final call = activePhoneCall;
    if (Platform.isWindows) {
      final answeredBt = await Win32NativeService.btHfpAnswer();
      await Win32NativeService.startBtAudioBridge(
        connectedBtPhoneName.isNotEmpty ? connectedBtPhoneName : (call?.peerName ?? ''),
      );
      if (answeredBt) return;
    }
    if (call == null || call.peerId.isEmpty) return;
    final peer = _devices[call.peerId];
    if (peer != null) {
      await network.sendPhoneCallAction(peer, 'answer').catchError((_) {});
    }
  }

  void dismissSidePopup(String id) {
    sidePopups.removeWhere((p) => p.id == id);
    notifyListeners();
  }

  void respondToIncomingCall(bool accepted) {
    final c = _incomingCallCompleter;
    if (c != null && !c.isCompleted) {
      c.complete(accepted);
    }
    incomingCallPeer = null;
    if (Platform.isAndroid) {
      _liveMediaChannel.invokeMethod('stopIncomingRingtone').catchError((_) {});
      platform.cancelIncomingCallNotification();
    }
    notifyListeners();
  }

  void showResultToast(
    String message, {
    bool isError = false,
    bool isSuccess = false,
    Duration duration = const Duration(milliseconds: 3400),
  }) {
    final id = const Uuid().v4();
    topLeftToasts.insert(
      0,
      ResultToastNotice(
        id: id,
        message: message,
        isError: isError,
        isSuccess: isSuccess,
      ),
    );
    if (topLeftToasts.length > 3) {
      topLeftToasts.removeRange(3, topLeftToasts.length);
    }
    notifyListeners();
    Timer(duration, () => dismissResultToast(id));
  }

  void dismissResultToast(String id) {
    final before = topLeftToasts.length;
    topLeftToasts.removeWhere((t) => t.id == id);
    if (topLeftToasts.length != before) notifyListeners();
  }

  Future<void> updateShowSidePopups(bool value) async {
    settings = settings.copyWith(showSidePopups: value);
    await db.setSetting('show_side_popups', value.toString());
    if (!value) sidePopups.clear();
    notifyListeners();
  }

  // --- Screen Mirror & Remote Control ---
  void _initLiveMediaChannel() {
    _liveMediaChannel.setMethodCallHandler((call) async {
      if (call.method == 'onScreenFrame' && call.arguments is Uint8List) {
        final peer = activeScreenHostPeer;
        if (peer != null) {
          await network.sendScreenFrame(peer.id, call.arguments as Uint8List);
        }
      } else if (call.method == 'onScreenLockChanged' && call.arguments is bool) {
        final locked = call.arguments as bool;
        final peer = activeScreenHostPeer;
        if (peer != null) {
          unawaited(network.sendScreenLockState(peer.id, locked));
        }
      } else if (call.method == 'onMicAudio' && call.arguments is Uint8List) {
        final peer = activeCallPeer;
        if (peer != null && !isCallMuted) {
          await network.sendCallAudio(peer.id, call.arguments as Uint8List);
        }
      } else if (call.method == 'onAndroidClipboardChanged' && call.arguments is String) {
        final text = call.arguments as String;
        if (settings.clipboardSyncEnabled &&
            settings.clipboardPermissionGranted &&
            !settings.clipboardPaused &&
            text.isNotEmpty &&
            text != _lastClipboardText) {
          if (_ignoreNextClipboardChange) {
            _ignoreNextClipboardChange = false;
            _lastClipboardText = text;
          } else {
            _lastClipboardText = text;
            await syncClipboardNow(text);
          }
        }
      } else if (call.method == 'onSystemNotification' && call.arguments is Map) {
        if (!settings.notificationHandoffEnabled) return;
        final m = call.arguments as Map;
        final title = (m['title'] as String?) ?? 'Notification';
        final text = (m['text'] as String?) ?? '';
        final pkg = (m['pkg'] as String?) ?? '';
        final appName = (m['appName'] as String?) ?? '';
        final appIconBase64 = (m['appIconBase64'] as String?) ?? '';
        final notifKey = (m['notifKey'] as String?) ?? '';
        final canReply = m['canReply'] == true;
        final ts = (m['timestampMs'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
        for (final d in connectedDevices) {
          network
              .sendNotificationPush(
                d,
                title,
                text,
                pkg: pkg,
                appName: appName,
                appIconBase64: appIconBase64,
                notifKey: notifKey,
                canReply: canReply,
                timestampMs: ts,
              )
              .catchError((_) {});
        }
      } else if (call.method == 'onSystemNotificationRemoved' && call.arguments is String) {
        final notifKey = call.arguments as String;
        for (final d in connectedDevices) {
          network.sendNotificationRemoved(d, notifKey).catchError((_) {});
        }
      } else if (call.method == 'onScreenshotTaken' && call.arguments is Map) {
        if (!settings.notificationHandoffEnabled) return;
        final m = call.arguments as Map;
        final path = (m['path'] as String?) ?? '';
        final name = (m['name'] as String?) ?? 'screenshot.png';
        final thumbBase64 = (m['thumbBase64'] as String?) ?? '';
        for (final d in connectedDevices) {
          network
              .sendScreenshotTaken(
                d,
                remotePath: path,
                fileName: name,
                thumbBase64: thumbBase64,
              )
              .catchError((_) {});
        }
      } else if (call.method == 'onPhoneCallState' && call.arguments is Map) {
        if (!settings.callHandoffEnabled) return;
        final m = call.arguments as Map;
        final st = (m['state'] as String?) ?? '';
        final num = (m['number'] as String?) ?? 'Incoming Call';
        for (final d in connectedDevices) {
          network.sendPhoneCallState(d, num, st).catchError((_) {});
        }
      }
    });
  }

  void _startWindowsScreenLoop(DeviceInfoModel peer) {
    activeScreenHostPeer = peer;
    _screenCaptureTimer?.cancel();
    bool busy = false;
    final fps = settings.mirrorTargetFps.clamp(30, 120);
    final intervalMs = (1000 / fps).round().clamp(8, 33);
    final maxW = switch (settings.mirrorMaxResolution) {
      480 => 640,
      720 => 960,
      1080 => 1280,
      _ => 1600,
    };
    _screenCaptureTimer = Timer.periodic(Duration(milliseconds: intervalMs), (_) async {
      if (busy || activeScreenHostPeer == null) return;
      busy = true;
      try {
        final jpeg = await Win32NativeService.captureScreenJpeg(
          maxWidth: maxW,
          quality: fps >= 100 ? 50 : 58,
        );
        if (jpeg != null && activeScreenHostPeer != null) {
          await network.sendScreenFrame(activeScreenHostPeer!.id, jpeg);
        }
      } catch (_) {
      } finally {
        busy = false;
      }
    });
  }

  void _stopHostingScreen() {
    _screenCaptureTimer?.cancel();
    _screenCaptureTimer = null;
    if (Platform.isAndroid && activeScreenHostPeer != null) {
      _liveMediaChannel.invokeMethod('stopScreenCapture').catchError((_) {});
    }
    activeScreenHostPeer = null;
  }

  static String _extractOtpCode(String text) {
    final kw = RegExp(
      r'(?:otp|code|verification|verify|pin|passcode|password)\D{0,20}(\d{4,8})\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (kw != null) return kw.group(1) ?? '';
    final rev = RegExp(
      r'\b(\d{4,8})\b\D{0,16}(?:is your|otp|code|verification)',
      caseSensitive: false,
    ).firstMatch(text);
    if (rev != null) return rev.group(1) ?? '';
    final six = RegExp(r'\b(\d{6})\b').firstMatch(text);
    return six?.group(1) ?? '';
  }

  Future<bool> startViewingScreen(DeviceInfoModel target) async {
    lastScreenMirrorError = null;
    final ok = await network.requestScreenMirror(
      target,
      maxFps: settings.mirrorTargetFps,
      maxRes: settings.mirrorMaxResolution,
    );
    if (ok) {
      activeScreenViewerPeer = target;
      if (Platform.isWindows) {
        final pal = LocoTheme.paletteFor(settings.themePreset);
        await Win32NativeService.openMirrorWindow(
          title: target.name,
          isAndroid: target.platform.toLowerCase() == 'android',
          isDark: _resolvedIsDark,
          accentRgb: settings.accentColorValue & 0xFFFFFF,
          bgRgb: pal.bg.toARGB32() & 0xFFFFFF,
          cardRgb: pal.card.toARGB32() & 0xFFFFFF,
          borderRgb: pal.border.toARGB32() & 0xFFFFFF,
          textRgb: pal.text.toARGB32() & 0xFFFFFF,
          subTextRgb: pal.subText.toARGB32() & 0xFFFFFF,
        );
      }
      notifyListeners();
    } else {
      lastScreenMirrorError = network.lastScreenMirrorError;
    }
    return ok;
  }

  Future<void> stopScreenMirror() async {
    final peer = activeScreenViewerPeer ?? activeScreenHostPeer;
    if (peer != null) {
      await network.stopScreenMirror(peer.id);
    }
    activeScreenViewerPeer = null;
    liveScreenFrame = null;
    if (Platform.isWindows) {
      await Win32NativeService.closeMirrorWindow();
    }
    _stopHostingScreen();
    notifyListeners();
  }

  Future<void> sendRemoteMouse(double normX, double normY, String action) async {
    final peer = activeScreenViewerPeer;
    if (peer == null) return;
    await network.sendRemoteInput(peer.id, {
      'inputKind': 'mouse',
      'x': normX,
      'y': normY,
      'action': action,
    });
  }

  Future<void> sendRemoteKey({int? virtualKey, String? character}) async {
    final peer = activeScreenViewerPeer;
    if (peer == null) return;
    await network.sendRemoteInput(peer.id, {
      'inputKind': 'key',
      'vk': virtualKey,
      'char': character,
    });
  }

  // --- Hands-Free Voice Calls ---
  Future<bool> startVoiceCall(DeviceInfoModel target) async {
    final accepted = await network.startVoiceCall(target);
    if (accepted) {
      await _beginCallAudio(target);
    }
    return accepted;
  }

  Future<void> _beginCallAudio(DeviceInfoModel peer) async {
    activeCallPeer = peer;
    isCallMuted = false;
    callStartedAt = DateTime.now();
    if (Platform.isWindows) {
      _winAudio.onMicData = (pcm) {
        if (activeCallPeer != null && !isCallMuted) {
          network.sendCallAudio(activeCallPeer!.id, pcm);
        }
      };
      await _winAudio.start(
        micIndex: settings.defaultMicIndex,
        speakerIndex: settings.defaultSpeakerIndex,
      );
    } else if (Platform.isAndroid) {
      await _liveMediaChannel.invokeMethod('startCallAudio').catchError((_) {});
    }
    notifyListeners();
  }

  void _stopCallAudio() {
    if (Platform.isWindows) {
      _winAudio.stop();
    } else if (Platform.isAndroid) {
      _liveMediaChannel.invokeMethod('stopCallAudio').catchError((_) {});
    }
    activeCallPeer = null;
    callStartedAt = null;
    notifyListeners();
  }

  Future<void> endVoiceCall() async {
    final peer = activeCallPeer;
    if (peer != null) {
      await network.endVoiceCall(peer.id);
    }
    _stopCallAudio();
  }

  void toggleCallMute() {
    isCallMuted = !isCallMuted;
    _winAudio.isMuted = isCallMuted;
    notifyListeners();
  }

  Future<void> updateCallHandoff(bool value) async {
    settings = settings.copyWith(callHandoffEnabled: value);
    await db.setSetting('call_handoff', value.toString());
    notifyListeners();
  }

  Future<void> updateNotificationHandoff(bool value) async {
    settings = settings.copyWith(notificationHandoffEnabled: value);
    await db.setSetting('notification_handoff', value.toString());
    notifyListeners();
  }

  Future<void> updateNotificationCooldown(int seconds) async {
    settings = settings.copyWith(notificationCooldownSeconds: seconds);
    await db.setSetting('notification_cooldown_sec', seconds.toString());
    notifyListeners();
  }

  Future<void> updateDefaultLaunchMode(LaunchMode mode) async {
    settings = settings.copyWith(defaultLaunchMode: mode);
    await db.setSetting('default_launch_mode', mode.name);
    notifyListeners();
  }

  Future<void> updateCallRingtone(bool value) async {
    settings = settings.copyWith(callRingtoneEnabled: value);
    await db.setSetting('call_ringtone_enabled', value.toString());
    notifyListeners();
  }

  Future<void> updateMirrorTargetFps(int fps) async {
    settings = settings.copyWith(mirrorTargetFps: fps);
    await db.setSetting('mirror_target_fps', fps.toString());
    notifyListeners();
  }

  Future<void> updateMirrorMaxResolution(int res) async {
    settings = settings.copyWith(mirrorMaxResolution: res);
    await db.setSetting('mirror_max_res', res.toString());
    notifyListeners();
  }

  Future<void> updateMirrorAudioEnabled(bool value) async {
    settings = settings.copyWith(mirrorAudioEnabled: value);
    await db.setSetting('mirror_audio_enabled', value.toString());
    notifyListeners();
  }

  void beginExitSequence() {
    if (isExiting) return;
    isExiting = true;
    loadingStatus = 'Closing LocoShare...';
    notifyListeners();
  }

  Future<void> updateDefaultMic(int index) async {
    settings = settings.copyWith(defaultMicIndex: index);
    await db.setSetting('default_mic_index', index.toString());
    notifyListeners();
  }

  Future<void> updateDefaultSpeaker(int index) async {
    settings = settings.copyWith(defaultSpeakerIndex: index);
    await db.setSetting('default_speaker_index', index.toString());
    notifyListeners();
  }

  Future<void> setClipboardSyncEnabled({
    required bool enabled,
    required bool permissionGranted,
  }) async {
    settings = settings.copyWith(
      clipboardSyncEnabled: enabled,
      clipboardPermissionGranted: permissionGranted,
    );
    await db.setSetting('clipboard_sync', enabled.toString());
    await db.setSetting('clipboard_permission', permissionGranted.toString());
    if (enabled && permissionGranted) {
      _startClipboardMonitor();
    } else {
      _clipboardTimer?.cancel();
    }
    notifyListeners();
  }

  Future<void> toggleClipboardPaused(bool paused) async {
    settings = settings.copyWith(clipboardPaused: paused);
    await db.setSetting('clipboard_paused', paused.toString());
    notifyListeners();
  }

  // Settings updates (real-time + persisted)
  Future<void> updateDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    settings = settings.copyWith(deviceName: trimmed);
    await db.setSetting('device_name', trimmed);
    notifyListeners();
  }

  Future<void> updateSpeedLimit(int bps) async {
    settings = settings.copyWith(speedLimitBps: bps);
    await db.setSetting('speed_limit_bps', bps.toString());
    notifyListeners();
  }

  Future<void> updateAppearance(AppearanceMode mode) async {
    settings = settings.copyWith(appearanceMode: mode);
    await db.setSetting('appearance', mode.name);
    notifyListeners();
  }

  Future<void> updateAccentColor(Color color) async {
    settings = settings.copyWith(accentColorValue: color.toARGB32());
    await db.setSetting('accent_color', color.toARGB32().toString());
    notifyListeners();
  }

  Future<void> updateAutoReceiveTrusted(bool value) async {
    settings = settings.copyWith(autoReceiveTrustedOnly: value);
    await db.setSetting('auto_receive_trusted', value.toString());
    notifyListeners();
  }

  Future<void> updateShowNotifications(bool value) async {
    if (value) {
      await platform.requestNotificationPermission();
    }
    settings = settings.copyWith(showTransferNotifications: value);
    await db.setSetting('show_notifications', value.toString());
    notifyListeners();
  }

  Future<void> updateReceiveLocation(String dirPath) async {
    settings = settings.copyWith(receiveLocation: dirPath);
    await db.setSetting('receive_location', dirPath);
    notifyListeners();
  }

  Future<void> updateFileConflictAction(FileConflictAction action) async {
    settings = settings.copyWith(fileConflictAction: action);
    await db.setSetting('file_conflict', action.name);
    notifyListeners();
  }

  Future<void> updateStartOnBoot(bool value) async {
    settings = settings.copyWith(startOnBoot: value);
    await db.setSetting('start_on_boot', value.toString());
    await platform.configureWindowsStartup(value);
    notifyListeners();
  }

  Future<void> updateMinimizeToTray(bool value) async {
    settings = settings.copyWith(minimizeToTray: value);
    await db.setSetting('minimize_to_tray', value.toString());
    notifyListeners();
  }

  Future<void> updateLanguage(String lang) async {
    settings = settings.copyWith(language: lang);
    await db.setSetting('language', lang);
    notifyListeners();
  }

  void _startPresenceReaper() {
    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!backgroundWorkEnabled) return;
      _presenceTick++;
      // Multi-fallback reconnection: refresh LAN IPs & nudge UDP beacons regularly,
      // and run a fast /24 TCP sweep every ~21s whenever any paired device is offline.
      if (_presenceTick % 5 == 0) {
        final ips = await platform.getAllLocalLanIps();
        network.updateLocalIps(ips);
      }
      final hasOfflinePaired = _devices.values.any(
        (d) =>
            d.isPaired &&
            d.status != DeviceConnectionStatus.connected &&
            !_forgottenDeviceIds.contains(d.id) &&
            !_disconnectedDeviceIds.contains(d.id),
      );
      if (hasOfflinePaired && activeTransfers.isEmpty) {
        if (_presenceTick % 2 == 0) {
          network.broadcastPresenceNow();
        }
        if (_presenceTick % 7 == 0) {
          unawaited(network.scanLanForKnownPeers());
        }
      }
      final now = DateTime.now();
      var changed = false;
      for (final id in _devices.keys.toList()) {
        final d = _devices[id];
        if (d == null) continue;
        if (_forgottenDeviceIds.contains(id) || _disconnectedDeviceIds.contains(id)) {
          continue;
        }
        // Probe stale (>18s) connected devices with 3-strike tolerance so transient
        // Wi-Fi power-save bursts or heavy file transfers NEVER flip devices offline!
        // Never mark a device offline while actively streaming/controlling screen or transferring!
        final isActiveMirrorPeer = activeScreenHostPeer?.id == id ||
            activeScreenViewerPeer?.id == id ||
            activeCallPeer?.id == id;
        final shouldProbeOnline = d.status == DeviceConnectionStatus.connected &&
            now.difference(d.lastActive).inSeconds > 18 &&
            activeTransfers.isEmpty &&
            !isActiveMirrorPeer;
        final shouldProbeOfflinePaired = d.isPaired &&
            d.status != DeviceConnectionStatus.connected &&
            (_presenceTick % 2 == 0);

        if (shouldProbeOnline || shouldProbeOfflinePaired) {
          final res = await network.pingPeer(d);
          if (res != null) {
            _pingMissCount.remove(id);
            if (!res.peerIsPaired && d.isPaired) {
              // Peer forgot/unpaired us while offline — drop immediately for 100% symmetry!
              _forgottenDeviceIds.add(id);
              _devices.remove(id);
              await db.deleteDevice(id);
              changed = true;
              continue;
            }
            final pong = res.device;
            final wasOffline = d.status != DeviceConnectionStatus.connected;
            _devices[id] = d.copyWith(
              ipAddress: pong.ipAddress,
              port: pong.port,
              discoveryCode: pong.discoveryCode,
              status: DeviceConnectionStatus.connected,
              lastActive: DateTime.now(),
            );
            _nearbyCache[id] = _devices[id]!;
            if (wasOffline) changed = true;
          } else if (d.status == DeviceConnectionStatus.connected) {
            final misses = (_pingMissCount[id] ?? 0) + 1;
            _pingMissCount[id] = misses;
            if (misses >= 3) {
              _pingMissCount.remove(id);
              if (d.isPaired) {
                _devices[id] = d.copyWith(status: DeviceConnectionStatus.offline);
              } else {
                _devices.remove(id);
              }
              changed = true;
            }
          }
        }
      }
      if (changed) {
        notifyListeners();
        platform.updateOngoingStatusNotification(
          connectedDevices: devices,
          backgroundActive: backgroundWorkEnabled,
        );
      }
    });
  }

  @override
  void dispose() {
    _clipboardTimer?.cancel();
    _presenceTimer?.cancel();
    _screenCaptureTimer?.cancel();
    _winAudio.stop();
    _winControlServer?.close();
    network.dispose();
    super.dispose();
  }
}
