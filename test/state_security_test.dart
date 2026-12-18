import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:casecraft/models/case_model.dart';
import 'package:casecraft/models/schedule_model.dart';
import 'package:casecraft/services/storage_service.dart';
import 'package:casecraft/services/notification_service.dart';
import 'package:casecraft/state/app_state.dart';

class MemoryStorage implements StorageService {
  final Map<String, LegalCase> records = {};
  bool fail = false;
  Completer<void>? saveGate;
  final saveStarted = Completer<void>();
  Completer<void>? restoreGate;
  final restoreStarted = Completer<void>();
  @override
  Future<int> restoreFromJson(String path, {required String password}) async {
    restoreStarted.complete();
    await restoreGate?.future;
    records.clear();
    records['case-1'] = sample().copyWith(caseTitle: 'Restored');
    return 1;
  }

  @override
  Future<void> saveCase(LegalCase item) async {
    if (fail) throw StateError('disk full');
    if (saveGate != null) {
      if (!saveStarted.isCompleted) saveStarted.complete();
      await saveGate!.future;
    }
    await Future<void>.delayed(Duration.zero);
    records[item.id] = item;
  }

  @override
  Future<void> deleteCase(String id) async => records.remove(id);
  @override
  List<LegalCase> getCases() => records.values.toList();
  @override
  List<ScheduleItem> getSchedule() => [];
  @override
  String get practitionerName => 'Test';
  @override
  String get firmName => 'Test';
  @override
  bool get notificationsEnabled => false;
  @override
  bool get appLockEnabled => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

LegalCase sample() => LegalCase.fromMap({
  'id': 'case-1',
  'caseTitle': 'Test',
  'clientName': 'Client',
});

void main() {
  test(
    'finishing a pending write after workspace closes does not notify disposed UI',
    () async {
      final storage = MemoryStorage()..saveGate = Completer<void>();
      final state = AppState(storage, NotificationService.instance);
      await state.load();
      final save = state.upsertCase(sample());
      await storage.saveStarted.future;
      state.dispose();
      storage.saveGate!.complete();
      await save;
      expect(storage.records.length, 1);
    },
  );

  test(
    'restore serializes writes and invalidates queued pre-restore changes',
    () async {
      final storage = MemoryStorage()..restoreGate = Completer<void>();
      final state = AppState(storage, NotificationService.instance);
      await state.load();
      await state.upsertCase(sample());
      final restore = state.restoreBackup(
        'backup',
        password: 'backup password',
      );
      await storage.restoreStarted.future;
      var wrote = false;
      final write = state
          .upsertCase(state.cases.single.copyWith(caseTitle: 'Stale edit'))
          .then((_) {
            wrote = true;
          })
          .catchError((Object _) {});
      await Future<void>.delayed(Duration.zero);
      expect(
        wrote,
        isFalse,
        reason: 'A write must not pass an in-progress restore.',
      );
      storage.restoreGate!.complete();
      await restore;
      await write;
      expect(state.cases.single.caseTitle, 'Restored');
    },
  );

  test('read-only access blocks writes but leaves records readable', () async {
    final storage = MemoryStorage()..records['case-1'] = sample();
    final state = AppState(
      storage,
      NotificationService.instance,
      authorizeEdit: () async => throw StateError('expired'),
    );
    await state.load();
    await expectLater(state.deleteCase(state.cases.single), throwsStateError);
    await expectLater(state.upsertCase(sample()), throwsStateError);
    expect(state.cases.single.clientName, 'Client');
    expect(storage.records.length, 1);
  });
  test(
    'failed persistence never changes memory or reports a payment',
    () async {
      final storage = MemoryStorage();
      final state = AppState(storage, NotificationService.instance);
      await state.upsertCase(sample());
      storage.fail = true;
      await expectLater(
        state.addPayment(state.cases.single, amount: 799, date: DateTime.now()),
        throwsStateError,
      );
      expect(state.cases.single.payments, isEmpty);
      expect(storage.records.values.single.payments, isEmpty);
    },
  );
  test(
    'simultaneous stale payments cannot silently overwrite each other',
    () async {
      final state = AppState(MemoryStorage(), NotificationService.instance);
      await state.upsertCase(sample());
      final original = state.cases.single;
      final results = await Future.wait([
        state
            .addPayment(original, amount: 100, date: DateTime.now())
            .then((_) => true)
            .catchError((Object _) => false),
        state
            .addPayment(original, amount: 200, date: DateTime.now())
            .then((_) => true)
            .catchError((Object _) => false),
      ]);
      expect(results.where((e) => e).length, 1);
      expect(state.cases.single.payments.length, 1);
    },
  );
}
