import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:locoshare/models/models.dart';
import 'package:locoshare/services/database_service.dart';
import 'package:locoshare/services/network_service.dart';
import 'package:locoshare/services/security_service.dart';
import 'package:locoshare/services/win32_native_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('End-to-end RPCs: Clipboard, Dial, Thumbnails Batch, Screen Mirror & Frames', () async {
    final tempDir = await Directory.systemTemp.createTemp('locoshare_rpc_');
    try {
      final dbA = _InMemoryDb();
      final dbB = _InMemoryDb();
      final secA = SecurityService(dbA);
      final secB = SecurityService(dbB);
      await secA.init();
      await secB.init();

      final netB = NetworkService(secB);
      netB.getDeviceName = () => 'Phone-B';
      netB.isClipboardSyncEnabled = () => true;
      netB.isClipboardAllowedForDevice = (_) => true;

      String? receivedClipboardSender;
      String? receivedClipboardText;
      netB.onClipboardReceived = (sender, text) {
        receivedClipboardSender = sender;
        receivedClipboardText = text;
      };

      String? dialedNumber;
      netB.onDialPhoneRequested = (number) async {
        dialedNumber = number;
        return true;
      };

      final mirrorStartedCompleter = Completer<void>();
      netB.onScreenShareRequested = (_, __, ___) async => true;
      netB.onScreenShareStarted = (_) {
        if (!mirrorStartedCompleter.isCompleted) {
          mirrorStartedCompleter.complete();
        }
      };

      await netB.start(ip: '127.0.0.1', enableDiscovery: false);

      final netA = NetworkService(secA);
      netA.getDeviceName = () => 'PC-A';
      final frameCompleter = Completer<Uint8List>();
      netA.onScreenFrameReceived = (_, bytes) {
        if (!frameCompleter.isCompleted) {
          frameCompleter.complete(bytes);
        }
      };
      await netA.start(ip: '127.0.0.1', enableDiscovery: false);

      final targetB = DeviceInfoModel(
        id: secB.deviceId,
        name: 'Phone-B',
        platform: 'Android',
        deviceType: 'Phone',
        ipAddress: '127.0.0.1',
        port: netB.tcpPort,
        fingerprint: secB.fingerprint,
        lastActive: DateTime.now(),
      );

      // 1. Clipboard Sync RPC
      await netA.sendClipboardText(targetB, 'LocoShare Clipboard Test 123');
      expect(receivedClipboardSender, 'PC-A');
      expect(receivedClipboardText, 'LocoShare Clipboard Test 123');

      // 2. Dial Phone Number RPC
      final dialOk = await netA.dialPhoneNumber(targetB, '+919876543210');
      expect(dialOk, isTrue);
      expect(dialedNumber, '+919876543210');

      // 3. Thumbnails Batch RPC on a real generated PNG image
      final generatedImg = img.Image(width: 240, height: 240);
      img.fill(generatedImg, color: img.ColorRgb8(66, 135, 245));
      final imgFile = File(p.join(tempDir.path, 'sample.png'));
      await imgFile.writeAsBytes(img.encodePng(generatedImg));

      final thumbs = await netA.fetchRemoteThumbnailsBatch(targetB, [
        {'path': imgFile.path, 'isVideo': false},
      ]);
      expect(thumbs.containsKey(imgFile.path), isTrue);
      final thumbBytes = base64Decode(thumbs[imgFile.path]!);
      final decodedThumb = img.decodeJpg(thumbBytes);
      expect(decodedThumb, isNotNull);
      expect(decodedThumb!.width, 120);

      // 4. Screen Mirror Request -> Accept -> Frame Streaming
      final mirrorOk = await netA.requestScreenMirror(targetB);
      expect(mirrorOk, isTrue);
      await mirrorStartedCompleter.future.timeout(const Duration(seconds: 3));

      final sampleFrame = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
      await netB.sendScreenFrame(secA.deviceId, sampleFrame);
      final receivedFrame = await frameCompleter.future.timeout(const Duration(seconds: 3));
      expect(receivedFrame, sampleFrame);

      // 5. Incoming Call Action RPC (Answer / Decline)
      final callActionCompleter = Completer<String>();
      netB.onPhoneCallActionRequested = (action) {
        if (!callActionCompleter.isCompleted) {
          callActionCompleter.complete(action);
        }
      };
      await netA.sendPhoneCallAction(targetB, 'answer');
      expect(await callActionCompleter.future.timeout(const Duration(seconds: 3)), 'answer');

      await netA.dispose();
      await netB.dispose();
    } finally {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    }
  });

  test('Win32NativeService clipboard sequence, readClipboardText, and checkWindowsPermissions', () async {
    if (!Platform.isWindows) return;
    final seq = Win32NativeService.getClipboardSequenceNumber();
    expect(seq, isA<int>());
    final text = Win32NativeService.readClipboardText();
    expect(text, anyOf(isNull, isA<String>()));
    final perms = await Win32NativeService.checkWindowsPermissions();
    expect(perms.containsKey('microphone'), isTrue);
    expect(perms.containsKey('notifications'), isTrue);
    expect(perms.containsKey('firewall'), isTrue);
    expect(perms.containsKey('startup'), isTrue);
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
