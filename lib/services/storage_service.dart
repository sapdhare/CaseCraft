import 'package:flutter/services.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import '../models/case_model.dart';
import '../models/schedule_model.dart';
import 'backup_codec.dart';

/// One encrypted snapshot per account, with a durable previous snapshot.
class StorageService {
  static const backupVersion = 3;
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  late Box _box;
  late Map<String, dynamic> _data;
  Future<void> _queue = Future.value();

  String _accountId = 'offline';
  String? _directory;
  Future<void> init({String accountId = 'offline', String? directory}) async {
    _accountId = accountId;
    _directory = directory;
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(accountId)) {
      throw ArgumentError('Invalid account');
    }
    if (directory == null) {
      await Hive.initFlutter();
    } else {
      Hive.init(directory);
    }
    final keyName = 'casecraft_key_$accountId';
    var stored = await _secure.read(key: keyName);
    if (stored == null) {
      stored = base64UrlEncode(Hive.generateSecureKey());
      await _secure.write(key: keyName, value: stored);
    }
    final key = base64Url.decode(stored);
    if (key.length != 32) {
      throw const FormatException('Invalid secure storage key.');
    }
    _box = await Hive.openBox(
      'casecraft_v3_$accountId',
      encryptionCipher: HiveAesCipher(key),
    );
    final snapshot = _box.get('snapshot');
    if (snapshot == null) {
      _data = {
        'cases': <String, dynamic>{},
        'schedule': <String, dynamic>{},
        'profile': <String, dynamic>{},
      };
      if (accountId == 'offline') await _migrateLegacy();
      await _box.put('snapshot', _data);
      await _box.flush();
    } else {
      _data = Map<String, dynamic>.from(snapshot as Map);
    }
    if (accountId == 'offline') await _removeLegacySources();
    await _protectIOSFiles();
  }

  Future<void> _protectIOSFiles() async {
    if (Platform.isIOS) {
      await const MethodChannel(
        'casecraft/privacy',
      ).invokeMethod<void>('protectLocalStorage');
    }
  }

  Future<bool> legacyAvailable() async {
    if (await _secure.read(key: 'casecraft_legacy_owner') != null) return false;
    if (_section('cases').isNotEmpty || _section('schedule').isNotEmpty) {
      return false;
    }
    return await Hive.boxExists('casecraft_v3_offline') ||
        await Hive.boxExists('casecraft_cases_enc') ||
        await Hive.boxExists('casecraft_cases');
  }

  Future<void> claimLegacy() async {
    if (_accountId == 'offline' || !await legacyAvailable()) {
      throw StateError('No unclaimed local records available.');
    }
    final old = StorageService();
    await old.init(directory: _directory);
    try {
      await _write((d) {
        d['cases'] = old._section('cases');
        d['schedule'] = old._section('schedule');
        d['profile'] = old._section('profile');
      });
      await _secure.write(key: 'casecraft_legacy_owner', value: _accountId);
      await old._removeLegacySources();
    } finally {
      await old.close();
    }
  }

  Future<void> _removeLegacySources() async {
    for (final name in [
      'casecraft_cases',
      'casecraft_schedule',
      'casecraft_settings',
    ]) {
      if (await Hive.boxExists(name)) await Hive.deleteBoxFromDisk(name);
    }
  }

  Future<void> _migrateLegacy() async {
    final oldKey = await _secure.read(key: 'casecraft_db_key');
    for (final entry in {
      'cases': 'casecraft_cases',
      'schedule': 'casecraft_schedule',
      'profile': 'casecraft_settings',
    }.entries) {
      final encryptedName = '${entry.value}_enc';
      if (oldKey != null && await Hive.boxExists(encryptedName)) {
        final old = await Hive.openBox(
          encryptedName,
          encryptionCipher: HiveAesCipher(base64Url.decode(oldKey)),
        );
        _data[entry.key] = Map<String, dynamic>.from(old.toMap());
        await old.close();
      } else if (await Hive.boxExists(entry.value)) {
        final old = await Hive.openBox(entry.value);
        _data[entry.key] = Map<String, dynamic>.from(old.toMap());
        await old.close();
      }
    }
    // Legacy source is retained until migration durability is verified.
  }

  Map<String, dynamic> _section(String name) =>
      Map<String, dynamic>.from(_data[name] as Map);
  Future<void> _write(void Function(Map<String, dynamic>) change) {
    final result = _queue.then((_) async {
      final next = Map<String, dynamic>.from(
        jsonDecode(jsonEncode(_data)) as Map,
      );
      change(next);
      await _box.put('previous', _data);
      await _box.flush();
      await _box.put('snapshot', next);
      await _box.flush();
      _data = next;
      await _protectIOSFiles();
    });
    _queue = result.catchError((Object _) {});
    return result;
  }

  List<LegalCase> getCases() =>
      _section('cases').values.map((e) => LegalCase.fromMap(e as Map)).toList();
  List<ScheduleItem> getSchedule() => _section(
    'schedule',
  ).values.map((e) => ScheduleItem.fromMap(e as Map)).toList();
  Future<void> saveCase(LegalCase item) =>
      _write((d) => d['cases'][item.id] = item.toMap());
  Future<void> deleteCase(String id) => _write((d) => d['cases'].remove(id));
  Future<void> saveSchedule(ScheduleItem item) =>
      _write((d) => d['schedule'][item.id] = item.toMap());
  Future<void> deleteSchedule(String id) =>
      _write((d) => d['schedule'].remove(id));
  String get practitionerName =>
      _section('profile')['practitionerName'] is String
      ? _section('profile')['practitionerName'] as String
      : 'Advocate';
  String get firmName => _section('profile')['firmName'] is String
      ? _section('profile')['firmName'] as String
      : 'CaseCraft Legal';
  bool get notificationsEnabled =>
      _section('profile')['notificationsEnabled'] != false;
  bool get appLockEnabled => _section('profile')['appLockEnabled'] == true;
  Future<void> saveProfile({
    required String practitionerName,
    required String firmName,
  }) => _write((d) {
    d['profile']['practitionerName'] = practitionerName.trim().isEmpty
        ? 'Advocate'
        : practitionerName.trim();
    d['profile']['firmName'] = firmName.trim().isEmpty
        ? 'CaseCraft Legal'
        : firmName.trim();
  });
  Future<void> setNotificationsEnabled(bool value) =>
      _write((d) => d['profile']['notificationsEnabled'] = value);
  Future<void> setAppLockEnabled(bool value) =>
      _write((d) => d['profile']['appLockEnabled'] = value);
  Future<void> close() async {
    await _queue;
    await _box.close();
  }

  Future<File> createBackupFile({required String password}) async {
    final directory = await getTemporaryDirectory();
    final file = File(
      '${directory.path}/casecraft_${DateTime.now().millisecondsSinceEpoch}.casecraft',
    );
    final payload = {
      'app': 'casecraft',
      'version': backupVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'profile': {
        'practitionerName': practitionerName,
        'firmName': firmName,
        'notificationsEnabled': notificationsEnabled,
      },
      'cases': getCases().map((e) => e.toMap(includeSecrets: false)).toList(),
      'schedule': getSchedule().map((e) => e.toMap()).toList(),
    };
    await file.writeAsString(
      await BackupCodec().encrypt(payload, password),
      flush: true,
    );
    return file;
  }

  Future<int> restoreFromJson(String path, {required String password}) async {
    final file = File(path);
    if (await file.length() > 50 * 1024 * 1024) {
      throw const FormatException('Backup exceeds 50 MB.');
    }
    final decoded = await BackupCodec().decrypt(
      await file.readAsString(),
      password,
    );
    validateBackup(decoded);
    final cases = (decoded['cases'] as List)
        .map((e) => LegalCase.fromMap(e as Map))
        .toList();
    final schedules = (decoded['schedule'] as List)
        .map((e) => ScheduleItem.fromMap(e as Map))
        .toList();
    await _write((d) {
      final passwords = {for (final c in getCases()) c.id: c.panPassword};
      d['cases'] = {
        for (final c in cases)
          c.id: c.copyWith(panPassword: passwords[c.id] ?? '').toMap(),
      };
      d['schedule'] = {for (final s in schedules) s.id: s.toMap()};
      final p = decoded['profile'] as Map? ?? {};
      for (final k in ['practitionerName', 'firmName']) {
        if (p[k] is String) d['profile'][k] = p[k];
      }
      if (p['notificationsEnabled'] is bool) {
        d['profile']['notificationsEnabled'] = p['notificationsEnabled'];
      }
    });
    return cases.length + schedules.length;
  }
}
