import 'package:cashelek/app.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/core/settings/settings_controller.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/providers.dart';
import 'package:cashelek/data/queries.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _start(
  WidgetTester tester, {
  String language = 'ru',
  double textScale = 1,
  Size size = const Size(400, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
  return ProviderScope.containerOf(tester.element(find.byType(NavigationBar)));
}

DateTime _inDays(int days) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + days);
}

/// 300 000 on the card, rent of 120 000 in five days, a goal, and three
/// transfers to one person.
Future<int> _fill(WidgetTester tester, ProviderContainer container) async {
  final ledger = container.read(ledgerServiceProvider);
  final planning = container.read(planningServiceProvider);
  final card = await ledger.createAccount(name: 'Карта', opening: const Money(33000000));
  final people = (await ledger.listCategories())
      .firstWhere((c) => c.nameKey == 'transfersToPeople')
      .id;
  for (final days in [-1, -2, -3]) {
    await ledger.addTransaction(
      accountId: card,
      type: TxType.expense,
      amount: const Money(1000000),
      occurredAt: _inDays(days),
      categoryId: people,
      note: 'Айгерим К.',
    );
  }
  await planning.createDeadline(
      title: 'Аренда', dueDate: _inDays(5), amount: const Money(12000000));
  await planning.createGoal(
      name: 'Ноутбук', target: const Money(60000000), dueDate: _inDays(400));
  container.read(revisionProvider.notifier).state++;
  await tester.pumpAndSettle();
  return card;
}

void main() {
  testWidgets('the home screen says one conclusion and explains it on tap', (tester) async {
    await _fill(tester, await _start(tester));
    expect(find.textContaining('остаётся на еду, транспорт'), findsOneWidget);
    expect(find.textContaining('Платежи 120'), findsOneWidget);
    // The other figures are folded.
    expect(find.text('Всего на счетах'), findsNothing);
    await tester.tap(find.text('Счета и цифры месяца'));
    await tester.pumpAndSettle();
    expect(find.text('Всего на счетах'), findsOneWidget);

    await tester.tap(find.text('Почему так?'));
    await tester.pumpAndSettle();
    expect(find.text('Есть на счетах'), findsOneWidget);
    expect(find.text('Свободно'), findsOneWidget);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('Нет счёта в тенге'), findsOneWidget);
  });

  testWidgets('the question about a person hides the name until it is opened', (tester) async {
    await _fill(tester, await _start(tester));
    expect(find.textContaining('Айгерим'), findsNothing);
    await tester.tap(find.text('Отметить'));
    await tester.pumpAndSettle();
    expect(find.text('Айгерим К.'), findsOneWidget);
    await tester.tap(find.text('Помощь или подарок'));
    await tester.pumpAndSettle();
    expect(find.text('Отметить'), findsNothing);
  });

  testWidgets('paying a bill records the expense and can be undone', (tester) async {
    final container = await _start(tester);
    final card = await _fill(tester, container);
    final ledger = container.read(ledgerServiceProvider);
    await tester.tap(find.byTooltip('Оплачено'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Записать расход со счёта «Карта»'));
    await tester.pumpAndSettle();
    expect((await ledger.accountBalance(card)).minor, 18000000);
    expect((await ledger.listTransactions()).first.deadlineId, isNotNull);
    await tester.tap(find.text('Отменить'));
    await tester.pumpAndSettle();
    expect((await ledger.accountBalance(card)).minor, 30000000);
    expect(find.text('Аренда'), findsOneWidget);
  });

  testWidgets('a planned payment opens for editing', (tester) async {
    await _fill(tester, await _start(tester));
    await tester.tap(find.text('Аренда'));
    await tester.pumpAndSettle();
    expect(find.text('Изменить платёж'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Квартира');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Квартира'), findsOneWidget);
  });

  for (final language in ['kk', 'en', 'ru']) {
    testWidgets('fits a narrow phone with text twice as large: $language', (tester) async {
      await _fill(
        tester,
        await _start(tester, language: language, textScale: 2, size: const Size(360, 5000)),
      );
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send_outlined).last);
      await tester.pumpAndSettle();
      expect(find.text('Айгерим К.'), findsWidgets);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.receipt_long_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Айгерим К.'), findsWidgets);
      await tester.tap(find.byIcon(Icons.pie_chart_outline));
      await tester.pumpAndSettle();
      for (final tab in [1, 2]) {
        await tester.ensureVisible(find.byType(Tab).at(tab));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Tab).at(tab));
        await tester.pumpAndSettle();
      }
      expect(find.text('Аренда'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
