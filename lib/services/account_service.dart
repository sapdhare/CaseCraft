import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'entitlement.dart';

class ServiceError implements Exception {
  final String message;
  const ServiceError(this.message);
  @override
  String toString() => message;
}

/// This client has no case-record upload method. Only account and billing data cross the network.
class AccountService extends ChangeNotifier {
  static const baseUrl = String.fromEnvironment('API_BASE_URL');
  static const publicKey = String.fromEnvironment('ENTITLEMENT_PUBLIC_KEY');
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  AccountService({http.Client? client, String? apiUrl, String? verificationKey})
    : _client = client ?? http.Client(),
      _baseUrl = apiUrl ?? baseUrl,
      _publicKey = verificationKey ?? publicKey;
  final http.Client _client;
  final String _baseUrl, _publicKey;
  int _generation = 0;
  String? accountId, email, _token;
  Entitlement? entitlement;
  DateTime? _highWater;
  Timer? _timer;
  bool get configured => _baseUrl.isNotEmpty && _publicKey.isNotEmpty;
  bool get signedIn => accountId != null;
  bool get canEdit {
    final now = DateTime.now().toUtc();
    return signedIn &&
        entitlement?.canEditAt(now) == true &&
        (_highWater == null ||
            !now.isBefore(_highWater!.subtract(const Duration(minutes: 5))));
  }

  Future<void> init() async {
    final saved = await _secure.read(key: 'casecraft_session');
    if (saved != null) {
      try {
        final data = jsonDecode(saved) as Map<String, dynamic>;
        accountId = data['id'] as String;
        email = data['email'] as String;
        _token = data['token'] as String;
        final clock = await _secure.read(key: 'casecraft_clock_$accountId');
        _highWater = DateTime.tryParse(clock ?? '');
        final cached = await _secure.read(
          key: 'casecraft_entitlement_$accountId',
        );
        if (cached != null && configured) {
          entitlement = await Entitlement.verify(
            jsonDecode(cached) as Map<String, dynamic>,
            publicKey: _publicKey,
            accountId: accountId!,
          );
        }
      } catch (_) {
        accountId = null;
        email = null;
        _token = null;
        entitlement = null;
      }
    }
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_tick());
    });
  }

  Future<void> _tick() async {
    try {
      await _recordClock();
      notifyListeners();
    } catch (_) {
      entitlement = null;
      notifyListeners();
    }
  }

  Future<void> _recordClock() async {
    if (accountId == null) return;
    final now = DateTime.now().toUtc();
    if (_highWater == null || now.isAfter(_highWater!)) {
      _highWater = now;
      await _secure.write(
        key: 'casecraft_clock_$accountId',
        value: now.toIso8601String(),
      );
    }
  }

  Future<void> authorizeEdit() async {
    if (!canEdit) {
      throw const ServiceError(
        'Subscription inactive. Viewing and backup remain available. Open Account & subscription to renew or refresh.',
      );
    }
    await _recordClock();
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, [
    Map<String, String>? body,
  ]) async {
    if (!configured) {
      throw const ServiceError(
        'Service setup pending. API address and subscription verification key must be configured.',
      );
    }
    final requestGeneration = _generation;
    final requestAccount = accountId;
    final uri = Uri.parse('$_baseUrl/api/v1$path');
    if (uri.scheme != 'https' &&
        !(kDebugMode &&
            uri.scheme == 'http' &&
            const bool.fromEnvironment('ALLOW_LOCAL_HTTP'))) {
      throw const ServiceError('A secure HTTPS service address is required.');
    }
    try {
      final headers = {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };
      final response =
          await (method == 'GET'
                  ? _client.get(uri, headers: headers)
                  : _client.post(
                      uri,
                      headers: headers,
                      body: jsonEncode(body ?? {}),
                    ))
              .timeout(const Duration(seconds: 25));
      if (response.bodyBytes.length > 1024 * 1024) {
        throw const ServiceError('Invalid service response.');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode >= 400) {
        if (response.statusCode == 401 &&
            signedIn &&
            requestGeneration == _generation &&
            requestAccount == accountId) {
          entitlement = null;
          await _secure.delete(key: 'casecraft_entitlement_$requestAccount');
          notifyListeners();
        }
        throw ServiceError(
          data['error'] is String ? data['error'] as String : 'Request failed.',
        );
      }
      return data;
    } on ServiceError {
      rethrow;
    } on TimeoutException {
      throw const ServiceError(
        'Service timed out. Your phone records are unchanged.',
      );
    } on SocketException {
      throw const ServiceError(
        'Cannot connect. Check your connection. Existing records remain on this phone.',
      );
    } catch (_) {
      throw const ServiceError('Service unavailable. Try again later.');
    }
  }

  Future<void> login(String address, String password) async {
    final startedAt = _generation;
    final result = await request('POST', '/auth/login', {
      'email': address.trim(),
      'password': password,
    });
    final user = result['user'] as Map<String, dynamic>;
    final id = user['id'] as String;
    final verified = await Entitlement.verify(
      result['entitlement'] as Map<String, dynamic>,
      publicKey: _publicKey,
      accountId: id,
    );
    if (startedAt != _generation) {
      throw const ServiceError('Sign-in changed. Please retry.');
    }
    _generation++;
    await _secure.write(
      key: 'casecraft_session',
      value: jsonEncode({
        'id': id,
        'email': user['email'],
        'token': result['token'],
      }),
    );
    accountId = id;
    email = user['email'] as String;
    _token = result['token'] as String;
    entitlement = verified;
    _highWater = DateTime.tryParse(
      await _secure.read(key: 'casecraft_clock_$id') ?? '',
    );
    await _cache(
      result['entitlement'] as Map<String, dynamic>,
      generation: _generation,
      id: id,
    );
    notifyListeners();
  }

  Future<void> _cache(
    Map<String, dynamic> envelope, {
    required int generation,
    required String id,
  }) async {
    if (generation != _generation || accountId != id) return;
    final verified = await Entitlement.verify(
      envelope,
      publicKey: _publicKey,
      accountId: id,
    );
    if (generation != _generation || accountId != id) return;
    await _secure.write(
      key: 'casecraft_entitlement_$accountId',
      value: jsonEncode(envelope),
    );
    if (generation != _generation || accountId != id) return;
    final now = DateTime.now().toUtc();
    if (now.difference(verified.issuedAt).abs() > const Duration(minutes: 5)) {
      entitlement = null;
      notifyListeners();
      throw const ServiceError(
        'Correct your phone date and time, then refresh the subscription.',
      );
    }
    // Only a fresh, verified online response may repair a previously incorrect clock.
    await _secure.write(
      key: 'casecraft_clock_$id',
      value: now.toIso8601String(),
    );
    if (generation != _generation || accountId != id) return;
    _highWater = now;
    entitlement = verified;
    await _recordClock();
    notifyListeners();
  }

  Future<void> refresh() async {
    final generation = _generation, id = accountId;
    if (id == null) return;
    final envelope = await request('GET', '/entitlement');
    await _cache(envelope, generation: generation, id: id);
  }

  Future<void> verifyPurchase({
    required String provider,
    required String token,
    required String product,
  }) async {
    final generation = _generation, id = accountId;
    if (id == null) {
      throw const ServiceError('Sign in before restoring a purchase.');
    }
    final envelope = await request('POST', '/purchases/verify', {
      'provider': provider,
      'purchase_token': token,
      'product_id': product,
    });
    await _cache(envelope, generation: generation, id: id);
  }

  Future<void> logout() async {
    final generation = _generation;
    // Online revocation must succeed before switching accounts.
    try {
      await request('POST', '/auth/logout');
    } on ServiceError catch (error) {
      if (!error.message.contains('Sign in required')) rethrow;
    }
    if (generation == _generation) await _clearSession();
  }

  Future<void> _clearSession() async {
    _generation++;
    await _secure.delete(key: 'casecraft_session');
    accountId = null;
    email = null;
    _token = null;
    entitlement = null;
    _highWater = null;
    notifyListeners();
  }

  Future<void> deleteAccount(String password) async {
    await request('POST', '/account/delete', {'password': password});
    await _clearSession();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _client.close();
    super.dispose();
  }
}
