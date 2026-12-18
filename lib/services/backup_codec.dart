import 'dart:convert';
import 'package:cryptography/cryptography.dart';

/// Portable authenticated backups. Parameters are fixed to prevent hostile KDF work.
class BackupCodec {
  static const iterations = 600000;
  final _cipher = AesGcm.with256bits();

  Future<SecretKey> _key(String password, List<int> salt) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  Future<String> encrypt(Map<String, dynamic> payload, String password) async {
    if (password.length < 12 || password.length > 1024) {
      throw const FormatException(
        'Use a backup password of 12–1024 characters.',
      );
    }
    final salt = SecretKeyData.random(length: 16).bytes;
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(payload)),
      secretKey: await _key(password, salt),
      aad: utf8.encode('casecraft-backup-v1'),
    );
    return jsonEncode({
      'format': 'casecraft-encrypted-v1',
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  }

  Future<Map<String, dynamic>> decrypt(String input, String password) async {
    try {
      if (input.length > 50 * 1024 * 1024 || password.length > 1024) {
        throw const FormatException();
      }
      final data = jsonDecode(input);
      if (data is! Map || data['format'] != 'casecraft-encrypted-v1') {
        throw const FormatException();
      }
      List<int> bytes(String name) => base64Decode(data[name] as String);
      final salt = bytes('salt'), nonce = bytes('nonce'), mac = bytes('mac');
      if (salt.length != 16 || nonce.length != 12 || mac.length != 16) {
        throw const FormatException();
      }
      final clear = await _cipher.decrypt(
        SecretBox(bytes('ciphertext'), nonce: nonce, mac: Mac(mac)),
        secretKey: await _key(password, salt),
        aad: utf8.encode('casecraft-backup-v1'),
      );
      final result = jsonDecode(utf8.decode(clear));
      if (result is! Map<String, dynamic>) throw const FormatException();
      validateBackup(result);
      return result;
    } catch (_) {
      throw const FormatException(
        'Wrong backup password, damaged file, or unsupported backup.',
      );
    }
  }
}

void validateBackup(Map<String, dynamic> data) {
  Never invalid() => throw const FormatException(
    'Invalid CaseCraft backup. No records were replaced.',
  );
  if (data['app'] != 'casecraft' || data['version'] != 3) invalid();
  void bounded(dynamic value, int depth) {
    if (depth > 12) invalid();
    if (value is String && value.length > 100000) invalid();
    if (value is num && (!value.isFinite || value.abs() > 8640000000000000)) {
      invalid();
    }
    if (value is Map) {
      for (final e in value.entries) {
        if (e.key is! String) invalid();
        bounded(e.value, depth + 1);
      }
    }
    if (value is List) {
      if (value.length > 10000) invalid();
      for (final e in value) {
        bounded(e, depth + 1);
      }
    }
  }

  bounded(data, 0);
  for (final field in ['cases', 'schedule']) {
    final list = data[field];
    if (list is! List) invalid();
    final ids = <String>{};
    for (final item in list) {
      if (item is! Map<String, dynamic> ||
          item['id'] is! String ||
          (item['id'] as String).isEmpty ||
          (item['id'] as String).length > 128 ||
          !ids.add(item['id'] as String)) {
        invalid();
      }
      if (field == 'cases') {
        if (item['clientName'] is! String || item['caseTitle'] is! String) {
          invalid();
        }
        if (!['Court Case', 'Income Tax', 'Matter'].contains(item['type']) ||
            !['active', 'stayed', 'disposed'].contains(item['status'])) {
          invalid();
        }
        for (final key in [
          'filingDate',
          'nextHearing',
          'disposedOn',
          'updatedAt',
        ]) {
          if (item[key] != null && item[key] is! int) invalid();
        }
        if (item['disposalResult'] != null &&
            !['allowed', 'rejected'].contains(item['disposalResult'])) {
          invalid();
        }
        for (final key in ['totalFee']) {
          if (item[key] is! num || item[key] < 0 || item[key] > 1e12) invalid();
        }
        for (final key in ['payments', 'updates', 'transfers', 'documents']) {
          if (item[key] is! List) invalid();
          final nestedIds = <String>{};
          for (final record in item[key]) {
            if (record is! Map ||
                record['id'] is! String ||
                (record['id'] as String).isEmpty ||
                !nestedIds.add(record['id'])) {
              invalid();
            }
            if (key == 'payments' &&
                (record['amount'] is! num ||
                    record['amount'] <= 0 ||
                    record['amount'] > 1e12)) {
              invalid();
            }
            if (key == 'documents') {
              if (record['addedOn'] is! int ||
                  record['name'] is! String ||
                  record['path'] is! String) {
                invalid();
              }
            } else if (record['date'] is! int) {
              invalid();
            }
            if (key == 'updates' &&
                record['nextDate'] != null &&
                record['nextDate'] is! int) {
              invalid();
            }
          }
        }
      } else {
        final start = item['startMinutes'],
            end = item['endMinutes'],
            days = item['weekdays'];
        if (item['title'] is! String ||
            start is! int ||
            end is! int ||
            start < 0 ||
            end > 1439 ||
            end <= start ||
            days is! List ||
            days.isEmpty ||
            days.any((d) => d is! int || d < 1 || d > 7)) {
          invalid();
        }
      }
    }
  }
  if (data['profile'] != null && data['profile'] is! Map<String, dynamic>) {
    invalid();
  }
  final profile = data['profile'] as Map? ?? {};
  for (final key in ['practitionerName', 'firmName']) {
    if (profile[key] != null && profile[key] is! String) invalid();
  }
  if (profile['notificationsEnabled'] != null &&
      profile['notificationsEnabled'] is! bool) {
    invalid();
  }
}
