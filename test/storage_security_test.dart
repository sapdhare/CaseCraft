import 'package:casecraft/services/backup_codec.dart';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:casecraft/models/case_model.dart';
import 'package:casecraft/services/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'account stores remain isolated and invalid restore preserves records',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'casecraft-storage-test-',
      );
      FlutterSecureStorage.setMockInitialValues({});
      final first = StorageService();
      final second = StorageService();
      try {
        await first.init(accountId: 'first', directory: directory.path);
        await first.saveCase(
          LegalCase.fromMap({
            'id': 'a',
            'clientName': 'Private client',
            'caseTitle': 'Matter',
            'panPassword': 'private-password',
          }),
        );
        await second.init(accountId: 'second', directory: directory.path);
        expect(second.getCases(), isEmpty);
        final backup = File('${directory.path}/invalid.casecraft');
        await backup.writeAsString('{"cases":[]}');
        await expectLater(
          first.restoreFromJson(backup.path, password: 'test backup password'),
          throwsFormatException,
        );
        expect(first.getCases().single.panPassword, 'private-password');
        final restored = first.getCases().single.copyWith(
          caseTitle: 'Restored matter',
        );
        final payload = {
          'app': 'casecraft',
          'version': 3,
          'cases': [restored.toMap(includeSecrets: false)],
          'schedule': <dynamic>[],
          'profile': <String, dynamic>{},
        };
        await backup.writeAsString(
          await BackupCodec().encrypt(payload, 'test backup password'),
        );
        expect(
          await first.restoreFromJson(
            backup.path,
            password: 'test backup password',
          ),
          1,
        );
        expect(first.getCases().single.caseTitle, 'Restored matter');
        expect(first.getCases().single.panPassword, 'private-password');
        final previous = Hive.box('casecraft_v3_first').get('previous') as Map;
        expect((previous['cases'] as Map)['a']['caseTitle'], 'Matter');

        await first.close();
        await first.init(accountId: 'first', directory: directory.path);
        expect(first.getCases().single.clientName, 'Private client');
        expect(second.getCases(), isEmpty);
      } finally {
        await Hive.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
