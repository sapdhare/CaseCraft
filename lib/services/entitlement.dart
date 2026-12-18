import 'dart:convert';
import 'package:cryptography/cryptography.dart';

class Entitlement {
  final DateTime issuedAt, expiresAt;
  final bool enabled;
  const Entitlement(this.issuedAt, this.expiresAt, this.enabled);
  bool canEditAt(DateTime now) =>
      enabled &&
      !now.isBefore(issuedAt.subtract(const Duration(minutes: 5))) &&
      now.isBefore(expiresAt);

  static Future<Entitlement> verify(
    Map<String, dynamic> envelope, {
    required String publicKey,
    required String accountId,
  }) async {
    try {
      final bytes = base64Decode(envelope['signed'] as String);
      final key = base64Decode(publicKey);
      if (bytes.length > 4096 || key.length != 32) {
        throw const FormatException();
      }
      final valid = await Ed25519().verify(
        bytes,
        signature: Signature(
          base64Decode(envelope['signature'] as String),
          publicKey: SimplePublicKey(key, type: KeyPairType.ed25519),
        ),
      );
      if (!valid) throw const FormatException();
      final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      if (data['sub'] != accountId ||
          data['aud'] != 'casecraft-mobile' ||
          data['iat'] is! int ||
          data['exp'] is! int ||
          data['can_edit'] is! bool) {
        throw const FormatException();
      }
      return Entitlement(
        DateTime.fromMillisecondsSinceEpoch(data['iat'] * 1000, isUtc: true),
        DateTime.fromMillisecondsSinceEpoch(data['exp'] * 1000, isUtc: true),
        data['can_edit'] as bool,
      );
    } catch (_) {
      throw const FormatException(
        'Subscription signature could not be verified.',
      );
    }
  }
}
