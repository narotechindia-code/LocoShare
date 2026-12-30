import 'package:flutter_test/flutter_test.dart';
import 'package:locoshare/models/models.dart';
import 'package:locoshare/services/database_service.dart';
import 'package:locoshare/services/network_service.dart';
import 'package:locoshare/services/platform_service.dart';
import 'package:locoshare/services/security_service.dart';

class _InMemoryDb extends DatabaseService {
  final Map<String, String> _store = {};
  @override
  Future<String?> getIdentityValue(String key) async => _store[key];
  @override
  Future<void> setIdentityValue(String key, String value) async {
    _store[key] = value;
  }
}

void main() {
  test('PlatformService ranks physical LAN IP above Hyper-V vEthernet', () async {
    final ips = await PlatformService().getAllLocalLanIps();
    expect(ips, isNotEmpty);
    // On this PC, Ethernet is 192.168.1.34 and vEthernet (Default Switch) is 172.22.80.1
    if (ips.contains('192.168.1.34') && ips.contains('172.22.80.1')) {
      expect(ips.first, '192.168.1.34');
    }
    expect(ips.first.startsWith('172.22.'), isFalse);
  });

  test('Mutual PEER_PING, symmetric UNPAIR, and live PIN discovery over TCP', () async {
    final secA = SecurityService(_InMemoryDb());
    final secB = SecurityService(_InMemoryDb());
    await secA.init();
    await secB.init();

    final netA = NetworkService(secA);
    final netB = NetworkService(secB);
    netA.getDeviceName = () => 'PC-Node';
    netB.getDeviceName = () => 'Phone-Node';

    final discoveredByB = <String, DeviceInfoModel>{};
    final unpairedOnA = <String>[];
    final unpairedOnB = <String>[];
    final disconnectedOnA = <String>[];
    netB.onDeviceDiscovered = (d) => discoveredByB[d.id] = d;
    netA.onUnpairRequested = (id) => unpairedOnA.add(id);
    netB.onUnpairRequested = (id) => unpairedOnB.add(id);
    netA.onDisconnectRequested = (id) => disconnectedOnA.add(id);

    await netA.start(ip: '127.0.0.1', enableDiscovery: false);
    await netB.start(ip: '127.0.0.1', enableDiscovery: false);

    try {
      // 1. Even with ZERO UDP, A pinging B returns peerIsPaired=false before pairing
      final pcAsTarget = DeviceInfoModel(
        id: secB.deviceId,
        name: 'Phone-Node',
        platform: 'Android',
        deviceType: 'Phone',
        ipAddress: '127.0.0.1',
        port: netB.tcpPort,
        fingerprint: secB.fingerprint,
        status: DeviceConnectionStatus.offline,
        lastActive: DateTime.now(),
        connectionMethod: 'Manual IP',
      );
      final pongBefore = await netA.pingPeer(pcAsTarget);
      expect(pongBefore, isNotNull);
      expect(pongBefore!.peerIsPaired, isFalse);
      expect(pongBefore.device.discoveryCode, netB.discoveryCode);
      expect(discoveredByB.containsKey(secA.deviceId), isTrue);
      expect(discoveredByB[secA.deviceId]!.discoveryCode, netA.discoveryCode);

      // 2. Pair A -> B, and mark A trusted on B
      final paired = await netA.pairWithHost('127.0.0.1', netB.tcpPort, method: '4-Digit Code');
      expect(paired.isPaired, isTrue);
      netB.isDeviceTrusted = (id) => id == secA.deviceId;
      final pongPaired = await netA.pingPeer(pcAsTarget);
      expect(pongPaired!.peerIsPaired, isTrue);

      // 3. Disconnect on Phone (B) -> PC (A) receives DISCONNECT immediately
      final pcFromB = DeviceInfoModel(
        id: secA.deviceId,
        name: 'PC-Node',
        platform: 'Windows',
        deviceType: 'Desktop',
        ipAddress: '127.0.0.1',
        port: netA.tcpPort,
        fingerprint: secA.fingerprint,
        isPaired: true,
        status: DeviceConnectionStatus.connected,
        lastActive: DateTime.now(),
        connectionMethod: '4-Digit Code',
      );
      await netB.sendDisconnect(pcFromB);
      expect(disconnectedOnA, contains(secB.deviceId));

      // 4. Forget on Phone (B) -> PC (A) receives UNPAIR immediately
      await netB.sendUnpair(pcFromB);
      expect(unpairedOnA, contains(secB.deviceId));

      // 5. Forget on PC (A) -> Phone (B) receives UNPAIR immediately
      await netA.sendUnpair(paired);
      expect(unpairedOnB, contains(secA.deviceId));

      // 6. Verify live serverHello exposes exact real-time 4-digit PIN
      expect(netB.discoveryCode.length, 4);
      expect(pongBefore.device.discoveryCode, netB.discoveryCode);
    } finally {
      await netA.dispose();
      await netB.dispose();
    }
  });
}
