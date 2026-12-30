import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/models.dart';

class DatabaseService {
  Database? _db;

  Future<String> _resolveDataDir() async {
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final portableMarker = File(p.join(exeDir, 'LocoShare.portable'));
      if (portableMarker.existsSync()) {
        final portableData = Directory(p.join(exeDir, 'data'));
        if (!portableData.existsSync()) {
          portableData.createSync(recursive: true);
        }
        return portableData.path;
      }
    }
    final appDir = await getApplicationSupportDirectory();
    if (!appDir.existsSync()) {
      appDir.createSync(recursive: true);
    }
    return appDir.path;
  }

  Future<void> init() async {
    if (_db != null) return;
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dataDir = await _resolveDataDir();
    final dbPath = p.join(dataDir, 'locoshare.db');

    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE devices (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            platform TEXT NOT NULL,
            device_type TEXT NOT NULL,
            ip_address TEXT NOT NULL,
            port INTEGER NOT NULL,
            fingerprint TEXT NOT NULL,
            last_active INTEGER NOT NULL,
            connection_method TEXT NOT NULL,
            last_speed_bps REAL NOT NULL DEFAULT 0,
            is_paired INTEGER NOT NULL DEFAULT 0,
            is_trusted INTEGER NOT NULL DEFAULT 0,
            clipboard_allowed INTEGER NOT NULL DEFAULT 1,
            is_whitelisted INTEGER NOT NULL DEFAULT 0,
            brand TEXT NOT NULL DEFAULT '',
            pairing_token_hash TEXT
          )
        ''');

        await db.execute('''
          CREATE TABLE transfer_history (
            id TEXT PRIMARY KEY,
            file_name TEXT NOT NULL,
            file_path TEXT NOT NULL,
            file_type TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            direction TEXT NOT NULL,
            status TEXT NOT NULL,
            peer_device_id TEXT NOT NULL,
            peer_device_name TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            sha256 TEXT,
            bytes_transferred INTEGER NOT NULL DEFAULT 0,
            error_message TEXT
          )
        ''');

        await db.execute('''
          CREATE TABLE settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE identity (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
      onOpen: (db) async {
        try {
          await db.execute(
            'ALTER TABLE devices ADD COLUMN is_whitelisted INTEGER NOT NULL DEFAULT 0',
          );
        } catch (_) {}
        try {
          await db.execute(
            "ALTER TABLE devices ADD COLUMN brand TEXT NOT NULL DEFAULT ''",
          );
        } catch (_) {}
      },
    );
  }

  Database get db {
    final instance = _db;
    if (instance == null) {
      throw StateError('DatabaseService not initialized');
    }
    return instance;
  }

  // Identity
  Future<String?> getIdentityValue(String key) async {
    final rows = await db.query('identity', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String;
  }

  Future<void> setIdentityValue(String key, String value) async {
    await db.insert(
      'identity',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // Devices
  Future<List<DeviceInfoModel>> loadPairedDevices() async {
    final rows = await db.query('devices', orderBy: 'last_active DESC');
    return rows.map(DeviceInfoModel.fromDbMap).toList();
  }

  Future<void> upsertDevice(DeviceInfoModel device) async {
    await db.insert(
      'devices',
      device.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteDevice(String deviceId) async {
    await db.delete('devices', where: 'id = ?', whereArgs: [deviceId]);
  }

  // History
  Future<List<TransferRecord>> loadHistory() async {
    final rows = await db.query('transfer_history', orderBy: 'timestamp DESC');
    return rows.map(TransferRecord.fromDbMap).toList();
  }

  Future<void> upsertHistory(TransferRecord record) async {
    await db.insert(
      'transfer_history',
      record.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteHistory(String id) async {
    await db.delete('transfer_history', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearAllHistory() async {
    await db.delete('transfer_history');
  }

  // Settings
  Future<Map<String, String>> loadSettingsMap() async {
    final rows = await db.query('settings');
    return {
      for (final row in rows) row['key'] as String: row['value'] as String,
    };
  }

  Future<void> setSetting(String key, String value) async {
    await db.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
