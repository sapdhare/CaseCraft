import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:casecraft/services/entitlement.dart';

void main() {
  test(
    'signed entitlement rejects wrong account, tampering and expiry',
    () async {
      final pair = await Ed25519().newKeyPair();
      final key = base64Encode((await pair.extractPublicKey()).bytes);
      final now = DateTime.now();
      final bytes = utf8.encode(
        jsonEncode({
          'sub': 'account-1',
          'aud': 'casecraft-mobile',
          'iat': now.millisecondsSinceEpoch ~/ 1000,
          'exp':
              now.add(const Duration(days: 1)).millisecondsSinceEpoch ~/ 1000,
          'can_edit': true,
        }),
      );
      final signature = await Ed25519().sign(bytes, keyPair: pair);
      final envelope = {
        'signed': base64Encode(bytes),
        'signature': base64Encode(signature.bytes),
      };
      final value = await Entitlement.verify(
        envelope,
        publicKey: key,
        accountId: 'account-1',
      );
      expect(value.canEditAt(now), isTrue);
      expect(value.canEditAt(now.add(const Duration(days: 2))), isFalse);
      expect(value.canEditAt(now.subtract(const Duration(days: 1))), isFalse);
      await expectLater(
        Entitlement.verify(envelope, publicKey: key, accountId: 'other'),
        throwsFormatException,
      );
      envelope['signed'] = base64Encode(utf8.encode('{}'));
      await expectLater(
        Entitlement.verify(envelope, publicKey: key, accountId: 'account-1'),
        throwsFormatException,
      );
    },
  );
}
