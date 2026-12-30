import 'package:flutter/material.dart';

enum DeviceConnectionStatus {
  connected,
  connecting,
  offline,
  waitingForApproval,
  failed,
}

enum TransferDirection { sent, received }

enum TransferStatus { inProgress, completed, failed, cancelled }

enum AppearanceMode { light, dark, system }

enum LaunchMode { windowed, maximized, minimized }

extension LaunchModeX on LaunchMode {
  String get label => switch (this) {
        LaunchMode.windowed => 'Windowed',
        LaunchMode.maximized => 'Maximized',
        LaunchMode.minimized => 'Minimized to Taskbar',
      };
}

enum LocoThemePreset {
  snowWhite,
  goldenWhite,
  mildWhite,
  githubDark,
  pureDark,
  draculaDark,
}

extension LocoThemePresetX on LocoThemePreset {
  String get label => switch (this) {
        LocoThemePreset.snowWhite => 'Snow White',
        LocoThemePreset.goldenWhite => 'Golden White',
        LocoThemePreset.mildWhite => 'Mild White',
        LocoThemePreset.githubDark => 'GitHub Dark',
        LocoThemePreset.pureDark => 'Pure Dark',
        LocoThemePreset.draculaDark => 'Dracula Dark',
      };

  bool get isDark => switch (this) {
        LocoThemePreset.snowWhite ||
        LocoThemePreset.goldenWhite ||
        LocoThemePreset.mildWhite =>
          false,
        LocoThemePreset.githubDark ||
        LocoThemePreset.pureDark ||
        LocoThemePreset.draculaDark =>
          true,
      };
}

enum FileConflictAction { ask, rename, skip, replace }

class DeviceInfoModel {
  final String id;
  final String name;
  final String platform; // Windows, Android
  final String deviceType; // Desktop, Laptop, Phone, Tablet
  final String ipAddress;
  final int port;
  final String fingerprint;
  final String discoveryCode;
  final String brand; // Hardware brand/manufacturer/model hint (e.g. iQOO, vivo, Gigabyte, HP)
  final DeviceConnectionStatus status;
  final DateTime lastActive;
  final String connectionMethod; // LAN Discovery, QR Code, 4-Digit Code, Manual IP
  final double lastSpeedBps;
  final bool isPaired;
  final bool isTrusted;
  final bool clipboardAllowed;
  final bool isWhitelisted;
  final String? pairingTokenHash;

  const DeviceInfoModel({
    required this.id,
    required this.name,
    required this.platform,
    required this.deviceType,
    required this.ipAddress,
    required this.port,
    required this.fingerprint,
    this.discoveryCode = '',
    this.brand = '',
    this.status = DeviceConnectionStatus.offline,
    required this.lastActive,
    this.connectionMethod = 'LAN Discovery',
    this.lastSpeedBps = 0,
    this.isPaired = false,
    this.isTrusted = false,
    this.clipboardAllowed = true,
    this.isWhitelisted = false,
    this.pairingTokenHash,
  });

  bool get isOnline => status == DeviceConnectionStatus.connected;

  DeviceInfoModel copyWith({
    String? name,
    String? platform,
    String? deviceType,
    String? ipAddress,
    int? port,
    String? fingerprint,
    String? discoveryCode,
    String? brand,
    DeviceConnectionStatus? status,
    DateTime? lastActive,
    String? connectionMethod,
    double? lastSpeedBps,
    bool? isPaired,
    bool? isTrusted,
    bool? clipboardAllowed,
    bool? isWhitelisted,
    String? pairingTokenHash,
  }) {
    return DeviceInfoModel(
      id: id,
      name: name ?? this.name,
      platform: platform ?? this.platform,
      deviceType: deviceType ?? this.deviceType,
      ipAddress: ipAddress ?? this.ipAddress,
      port: port ?? this.port,
      fingerprint: fingerprint ?? this.fingerprint,
      discoveryCode: discoveryCode ?? this.discoveryCode,
      brand: brand ?? this.brand,
      status: status ?? this.status,
      lastActive: lastActive ?? this.lastActive,
      connectionMethod: connectionMethod ?? this.connectionMethod,
      lastSpeedBps: lastSpeedBps ?? this.lastSpeedBps,
      isPaired: isPaired ?? this.isPaired,
      isTrusted: isTrusted ?? this.isTrusted,
      clipboardAllowed: clipboardAllowed ?? this.clipboardAllowed,
      isWhitelisted: isWhitelisted ?? this.isWhitelisted,
      pairingTokenHash: pairingTokenHash ?? this.pairingTokenHash,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'name': name,
        'platform': platform,
        'device_type': deviceType,
        'ip_address': ipAddress,
        'port': port,
        'fingerprint': fingerprint,
        'brand': brand,
        'last_active': lastActive.millisecondsSinceEpoch,
        'connection_method': connectionMethod,
        'last_speed_bps': lastSpeedBps,
        'is_paired': isPaired ? 1 : 0,
        'is_trusted': isTrusted ? 1 : 0,
        'clipboard_allowed': clipboardAllowed ? 1 : 0,
        'is_whitelisted': isWhitelisted ? 1 : 0,
        'pairing_token_hash': pairingTokenHash,
      };

  factory DeviceInfoModel.fromDbMap(Map<String, dynamic> map) {
    return DeviceInfoModel(
      id: map['id'] as String,
      name: map['name'] as String,
      platform: map['platform'] as String,
      deviceType: map['device_type'] as String,
      ipAddress: map['ip_address'] as String,
      port: map['port'] as int,
      fingerprint: map['fingerprint'] as String,
      brand: (map['brand'] as String?) ?? '',
      status: DeviceConnectionStatus.offline,
      lastActive: DateTime.fromMillisecondsSinceEpoch(map['last_active'] as int),
      connectionMethod: (map['connection_method'] as String?) ?? 'LAN Discovery',
      lastSpeedBps: (map['last_speed_bps'] as num?)?.toDouble() ?? 0,
      isPaired: (map['is_paired'] as int?) == 1,
      isTrusted: (map['is_trusted'] as int?) == 1,
      clipboardAllowed: (map['clipboard_allowed'] as int?) != 0,
      isWhitelisted: (map['is_whitelisted'] as int?) == 1,
      pairingTokenHash: map['pairing_token_hash'] as String?,
    );
  }
}

class PendingTransferFile {
  final String id;
  final String name;
  final String path;
  final int size;
  final String extension;
  final bool isDirectory;

  const PendingTransferFile({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.extension,
    this.isDirectory = false,
  });
}

class TransferRecord {
  final String id;
  final String fileName;
  final String filePath;
  final String fileType;
  final int fileSize;
  final TransferDirection direction;
  final TransferStatus status;
  final String peerDeviceId;
  final String peerDeviceName;
  final DateTime timestamp;
  final String? sha256;
  final int bytesTransferred;
  final String? errorMessage;

  const TransferRecord({
    required this.id,
    required this.fileName,
    required this.filePath,
    required this.fileType,
    required this.fileSize,
    required this.direction,
    required this.status,
    required this.peerDeviceId,
    required this.peerDeviceName,
    required this.timestamp,
    this.sha256,
    this.bytesTransferred = 0,
    this.errorMessage,
  });

  TransferRecord copyWith({
    TransferStatus? status,
    int? bytesTransferred,
    String? filePath,
    String? sha256,
    String? errorMessage,
  }) {
    return TransferRecord(
      id: id,
      fileName: fileName,
      filePath: filePath ?? this.filePath,
      fileType: fileType,
      fileSize: fileSize,
      direction: direction,
      status: status ?? this.status,
      peerDeviceId: peerDeviceId,
      peerDeviceName: peerDeviceName,
      timestamp: timestamp,
      sha256: sha256 ?? this.sha256,
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'file_name': fileName,
        'file_path': filePath,
        'file_type': fileType,
        'file_size': fileSize,
        'direction': direction.name,
        'status': status.name,
        'peer_device_id': peerDeviceId,
        'peer_device_name': peerDeviceName,
        'timestamp': timestamp.millisecondsSinceEpoch,
        'sha256': sha256,
        'bytes_transferred': bytesTransferred,
        'error_message': errorMessage,
      };

  factory TransferRecord.fromDbMap(Map<String, dynamic> map) {
    return TransferRecord(
      id: map['id'] as String,
      fileName: map['file_name'] as String,
      filePath: map['file_path'] as String,
      fileType: map['file_type'] as String,
      fileSize: map['file_size'] as int,
      direction: TransferDirection.values.byName(map['direction'] as String),
      status: TransferStatus.values.byName(map['status'] as String),
      peerDeviceId: map['peer_device_id'] as String,
      peerDeviceName: map['peer_device_name'] as String,
      timestamp: DateTime.fromMillisecondsSinceEpoch(map['timestamp'] as int),
      sha256: map['sha256'] as String?,
      bytesTransferred: (map['bytes_transferred'] as int?) ?? 0,
      errorMessage: map['error_message'] as String?,
    );
  }
}

class HubRecipientProgress {
  final String deviceId;
  final String deviceName;
  final double progress; // 0.0 .. 1.0
  final TransferStatus status;
  final double speedBps;
  final String? error;

  const HubRecipientProgress({
    required this.deviceId,
    required this.deviceName,
    this.progress = 0,
    this.status = TransferStatus.inProgress,
    this.speedBps = 0,
    this.error,
  });

  HubRecipientProgress copyWith({
    double? progress,
    TransferStatus? status,
    double? speedBps,
    String? error,
  }) {
    return HubRecipientProgress(
      deviceId: deviceId,
      deviceName: deviceName,
      progress: progress ?? this.progress,
      status: status ?? this.status,
      speedBps: speedBps ?? this.speedBps,
      error: error ?? this.error,
    );
  }
}

class ClipboardEntry {
  final String id;
  final String content;
  final DateTime timestamp;
  final String sourceDeviceName;
  final bool isIncoming;

  const ClipboardEntry({
    required this.id,
    required this.content,
    required this.timestamp,
    required this.sourceDeviceName,
    required this.isIncoming,
  });
}

class PhoneNotificationRecord {
  final String id;
  final String notifKey;
  final String peerId;
  final String peerName;
  final String pkg;
  final String appName;
  final String title;
  final String body;
  final String otpCode;
  final bool canReply;
  final bool isActive;
  final DateTime timestamp;
  final String appIconBase64;

  const PhoneNotificationRecord({
    required this.id,
    required this.notifKey,
    required this.peerId,
    required this.peerName,
    this.pkg = '',
    this.appName = '',
    required this.title,
    required this.body,
    this.otpCode = '',
    this.canReply = false,
    this.isActive = true,
    required this.timestamp,
    this.appIconBase64 = '',
  });

  PhoneNotificationRecord copyWith({
    bool? isActive,
    String? title,
    String? body,
    bool? canReply,
    String? appIconBase64,
  }) {
    return PhoneNotificationRecord(
      id: id,
      notifKey: notifKey,
      peerId: peerId,
      peerName: peerName,
      pkg: pkg,
      appName: appName,
      title: title ?? this.title,
      body: body ?? this.body,
      otpCode: otpCode,
      canReply: canReply ?? this.canReply,
      isActive: isActive ?? this.isActive,
      timestamp: timestamp,
      appIconBase64: appIconBase64 ?? this.appIconBase64,
    );
  }
}

class ActivePhoneCall {
  final String peerId;
  final String peerName;
  final String number;
  final String status; // Dialing, Ringing, Active on Phone
  final DateTime startedAt;
  final bool isOutgoing;

  const ActivePhoneCall({
    required this.peerId,
    required this.peerName,
    required this.number,
    required this.status,
    required this.startedAt,
    this.isOutgoing = false,
  });
}

class AppSettings {
  final String deviceName;
  final int speedLimitBps; // 0 = Unlimited
  final AppearanceMode appearanceMode;
  final LocoThemePreset themePreset;
  final int accentColorValue;
  final bool clipboardSyncEnabled;
  final bool clipboardPermissionGranted;
  final bool clipboardPaused;
  final bool autoReceiveTrustedOnly;
  final bool showTransferNotifications;
  final String receiveLocation;
  final FileConflictAction fileConflictAction;
  final bool startOnBoot;
  final bool minimizeToTray;
  final bool oneClickShare;
  final bool showSidePopups;
  final bool callHandoffEnabled;
  final bool notificationHandoffEnabled;
  final int notificationCooldownSeconds;
  final LaunchMode defaultLaunchMode;
  final bool callRingtoneEnabled;
  final int defaultMicIndex;
  final int defaultSpeakerIndex;
  final int mirrorTargetFps; // 30, 60, 90, 120
  final int mirrorMaxResolution; // 480, 720, 1080, 0 (native)
  final bool mirrorAudioEnabled;
  final String language;

  const AppSettings({
    required this.deviceName,
    this.speedLimitBps = 0,
    this.appearanceMode = AppearanceMode.light,
    this.themePreset = LocoThemePreset.goldenWhite,
    this.accentColorValue = 0xFFFFD54F,
    this.clipboardSyncEnabled = false,
    this.clipboardPermissionGranted = false,
    this.clipboardPaused = false,
    this.autoReceiveTrustedOnly = false,
    this.showTransferNotifications = true,
    required this.receiveLocation,
    this.fileConflictAction = FileConflictAction.ask,
    this.startOnBoot = false,
    this.minimizeToTray = true,
    this.oneClickShare = false,
    this.showSidePopups = true,
    this.callHandoffEnabled = true,
    this.notificationHandoffEnabled = true,
    this.notificationCooldownSeconds = 0,
    this.defaultLaunchMode = LaunchMode.windowed,
    this.callRingtoneEnabled = true,
    this.defaultMicIndex = -1,
    this.defaultSpeakerIndex = -1,
    this.mirrorTargetFps = 60,
    this.mirrorMaxResolution = 720,
    this.mirrorAudioEnabled = true,
    this.language = 'English',
  });

  Color get accentColor => Color(accentColorValue);

  AppSettings copyWith({
    String? deviceName,
    int? speedLimitBps,
    AppearanceMode? appearanceMode,
    LocoThemePreset? themePreset,
    int? accentColorValue,
    bool? clipboardSyncEnabled,
    bool? clipboardPermissionGranted,
    bool? clipboardPaused,
    bool? autoReceiveTrustedOnly,
    bool? showTransferNotifications,
    String? receiveLocation,
    FileConflictAction? fileConflictAction,
    bool? startOnBoot,
    bool? minimizeToTray,
    bool? oneClickShare,
    bool? showSidePopups,
    bool? callHandoffEnabled,
    bool? notificationHandoffEnabled,
    int? notificationCooldownSeconds,
    LaunchMode? defaultLaunchMode,
    bool? callRingtoneEnabled,
    int? defaultMicIndex,
    int? defaultSpeakerIndex,
    int? mirrorTargetFps,
    int? mirrorMaxResolution,
    bool? mirrorAudioEnabled,
    String? language,
  }) {
    return AppSettings(
      deviceName: deviceName ?? this.deviceName,
      speedLimitBps: speedLimitBps ?? this.speedLimitBps,
      appearanceMode: appearanceMode ?? this.appearanceMode,
      themePreset: themePreset ?? this.themePreset,
      accentColorValue: accentColorValue ?? this.accentColorValue,
      clipboardSyncEnabled: clipboardSyncEnabled ?? this.clipboardSyncEnabled,
      clipboardPermissionGranted: clipboardPermissionGranted ?? this.clipboardPermissionGranted,
      clipboardPaused: clipboardPaused ?? this.clipboardPaused,
      autoReceiveTrustedOnly: autoReceiveTrustedOnly ?? this.autoReceiveTrustedOnly,
      showTransferNotifications: showTransferNotifications ?? this.showTransferNotifications,
      receiveLocation: receiveLocation ?? this.receiveLocation,
      fileConflictAction: fileConflictAction ?? this.fileConflictAction,
      startOnBoot: startOnBoot ?? this.startOnBoot,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      oneClickShare: oneClickShare ?? this.oneClickShare,
      showSidePopups: showSidePopups ?? this.showSidePopups,
      callHandoffEnabled: callHandoffEnabled ?? this.callHandoffEnabled,
      notificationHandoffEnabled: notificationHandoffEnabled ?? this.notificationHandoffEnabled,
      notificationCooldownSeconds: notificationCooldownSeconds ?? this.notificationCooldownSeconds,
      defaultLaunchMode: defaultLaunchMode ?? this.defaultLaunchMode,
      callRingtoneEnabled: callRingtoneEnabled ?? this.callRingtoneEnabled,
      defaultMicIndex: defaultMicIndex ?? this.defaultMicIndex,
      defaultSpeakerIndex: defaultSpeakerIndex ?? this.defaultSpeakerIndex,
      mirrorTargetFps: mirrorTargetFps ?? this.mirrorTargetFps,
      mirrorMaxResolution: mirrorMaxResolution ?? this.mirrorMaxResolution,
      mirrorAudioEnabled: mirrorAudioEnabled ?? this.mirrorAudioEnabled,
      language: language ?? this.language,
    );
  }
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String formatRelativeTime(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inSeconds < 60) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} hr ago';
  return '${diff.inDays} d ago';
}
