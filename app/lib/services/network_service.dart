import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import 'security_service.dart';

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
  static const int chunkSize = 64 * 1024; // 64 KB streaming chunks

  final SecurityService _security;
  RawDatagramSocket? _udpSocket;
  ServerSocket? _tcpServer;
  Timer? _announceTimer;
  Timer? _codeExpiryTimer;

  int tcpPort = defaultTcpPort;
  String localIp = '127.0.0.1';
  String discoveryCode = SecurityService.generateDiscoveryCode();
  DateTime codeGeneratedAt = DateTime.now();

  // Callbacks wired by AppState
  String Function() getDeviceName = () => 'LocoShare Device';
  String Function() getPlatform = () => Platform.operatingSystem;
  String Function() getDeviceType = () => 'Desktop';
  String Function() getReceiveLocation = () => '.';
  FileConflictAction Function() getConflictAction = () => FileConflictAction.ask;
  bool Function() isAutoReceiveTrustedOnly = () => false;
  bool Function(String deviceId) isDeviceTrusted = (_) => false;
  bool Function(String deviceId) isClipboardAllowedForDevice = (_) => false;
  bool Function() isClipboardSyncEnabled = () => false;
  int Function() getSpeedLimitBps = () => 0;

  void Function(DeviceInfoModel discovered)? onDeviceDiscovered;
  Future<bool> Function(IncomingTransferPrompt prompt)? onIncomingTransferPrompt;
  Future<FileConflictAction> Function(FileConflictPrompt prompt)? onFileConflictPrompt;
  void Function(TransferRecord record)? onTransferUpdated;
  void Function(String senderName, String text)? onClipboardReceived;
  void Function(DeviceInfoModel pairedDevice)? onDevicePaired;

  NetworkService(this._security);

  Future<void> start({required String ip, bool enableDiscovery = true}) async {
    localIp = ip;
    await _startTcpServer();
    if (enableDiscovery) {
      await _startUdpDiscovery();
    }
    _startCodeExpiryTimer();
  }

  void regenerateDiscoveryCode() {
    discoveryCode = SecurityService.generateDiscoveryCode();
    codeGeneratedAt = DateTime.now();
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

  void _broadcastPresence() {
    final sock = _udpSocket;
    if (sock == null) return;
    final payload = utf8.encode(jsonEncode({
      'app': 'locoshare',
      'id': _security.deviceId,
      'name': getDeviceName(),
      'platform': getPlatform(),
      'type': getDeviceType(),
      'ip': localIp,
      'port': tcpPort,
      'code': discoveryCode,
      'fp': _security.fingerprint,
    }));
    try {
      sock.send(payload, InternetAddress(multicastGroup), discoveryPort);
    } catch (_) {}
    try {
      sock.send(payload, InternetAddress('255.255.255.255'), discoveryPort);
    } catch (_) {}
  }

  void _handleUdpDatagram(Datagram dg) {
    try {
      final map = jsonDecode(utf8.decode(dg.data)) as Map<String, dynamic>;
      if (map['app'] != 'locoshare') return;
      final id = map['id'] as String?;
      if (id == null || id == _security.deviceId) return;

      final device = DeviceInfoModel(
        id: id,
        name: (map['name'] as String?) ?? 'Unknown Device',
        platform: (map['platform'] as String?) ?? 'Unknown',
        deviceType: (map['type'] as String?) ?? 'Desktop',
        ipAddress: dg.address.address,
        port: (map['port'] as int?) ?? defaultTcpPort,
        fingerprint: (map['fp'] as String?) ?? '',
        discoveryCode: (map['code'] as String?) ?? '',
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
        connectionMethod: 'LAN Discovery',
      );
      onDeviceDiscovered?.call(device);
    } catch (_) {}
  }

  // --- Wire framing helpers (4-byte big-endian length + encrypted payload) ---
  Future<void> _sendEncrypted(Socket socket, SecretKey key, List<int> plain) async {
    final enc = await _security.encryptFrame(key, plain);
    final header = ByteData(4)..setUint32(0, enc.length, Endian.big);
    socket.add(header.buffer.asUint8List());
    socket.add(enc);
  }

  Future<void> _sendPlainFrame(Socket socket, List<int> plain) async {
    final header = ByteData(4)..setUint32(0, plain.length, Endian.big);
    socket.add(header.buffer.asUint8List());
    socket.add(plain);
  }

  Future<void> _handleIncomingConnection(Socket socket) async {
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
      final peerFp = SecurityService.computeFingerprint(peerPubBytes);

      final serverHello = utf8.encode(jsonEncode({
        'id': _security.deviceId,
        'name': getDeviceName(),
        'platform': getPlatform(),
        'type': getDeviceType(),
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
        ipAddress: socket.remoteAddress.address,
        port: socket.remotePort,
        fingerprint: peerFp,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
        connectionMethod: 'Encrypted Session',
      );

      // Step 2: Encrypted command loop
      while (true) {
        final encFrame = await reader.readFrame();
        final plain = await _security.decryptFrame(sessionKey, encFrame);
        final msg = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
        final type = msg['type'] as String;

        if (type == 'PAIR_REQUEST') {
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

    await _sendEncrypted(
      socket,
      sessionKey,
      utf8.encode(jsonEncode({'type': 'FILE_ACCEPT', 'transferId': transferId})),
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
    onTransferUpdated?.call(record);

    final tempFile = File('$targetPath.part');
    final sink = tempFile.openWrite();
    int receivedBytes = 0;

    try {
      while (true) {
        final encFrame = await reader.readFrame();
        final plain = await _security.decryptFrame(sessionKey, encFrame);
        // First byte 0x01 = data chunk, 0x02 = EOF JSON
        if (plain.isEmpty) continue;
        if (plain[0] == 0x01) {
          final chunk = plain.sublist(1);
          sink.add(chunk);
          receivedBytes += chunk.length;
          onTransferUpdated?.call(record.copyWith(bytesTransferred: receivedBytes));
        } else if (plain[0] == 0x02) {
          break;
        }
      }
      await sink.flush();
      await sink.close();

      final actualHash = await _computeFileSha256(tempFile);
      if (expectedSha256 != null && expectedSha256.isNotEmpty && actualHash != expectedSha256) {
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
      await sink.close();
      if (tempFile.existsSync()) {
        await tempFile.delete();
      }
      onTransferUpdated?.call(
        record.copyWith(
          status: TransferStatus.failed,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  Future<(DeviceInfoModel, SecretKey, Socket, _SocketFrameReader)> _connectAndHandshake(
    String ip,
    int port,
  ) async {
    final socket = await Socket.connect(ip, port, timeout: const Duration(seconds: 8));
    final reader = _SocketFrameReader(socket);

    await _sendPlainFrame(
      socket,
      utf8.encode(jsonEncode({
        'id': _security.deviceId,
        'name': getDeviceName(),
        'platform': getPlatform(),
        'type': getDeviceType(),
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

  Future<TransferRecord> sendFile({
    required DeviceInfoModel target,
    required PendingTransferFile file,
    required void Function(int bytesSent, double speedBps) onProgress,
    bool Function()? isCancelled,
  }) async {
    final ioFile = File(file.path);
    if (!ioFile.existsSync()) {
      throw FileSystemException('File does not exist', file.path);
    }
    final transferId = const Uuid().v4();
    final sha256 = await _computeFileSha256(ioFile);
    final (_, key, socket, reader) = await _connectAndHandshake(target.ipAddress, target.port);

    try {
      await _sendEncrypted(
        socket,
        key,
        utf8.encode(jsonEncode({
          'type': 'FILE_OFFER',
          'transferId': transferId,
          'fileName': file.name,
          'fileSize': file.size,
          'sha256': sha256,
        })),
      );

      final offerRespEnc = await reader.readFrame().timeout(const Duration(seconds: 60));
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

      int sent = 0;
      final sw = Stopwatch()..start();
      final raf = await ioFile.open();
      try {
        while (true) {
          if (isCancelled != null && isCancelled()) {
            throw StateError('Transfer cancelled by user');
          }
          final bytes = await raf.read(chunkSize);
          if (bytes.isEmpty) break;

          final payload = Uint8List(1 + bytes.length);
          payload[0] = 0x01;
          payload.setRange(1, payload.length, bytes);
          await _sendEncrypted(socket, key, payload);

          sent += bytes.length;
          final elapsedSec = sw.elapsedMilliseconds / 1000.0;
          final speedBps = elapsedSec > 0 ? sent / elapsedSec : 0.0;
          onProgress(sent, speedBps);

          // Speed limit throttling (token-bucket style sleep)
          final limitBps = getSpeedLimitBps();
          if (limitBps > 0 && elapsedSec > 0) {
            final expectedSec = sent / limitBps;
            if (expectedSec > elapsedSec) {
              final delayMs = ((expectedSec - elapsedSec) * 1000).round();
              if (delayMs > 0) {
                await Future.delayed(Duration(milliseconds: delayMs.clamp(1, 500)));
              }
            }
          }
        }
      } finally {
        await raf.close();
      }

      await _sendEncrypted(socket, key, Uint8List.fromList([0x02]));
      final doneEnc = await reader.readFrame().timeout(const Duration(seconds: 15));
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
          sha256: sha256,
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
      await socket.close();
    }
  }

  Future<String> _computeFileSha256(File file) async {
    final digest = await crypto_pkg.sha256.bind(file.openRead()).first;
    return digest.toString();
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
    _announceTimer?.cancel();
    _codeExpiryTimer?.cancel();
    _udpSocket?.close();
    await _tcpServer?.close();
  }
}

class _SocketFrameReader {
  final Socket _socket;
  final List<int> _buffer = [];
  Completer<void>? _dataAvailable;
  bool _closed = false;
  Object? _error;

  _SocketFrameReader(this._socket) {
    _socket.listen(
      (chunk) {
        _buffer.addAll(chunk);
        _dataAvailable?.complete();
        _dataAvailable = null;
      },
      onError: (Object err) {
        _error = err;
        _closed = true;
        _dataAvailable?.complete();
        _dataAvailable = null;
      },
      onDone: () {
        _closed = true;
        _dataAvailable?.complete();
        _dataAvailable = null;
      },
    );
  }

  Future<Uint8List> readFrame() async {
    await _ensureBytes(4);
    final header = Uint8List.fromList(_buffer.sublist(0, 4));
    _buffer.removeRange(0, 4);
    final length = ByteData.sublistView(header).getUint32(0, Endian.big);
    if (length > 64 * 1024 * 1024) {
      throw const FormatException('Frame too large');
    }
    await _ensureBytes(length);
    final payload = Uint8List.fromList(_buffer.sublist(0, length));
    _buffer.removeRange(0, length);
    return payload;
  }

  Future<void> _ensureBytes(int count) async {
    while (_buffer.length < count) {
      if (_error != null) throw _error!;
      if (_closed) throw const SocketException('Socket closed');
      _dataAvailable ??= Completer<void>();
      await _dataAvailable!.future;
    }
  }
}
