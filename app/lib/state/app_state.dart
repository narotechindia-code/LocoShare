import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/network_service.dart';
import '../services/platform_service.dart';
import '../services/security_service.dart';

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
}

class AppState extends ChangeNotifier {
  final DatabaseService db = DatabaseService();
  late final SecurityService security;
  late final NetworkService network;
  final PlatformService platform = PlatformService();

  bool isInitialized = false;
  String loadingStatus = 'Initializing LocoShare...';

  AppRoute currentRoute = AppRoute.home;
  int navIndex = 0; // 0:Home, 1:History, 2:Devices, 3:Hub, 4:Clipboard, 5:Settings
  String? historyCategoryFilter; // null=All, Videos, Photos, Files, Sent, Received, Failed
  String mediaBrowserCategory = 'Videos';
  String? selectedDeviceId;
  final List<(AppRoute, int)> _routeHistory = [];
  String? oneClickNotice;

  late AppSettings settings;
  String localPlatform = 'Windows';
  String localDeviceType = 'Desktop';

  final Map<String, DeviceInfoModel> _devices = {};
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

  // Clipboard monitoring
  Timer? _clipboardTimer;
  Timer? _presenceTimer;
  String _lastClipboardText = '';
  bool _ignoreNextClipboardChange = false;

  // Incoming prompts queued for UI
  Future<bool> Function(IncomingTransferPrompt)? uiIncomingTransferPrompt;
  Future<FileConflictAction> Function(FileConflictPrompt)? uiFileConflictPrompt;

  AppState() {
    security = SecurityService(db);
    network = NetworkService(security);
  }

  List<DeviceInfoModel> get devices => _devices.values.toList()
    ..sort((a, b) {
      if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
      return b.lastActive.compareTo(a.lastActive);
    });

  List<DeviceInfoModel> get connectedDevices =>
      devices.where((d) => d.isOnline).toList();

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
    final defaultReceive = await platform.getDefaultReceiveLocation();

    final saved = await db.loadSettingsMap();
    settings = AppSettings(
      deviceName: saved['device_name'] ?? defaultName,
      speedLimitBps: int.tryParse(saved['speed_limit_bps'] ?? '0') ?? 0,
      appearanceMode: AppearanceMode.values.byName(saved['appearance'] ?? 'light'),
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
      language: saved['language'] ?? 'English',
    );

    final paired = await db.loadPairedDevices();
    for (final d in paired) {
      _devices[d.id] = d;
    }

    final hist = await db.loadHistory();
    _history
      ..clear()
      ..addAll(hist);

    await platform.initNotifications();
    await platform.requestStartupMobilePermissions();

    loadingStatus = 'Starting discovery & encrypted transfer engine...';
    notifyListeners();
    _wireNetworkCallbacks();
    final ip = await platform.getLocalIpAddress();
    await network.start(ip: ip);
    _startPresenceReaper();
    await platform.updateOngoingStatusNotification(connectedDevices: devices);

    if (settings.clipboardSyncEnabled && settings.clipboardPermissionGranted) {
      _startClipboardMonitor();
    }

    autoSendOnDrop = saved['auto_send_on_drop'] == 'true';

    if (Platform.isAndroid) {
      _initShareIntentChannel();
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
    network.getReceiveLocation = () => settings.receiveLocation;
    network.getConflictAction = () => settings.fileConflictAction;
    network.isAutoReceiveTrustedOnly = () => settings.autoReceiveTrustedOnly;
    network.isDeviceTrusted = (id) => _devices[id]?.isTrusted ?? false;
    network.isClipboardAllowedForDevice = (id) =>
        (_devices[id]?.isPaired ?? false) && (_devices[id]?.clipboardAllowed ?? false);
    network.isClipboardSyncEnabled = () =>
        settings.clipboardSyncEnabled &&
        settings.clipboardPermissionGranted &&
        !settings.clipboardPaused;
    network.getSpeedLimitBps = () => settings.speedLimitBps;

    network.onDeviceDiscovered = (discovered) {
      final existing = _devices[discovered.id];
      _devices[discovered.id] = existing != null
          ? existing.copyWith(
              name: discovered.name,
              ipAddress: discovered.ipAddress,
              port: discovered.port,
              fingerprint: discovered.fingerprint,
              discoveryCode: discovered.discoveryCode,
              status: DeviceConnectionStatus.connected,
              lastActive: DateTime.now(),
            )
          : discovered;
      notifyListeners();
      platform.updateOngoingStatusNotification(connectedDevices: devices);
    };

    network.onDevicePaired = (paired) async {
      _devices[paired.id] = paired;
      await db.upsertDevice(paired);
      notifyListeners();
      platform.updateOngoingStatusNotification(connectedDevices: devices);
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

    network.onTransferUpdated = (record) async {
      final idx = _history.indexWhere((r) => r.id == record.id);
      if (idx >= 0) {
        _history[idx] = record;
      } else {
        _history.insert(0, record);
      }
      if (record.status == TransferStatus.completed ||
          record.status == TransferStatus.failed) {
        await db.upsertHistory(record);
        if (record.status == TransferStatus.completed) {
          await platform.showNotification(
            title: 'File Received',
            body: '${record.fileName} (${formatBytes(record.fileSize)}) from ${record.peerDeviceName}',
            enabled: settings.showTransferNotifications,
          );
        }
      }
      notifyListeners();
    };

    network.onClipboardReceived = (senderName, text) async {
      _ignoreNextClipboardChange = true;
      _lastClipboardText = text;
      await Clipboard.setData(ClipboardData(text: text));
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
      notifyListeners();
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
    for (final d in _devices.values) {
      if (d.discoveryCode == trimmed && trimmed.isNotEmpty) return d;
    }
    return null;
  }

  Future<DeviceInfoModel> connectAndPair({
    required String ip,
    required int port,
    String method = 'Manual IP',
  }) async {
    final paired = await network.pairWithHost(ip, port, method: method);
    _devices[paired.id] = paired;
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

  Future<void> forgetDevice(String deviceId) async {
    _devices.remove(deviceId);
    await db.deleteDevice(deviceId);
    if (selectedDeviceId == deviceId) {
      selectedDeviceId = null;
      currentRoute = AppRoute.devices;
    }
    notifyListeners();
    platform.updateOngoingStatusNotification(connectedDevices: devices);
  }

  Future<void> toggleDeviceClipboardAllowed(String deviceId, bool allowed) async {
    final dev = _devices[deviceId];
    if (dev == null) return;
    final updated = dev.copyWith(clipboardAllowed: allowed);
    _devices[deviceId] = updated;
    await db.upsertDevice(updated);
    notifyListeners();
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
  Future<List<TransferRecord>> sendPendingFilesTo(List<DeviceInfoModel> recipients) async {
    if (_pendingFiles.isEmpty || recipients.isEmpty) return [];
    isSending = true;
    _cancelSendRequested = false;
    sendProgress = 0;
    currentSpeedBps = 0;
    final results = <TransferRecord>[];
    final files = List<PendingTransferFile>.from(_pendingFiles);
    final totalBytes = files.fold<int>(0, (s, f) => s + f.size) * recipients.length;
    int completedBytes = 0;

    notifyListeners();

    try {
      for (final target in recipients) {
        for (final file in files) {
          if (_cancelSendRequested) break;
          sendStatusText = 'Sending ${file.name} to ${target.name}...';
          notifyListeners();

          try {
            final record = await network.sendFile(
              target: target,
              file: file,
              isCancelled: () => _cancelSendRequested,
              onProgress: (sent, speed) {
                currentSpeedBps = speed;
                if (totalBytes > 0) {
                  sendProgress = ((completedBytes + sent) / totalBytes).clamp(0.0, 1.0);
                }
                notifyListeners();
              },
            );
            results.add(record);
            _history.insert(0, record);
            await db.upsertHistory(record);
            if (record.status == TransferStatus.completed) {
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
            final failed = TransferRecord(
              id: const Uuid().v4(),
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
            results.add(failed);
            _history.insert(0, failed);
            await db.upsertHistory(failed);
          }
        }
      }

      final allOk = results.every((r) => r.status == TransferStatus.completed);
      if (allOk && results.isNotEmpty) {
        _pendingFiles.clear();
        await platform.showNotification(
          title: 'Transfer Complete',
          body: 'Sent ${files.length} file(s) to ${recipients.length} device(s)',
          enabled: settings.showTransferNotifications,
        );
      }
      return results;
    } finally {
      isSending = false;
      notifyListeners();
    }
  }

  void cancelActiveSend() {
    _cancelSendRequested = true;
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
              notifyListeners();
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

  // Clipboard Sync
  void _startClipboardMonitor() {
    _clipboardTimer?.cancel();
    _clipboardTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!settings.clipboardSyncEnabled ||
          !settings.clipboardPermissionGranted ||
          settings.clipboardPaused) {
        return;
      }
      try {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        final text = data?.text ?? '';
        if (text.isEmpty || text == _lastClipboardText) return;
        if (_ignoreNextClipboardChange) {
          _ignoreNextClipboardChange = false;
          _lastClipboardText = text;
          return;
        }
        _lastClipboardText = text;
        await syncClipboardNow(text);
      } catch (_) {}
    });
  }

  Future<void> syncClipboardNow(String text) async {
    if (!settings.clipboardSyncEnabled || !settings.clipboardPermissionGranted) return;
    final targets = connectedDevices
        .where((d) => d.isOnline && d.clipboardAllowed)
        .toList();
    for (final t in targets) {
      try {
        await network.sendClipboardText(t, text);
      } catch (_) {}
    }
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
    _presenceTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      final now = DateTime.now();
      var changed = false;
      for (final id in _devices.keys.toList()) {
        final d = _devices[id]!;
        if (d.status == DeviceConnectionStatus.connected &&
            now.difference(d.lastActive).inSeconds > 10) {
          if (d.isPaired) {
            _devices[id] = d.copyWith(status: DeviceConnectionStatus.offline);
          } else {
            _devices.remove(id);
          }
          changed = true;
        }
      }
      if (changed) {
        notifyListeners();
        platform.updateOngoingStatusNotification(connectedDevices: devices);
      }
    });
  }

  @override
  void dispose() {
    _clipboardTimer?.cancel();
    _presenceTimer?.cancel();
    network.dispose();
    super.dispose();
  }
}
