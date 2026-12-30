import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';
import 'database_service.dart';

class SecurityService {
  final DatabaseService _db;
  final X25519 _x25519 = X25519();
  final Chacha20 _cipher = Chacha20.poly1305Aead();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  late String deviceId;
  late SimpleKeyPair _identityKeyPair;
  late SimplePublicKey _identityPublicKey;
  late String fingerprint;

  SecurityService(this._db);

  Future<void> init() async {
    final existingId = await _db.getIdentityValue('device_id');
    if (existingId != null && existingId.isNotEmpty) {
      deviceId = existingId;
    } else {
      deviceId = const Uuid().v4();
      await _db.setIdentityValue('device_id', deviceId);
    }

    final privBase64 = await _db.getIdentityValue('x25519_priv');
    final pubBase64 = await _db.getIdentityValue('x25519_pub');

    if (privBase64 != null && pubBase64 != null) {
      final privBytes = base64Decode(privBase64);
      final pubBytes = base64Decode(pubBase64);
      _identityPublicKey = SimplePublicKey(pubBytes, type: KeyPairType.x25519);
      _identityKeyPair = SimpleKeyPairData(
        privBytes,
        publicKey: _identityPublicKey,
        type: KeyPairType.x25519,
      );
    } else {
      _identityKeyPair = await _x25519.newKeyPair();
      _identityPublicKey = await _identityKeyPair.extractPublicKey();
      final privBytes = await _identityKeyPair.extractPrivateKeyBytes();
      await _db.setIdentityValue('x25519_priv', base64Encode(privBytes));
      await _db.setIdentityValue(
        'x25519_pub',
        base64Encode(_identityPublicKey.bytes),
      );
    }

    fingerprint = computeFingerprint(_identityPublicKey.bytes);
  }

  List<int> get publicKeyBytes => _identityPublicKey.bytes;

  static String computeFingerprint(List<int> pubKeyBytes) {
    final digest = crypto_pkg.sha256.convert(pubKeyBytes);
    final hex = digest.toString().toUpperCase();
    return '${hex.substring(0, 4)}-${hex.substring(4, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}';
  }

  /// Derives a 256-bit ChaCha20-Poly1305 session key using X25519 ECDH + HKDF-SHA256.
  Future<SecretKey> deriveSessionKey(List<int> peerPublicKeyBytes) async {
    final peerPub = SimplePublicKey(peerPublicKeyBytes, type: KeyPairType.x25519);
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: _identityKeyPair,
      remotePublicKey: peerPub,
    );
    return _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: utf8.encode('LocoShare-v1-Salt'),
      info: utf8.encode('LocoShare-Session-Key'),
    );
  }

  Future<Uint8List> encryptFrame(SecretKey key, List<int> plaintext) async {
    final box = await _cipher.encrypt(plaintext, secretKey: key);
    // Format: 12-byte nonce + ciphertext + 16-byte MAC
    final out = Uint8List(12 + box.cipherText.length + 16);
    out.setRange(0, 12, box.nonce);
    out.setRange(12, 12 + box.cipherText.length, box.cipherText);
    out.setRange(12 + box.cipherText.length, out.length, box.mac.bytes);
    return out;
  }

  Future<Uint8List> decryptFrame(SecretKey key, Uint8List frame) async {
    if (frame.length < 28) {
      throw const FormatException('Encrypted frame too short');
    }
    final nonce = Uint8List.sublistView(frame, 0, 12);
    final macBytes = Uint8List.sublistView(frame, frame.length - 16);
    final cipherText = Uint8List.sublistView(frame, 12, frame.length - 16);
    final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
    final plain = await _cipher.decrypt(box, secretKey: key);
    return Uint8List.fromList(plain);
  }

  /// Generates a 4-digit discovery convenience code (NOT a security credential).
  static String generateDiscoveryCode() {
    final rng = Random.secure();
    return (1000 + rng.nextInt(9000)).toString();
  }

  /// Generates a cryptographic pairing token and returns (rawToken, saltedHash).
  static (String, String) generatePairingToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    final raw = base64UrlEncode(bytes);
    final hash = hashPairingToken(raw);
    return (raw, hash);
  }

  static String hashPairingToken(String rawToken) {
    final salted = utf8.encode('LocoShareToken:$rawToken');
    return crypto_pkg.sha256.convert(salted).toString();
  }

  /// Sanitizes incoming filenames to prevent path traversal or OS-reserved names.
  static String sanitizeFileName(String rawName) {
    var name = rawName
        .replaceAll('..', '_')
        .replaceAll(RegExp(r'[\\/\x00-\x1F:*?"<>|]'), '_')
        .trim();
    while (name.startsWith('.')) {
      name = name.substring(1);
    }
    if (name.isEmpty || name == '.' || name == '..') {
      name = 'received_file_${DateTime.now().millisecondsSinceEpoch}';
    }
    const reserved = {
      'CON', 'PRN', 'AUX', 'NUL',
      'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
      'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
    };
    final base = name.contains('.') ? name.split('.').first.toUpperCase() : name.toUpperCase();
    if (reserved.contains(base)) {
      name = 'file_$name';
    }
    if (name.length > 200) {
      name = name.substring(0, 200);
    }
    return name;
  }
}
