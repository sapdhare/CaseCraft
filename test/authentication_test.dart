import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';
import 'package:casecraft/screens/lock_gate.dart';

class UnsupportedDevice extends LocalAuthPlatform {
  @override
  Future<bool> isDeviceSupported() async => false;
}

void main() {
  test('unsupported device authentication never grants access', () async {
    final original = LocalAuthPlatform.instance;
    LocalAuthPlatform.instance = UnsupportedDevice();
    addTearDown(() => LocalAuthPlatform.instance = original);
    expect(await confirmIdentity('Show private client password'), isFalse);
    expect(await deviceCanLock(), isFalse);
  });
}
