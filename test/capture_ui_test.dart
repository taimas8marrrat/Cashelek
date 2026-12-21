import 'dart:io';

import 'package:cashelek/app.dart';
import 'package:cashelek/core/settings/settings_controller.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/providers.dart';
import 'package:cashelek/data/queries.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('cashelek/capture');

/// Stands in for the Android side.
class _Phone {
  bool access = false;
  final queue = <Map<String, Object>>[];
  Map<Object?, Object?>? config;
  int toReview = -1;

  void install(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'access': access, 'notifications': true};
        case 'read':
          return [...queue];
        case 'remove':
          queue.removeWhere((q) => (call.arguments as List).contains(q['id']));
        case 'configure':
          config = call.arguments as Map<Object?, Object?>;
        case 'setToReview':
          toReview = call.arguments as int;
      }
      return null;
    });
  }
}

void main() {
  for (final language in ['ru', 'kk']) {
    testWidgets('turn on, receive a payment, choose a category ($language)', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final phone = _Phone()..install(tester);
      SharedPreferences.setMockInitialValues({'language': language});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWith((ref) {
            final db = AppDatabase(NativeDatabase.memory());
            ref.onDispose(db.close);
            return db;
          }),
        ],
        child: const CashelekApp(),
      ));
      await tester.pumpAndSettle();
      final container =
          ProviderScope.containerOf(tester.element(find.byType(NavigationBar)));
      final ledger = container.read(ledgerServiceProvider);
      final account = await ledger.createAccount(name: 'Kaspi Gold', bankKey: 'kaspi');
      container.read(revisionProvider.notifier).state++;
      await tester.pumpAndSettle();

      await tester.tap(find.text(language == 'ru' ? 'Ещё' : 'Тағы'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.bolt_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      final bank = (phone.config!['banks']! as List).single as Map;
      expect(bank['package'], 'kz.kaspi.mobile');
      expect((phone.config!['reminder']! as Map)['minutes'], 21 * 60);
      await tester.drag(find.byType(ListView).last, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      phone.queue.add({
        'id': 1,
        'package': 'kz.kaspi.mobile',
        'title': 'Покупка: 5 640 ₸',
        'text': 'Национальный Центр Тестирования\nДоступно: 637,50 ₸',
        'postedAt': DateTime.now().add(const Duration(seconds: 1)).millisecondsSinceEpoch,
      });
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
      expect(phone.queue, isEmpty);
      expect((await ledger.accountBalance(account)).minor, -564000);
      expect(phone.toReview, 1);

      await tester.tap(find.byType(NavigationDestination).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.fact_check_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Национальный Центр'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ChoiceChip).first);
      await tester.pumpAndSettle();
      expect((await ledger.listTransactions()).single.categoryId, isNotNull);
      expect(phone.toReview, 0);
      expect(find.byIcon(Icons.undo), findsOneWidget);
    });
  }

  test('a database of the previous version gets the new table', () async {
    final dir = Directory.systemTemp.createTempSync();
    final file = File('${dir.path}/db.sqlite');
    var db = AppDatabase(NativeDatabase(file));
    final id = await LedgerService(db).createAccount(name: 'Kaspi');
    await db.customStatement('DROP TABLE captured_notifications');
    await db.customStatement('PRAGMA user_version = 4');
    await db.close();

    db = AppDatabase(NativeDatabase(file));
    expect(await db.select(db.capturedNotifications).get(), isEmpty);
    expect((await LedgerService(db).listAccounts()).single.id, id);
    await db.close();
    dir.deleteSync(recursive: true);
  });
}
