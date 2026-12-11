import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:locoshare/models/models.dart';
import 'package:locoshare/services/database_service.dart';
import 'package:locoshare/services/network_service.dart';
import 'package:locoshare/services/security_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('SecurityService sanitizes dangerous filenames', () {
    expect(SecurityService.sanitizeFileName('../../etc/passwd'), '____etc_passwd');
    expect(SecurityService.sanitizeFileName('CON'), 'file_CON');
    expect(SecurityService.sanitizeFileName('photo.png'), 'photo.png');
    expect(SecurityService.sanitizeFileName('...'), '_.');
  });

  test('SecurityService generates 4-digit discovery code and salted token hash', () {
    final code = SecurityService.generateDiscoveryCode();
    expect(code.length, 4);
    expect(int.tryParse(code), isNotNull);

    final (raw, hash) = SecurityService.generatePairingToken();
    expect(raw, isNotEmpty);
    expect(hash.length, 64);
    expect(hash, isNot(equals(raw)));
  });

  test('X25519 + ChaCha20-Poly1305 key exchange and encrypted loopback transfer', () async {
    final tempDir = await Directory.systemTemp.createTemp('locoshare_test_');
    try {
      final dbA = _InMemoryDb();
      final dbB = _InMemoryDb();
      final secA = SecurityService(dbA);
      final secB = SecurityService(dbB);
      await secA.init();
      await secB.init();

      final keyAB = await secA.deriveSessionKey(secB.publicKeyBytes);
      final keyBA = await secB.deriveSessionKey(secA.publicKeyBytes);

      final encrypted = await secA.encryptFrame(keyAB, [1, 2, 3, 4, 5]);
      final decrypted = await secB.decryptFrame(keyBA, encrypted);
      expect(decrypted, Uint8List.fromList([1, 2, 3, 4, 5]));

      // Real loopback TCP file transfer
      final receiveDir = Directory(p.join(tempDir.path, 'recv'))..createSync();
      final netB = NetworkService(secB);
      netB.getDeviceName = () => 'Receiver-B';
      netB.getReceiveLocation = () => receiveDir.path;
      netB.onIncomingTransferPrompt = (_) async => true;
      await netB.start(ip: '127.0.0.1', enableDiscovery: false);

      final netA = NetworkService(secA);
      netA.getDeviceName = () => 'Sender-A';
      await netA.start(ip: '127.0.0.1', enableDiscovery: false);

      final sampleFile = File(p.join(tempDir.path, 'hello_locoshare.txt'));
      final payload = List<int>.generate(150000, (i) => i % 251);
      await sampleFile.writeAsBytes(payload);

      final target = DeviceInfoModel(
        id: secB.deviceId,
        name: 'Receiver-B',
        platform: 'Windows',
        deviceType: 'Desktop',
        ipAddress: '127.0.0.1',
        port: netB.tcpPort,
        fingerprint: secB.fingerprint,
        lastActive: DateTime.now(),
      );

      final result = await netA.sendFile(
        target: target,
        file: PendingTransferFile(
          id: '1',
          name: 'hello_locoshare.txt',
          path: sampleFile.path,
          size: payload.length,
          extension: 'txt',
        ),
        onProgress: (_, __) {},
      );

      expect(result.status, TransferStatus.completed);
      final receivedFile = File(p.join(receiveDir.path, 'hello_locoshare.txt'));
      expect(receivedFile.existsSync(), isTrue);
      expect(await receivedFile.readAsBytes(), payload);

      await netA.dispose();
      await netB.dispose();
    } finally {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    }
  });
}

class _InMemoryDb extends DatabaseService {
  final Map<String, String> _idStore = {};

  @override
  Future<String?> getIdentityValue(String key) async => _idStore[key];

  @override
  Future<void> setIdentityValue(String key, String value) async {
    _idStore[key] = value;
  }
}
