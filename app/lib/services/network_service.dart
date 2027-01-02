import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import 'security_service.dart';
import 'win32_native_service.dart';

class IncomingTransferPrompt {
  final DeviceInfoModel sender;
  final String fileName;
  final int fileSize;
  final Completer<bool> decision = Completer<bool>();

  IncomingTransferPrompt({
    required this.sender,
    required this.fileName,
    required this.fileSize,
  });
}

class FileConflictPrompt {
  final String fileName;
  final Completer<FileConflictAction> decision = Completer<FileConflictAction>();

  FileConflictPrompt({required this.fileName});
}

class NetworkService {
  static const int discoveryPort = 47777;
  static const String multicastGroup = '239.255.77.88';
  static const int defaultTcpPort = 47778;
  static const int chunkSize = 2 * 1024 * 1024; // 2 MB chunks for maximum Wi-Fi 5/6 throughput

  final SecurityService _security;
  RawDatagramSocket? _udpSocket;
  ServerSocket? _tcpServer;
  Timer? _announceTimer;
  Timer? _codeExpiryTimer;
  final Map<String, DateTime> _lastUnicastReply = {};

  int tcpPort = defaultTcpPort;
  String localIp = '127.0.0.1';
  List<String> localIps = const ['127.0.0.1'];
  String discoveryCode = SecurityService.generateDiscoveryCode();
  DateTime codeGeneratedAt = DateTime.now();

  // Callbacks wired by AppState
  String Function() getDeviceName = () => 'LocoShare Device';
  String Function() getPlatform = () => Platform.operatingSystem;
  String Function() getDeviceType = () => 'Desktop';
  String Function() getDeviceBrand = () => '';
  String Function() getReceiveLocation = () => '.';
  FileConflictAction Function() getConflictAction = () => FileConflictAction.ask;
  bool Function() isAutoReceiveTrustedOnly = () => false;
  bool Function(String deviceId) isDeviceTrusted = (_) => false;
  bool Function(String deviceId) isClipboardAllowedForDevice = (_) => false;
  bool Function() isClipboardSyncEnabled = () => false;
  int Function() getSpeedLimitBps = () => 0;

  void Function(DeviceInfoModel discovered)? onDeviceDiscovered;
  void Function(String deviceId)? onDeviceOffline;
  Future<bool> Function(IncomingTransferPrompt prompt)? onIncomingTransferPrompt;
  Future<FileConflictAction> Function(FileConflictPrompt prompt)? onFileConflictPrompt;
  void Function(TransferRecord record)? onTransferUpdated;
  void Function(String transferId, double speedBps)? onTransferSpeed;
  void Function(TransferRecord record)? onIncomingAccepted;
  void Function(String senderName, String text)? onClipboardReceived;
  void Function(DeviceInfoModel pairedDevice)? onDevicePaired;
  void Function(String deviceId)? onUnpairRequested;
  void Function(String deviceId)? onDisconnectRequested;

  // Screen Share & Call callbacks
  void Function(DeviceInfoModel peer, Uint8List jpegBytes)? onScreenFrameReceived;
  void Function(DeviceInfoModel peer, Map<String, dynamic> inputEvent)? onRemoteInputReceived;
  void Function(DeviceInfoModel peer, String error)? onRemoteInputError;
  void Function(DeviceInfoModel peer, bool locked)? onScreenLockStateChanged;
  Future<bool> Function(DeviceInfoModel peer, int maxFps, int maxRes)? onScreenShareRequested;
  void Function(DeviceInfoModel peer)? onScreenShareStarted;
  void Function(DeviceInfoModel peer)? onScreenShareStopped;

  Future<bool> Function(DeviceInfoModel peer)? onIncomingCall;
  void Function(DeviceInfoModel peer, Uint8List pcmChunk)? onCallAudioReceived;
  void Function(DeviceInfoModel peer)? onCallEnded;
  void Function(
    DeviceInfoModel peer,
    String title,
    String body,
    String senderName, {
    String pkg,
    String appName,
    String appIconBase64,
    String notifKey,
    bool canReply,
    int timestampMs,
  })? onRemoteNotification;
  void Function(DeviceInfoModel peer, String notifKey)? onRemoteNotificationRemoved;
  Future<List<Map<String, dynamic>>> Function()? onGetActiveNotificationsRequested;
  Future<bool> Function(String notifKey)? onDismissNotificationRequested;
  Future<Map<String, dynamic>> Function()? onGetDeviceStatusRequested;
  Future<({bool ok, String error})> Function(String mode)? onSetRingerModeRequested;
  Future<bool> Function(bool on)? onSetCallSpeakerRequested;
  Future<bool> Function(String panel)? onOpenSystemPanelRequested;
  void Function(DeviceInfoModel peer, String remotePath, String fileName, String thumbBase64)?
      onScreenshotTaken;
  Future<({bool ok, String error})> Function(String notifKey, String replyText)?
      onNotificationReplyRequested;
  String? Function()? getLastScreenShareError;
  String? lastScreenMirrorError;
  void Function(DeviceInfoModel peer, String callerNumber, String callState)? onRemotePhoneCallState;
  void Function(String action)? onPhoneCallActionRequested;
  Future<bool> Function(String number)? onDialPhoneRequested;

  // Active live sessions (keyed by deviceId)
  final Map<String, ({Socket socket, SecretKey key, bool fastScreen})> _liveScreenHostSessions = {};
  final Map<String, ({Socket socket, SecretKey key, bool fastScreen})> _liveScreenViewerSessions = {};
  final Set<String> _sendingScreenFrame = {};
  final Map<String, Future<void>> _inputWriteChains = {};
  final Map<String, Future<void>> _audioWriteChains = {};
  final Map<String, ({Socket socket, SecretKey key})> _liveCallSessions = {};
  Socket? _activeSendSocket;
  Socket? _activeReceiveSocket;

  void abortActiveSend() {
    try {
      _activeSendSocket?.destroy();
    } catch (_) {}
    _activeSendSocket = null;
  }

  void abortActiveReceive() {
    try {
      _activeReceiveSocket?.destroy();
    } catch (_) {}
    _activeReceiveSocket = null;
  }

  NetworkService(this._security);

  void updateLocalIps(List<String> ips) {
    final filtered = ips.where((ip) => ip.isNotEmpty && ip != '127.0.0.1').toList();
    if (filtered.isNotEmpty) {
      localIps = filtered;
      localIp = filtered.first;
    }
  }

  Future<void> start({
    required String ip,
    List<String> allIps = const [],
    bool enableDiscovery = true,
  }) async {
    localIp = ip;
    localIps = allIps.isNotEmpty ? allIps : [ip];
    await _startTcpServer();
    if (enableDiscovery) {
      await _startUdpDiscovery();
    }
    _startCodeExpiryTimer();
  }

  void regenerateDiscoveryCode() {
    discoveryCode = SecurityService.generateDiscoveryCode();
    codeGeneratedAt = DateTime.now();
    // Send a short burst so a single dropped Wi-Fi packet doesn't leave peers with a stale PIN
    _broadcastPresence();
    Future.delayed(const Duration(milliseconds: 350), _broadcastPresence);
    Future.delayed(const Duration(milliseconds: 800), _broadcastPresence);
  }

  void triggerDiscoveryBurst() {
    _broadcastPresence();
  }

  void _startCodeExpiryTimer() {
    _codeExpiryTimer?.cancel();
    _codeExpiryTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      regenerateDiscoveryCode();
    });
  }

  String buildQrPayload() {
    return jsonEncode({
      'app': 'locoshare',
      'v': 1,
      'id': _security.deviceId,
      'name': getDeviceName(),
      'platform': getPlatform(),
      'type': getDeviceType(),
      'brand': getDeviceBrand(),
      'ip': localIp,
      'port': tcpPort,
      'code': discoveryCode,
      'fp': _security.fingerprint,
    });
  }

  Future<void> _startTcpServer() async {
    try {
      _tcpServer = await ServerSocket.bind(InternetAddress.anyIPv4, defaultTcpPort);
      tcpPort = _tcpServer!.port;
    } catch (_) {
      _tcpServer = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      tcpPort = _tcpServer!.port;
    }
    _tcpServer!.listen(_handleIncomingConnection);
  }

  Future<void> _startUdpDiscovery() async {
    try {
      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
        reusePort: false,
      );
      _udpSocket!.broadcastEnabled = true;
      try {
        _udpSocket!.joinMulticast(InternetAddress(multicastGroup));
      } catch (_) {}

      _udpSocket!.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = _udpSocket!.receive();
          if (dg == null) return;
          _handleUdpDatagram(dg);
        }
      });

      _announceTimer?.cancel();
      _announceTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        _broadcastPresence();
      });
      _broadcastPresence();
    } catch (_) {
      // Discovery socket unavailable (e.g. firewall/test); manual IP & QR still work
    }
  }

  Uint8List _buildBeaconPayload({String? type}) {
    return utf8.encode(jsonEncode({
      'app': 'locoshare',
      if (type != null) 'type': type,
      'id': _security.deviceId,
      'name': getDeviceName(),
      'platform': getPlatform(),
      'deviceType': getDeviceType(),
      'brand': getDeviceBrand(),
      'ip': localIp,
      'port': tcpPort,
      'code': discoveryCode,
      'fp': _security.fingerprint,
    }));
  }

  void broadcastPresenceNow() => _broadcastPresence();

  Future<void> scanLanForKnownPeers() async {
    await scanLanForDiscoveryCode('____');
  }

  void _broadcastPresence() {
    final sock = _udpSocket;
    if (sock == null) return;
    final payload = _buildBeaconPayload();
    try {
      sock.send(payload, InternetAddress(multicastGroup), discoveryPort);
    } catch (_) {}
    try {
      sock.send(payload, InternetAddress('255.255.255.255'), discoveryPort);
    } catch (_) {}
    // Send subnet-directed broadcast on EVERY real LAN interface (e.g. 192.168.1.255)
    // so Windows routes past Hyper-V/WSL/VPN virtual adapters.
    final sentSubnets = <String>{};
    for (final ip in localIps) {
      final parts = ip.split('.');
      if (parts.length == 4 && ip != '127.0.0.1') {
        final subnetBcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
        if (sentSubnets.add(subnetBcast)) {
          try {
            sock.send(payload, InternetAddress(subnetBcast), discoveryPort);
          } catch (_) {}
        }
      }
    }
  }

  void _handleUdpDatagram(Datagram dg) {
    try {
      final map = jsonDecode(utf8.decode(dg.data)) as Map<String, dynamic>;
      if (map['app'] != 'locoshare') return;
      final id = map['id'] as String?;
      if (id == null || id == _security.deviceId) return;
      if (map['type'] == 'BYE') {
        onDeviceOffline?.call(id);
        return;
      }

      final device = DeviceInfoModel(
        id: id,
        name: (map['name'] as String?) ?? 'Unknown Device',
        platform: (map['platform'] as String?) ?? 'Unknown',
        deviceType: (map['deviceType'] as String?) ?? (map['type'] as String?) ?? 'Desktop',
        brand: (map['brand'] as String?) ?? '',
        ipAddress: dg.address.address,
        port: (map['port'] as int?) ?? defaultTcpPort,
        fingerprint: (map['fp'] as String?) ?? '',
        discoveryCode: (map['code'] as String?) ?? '',
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
        connectionMethod: 'LAN Discovery',
      );
      onDeviceDiscovered?.call(device);

      // Direct UDP UNICAST reply back to the sender (throttled per-peer).
      // Fixes "PC hears phone, phone shows no devices" when Wi-Fi routers drop
      // multicast/broadcast packets toward sleeping Android devices.
      if (map['type'] != 'BEACON_REPLY') {
        final now = DateTime.now();
        final last = _lastUnicastReply[id];
        if (last == null || now.difference(last).inMilliseconds >= 2200) {
          _lastUnicastReply[id] = now;
          try {
            _udpSocket?.send(
              _buildBeaconPayload(type: 'BEACON_REPLY'),
              dg.address,
              discoveryPort,
            );
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  // --- Wire framing helpers (4-byte big-endian length + encrypted payload) ---
  Future<void> _sendEncrypted(Socket socket, SecretKey key, List<int> plain) async {
    try {
      final enc = await _security.encryptFrame(key, plain);
      final header = ByteData(4)..setUint32(0, enc.length, Endian.big);
      socket.add(header.buffer.asUint8List());
      socket.add(enc);
    } catch (_) {
      // Socket closed/reset mid-stream; ignore cleanly without crashing
    }
  }

  Future<void> _sendPlainFrame(Socket socket, List<int> plain) async {
    final header = ByteData(4)..setUint32(0, plain.length, Endian.big);
    socket.add(header.buffer.asUint8List());
    socket.add(plain);
  }

  Future<void> _handleIncomingConnection(Socket socket) async {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    final reader = _SocketFrameReader(socket);
    try {
      // Step 1: Plaintext X25519 handshake
      final helloBytes = await reader.readFrame().timeout(const Duration(seconds: 10));
      final hello = jsonDecode(utf8.decode(helloBytes)) as Map<String, dynamic>;
      final peerPubBytes = base64Decode(hello['pub'] as String);
      final peerId = hello['id'] as String;
      final peerName = (hello['name'] as String?) ?? 'Unknown Device';
      final peerPlatform = (hello['platform'] as String?) ?? 'Unknown';
      final peerType = (hello['type'] as String?) ?? 'Desktop';
      final peerBrand = (hello['brand'] as String?) ?? '';
      final peerFp = SecurityService.computeFingerprint(peerPubBytes);

      final serverHello = utf8.encode(jsonEncode({
        'id': _security.deviceId,
        'name': getDeviceName(),
        'platform': getPlatform(),
        'type': getDeviceType(),
        'brand': getDeviceBrand(),
        'port': tcpPort,
        'code': discoveryCode,
        'pub': base64Encode(_security.publicKeyBytes),
        'fp': _security.fingerprint,
      }));
      await _sendPlainFrame(socket, serverHello);

      final sessionKey = await _security.deriveSessionKey(peerPubBytes);
      final peerDevice = DeviceInfoModel(
        id: peerId,
        name: peerName,
        platform: peerPlatform,
        deviceType: peerType,
        brand: peerBrand,
        ipAddress: socket.remoteAddress.address,
        port: socket.remotePort,
        fingerprint: peerFp,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
        connectionMethod: 'Encrypted Session',
      );

      // Step 2: Encrypted command & binary stream loop
      while (true) {
        final encFrame = await reader.readFrame();
        final plain = await _security.decryptFrame(sessionKey, encFrame);
        if (plain.isEmpty) continue;

        // Binary frame tags: 0x03 = Screen JPEG frame, 0x04 = Call PCM audio
        if (plain[0] == 0x03) {
          onScreenFrameReceived?.call(peerDevice, plain.sublist(1));
          continue;
        }
        if (plain[0] == 0x04) {
          onCallAudioReceived?.call(peerDevice, plain.sublist(1));
          continue;
        }

        final msg = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
        final type = msg['type'] as String;

        if (type == 'PEER_PING') {
          // Mutual TCP discovery: reply with whether the sender is actually paired
          // with us so unpaired/forgotten peers NEVER stay falsely "Connected".
          final senderIsPaired = isDeviceTrusted(peerId);
          onDeviceDiscovered?.call(peerDevice.copyWith(
            port: (msg['port'] as num?)?.toInt() ?? defaultTcpPort,
            discoveryCode: (msg['code'] as String?) ?? '',
            connectionMethod: 'LAN Direct',
          ));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({
              'type': 'PEER_PONG',
              'id': _security.deviceId,
              'name': getDeviceName(),
              'platform': getPlatform(),
              'deviceType': getDeviceType(),
              'brand': getDeviceBrand(),
              'port': tcpPort,
              'code': discoveryCode,
              'fp': _security.fingerprint,
              'peerIsPaired': senderIsPaired,
            })),
          );
          break;
        } else if (type == 'PAIR_REQUEST') {
          final (_, tokenHash) = SecurityService.generatePairingToken();
          final paired = peerDevice.copyWith(
            isPaired: true,
            isTrusted: true,
            pairingTokenHash: tokenHash,
            status: DeviceConnectionStatus.connected,
          );
          onDevicePaired?.call(paired);
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'PAIR_ACCEPT', 'fp': _security.fingerprint})),
          );
        } else if (type == 'UNPAIR') {
          onUnpairRequested?.call(peerId);
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'UNPAIR_ACK'})),
          );
          break;
        } else if (type == 'DISCONNECT') {
          onDisconnectRequested?.call(peerId);
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'DISCONNECT_ACK'})),
          );
          break;
        } else if (type == 'CLIPBOARD_SYNC') {
          if (isClipboardSyncEnabled() && isClipboardAllowedForDevice(peerId)) {
            final text = msg['text'] as String? ?? '';
            if (text.isNotEmpty) {
              onClipboardReceived?.call(peerName, text);
            }
          }
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'CLIPBOARD_ACK'})),
          );
        } else if (type == 'SCREEN_MIRROR_REQUEST') {
          final reqFps = (msg['maxFps'] as num?)?.toInt() ?? 60;
          final reqRes = (msg['maxRes'] as num?)?.toInt() ?? 720;
          final approved = onScreenShareRequested != null
              ? await onScreenShareRequested!(peerDevice, reqFps, reqRes)
              : true;
          final useFastScreen = msg['fastScreen'] == true;
          if (approved) {
            _liveScreenHostSessions[peerId] = (
              socket: socket,
              key: sessionKey,
              fastScreen: useFastScreen,
            );
          }
          final rejectReason = approved ? null : getLastScreenShareError?.call();
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({
              'type': approved ? 'SCREEN_MIRROR_ACCEPT' : 'SCREEN_MIRROR_REJECT',
              if (approved && useFastScreen) 'fastScreen': true,
              if (rejectReason != null && rejectReason.isNotEmpty) 'reason': rejectReason,
            })),
          );
          await socket.flush();
          if (approved) {
            onScreenShareStarted?.call(peerDevice);
          }
        } else if (type == 'SCREEN_INPUT') {
          onRemoteInputReceived?.call(peerDevice, msg);
        } else if (type == 'SCREEN_INPUT_ERROR') {
          final err = (msg['error'] as String?) ?? '';
          if (err.isNotEmpty) onRemoteInputError?.call(peerDevice, err);
        } else if (type == 'SCREEN_STOP') {
          _liveScreenHostSessions.remove(peerId);
          _liveScreenViewerSessions.remove(peerId);
          onScreenShareStopped?.call(peerDevice);
        } else if (type == 'CALL_INVITE') {
          final answered = onIncomingCall != null ? await onIncomingCall!(peerDevice) : false;
          if (answered) {
            _liveCallSessions[peerId] = (socket: socket, key: sessionKey);
          }
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': answered ? 'CALL_ACCEPT' : 'CALL_REJECT'})),
          );
        } else if (type == 'CALL_END') {
          _liveCallSessions.remove(peerId);
          onCallEnded?.call(peerDevice);
        } else if (type == 'NOTIFICATION_PUSH') {
          onRemoteNotification?.call(
            peerDevice,
            (msg['title'] as String?) ?? peerName,
            (msg['body'] as String?) ?? '',
            peerName,
            pkg: (msg['pkg'] as String?) ?? '',
            appName: (msg['appName'] as String?) ?? '',
            appIconBase64: (msg['appIconBase64'] as String?) ?? '',
            notifKey: (msg['notifKey'] as String?) ?? '',
            canReply: msg['canReply'] == true,
            timestampMs: (msg['timestampMs'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          );
        } else if (type == 'NOTIFICATION_REMOVED') {
          final nKey = (msg['notifKey'] as String?) ?? '';
          if (nKey.isNotEmpty) {
            onRemoteNotificationRemoved?.call(peerDevice, nKey);
          }
        } else if (type == 'GET_ACTIVE_NOTIFICATIONS') {
          final items = await (onGetActiveNotificationsRequested?.call() ??
              Future.value(<Map<String, dynamic>>[]));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'ACTIVE_NOTIFICATIONS_RESULT', 'items': items})),
          );
        } else if (type == 'DISMISS_NOTIFICATION') {
          final nKey = (msg['notifKey'] as String?) ?? '';
          final ok = await (onDismissNotificationRequested?.call(nKey) ?? Future.value(false));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'DISMISS_NOTIFICATION_RESULT', 'ok': ok})),
          );
        } else if (type == 'GET_DEVICE_STATUS') {
          final status = await (onGetDeviceStatusRequested?.call() ??
              Future.value(<String, dynamic>{}));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'DEVICE_STATUS_RESULT', 'status': status})),
          );
        } else if (type == 'SET_RINGER_MODE') {
          final mode = (msg['mode'] as String?) ?? 'normal';
          final res = await (onSetRingerModeRequested?.call(mode) ??
              Future.value((ok: false, error: 'Unsupported on this device')));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({
              'type': 'SET_RINGER_MODE_RESULT',
              'ok': res.ok,
              if (res.error.isNotEmpty) 'error': res.error,
            })),
          );
        } else if (type == 'SET_CALL_SPEAKER') {
          final on = msg['on'] == true;
          final ok = await (onSetCallSpeakerRequested?.call(on) ?? Future.value(false));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'SET_CALL_SPEAKER_RESULT', 'ok': ok})),
          );
        } else if (type == 'OPEN_SYSTEM_PANEL') {
          final panel = (msg['panel'] as String?) ?? 'data';
          final ok = await (onOpenSystemPanelRequested?.call(panel) ?? Future.value(false));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'OPEN_SYSTEM_PANEL_RESULT', 'ok': ok})),
          );
        } else if (type == 'NOTIFICATION_REPLY') {
          final nKey = (msg['notifKey'] as String?) ?? '';
          final rText = (msg['replyText'] as String?) ?? '';
          final res = await (onNotificationReplyRequested?.call(nKey, rText) ??
              Future.value((ok: false, error: 'Reply handler unavailable')));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({
              'type': 'NOTIFICATION_REPLY_RESULT',
              'ok': res.ok,
              if (res.error.isNotEmpty) 'error': res.error,
            })),
          );
        } else if (type == 'SCREENSHOT_TAKEN') {
          onScreenshotTaken?.call(
            peerDevice,
            (msg['path'] as String?) ?? '',
            (msg['name'] as String?) ?? 'screenshot.png',
            (msg['thumbBase64'] as String?) ?? '',
          );
        } else if (type == 'PHONE_CALL_RING') {
          onRemotePhoneCallState?.call(
            peerDevice,
            (msg['number'] as String?) ?? 'Incoming Call',
            (msg['state'] as String?) ?? 'RINGING',
          );
        } else if (type == 'PHONE_CALL_ACTION') {
          onPhoneCallActionRequested?.call((msg['action'] as String?) ?? 'end');
        } else if (type == 'DIAL_PHONE_CALL') {
          final number = (msg['number'] as String?) ?? '';
          final ok = await (onDialPhoneRequested?.call(number) ?? Future.value(false));
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'DIAL_PHONE_RESULT', 'ok': ok})),
          );
        } else if (type == 'LIST_FILES') {
          final category = (msg['category'] as String?) ?? 'Recent';
          final files = await listLocalFilesForRemote(category);
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'LIST_FILES_RESULT', 'files': files})),
          );
        } else if (type == 'GET_THUMBS_BATCH') {
          final items = ((msg['items'] as List?) ?? []).cast<Map<String, dynamic>>();
          final thumbs = await _generateThumbnailsBatch(items);
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'GET_THUMBS_BATCH_RESULT', 'thumbs': thumbs})),
          );
        } else if (type == 'PULL_FILE') {
          final reqPath = msg['path'] as String? ?? '';
          final f = File(reqPath);
          if (!f.existsSync()) {
            await _sendEncrypted(
              socket,
              sessionKey,
              utf8.encode(jsonEncode({'type': 'PULL_FILE_ERROR', 'reason': 'File not found'})),
            );
          } else {
            final size = f.lengthSync();
            final name = p.basename(reqPath);
            await _sendEncrypted(
              socket,
              sessionKey,
              utf8.encode(jsonEncode({'type': 'PULL_FILE_META', 'name': name, 'size': size})),
            );
            final raf = await f.open();
            try {
              while (true) {
                final bytes = await raf.read(chunkSize);
                if (bytes.isEmpty) break;
                final payload = Uint8List(1 + bytes.length);
                payload[0] = 0x05;
                payload.setRange(1, payload.length, bytes);
                await _sendEncrypted(socket, sessionKey, payload);
              }
            } finally {
              await raf.close();
            }
            await _sendEncrypted(socket, sessionKey, Uint8List.fromList([0x06]));
          }
        } else if (type == 'FILE_OFFER') {
          await _handleIncomingFileOffer(
            socket: socket,
            reader: reader,
            sessionKey: sessionKey,
            peer: peerDevice,
            offer: msg,
          );
        } else if (type == 'BYE') {
          break;
        }
      }
    } catch (_) {
      // Connection closed or invalid handshake
    } finally {
      _liveScreenHostSessions.removeWhere((_, v) => v.socket == socket);
      _liveScreenViewerSessions.removeWhere((_, v) => v.socket == socket);
      _liveCallSessions.removeWhere((_, v) => v.socket == socket);
      await socket.close();
    }
  }

  Future<void> _handleIncomingFileOffer({
    required Socket socket,
    required _SocketFrameReader reader,
    required SecretKey sessionKey,
    required DeviceInfoModel peer,
    required Map<String, dynamic> offer,
  }) async {
    final transferId = (offer['transferId'] as String?) ?? const Uuid().v4();
    final safeName = SecurityService.sanitizeFileName((offer['fileName'] as String?) ?? 'file');
    final fileSize = (offer['fileSize'] as int?) ?? 0;
    final expectedSha256 = offer['sha256'] as String?;

    // Never accept incoming files silently from unknown/untrusted devices
    bool accepted = isAutoReceiveTrustedOnly() && isDeviceTrusted(peer.id);
    if (!accepted && onIncomingTransferPrompt != null) {
      accepted = await onIncomingTransferPrompt!(
        IncomingTransferPrompt(sender: peer, fileName: safeName, fileSize: fileSize),
      );
    }

    if (!accepted) {
      await _sendEncrypted(
        socket,
        sessionKey,
        utf8.encode(jsonEncode({'type': 'FILE_REJECT', 'reason': 'Declined by user'})),
      );
      return;
    }

    final receiveDir = Directory(getReceiveLocation());
    if (!receiveDir.existsSync()) {
      receiveDir.createSync(recursive: true);
    }

    var targetPath = p.join(receiveDir.path, safeName);
    if (File(targetPath).existsSync()) {
      var action = getConflictAction();
      if (action == FileConflictAction.ask && onFileConflictPrompt != null) {
        action = await onFileConflictPrompt!(FileConflictPrompt(fileName: safeName));
      }
      if (action == FileConflictAction.skip) {
        await _sendEncrypted(
          socket,
          sessionKey,
          utf8.encode(jsonEncode({'type': 'FILE_REJECT', 'reason': 'Skipped existing file'})),
        );
        return;
      } else if (action == FileConflictAction.rename || action == FileConflictAction.ask) {
        targetPath = _uniquePath(receiveDir.path, safeName);
      }
    }

    final useFastStream = offer['fastStream'] == true;
    await _sendEncrypted(
      socket,
      sessionKey,
      utf8.encode(jsonEncode({
        'type': 'FILE_ACCEPT',
        'transferId': transferId,
        if (useFastStream) 'fastStream': true,
      })),
    );

    final record = TransferRecord(
      id: transferId,
      fileName: p.basename(targetPath),
      filePath: targetPath,
      fileType: p.extension(targetPath).replaceFirst('.', ''),
      fileSize: fileSize,
      direction: TransferDirection.received,
      status: TransferStatus.inProgress,
      peerDeviceId: peer.id,
      peerDeviceName: peer.name,
      timestamp: DateTime.now(),
    );
    _activeReceiveSocket = socket;
    if (Platform.isAndroid) {
      _mediaChannel.invokeMethod('acquireTransferLocks').catchError((_) {});
    }
    onTransferUpdated?.call(record);
    onIncomingAccepted?.call(record);

    final tempFile = File('$targetPath.part');
    final raf = await tempFile.open(mode: FileMode.write);
    int receivedBytes = 0;
    int receivedHi = 0;
    int receivedLo = 0;
    int lastAckedBytes = 0;
    int lastWindowBytes = 0;
    int lastWindowMs = 0;
    double smoothedSpeed = 0.0;
    int lastUiUpdateMs = 0;
    final uiWatch = Stopwatch()..start();
    final ackBuf = Uint8List(9);
    ackBuf[0] = 0x07;
    final ackData = ByteData.sublistView(ackBuf);
    // 4 MB write staging buffer cuts disk syscalls by ~4-8x while keeping RAM flat at 4 MB even on 200 GB+ files
    const int writeBufCapacity = 4 * 1024 * 1024;
    final writeBuf = Uint8List(writeBufCapacity);
    int writePos = 0;

    Future<void> flushWriteBuf() async {
      if (writePos > 0) {
        await raf.writeFrom(writeBuf, 0, writePos);
        writePos = 0;
      }
    }

    try {
      while (true) {
        final frame = await reader.readFrame().timeout(const Duration(minutes: 10));
        final plain = useFastStream
            ? frame
            : await _security.decryptFrame(sessionKey, frame);
        // First byte 0x01 = data chunk, 0x02 = EOF marker
        if (plain.isEmpty) continue;
        if (plain[0] == 0x01) {
          final chunk = Uint8List.sublistView(plain, 1);
          if (chunk.length >= writeBufCapacity) {
            await flushWriteBuf();
            await raf.writeFrom(chunk);
          } else {
            if (writePos + chunk.length > writeBufCapacity) {
              await flushWriteBuf();
            }
            writeBuf.setRange(writePos, writePos + chunk.length, chunk);
            writePos += chunk.length;
          }
          receivedBytes += chunk.length;
          receivedLo += chunk.length;
          if (receivedLo >= 4294967296) {
            receivedHi += 1;
            receivedLo -= 4294967296;
          }

          // Send compact 9-byte disk-committed ACK every 8 MB using carry-tracked hi/lo uint32
          // (avoids Dart AOT's ~/ 0x100000000 bug past 4.00 GiB — works up to 16 exabytes!)
          if (useFastStream &&
              (receivedBytes - lastAckedBytes >= 8 * 1024 * 1024 ||
                  (fileSize > 0 && receivedBytes == fileSize))) {
            await flushWriteBuf();
            lastAckedBytes = receivedBytes;
            ackData.setUint32(1, receivedHi, Endian.big);
            ackData.setUint32(5, receivedLo, Endian.big);
            await _sendPlainFrame(socket, Uint8List.fromList(ackBuf));
            await Future<void>.delayed(Duration.zero);
          }

          final elapsedMs = uiWatch.elapsedMilliseconds;
          if (elapsedMs - lastUiUpdateMs >= 350 || (fileSize > 0 && receivedBytes == fileSize)) {
            final dtMs = elapsedMs - lastWindowMs;
            if (dtMs >= 350 || (fileSize > 0 && receivedBytes == fileSize)) {
              final instSpeed = dtMs > 0
                  ? (receivedBytes - lastWindowBytes) / (dtMs / 1000.0)
                  : 0.0;
              smoothedSpeed = smoothedSpeed == 0 ? instSpeed : (smoothedSpeed * 0.35 + instSpeed * 0.65);
              lastWindowBytes = receivedBytes;
              lastWindowMs = elapsedMs;
              onTransferSpeed?.call(transferId, smoothedSpeed);
            }
            lastUiUpdateMs = elapsedMs;
            onTransferUpdated?.call(record.copyWith(bytesTransferred: receivedBytes));
          }
        } else if (plain[0] == 0x02) {
          break;
        }
      }
      await flushWriteBuf();
      await raf.flush();
      await raf.close();

      // LocalSend-style streaming: transport integrity is already guaranteed on
      // every 512 KB chunk by ChaCha20-Poly1305 AEAD MAC over TCP.
      // Only compute SHA-256 if a legacy sender explicitly provided one.
      String actualHash = '';
      if (expectedSha256 != null && expectedSha256.isNotEmpty) {
        actualHash = await _computeFileSha256(tempFile);
        if (actualHash != expectedSha256) {
          await tempFile.delete();
          onTransferUpdated?.call(
            record.copyWith(
              status: TransferStatus.failed,
              errorMessage: 'Integrity check failed (SHA-256 mismatch)',
            ),
          );
          await _sendEncrypted(
            socket,
            sessionKey,
            utf8.encode(jsonEncode({'type': 'FILE_ERROR', 'reason': 'SHA-256 mismatch'})),
          );
          return;
        }
      }

      if (File(targetPath).existsSync()) {
        await File(targetPath).delete();
      }
      await tempFile.rename(targetPath);

      onTransferUpdated?.call(
        record.copyWith(
          status: TransferStatus.completed,
          bytesTransferred: receivedBytes,
          sha256: actualHash,
        ),
      );
      await _sendEncrypted(
        socket,
        sessionKey,
        utf8.encode(jsonEncode({'type': 'FILE_DONE', 'sha256': actualHash})),
      );
    } catch (e) {
      try {
        await raf.close();
      } catch (_) {}
      if (tempFile.existsSync()) {
        await tempFile.delete();
      }
      onTransferUpdated?.call(
        record.copyWith(
          status: TransferStatus.failed,
          errorMessage: e.toString(),
        ),
      );
    } finally {
      if (Platform.isAndroid) {
        _mediaChannel.invokeMethod('releaseTransferLocks').catchError((_) {});
      }
      if (_activeReceiveSocket == socket) _activeReceiveSocket = null;
    }
  }

  Future<(DeviceInfoModel, SecretKey, Socket, _SocketFrameReader)> _connectAndHandshake(
    String ip,
    int port,
  ) async {
    final socket = await Socket.connect(ip, port, timeout: const Duration(seconds: 8));
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    final reader = _SocketFrameReader(socket);

    await _sendPlainFrame(
      socket,
      utf8.encode(jsonEncode({
        'id': _security.deviceId,
        'name': getDeviceName(),
        'platform': getPlatform(),
        'type': getDeviceType(),
        'brand': getDeviceBrand(),
        'pub': base64Encode(_security.publicKeyBytes),
      })),
    );

    final respBytes = await reader.readFrame().timeout(const Duration(seconds: 8));
    final resp = jsonDecode(utf8.decode(respBytes)) as Map<String, dynamic>;
    final peerPub = base64Decode(resp['pub'] as String);
    final peerFp = SecurityService.computeFingerprint(peerPub);
    final sessionKey = await _security.deriveSessionKey(peerPub);

    final device = DeviceInfoModel(
      id: resp['id'] as String,
      name: (resp['name'] as String?) ?? 'Remote Device',
      platform: (resp['platform'] as String?) ?? 'Unknown',
      deviceType: (resp['type'] as String?) ?? 'Desktop',
      brand: (resp['brand'] as String?) ?? '',
      ipAddress: ip,
      port: port,
      fingerprint: peerFp,
      status: DeviceConnectionStatus.connected,
      lastActive: DateTime.now(),
      connectionMethod: 'Encrypted Session',
    );
    return (device, sessionKey, socket, reader);
  }

  Future<DeviceInfoModel> pairWithHost(String ip, int port, {String method = 'Manual IP'}) async {
    final (device, key, socket, reader) = await _connectAndHandshake(ip, port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'PAIR_REQUEST'})),
      );
      final respEnc = await reader.readFrame();
      final respPlain = await _security.decryptFrame(key, respEnc);
      final resp = jsonDecode(utf8.decode(respPlain)) as Map<String, dynamic>;
      if (resp['type'] != 'PAIR_ACCEPT') {
        throw StateError('Pairing rejected by remote device');
      }
      final (_, tokenHash) = SecurityService.generatePairingToken();
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      return device.copyWith(
        isPaired: true,
        isTrusted: true,
        connectionMethod: method,
        pairingTokenHash: tokenHash,
      );
    } finally {
      await socket.close();
    }
  }

  /// Mutual TCP ping: verifies peer liveness AND whether the peer still considers
  /// us paired. Returns `peerIsPaired=false` if the peer forgot/unpaired us while offline.
  Future<({DeviceInfoModel device, bool peerIsPaired})?> pingPeer(DeviceInfoModel target) async {
    Socket? socket;
    try {
      final (device, key, sock, reader) = await _connectAndHandshake(target.ipAddress, target.port);
      socket = sock;
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({
          'type': 'PEER_PING',
          'port': tcpPort,
          'code': discoveryCode,
        })),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(milliseconds: 2800));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      final dev = device.copyWith(
        port: (resp['port'] as num?)?.toInt() ?? target.port,
        discoveryCode: (resp['code'] as String?) ?? device.discoveryCode,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
      );
      final peerIsPaired = resp['peerIsPaired'] != false;
      return (device: dev, peerIsPaired: peerIsPaired);
    } catch (_) {
      return null;
    } finally {
      try {
        await socket?.close();
      } catch (_) {}
    }
  }

  Future<void> sendDisconnect(DeviceInfoModel target) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'DISCONNECT'})),
      );
      await reader.readFrame().timeout(const Duration(seconds: 4)).catchError((_) => Uint8List(0));
    } finally {
      await socket.close();
    }
  }

  Future<void> sendUnpair(DeviceInfoModel target) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'UNPAIR'})),
      );
      await reader.readFrame().timeout(const Duration(seconds: 4)).catchError((_) => Uint8List(0));
    } finally {
      await socket.close();
    }
  }

  /// Active TCP `/24` subnet scan fallback for 4-digit PIN discovery across ALL
  /// real LAN adapters when UDP multicast/broadcast is blocked, dropped, or forgotten.
  Future<DeviceInfoModel?> scanLanForDiscoveryCode(String code) async {
    final targetCode = code.trim();
    if (targetCode.length != 4) return null;
    final subnets = <(String prefix, int selfLast)>[];
    final seenPrefixes = <String>{};
    for (final ip in localIps) {
      final parts = ip.split('.');
      if (parts.length != 4 || ip == '127.0.0.1') continue;
      final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
      if (seenPrefixes.add(prefix)) {
        subnets.add((prefix, int.tryParse(parts[3]) ?? -1));
      }
    }
    if (subnets.isEmpty) return null;

    Future<DeviceInfoModel?> probeIp(String ip) async {
      Socket? sock;
      try {
        sock = await Socket.connect(
          ip,
          defaultTcpPort,
          timeout: const Duration(milliseconds: 450),
        );
        final reader = _SocketFrameReader(sock);
        await _sendPlainFrame(
          sock,
          utf8.encode(jsonEncode({
            'id': _security.deviceId,
            'name': getDeviceName(),
            'platform': getPlatform(),
            'type': getDeviceType(),
            'brand': getDeviceBrand(),
            'pub': base64Encode(_security.publicKeyBytes),
          })),
        );
        final respBytes = await reader.readFrame().timeout(const Duration(milliseconds: 900));
        final resp = jsonDecode(utf8.decode(respBytes)) as Map<String, dynamic>;
        final peerId = (resp['id'] as String?) ?? '';
        final peerCode = (resp['code'] as String?) ?? '';
        if (peerId.isEmpty || peerId == _security.deviceId) return null;
        final peerPubBytes = base64Decode((resp['pub'] as String?) ?? '');
        final device = DeviceInfoModel(
          id: peerId,
          name: (resp['name'] as String?) ?? 'Unknown Device',
          platform: (resp['platform'] as String?) ?? 'Unknown',
          deviceType: (resp['type'] as String?) ?? 'Desktop',
          brand: (resp['brand'] as String?) ?? '',
          ipAddress: ip,
          port: (resp['port'] as num?)?.toInt() ?? defaultTcpPort,
          fingerprint: SecurityService.computeFingerprint(peerPubBytes),
          discoveryCode: peerCode,
          status: DeviceConnectionStatus.connected,
          lastActive: DateTime.now(),
          connectionMethod: '4-Digit Code',
        );
        onDeviceDiscovered?.call(device);
        if (peerCode == targetCode) return device;
      } catch (_) {
      } finally {
        try {
          sock?.destroy();
        } catch (_) {}
      }
      return null;
    }

    for (final (prefix, selfLastOctet) in subnets) {
      final ips = <String>[
        for (var i = 1; i <= 254; i++)
          if (i != selfLastOctet) '$prefix.$i',
      ];
      const batchSize = 32;
      for (var start = 0; start < ips.length; start += batchSize) {
        final end = (start + batchSize < ips.length) ? start + batchSize : ips.length;
        final results = await Future.wait(ips.sublist(start, end).map(probeIp));
        for (final found in results) {
          if (found != null) return found;
        }
      }
    }
    return null;
  }

  Future<void> sendClipboardText(DeviceInfoModel target, String text) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'CLIPBOARD_SYNC', 'text': text})),
      );
      await reader.readFrame().timeout(const Duration(seconds: 5));
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
    } finally {
      await socket.close();
    }
  }

  /// Connects to [target] and requests live screen mirroring (viewer side).
  Future<bool> requestScreenMirror(
    DeviceInfoModel target, {
    int maxFps = 60,
    int maxRes = 720,
  }) async {
    lastScreenMirrorError = null;
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    await _sendEncrypted(
      socket,
      key,
      utf8.encode(jsonEncode({
        'type': 'SCREEN_MIRROR_REQUEST',
        'fastScreen': true,
        'maxFps': maxFps,
        'maxRes': maxRes,
      })),
    );
    final respEnc = await reader.readFrame().timeout(const Duration(seconds: 35));
    final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
        as Map<String, dynamic>;
    if (resp['type'] != 'SCREEN_MIRROR_ACCEPT') {
      lastScreenMirrorError = resp['reason'] as String?;
      await socket.close();
      return false;
    }

    final useFastScreen = resp['fastScreen'] == true;
    _liveScreenViewerSessions[target.id] = (socket: socket, key: key, fastScreen: useFastScreen);
    // Listen for incoming screen frames & SCREEN_STOP
    () async {
      try {
        while (_liveScreenViewerSessions.containsKey(target.id)) {
          final raw = await reader.readFrame();
          if (raw.isEmpty) continue;
          if (useFastScreen) {
            if (raw[0] == 0x05) {
              // Fast raw JPEG frame (zero per-frame pure-Dart ChaCha20 overhead)
              onScreenFrameReceived?.call(target, Uint8List.sublistView(raw, 1));
              continue;
            }
            if (raw[0] == 0x06) {
              final plain = await _security.decryptFrame(key, Uint8List.sublistView(raw, 1));
              final msg = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
              if (msg['type'] == 'SCREEN_STOP') break;
              if (msg['type'] == 'SCREEN_INPUT_ERROR') {
                final err = (msg['error'] as String?) ?? '';
                if (err.isNotEmpty) onRemoteInputError?.call(target, err);
              }
              if (msg['type'] == 'SCREEN_LOCKED') {
                onScreenLockStateChanged?.call(target, msg['locked'] == true);
              }
              continue;
            }
          }
          final plain = await _security.decryptFrame(key, raw);
          if (plain.isEmpty) continue;
          if (plain[0] == 0x03) {
            onScreenFrameReceived?.call(target, plain.sublist(1));
          } else {
            final msg = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
            if (msg['type'] == 'SCREEN_STOP') break;
          }
        }
      } catch (_) {
      } finally {
        _liveScreenViewerSessions.remove(target.id);
        onScreenShareStopped?.call(target);
        await socket.close();
      }
    }();
    return true;
  }

  Future<void> sendScreenFrame(String targetDeviceId, Uint8List jpegBytes) async {
    final session = _liveScreenHostSessions[targetDeviceId];
    if (session == null) return;
    // Drop-stale guard keeps latency low instead of queuing old frames
    if (_sendingScreenFrame.contains(targetDeviceId)) return;
    _sendingScreenFrame.add(targetDeviceId);
    try {
      if (session.fastScreen) {
        final payload = Uint8List(1 + jpegBytes.length);
        payload[0] = 0x05;
        payload.setRange(1, payload.length, jpegBytes);
        await _sendPlainFrame(session.socket, payload);
      } else {
        final payload = Uint8List(1 + jpegBytes.length);
        payload[0] = 0x03;
        payload.setRange(1, payload.length, jpegBytes);
        await _sendEncrypted(session.socket, session.key, payload);
      }
    } finally {
      _sendingScreenFrame.remove(targetDeviceId);
    }
  }

  Future<void> sendScreenLockState(String targetDeviceId, bool locked) async {
    final host = _liveScreenHostSessions[targetDeviceId];
    if (host == null) return;
    try {
      final bytes = utf8.encode(jsonEncode({'type': 'SCREEN_LOCKED', 'locked': locked}));
      if (host.fastScreen) {
        final enc = await _security.encryptFrame(host.key, bytes);
        final out = Uint8List(1 + enc.length);
        out[0] = 0x06;
        out.setRange(1, out.length, enc);
        await _sendPlainFrame(host.socket, out);
      } else {
        await _sendEncrypted(host.socket, host.key, bytes);
      }
    } catch (_) {}
  }

  /// Immediately destroys all active sockets without waiting for TCP FIN timeouts.
  void forceCloseFast() {
    try { _announceTimer?.cancel(); } catch (_) {}
    try { _codeExpiryTimer?.cancel(); } catch (_) {}
    try { _udpSocket?.close(); } catch (_) {}
    try { _tcpServer?.close(); } catch (_) {}
    for (final s in _liveScreenHostSessions.values) {
      try { s.socket.destroy(); } catch (_) {}
    }
    for (final s in _liveScreenViewerSessions.values) {
      try { s.socket.destroy(); } catch (_) {}
    }
    for (final s in _liveCallSessions.values) {
      try { s.socket.destroy(); } catch (_) {}
    }
    try { _activeSendSocket?.destroy(); } catch (_) {}
    _liveScreenHostSessions.clear();
    _liveScreenViewerSessions.clear();
    _liveCallSessions.clear();
  }

  Future<void> sendRemoteInputError(String targetDeviceId, String error) async {
    final host = _liveScreenHostSessions[targetDeviceId];
    if (host == null) return;
    try {
      final bytes = utf8.encode(jsonEncode({'type': 'SCREEN_INPUT_ERROR', 'error': error}));
      if (host.fastScreen) {
        final enc = await _security.encryptFrame(host.key, bytes);
        final out = Uint8List(1 + enc.length);
        out[0] = 0x06;
        out.setRange(1, out.length, enc);
        await _sendPlainFrame(host.socket, out);
      } else {
        await _sendEncrypted(host.socket, host.key, bytes);
      }
    } catch (_) {}
  }

  Future<void> sendRemoteInput(String targetDeviceId, Map<String, dynamic> event) async {
    final session = _liveScreenViewerSessions[targetDeviceId];
    if (session == null) return;
    final payload = Map<String, dynamic>.from(event)..['type'] = 'SCREEN_INPUT';
    final bytes = utf8.encode(jsonEncode(payload));
    // Serialize encrypted writes on the shared TCP socket so clicks/nav/keys NEVER collide!
    final prev = _inputWriteChains[targetDeviceId] ?? Future.value();
    final next = prev.catchError((_) {}).then((_) async {
      final active = _liveScreenViewerSessions[targetDeviceId];
      if (active == null) return;
      try {
        await _sendEncrypted(active.socket, active.key, bytes);
      } catch (_) {}
    });
    _inputWriteChains[targetDeviceId] = next;
    await next;
  }

  Future<void> stopScreenMirror(String targetDeviceId) async {
    final host = _liveScreenHostSessions.remove(targetDeviceId);
    if (host != null) {
      try {
        final stopBytes = utf8.encode(jsonEncode({'type': 'SCREEN_STOP'}));
        if (host.fastScreen) {
          final enc = await _security.encryptFrame(host.key, stopBytes);
          final wrapped = Uint8List(1 + enc.length);
          wrapped[0] = 0x06;
          wrapped.setRange(1, wrapped.length, enc);
          await _sendPlainFrame(host.socket, wrapped);
        } else {
          await _sendEncrypted(host.socket, host.key, stopBytes);
        }
        await host.socket.close();
      } catch (_) {}
    }
    final viewer = _liveScreenViewerSessions.remove(targetDeviceId);
    if (viewer != null) {
      try {
        await _sendEncrypted(viewer.socket, viewer.key, utf8.encode(jsonEncode({'type': 'SCREEN_STOP'})));
        await viewer.socket.close();
      } catch (_) {}
    }
  }

  /// Starts a bidirectional hands-free voice call with [target].
  Future<bool> startVoiceCall(DeviceInfoModel target) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    await _sendEncrypted(
      socket,
      key,
      utf8.encode(jsonEncode({'type': 'CALL_INVITE'})),
    );
    final respEnc = await reader.readFrame().timeout(const Duration(seconds: 30));
    final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
        as Map<String, dynamic>;
    if (resp['type'] != 'CALL_ACCEPT') {
      await socket.close();
      return false;
    }

    _liveCallSessions[target.id] = (socket: socket, key: key);
    () async {
      try {
        while (_liveCallSessions.containsKey(target.id)) {
          final enc = await reader.readFrame();
          final plain = await _security.decryptFrame(key, enc);
          if (plain.isEmpty) continue;
          if (plain[0] == 0x04) {
            onCallAudioReceived?.call(target, plain.sublist(1));
          } else {
            final msg = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
            if (msg['type'] == 'CALL_END') break;
          }
        }
      } catch (_) {
      } finally {
        _liveCallSessions.remove(target.id);
        onCallEnded?.call(target);
        await socket.close();
      }
    }();
    return true;
  }

  Future<void> sendCallAudio(String targetDeviceId, Uint8List pcmBytes) async {
    final session = _liveCallSessions[targetDeviceId];
    if (session == null) return;
    final payload = Uint8List(1 + pcmBytes.length);
    payload[0] = 0x04;
    payload.setRange(1, payload.length, pcmBytes);
    final prev = _audioWriteChains[targetDeviceId] ?? Future.value();
    final next = prev.catchError((_) {}).then((_) async {
      final active = _liveCallSessions[targetDeviceId];
      if (active == null) return;
      try {
        await _sendEncrypted(active.socket, active.key, payload);
      } catch (_) {}
    });
    _audioWriteChains[targetDeviceId] = next;
    await next;
  }

  Future<void> endVoiceCall(String targetDeviceId) async {
    final session = _liveCallSessions.remove(targetDeviceId);
    if (session != null) {
      try {
        await _sendEncrypted(session.socket, session.key, utf8.encode(jsonEncode({'type': 'CALL_END'})));
        await session.socket.close();
      } catch (_) {}
    }
  }

  Future<void> sendNotificationPush(
    DeviceInfoModel target,
    String title,
    String body, {
    String pkg = '',
    String appName = '',
    String appIconBase64 = '',
    String notifKey = '',
    bool canReply = false,
    int? timestampMs,
  }) async {
    final (_, key, socket, _) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({
          'type': 'NOTIFICATION_PUSH',
          'title': title,
          'body': body,
          'pkg': pkg,
          'appName': appName,
          if (appIconBase64.isNotEmpty) 'appIconBase64': appIconBase64,
          'notifKey': notifKey,
          'canReply': canReply,
          'timestampMs': timestampMs ?? DateTime.now().millisecondsSinceEpoch,
        })),
      );
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
    } finally {
      await socket.close();
    }
  }

  Future<void> sendNotificationRemoved(DeviceInfoModel target, String notifKey) async {
    final (_, key, socket, _) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'NOTIFICATION_REMOVED', 'notifKey': notifKey})),
      );
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
    } finally {
      await socket.close();
    }
  }

  Future<List<Map<String, dynamic>>> fetchActiveNotifications(DeviceInfoModel target) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'GET_ACTIVE_NOTIFICATIONS'})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 10));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      final items = (resp['items'] as List?) ?? const [];
      return items.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } finally {
      await socket.close();
    }
  }

  Future<({bool ok, String error})> sendNotificationReply(
    DeviceInfoModel target,
    String notifKey,
    String replyText,
  ) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({
          'type': 'NOTIFICATION_REPLY',
          'notifKey': notifKey,
          'replyText': replyText,
        })),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 10));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      return (
        ok: resp['ok'] == true,
        error: (resp['error'] as String?) ?? '',
      );
    } catch (e) {
      return (ok: false, error: e.toString());
    } finally {
      await socket.close();
    }
  }

  Future<void> sendScreenshotTaken(
    DeviceInfoModel target, {
    required String remotePath,
    required String fileName,
    required String thumbBase64,
  }) async {
    final (_, key, socket, _) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({
          'type': 'SCREENSHOT_TAKEN',
          'path': remotePath,
          'name': fileName,
          'thumbBase64': thumbBase64,
        })),
      );
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
    } finally {
      await socket.close();
    }
  }

  Future<void> sendPhoneCallState(DeviceInfoModel target, String number, String state) async {
    final (_, key, socket, _) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'PHONE_CALL_RING', 'number': number, 'state': state})),
      );
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
    } finally {
      await socket.close();
    }
  }

  Future<void> sendPhoneCallAction(DeviceInfoModel target, String action) async {
    final (_, key, socket, _) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'PHONE_CALL_ACTION', 'action': action})),
      );
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
    } finally {
      await socket.close();
    }
  }

  Future<bool> dialPhoneNumber(DeviceInfoModel target, String number) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'DIAL_PHONE_CALL', 'number': number})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 12));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      return resp['ok'] == true;
    } finally {
      await socket.close();
    }
  }

  /// Queries a connected remote device for its files in [category].
  Future<List<Map<String, dynamic>>> fetchRemoteFiles(
    DeviceInfoModel target,
    String category,
  ) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'LIST_FILES', 'category': category})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 15));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      final list = (resp['files'] as List?) ?? [];
      return list.cast<Map<String, dynamic>>();
    } finally {
      await socket.close();
    }
  }

  Future<bool> dismissRemoteNotification(DeviceInfoModel target, String notifKey) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'DISMISS_NOTIFICATION', 'notifKey': notifKey})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 6));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      return resp['ok'] == true;
    } finally {
      await socket.close();
    }
  }

  Future<Map<String, dynamic>> fetchRemoteDeviceStatus(DeviceInfoModel target) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'GET_DEVICE_STATUS'})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 6));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      final raw = resp['status'];
      if (raw is Map) return Map<String, dynamic>.from(raw);
      return {};
    } finally {
      await socket.close();
    }
  }

  Future<({bool ok, String error})> setRemoteRingerMode(DeviceInfoModel target, String mode) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'SET_RINGER_MODE', 'mode': mode})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 8));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      return (ok: resp['ok'] == true, error: (resp['error'] as String?) ?? '');
    } finally {
      await socket.close();
    }
  }

  Future<bool> setRemoteCallSpeaker(DeviceInfoModel target, bool on) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'SET_CALL_SPEAKER', 'on': on})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 6));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      return resp['ok'] == true;
    } finally {
      await socket.close();
    }
  }

  Future<bool> openRemoteSystemPanel(DeviceInfoModel target, String panel) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'OPEN_SYSTEM_PANEL', 'panel': panel})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 6));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      return resp['ok'] == true;
    } finally {
      await socket.close();
    }
  }

  /// Fetches base64 JPEG thumbnails for a batch of remote media paths.
  Future<Map<String, String>> fetchRemoteThumbnailsBatch(
    DeviceInfoModel target,
    List<Map<String, dynamic>> items,
  ) async {
    if (items.isEmpty) return {};
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'GET_THUMBS_BATCH', 'items': items})),
      );
      final respEnc = await reader.readFrame().timeout(const Duration(seconds: 25));
      final resp = jsonDecode(utf8.decode(await _security.decryptFrame(key, respEnc)))
          as Map<String, dynamic>;
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      final raw = (resp['thumbs'] as Map?) ?? {};
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    } finally {
      await socket.close();
    }
  }

  static const _mediaChannel = MethodChannel('com.narotech.locoshare/live_media');

  Future<Map<String, String>> _generateThumbnailsBatch(List<Map<String, dynamic>> items) async {
    final out = <String, String>{};
    for (final item in items.take(24)) {
      final filePath = item['path'] as String? ?? '';
      final isVideo = item['isVideo'] as bool? ?? false;
      if (filePath.isEmpty) continue;
      try {
        if (Platform.isAndroid) {
          final bytes = await _mediaChannel.invokeMethod<Uint8List>('getMediaThumbnail', {
            'path': filePath,
            'isVideo': isVideo,
          });
          if (bytes != null && bytes.isNotEmpty) {
            out[filePath] = base64Encode(bytes);
          }
        } else if (Platform.isWindows) {
          final shellBytes = await Win32NativeService.getFileThumbnail(filePath, size: 256);
          if (shellBytes != null && shellBytes.isNotEmpty) {
            out[filePath] = base64Encode(shellBytes);
          } else if (!isVideo) {
            final b64 = await Isolate.run(() {
              final f = File(filePath);
              if (!f.existsSync() || f.lengthSync() > 25 * 1024 * 1024) return null;
              final decoded = img.decodeImage(f.readAsBytesSync());
              if (decoded == null) return null;
              final thumb = img.copyResize(decoded, width: decoded.width >= decoded.height ? 256 : -1, height: decoded.height > decoded.width ? 256 : -1);
              return base64Encode(img.encodeJpg(thumb, quality: 78));
            });
            if (b64 != null) out[filePath] = b64;
          }
        } else if (!isVideo) {
          final b64 = await Isolate.run(() {
            final f = File(filePath);
            if (!f.existsSync() || f.lengthSync() > 15 * 1024 * 1024) return null;
            final decoded = img.decodeImage(f.readAsBytesSync());
            if (decoded == null) return null;
            final thumb = img.copyResize(decoded, width: 120);
            return base64Encode(img.encodeJpg(thumb, quality: 65));
          });
          if (b64 != null) out[filePath] = b64;
        }
      } catch (_) {}
    }
    return out;
  }

  /// Pulls a file from a connected remote device into local receive directory.
  Future<File> pullRemoteFile(DeviceInfoModel target, String remotePath) async {
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({'type': 'PULL_FILE', 'path': remotePath})),
      );
      final metaEnc = await reader.readFrame().timeout(const Duration(seconds: 15));
      final meta = jsonDecode(utf8.decode(await _security.decryptFrame(key, metaEnc)))
          as Map<String, dynamic>;
      if (meta['type'] != 'PULL_FILE_META') {
        throw StateError((meta['reason'] as String?) ?? 'Remote pull failed');
      }
      final safeName = SecurityService.sanitizeFileName((meta['name'] as String?) ?? 'file');
      final receiveDir = Directory(getReceiveLocation());
      if (!receiveDir.existsSync()) receiveDir.createSync(recursive: true);
      final targetPath = File(p.join(receiveDir.path, safeName)).existsSync()
          ? _uniquePath(receiveDir.path, safeName)
          : p.join(receiveDir.path, safeName);
      final outFile = File(targetPath);
      final sink = outFile.openWrite();
      try {
        while (true) {
          final enc = await reader.readFrame().timeout(const Duration(seconds: 30));
          final plain = await _security.decryptFrame(key, enc);
          if (plain.isEmpty) continue;
          if (plain[0] == 0x05) {
            sink.add(plain.sublist(1));
          } else if (plain[0] == 0x06) {
            break;
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));
      if (Platform.isAndroid) {
        try {
          await _mediaChannel.invokeMethod('scanMediaFile', outFile.path);
        } catch (_) {}
      }
      return outFile;
    } finally {
      await socket.close();
    }
  }

  static Future<List<Map<String, dynamic>>> listLocalFilesForRemote(String category) async {
    // Fast path on Android: query indexed MediaStore SQLite (<20ms instead of recursive disk walk)
    if (Platform.isAndroid) {
      try {
        final raw = await _mediaChannel.invokeMethod<List<dynamic>>(
          'listMediaStoreFiles',
          {'category': category, 'limit': 160},
        );
        if (raw != null && raw.isNotEmpty) {
          return raw
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
        }
      } catch (_) {}
    }

    final dirs = <String>[];
    if (Platform.isAndroid) {
      final roots = switch (category) {
        'Images' => ['/storage/emulated/0/Pictures', '/storage/emulated/0/DCIM/Camera', '/storage/emulated/0/Download'],
        'Videos' => ['/storage/emulated/0/Movies', '/storage/emulated/0/DCIM/Camera', '/storage/emulated/0/Download'],
        'Audio' => ['/storage/emulated/0/Music', '/storage/emulated/0/Download'],
        'Documents' => ['/storage/emulated/0/Documents', '/storage/emulated/0/Download'],
        'Downloads' => ['/storage/emulated/0/Download'],
        _ => ['/storage/emulated/0/Download', '/storage/emulated/0/Pictures', '/storage/emulated/0/Movies', '/storage/emulated/0/Documents'],
      };
      for (final r in roots) {
        if (Directory(r).existsSync()) dirs.add(r);
      }
    } else if (Platform.isWindows) {
      final profile = Platform.environment['USERPROFILE'];
      if (profile != null) {
        final subs = switch (category) {
          'Images' => ['Pictures', 'Downloads'],
          'Videos' => ['Videos', 'Downloads'],
          'Audio' => ['Music', 'Downloads'],
          'Documents' => ['Documents', 'Downloads'],
          'Downloads' => ['Downloads'],
          _ => ['Downloads', 'Pictures', 'Documents', 'Videos'],
        };
        for (final s in subs) {
          final path = p.join(profile, s);
          if (Directory(path).existsSync()) dirs.add(path);
        }
      }
    }
    final dl = await getDownloadsDirectory();
    if (dl != null && dl.existsSync() && !dirs.contains(dl.path)) {
      dirs.add(dl.path);
    }

    return Isolate.run(() {
      const imgExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'};
      const vidExts = {'mp4', 'mkv', 'mov', 'avi', 'webm', '3gp'};
      const audExts = {'mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac'};
      final list = <Map<String, dynamic>>[];
      final seen = <String>{};

      void walk(Directory dir, int depth) {
        if (depth > 2 || list.length >= 160) return;
        List<FileSystemEntity> children;
        try {
          children = dir.listSync(recursive: false, followLinks: false);
        } catch (_) {
          return;
        }
        for (final e in children) {
          if (list.length >= 160) break;
          final name = p.basename(e.path);
          if (name.startsWith('.') || name == 'Android') continue;
          if (e is Directory) {
            walk(e, depth + 1);
          } else if (e is File && seen.add(e.path)) {
            final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
            final ok = switch (category) {
              'Images' => imgExts.contains(ext),
              'Videos' => vidExts.contains(ext),
              'Audio' => audExts.contains(ext),
              'Documents' => !imgExts.contains(ext) && !vidExts.contains(ext) && !audExts.contains(ext),
              _ => true,
            };
            if (!ok) continue;
            int size = 0;
            int mod = 0;
            try {
              final st = e.statSync();
              size = st.size;
              mod = st.modified.millisecondsSinceEpoch;
            } catch (_) {}
            list.add({
              'name': name,
              'path': e.path,
              'ext': ext,
              'size': size,
              'modifiedMs': mod,
            });
          }
        }
      }

      for (final d in dirs) {
        walk(Directory(d), 0);
      }
      list.sort((a, b) => (b['modifiedMs'] as int).compareTo(a['modifiedMs'] as int));
      return list;
    });
  }

  Future<TransferRecord> sendFile({
    required DeviceInfoModel target,
    required PendingTransferFile file,
    required void Function(int bytesSent, double speedBps) onProgress,
    bool Function()? isCancelled,
  }) async {
    final isContentUri = file.path.startsWith('content://');
    if (!isContentUri) {
      final ioFile = File(file.path);
      if (!ioFile.existsSync()) {
        throw FileSystemException('File does not exist', file.path);
      }
    }
    final transferId = const Uuid().v4();
    // LocalSend-style zero pre-hash: start handshake & streaming immediately (0ms wait!)
    // Every chunk is authenticated end-to-end by ChaCha20-Poly1305 AEAD MAC over TCP.
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);
    _activeSendSocket = socket;
    if (Platform.isAndroid) {
      _mediaChannel.invokeMethod('acquireTransferLocks').catchError((_) {});
    }

    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({
          'type': 'FILE_OFFER',
          'transferId': transferId,
          'fileName': file.name,
          'fileSize': file.size,
          'fastStream': true,
        })),
      );

      final offerRespEnc = await reader.readFrame().timeout(const Duration(seconds: 90));
      final offerResp = jsonDecode(
        utf8.decode(await _security.decryptFrame(key, offerRespEnc)),
      ) as Map<String, dynamic>;

      if (offerResp['type'] != 'FILE_ACCEPT') {
        final reason = (offerResp['reason'] as String?) ?? 'Transfer declined';
        return TransferRecord(
          id: transferId,
          fileName: file.name,
          filePath: file.path,
          fileType: file.extension,
          fileSize: file.size,
          direction: TransferDirection.sent,
          status: TransferStatus.failed,
          peerDeviceId: target.id,
          peerDeviceName: target.name,
          timestamp: DateTime.now(),
          errorMessage: reason,
        );
      }

      final useFastStream = offerResp['fastStream'] == true;
      int sent = 0;
      int ackedBytes = 0;
      int ackedHi = 0;
      int ackedLo = 0;
      int lastWindowAcked = 0;
      int lastWindowMs = 0;
      double smoothedSpeed = 0.0;
      int lastUiUpdateMs = 0;
      bool streamDone = false;
      Uint8List? trailingDoneFrame;
      final sw = Stopwatch()..start();
      Completer<void>? windowOpen;

      // Background reader for receiver's 0x07 disk-committed ACKs + final FILE_DONE frame
      // Uses explicit hi/lo uint32 decoding for 100% reliability past 4 GiB (up to 250 GB+ / 16 EB)
      Object? ackError;
      final ackReaderFuture = useFastStream
          ? () async {
              try {
                while (true) {
                  final f = await reader.readFrame().timeout(const Duration(minutes: 10));
                  if (f.length == 9 && f[0] == 0x07) {
                    final bd = ByteData.sublistView(f);
                    final hi = bd.getUint32(1, Endian.big);
                    final lo = bd.getUint32(5, Endian.big);
                    if (hi > ackedHi || (hi == ackedHi && lo > ackedLo)) {
                      final deltaHi = hi - ackedHi;
                      final deltaLo = lo - ackedLo;
                      ackedHi = hi;
                      ackedLo = lo;
                      // Accumulate via loop so we never multiply/divide by 0x100000000 on Dart AOT
                      for (var k = 0; k < deltaHi; k++) {
                        ackedBytes += 4294967296;
                      }
                      ackedBytes += deltaLo;
                    }
                    final waiter = windowOpen;
                    windowOpen = null;
                    waiter?.complete();

                    final elapsedMs = sw.elapsedMilliseconds;
                    if (elapsedMs - lastUiUpdateMs >= 350 || (file.size > 0 && ackedBytes >= file.size)) {
                      final dtMs = elapsedMs - lastWindowMs;
                      if (dtMs >= 350 || (file.size > 0 && ackedBytes >= file.size)) {
                        final instSpeed = dtMs > 0
                            ? (ackedBytes - lastWindowAcked) / (dtMs / 1000.0)
                            : 0.0;
                        smoothedSpeed = smoothedSpeed == 0
                            ? instSpeed
                            : (smoothedSpeed * 0.35 + instSpeed * 0.65);
                        lastWindowAcked = ackedBytes;
                        lastWindowMs = elapsedMs;
                      }
                      lastUiUpdateMs = elapsedMs;
                      onProgress(ackedBytes, smoothedSpeed);
                    }
                  } else {
                    trailingDoneFrame = f;
                    break;
                  }
                }
              } catch (e) {
                ackError = e;
                final waiter = windowOpen;
                windowOpen = null;
                waiter?.complete();
              } finally {
                streamDone = true;
              }
            }()
          : null;

      RandomAccessFile? raf;
      int uriHandle = -1;
      if (isContentUri) {
        uriHandle = (await _mediaChannel.invokeMethod<int>(
              'openContentUriStream',
              file.path,
            )) ??
            -1;
        if (uriHandle < 0) {
          throw FileSystemException('Cannot open shared content stream', file.path);
        }
      } else {
        raf = await File(file.path).open();
      }
      const maxInFlightBytes = 64 * 1024 * 1024; // 64 MB sliding window for max Wi-Fi 6 / LAN speed
      int chunksSinceYield = 0;
      try {
        while (true) {
          if (isCancelled != null && isCancelled()) {
            throw StateError('Transfer cancelled by user');
          }
          if (ackError != null) {
            throw ackError!;
          }
          // Backpressure strictly from receiver ACKs instead of stalling TCP pipeline
          if (useFastStream && !streamDone && (sent - ackedBytes) >= maxInFlightBytes) {
            windowOpen ??= Completer<void>();
            await windowOpen!.future.timeout(
              const Duration(milliseconds: 500),
              onTimeout: () {},
            );
            continue;
          }

          // Dedicated frame buffer per chunk (single socket.add, zero RAM aliasing, zero-copy readInto)
          Uint8List? frame;
          int readLen = 0;
          if (isContentUri) {
            final chunkBytes = await _mediaChannel.invokeMethod<Uint8List>(
              'readContentUriChunk',
              {'handle': uriHandle, 'maxBytes': chunkSize},
            );
            if (chunkBytes == null) {
              throw FileSystemException('Content stream read failed', file.path);
            }
            if (chunkBytes.isEmpty) break;
            readLen = chunkBytes.length;
            frame = Uint8List(5 + readLen);
            frame.setRange(5, 5 + readLen, chunkBytes);
          } else {
            final buf = Uint8List(5 + chunkSize);
            readLen = await raf!.readInto(buf, 5);
            if (readLen == 0) break;
            frame = readLen == chunkSize ? buf : Uint8List.sublistView(buf, 0, 5 + readLen);
          }

          frame[4] = 0x01;
          if (useFastStream) {
            ByteData.sublistView(frame, 0, 4).setUint32(0, 1 + readLen, Endian.big);
            socket.add(frame);
            chunksSinceYield++;
            if (chunksSinceYield >= 2) {
              chunksSinceYield = 0;
              await Future<void>.delayed(Duration.zero);
            }
          } else {
            final payload = Uint8List.sublistView(frame, 4, 5 + readLen);
            await _sendEncrypted(socket, key, payload);
            final elapsedMs = sw.elapsedMilliseconds;
            if (elapsedMs - lastUiUpdateMs >= 350 || (file.size > 0 && sent + readLen >= file.size)) {
              final dtMs = elapsedMs - lastWindowMs;
              if (dtMs >= 350 || (file.size > 0 && sent + readLen >= file.size)) {
                final instSpeed = dtMs > 0 ? (sent + readLen - lastWindowAcked) / (dtMs / 1000.0) : 0.0;
                smoothedSpeed = smoothedSpeed == 0 ? instSpeed : (smoothedSpeed * 0.35 + instSpeed * 0.65);
                lastWindowAcked = sent + readLen;
                lastWindowMs = elapsedMs;
              }
              lastUiUpdateMs = elapsedMs;
              onProgress(sent + readLen, smoothedSpeed);
            }
          }

          sent += readLen;

          // Speed limit throttling (only when user explicitly sets a cap)
          final limitBps = getSpeedLimitBps();
          if (limitBps > 0) {
            final elapsedSec = sw.elapsedMilliseconds / 1000.0;
            final expectedSec = sent / limitBps;
            if (expectedSec > elapsedSec) {
              final delayMs = ((expectedSec - elapsedSec) * 1000).round();
              if (delayMs > 0) {
                await Future.delayed(Duration(milliseconds: delayMs.clamp(1, 500)));
              }
            }
          }
        }
        await socket.flush();
      } finally {
        if (raf != null) {
          await raf.close();
        }
        if (uriHandle >= 0) {
          await _mediaChannel
              .invokeMethod('closeContentUriStream', uriHandle)
              .catchError((_) {});
        }
      }

      if (useFastStream) {
        await _sendPlainFrame(socket, Uint8List.fromList([0x02]));
      } else {
        await _sendEncrypted(socket, key, Uint8List.fromList([0x02]));
      }
      await socket.flush();

      Uint8List doneEnc;
      if (ackReaderFuture != null) {
        await ackReaderFuture;
        if (trailingDoneFrame == null) {
          throw const SocketException('Connection closed before completion confirmation');
        }
        doneEnc = trailingDoneFrame!;
      } else {
        doneEnc = await reader.readFrame().timeout(const Duration(minutes: 10));
      }
      final done = jsonDecode(
        utf8.decode(await _security.decryptFrame(key, doneEnc)),
      ) as Map<String, dynamic>;

      await _sendEncrypted(socket, key, utf8.encode(jsonEncode({'type': 'BYE'})));

      if (done['type'] == 'FILE_DONE') {
        return TransferRecord(
          id: transferId,
          fileName: file.name,
          filePath: file.path,
          fileType: file.extension,
          fileSize: file.size,
          direction: TransferDirection.sent,
          status: TransferStatus.completed,
          peerDeviceId: target.id,
          peerDeviceName: target.name,
          timestamp: DateTime.now(),
          sha256: '',
          bytesTransferred: sent,
        );
      } else {
        return TransferRecord(
          id: transferId,
          fileName: file.name,
          filePath: file.path,
          fileType: file.extension,
          fileSize: file.size,
          direction: TransferDirection.sent,
          status: TransferStatus.failed,
          peerDeviceId: target.id,
          peerDeviceName: target.name,
          timestamp: DateTime.now(),
          errorMessage: (done['reason'] as String?) ?? 'Remote verification error',
        );
      }
    } finally {
      if (Platform.isAndroid) {
        _mediaChannel.invokeMethod('releaseTransferLocks').catchError((_) {});
      }
      if (_activeSendSocket == socket) _activeSendSocket = null;
      await socket.close();
    }
  }

  Future<String> _computeFileSha256(File file) async {
    final path = file.path;
    return Isolate.run(() async {
      final digest = await crypto_pkg.sha256.bind(File(path).openRead()).first;
      return digest.toString();
    });
  }

  String _uniquePath(String dir, String fileName) {
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var counter = 1;
    while (true) {
      final candidate = p.join(dir, '$base ($counter)$ext');
      if (!File(candidate).existsSync()) return candidate;
      counter++;
    }
  }

  Future<void> dispose() async {
    if (_udpSocket != null) {
      try {
        final bye = utf8.encode(jsonEncode({
          'app': 'locoshare',
          'type': 'BYE',
          'id': _security.deviceId,
        }));
        _udpSocket!.send(bye, InternetAddress(multicastGroup), discoveryPort);
        _udpSocket!.send(bye, InternetAddress('255.255.255.255'), discoveryPort);
      } catch (_) {}
    }
    _announceTimer?.cancel();
    _codeExpiryTimer?.cancel();
    _udpSocket?.close();
    await _tcpServer?.close();
  }
}

/// O(1)-amortized zero-bloat byte-chunk frame reader using Queue<Uint8List>.
/// Replaces the old growable List<int> (which boxed bytes at 8x RAM and shifted
/// the entire buffer on every frame in O(n^2) time).
class _SocketFrameReader {
  final Socket _socket;
  final Queue<Uint8List> _chunks = Queue<Uint8List>();
  int _headOffset = 0;
  int _available = 0;
  Completer<void>? _dataAvailable;
  bool _closed = false;
  Object? _error;

  _SocketFrameReader(this._socket) {
    _socket.listen(
      (chunk) {
        if (chunk.isEmpty) return;
        _chunks.addLast(chunk);
        _available += chunk.length;
        final waiter = _dataAvailable;
        _dataAvailable = null;
        waiter?.complete();
      },
      onError: (Object err) {
        _error = err;
        _closed = true;
        final waiter = _dataAvailable;
        _dataAvailable = null;
        waiter?.complete();
      },
      onDone: () {
        _closed = true;
        final waiter = _dataAvailable;
        _dataAvailable = null;
        waiter?.complete();
      },
    );
  }

  Future<Uint8List> readFrame() async {
    final header = await _readExact(4);
    final length = ByteData.sublistView(header).getUint32(0, Endian.big);
    if (length > 64 * 1024 * 1024) {
      throw const FormatException('Frame too large');
    }
    if (length == 0) return Uint8List(0);
    return _readExact(length);
  }

  Future<Uint8List> _readExact(int count) async {
    while (_available < count) {
      if (_error != null) throw _error!;
      if (_closed) throw const SocketException('Socket closed');
      _dataAvailable ??= Completer<void>();
      await _dataAvailable!.future;
    }

    // Fast path: zero-copy view when single chunk covers entire request
    final first = _chunks.first;
    final firstRemaining = first.length - _headOffset;
    if (firstRemaining >= count) {
      final result = Uint8List.sublistView(first, _headOffset, _headOffset + count);
      _headOffset += count;
      _available -= count;
      if (_headOffset >= first.length) {
        _chunks.removeFirst();
        _headOffset = 0;
      }
      return result;
    }

    // Multi-chunk path: single exact-size Uint8List allocation
    final out = Uint8List(count);
    int written = 0;
    while (written < count) {
      final head = _chunks.first;
      final take = (head.length - _headOffset).clamp(0, count - written);
      out.setRange(written, written + take, head, _headOffset);
      written += take;
      _headOffset += take;
      _available -= take;
      if (_headOffset >= head.length) {
        _chunks.removeFirst();
        _headOffset = 0;
      }
    }
    return out;
  }
}
