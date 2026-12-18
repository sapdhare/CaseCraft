import 'dart:async';
import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:casecraft/services/account_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('old session response cannot revoke a newly signed-in account', () async {
    FlutterSecureStorage.setMockInitialValues({
      'casecraft_clock_first': DateTime.now()
          .add(const Duration(days: 30))
          .toUtc()
          .toIso8601String(),
    });
    final pair = await Ed25519().newKeyPair();
    final key = base64Encode((await pair.extractPublicKey()).bytes);
    Future<Map<String, dynamic>> login(String id) async {
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final bytes = utf8.encode(
        jsonEncode({
          'sub': id,
          'aud': 'casecraft-mobile',
          'iat': now,
          'exp': now + 86400,
          'can_edit': true,
        }),
      );
      final signature = await Ed25519().sign(bytes, keyPair: pair);
      return {
        'user': {'id': id, 'email': '$id@example.com'},
        'token': '$id-token',
        'entitlement': {
          'signed': base64Encode(bytes),
          'signature': base64Encode(signature.bytes),
        },
      };
    }

    final stale = Completer<http.Response>(), started = Completer<void>();
    final service = AccountService(
      apiUrl: 'https://casecraft.test',
      verificationKey: key,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/login')) {
          final data = jsonDecode(request.body) as Map;
          return http.Response(
            jsonEncode(await login((data['email'] as String).split('@').first)),
            200,
          );
        }
        if (request.url.path.endsWith('/entitlement')) {
          started.complete();
          return stale.future;
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(service.dispose);
    await service.login('first@example.com', 'long-test-password');
    expect(
      service.canEdit,
      isTrue,
      reason:
          'Fresh signed server time repairs a previously incorrect future clock.',
    );
    final pending = service.refresh().catchError((Object _) {});
    await started.future;
    await service.logout();
    await service.login('second@example.com', 'long-test-password');
    stale.complete(http.Response('{"error":"Sign in required."}', 401));
    await pending;
    expect(service.accountId, 'second');
    expect(
      service.canEdit,
      isTrue,
      reason: 'An old 401 must not clear the new session entitlement.',
    );
  });
}
