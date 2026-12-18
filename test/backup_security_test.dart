import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:casecraft/services/backup_codec.dart';
import 'package:casecraft/models/case_model.dart';

void main() {
  test('backup authenticates password and ciphertext', () async {
    final codec = BackupCodec();
    final payload = {
      'app': 'casecraft',
      'version': 3,
      'cases': <dynamic>[],
      'schedule': <dynamic>[],
    };
    final encrypted = await codec.encrypt(
      payload,
      'correct horse battery staple',
    );
    expect(encrypted, isNot(contains('cases')));
    expect(
      await codec.decrypt(encrypted, 'correct horse battery staple'),
      payload,
    );
    await expectLater(
      codec.decrypt(encrypted, 'wrong password'),
      throwsFormatException,
    );
    final tampered = jsonDecode(encrypted) as Map<String, dynamic>;
    final bytes = base64Decode(tampered['ciphertext'] as String)..[0] ^= 1;
    tampered['ciphertext'] = base64Encode(bytes);
    await expectLater(
      codec.decrypt(jsonEncode(tampered), 'correct horse battery staple'),
      throwsFormatException,
    );
  });

  test('invalid backup records are rejected, never silently discarded', () {
    expect(
      () => validateBackup({
        'app': 'other',
        'version': 3,
        'cases': [],
        'schedule': [],
      }),
      throwsFormatException,
    );
    expect(
      () => validateBackup({
        'app': 'casecraft',
        'version': 3,
        'cases': [null],
        'schedule': [],
      }),
      throwsFormatException,
    );
    expect(
      () => validateBackup({
        'app': 'casecraft',
        'version': 3,
        'cases': [
          {'id': 'x'},
          {'id': 'x'},
        ],
        'schedule': [],
      }),
      throwsFormatException,
    );
  });

  test('hostile dates and amounts never crash stored-record parsing', () {
    expect(
      () => LegalCase.fromMap({
        'nextHearing': double.infinity,
        'totalFee': 1e300,
      }),
      returnsNormally,
    );
  });
}
