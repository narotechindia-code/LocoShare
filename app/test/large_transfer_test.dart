import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:locoshare/models/models.dart';
import 'package:locoshare/services/database_service.dart';
import 'package:locoshare/services/network_service.dart';
import 'package:locoshare/services/security_service.dart';

class _InMemoryDb extends DatabaseService {
  final Map<String, String> _idStore = {};

  @override
  Future<String?> getIdentityValue(String key) async => _idStore[key];

  @override
  Future<void> setIdentityValue(String key, String value) async {
    _idStore[key] = value;
  }
}

void main() {
  test('4.60 GB fastStream transfer completes end-to-end without cutoff', () async {
    final tempRoot = Directory('X:\\NaroNewSpace\\LocoShare\\.tmp_large_test');
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    tempRoot.createSync(recursive: true);

    try {
      final srcFile = File(p.join(tempRoot.path, 'big_4_6gb.bin'));
      final recvDir = Directory(p.join(tempRoot.path, 'recv'))..createSync();

      // 4.60 GB (exceeds both 4.00 GiB and 4.58 GB Stheno-8B-Q4.gguf)
      const int targetSize = 4939212390;
      final raf = srcFile.openSync(mode: FileMode.write);
      raf.setPositionSync(targetSize - 1);
      raf.writeByteSync(0x5A);
      raf.closeSync();
      expect(srcFile.lengthSync(), targetSize);

      final secA = SecurityService(_InMemoryDb());
      final secB = SecurityService(_InMemoryDb());
      await secA.init();
      await secB.init();

      final sender = NetworkService(secA);
      final receiver = NetworkService(secB);
      receiver.getReceiveLocation = () => recvDir.path;
      receiver.isAutoReceiveTrustedOnly = () => true;
      receiver.isDeviceTrusted = (_) => true;
      receiver.onIncomingTransferPrompt = (_) async => true;

      TransferRecord? recvDone;
      receiver.onTransferUpdated = (rec) {
        if (rec.status == TransferStatus.completed || rec.status == TransferStatus.failed) {
          recvDone = rec;
        }
      };

      await receiver.start(ip: '127.0.0.1', enableDiscovery: false);
      await sender.start(ip: '127.0.0.1', enableDiscovery: false);

      final targetDevice = DeviceInfoModel(
        id: secB.deviceId,
        name: 'RecvLoopback',
        platform: 'Windows',
        deviceType: 'Desktop',
        ipAddress: '127.0.0.1',
        port: receiver.tcpPort,
        fingerprint: secB.fingerprint,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
      );

      final pending = PendingTransferFile(
        id: 'big-1',
        name: 'big_4_6gb.bin',
        path: srcFile.path,
        size: targetSize,
        extension: 'bin',
      );

      int lastPct = -1;
      final sw = Stopwatch()..start();
      final sentRecord = await sender.sendFile(
        target: targetDevice,
        file: pending,
        onProgress: (bytes, speed) {
          final pct = ((bytes / targetSize) * 100).floor();
          if (pct >= lastPct + 10 || pct == 100) {
            lastPct = pct;
            // ignore: avoid_print
            print('PROGRESS $pct% ($bytes / $targetSize) @ ${(speed / (1024 * 1024)).toStringAsFixed(1)} MB/s');
          }
        },
      );
      sw.stop();

      // ignore: avoid_print
      print('SENT status=${sentRecord.status} bytes=${sentRecord.bytesTransferred} err=${sentRecord.errorMessage} elapsed=${sw.elapsed.inSeconds}s');
      // ignore: avoid_print
      print('RECV status=${recvDone?.status} bytes=${recvDone?.bytesTransferred} err=${recvDone?.errorMessage}');

      expect(sentRecord.status, TransferStatus.completed);
      expect(sentRecord.bytesTransferred, targetSize);
      expect(recvDone?.status, TransferStatus.completed);
      expect(recvDone?.bytesTransferred, targetSize);

      final outFile = File(p.join(recvDir.path, 'big_4_6gb.bin'));
      expect(outFile.existsSync(), true);
      expect(outFile.lengthSync(), targetSize);
      final outRaf = outFile.openSync(mode: FileMode.read);
      try {
        outRaf.setPositionSync(targetSize - 1);
        expect(outRaf.readByteSync(), 0x5A);
      } finally {
        outRaf.closeSync();
      }

      await sender.dispose();
      await receiver.dispose();
    } finally {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('non-aligned 19.3 MB fastStream preserves exact bytes across 4MB staging & 8MB ACKs', () async {
    final tempRoot = Directory('X:\\NaroNewSpace\\LocoShare\\.tmp_integrity_test');
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    tempRoot.createSync(recursive: true);

    try {
      final srcFile = File(p.join(tempRoot.path, 'pattern_19_3mb.bin'));
      final recvDir = Directory(p.join(tempRoot.path, 'recv'))..createSync();
      const int totalSize = 19 * 1024 * 1024 + 317 * 1024 + 13; // non-aligned tail
      final sink = srcFile.openWrite();
      int written = 0;
      int blockIdx = 0;
      while (written < totalSize) {
        final take = (totalSize - written).clamp(0, 65536);
        final buf = Uint8List(take);
        for (var i = 0; i < take; i++) {
          buf[i] = (blockIdx * 37 + i * 13 + (i >> 8)) & 0xFF;
        }
        sink.add(buf);
        written += take;
        blockIdx++;
      }
      await sink.flush();
      await sink.close();

      final expectedHash = (await crypto_pkg.sha256.bind(srcFile.openRead()).first).toString();

      final secA = SecurityService(_InMemoryDb());
      final secB = SecurityService(_InMemoryDb());
      await secA.init();
      await secB.init();

      final sender = NetworkService(secA);
      final receiver = NetworkService(secB);
      receiver.getReceiveLocation = () => recvDir.path;
      receiver.isAutoReceiveTrustedOnly = () => true;
      receiver.isDeviceTrusted = (_) => true;
      receiver.onIncomingTransferPrompt = (_) async => true;

      TransferRecord? recvDone;
      receiver.onTransferUpdated = (rec) {
        if (rec.status == TransferStatus.completed || rec.status == TransferStatus.failed) {
          recvDone = rec;
        }
      };

      await receiver.start(ip: '127.0.0.1', enableDiscovery: false);
      await sender.start(ip: '127.0.0.1', enableDiscovery: false);

      final targetDevice = DeviceInfoModel(
        id: secB.deviceId,
        name: 'RecvIntegrity',
        platform: 'Windows',
        deviceType: 'Desktop',
        ipAddress: '127.0.0.1',
        port: receiver.tcpPort,
        fingerprint: secB.fingerprint,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
      );

      final sentRecord = await sender.sendFile(
        target: targetDevice,
        file: PendingTransferFile(
          id: 'pat-1',
          name: 'pattern_19_3mb.bin',
          path: srcFile.path,
          size: totalSize,
          extension: 'bin',
        ),
        onProgress: (_, __) {},
      );

      expect(sentRecord.status, TransferStatus.completed);
      expect(sentRecord.bytesTransferred, totalSize);
      expect(recvDone?.status, TransferStatus.completed);
      expect(recvDone?.bytesTransferred, totalSize);

      final outFile = File(p.join(recvDir.path, 'pattern_19_3mb.bin'));
      expect(outFile.existsSync(), true);
      expect(outFile.lengthSync(), totalSize);
      final actualHash = (await crypto_pkg.sha256.bind(outFile.openRead()).first).toString();
      expect(actualHash, expectedHash);

      await sender.dispose();
      await receiver.dispose();
    } finally {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
