import 'package:cashelek/core/security/app_lock.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/app.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/core/settings/settings_controller.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/providers.dart';
import 'package:cashelek/data/queries.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Widget> _buildApp(Map<String, Object> initial) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  return ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      appDatabaseProvider.overrideWith((ref) {
        final db = AppDatabase(NativeDatabase.memory());
        ref.onDispose(db.close);
        return db;
      }),
    ],
    child: const CashelekApp(),
  );
}

void main() {
  testWidgets('shows five navigation tabs in Russian', (tester) async {
    await tester.pumpWidget(await _buildApp({'language': 'ru'}));
    await tester.pumpAndSettle();

    for (final label in [
      'Главная',
      'Операции',
      'Счета',
      'Планы',
      'Ещё',
    ]) {
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('language switches to English from settings', (tester) async {
    await tester.pumpWidget(await _buildApp({'language': 'ru'}));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Ещё'),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Язык'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(find.text('Language'), findsOneWidget);
  });

  testWidgets('Kazakh locale is applied', (tester) async {
    await tester.pumpWidget(await _buildApp({'language': 'kk'}));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Басты бет'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('empty app invites to add an account', (tester) async {
    await tester.pumpWidget(await _buildApp({'language': 'ru'}));
    await tester.pumpAndSettle();
    expect(find.text('Начните со счёта'), findsOneWidget);

    await tester.tap(find.text('Добавить счёт'));
    await tester.pumpAndSettle();
    expect(find.text('Новый счёт'), findsOneWidget);
  });

  testWidgets('an account can be created and shows on the accounts tab',
      (tester) async {
    await tester.pumpWidget(await _buildApp({'language': 'ru'}));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Добавить счёт'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Kaspi Gold');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Счета'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kaspi Gold'), findsOneWidget);
  });

  testWidgets('operations list folds a transfer and the form saves an expense',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(await _buildApp({'language': 'ru'}));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(NavigationBar)),
    );
    final ledger = container.read(ledgerServiceProvider);
    final card = await ledger.createAccount(name: 'Карта', currency: 'KZT');
    final cash = await ledger.createAccount(name: 'Наличные', currency: 'KZT');
    await ledger.createTransfer(
      fromAccountId: card,
      toAccountId: cash,
      fromAmount: const Money(500000),
      occurredAt: DateTime.now(),
    );
    container.read(revisionProvider.notifier).state++;

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Операции'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Карта → Наличные'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Карта'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1250');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Продукты'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(find.text('Продукты'), findsOneWidget);
    expect((await ledger.accountBalance(card)).minor, -625000);
  });

  testWidgets('import screen shows its steps in the dark theme', (tester) async {
    await tester.pumpWidget(
      await _buildApp({'language': 'ru', 'theme_mode': 'dark'}),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(NavigationBar)),
    );
    await container.read(ledgerServiceProvider).createAccount(name: 'Карта');
    container.read(revisionProvider.notifier).state++;
    await tester.pumpAndSettle();

    await tester.tap(find.text('Импорт выписки'));
    await tester.pumpAndSettle();
    expect(find.text('1. Файл'), findsOneWidget);
    expect(find.text('2. Проверка'), findsOneWidget);
  });

  testWidgets('home, account and settings fit a narrow phone in Kazakh',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(await _buildApp({'language': 'kk'}));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(NavigationBar)),
    );
    final ledger = container.read(ledgerServiceProvider);
    final planning = container.read(planningServiceProvider);
    final card = await ledger.createAccount(
      name: 'Негізгі карта',
      opening: const Money(987654321000),
      bankKey: 'kaspi',
    );
    final category = (await ledger.listCategories())
        .firstWhere((c) => c.nameKey == 'subscriptions');
    await planning.setBudget(category.id, const Money(100000));
    await ledger.addTransaction(
      accountId: card,
      type: TxType.expense,
      amount: const Money(149000),
      occurredAt: DateTime.now(),
      categoryId: category.id,
    );
    await planning.createGoal(name: 'Резерв қоры', target: const Money(200000000));
    await planning.createDeadline(
      title: 'Сақтандыру',
      dueDate: DateTime.now().subtract(const Duration(days: 3)),
      amount: const Money(3800000),
    );
    container.read(revisionProvider.notifier).state++;
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Сақтандыру'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, 600));
    await tester.pumpAndSettle();

    // Accounts and figures are folded under the conclusion.
    final page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byType(ExpansionTile), 200, scrollable: page);
    await tester.drag(page, const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Негізгі карта'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Негізгі карта'));
    await tester.pumpAndSettle();
    final buttons = find.byType(OutlinedButton);
    expect(buttons, findsNWidgets(2));
    final gap = tester.getTopLeft(buttons.last).dy -
        tester.getBottomLeft(buttons.first).dy;
    expect(gap, greaterThanOrEqualTo(8));
  });

  testWidgets('a PIN locks the app until it is entered', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await AppLock(prefs).setPin('4071');
    final saved = {for (final k in prefs.getKeys()) k: prefs.get(k)!};

    await tester.pumpWidget(await _buildApp({...saved, 'language': 'ru'}));
    await tester.pumpAndSettle();
    expect(find.text('Введите PIN-код'), findsOneWidget);

    for (final d in ['4', '0', '7', '1']) {
      await tester.tap(find.byKey(ValueKey('pin$d')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Введите PIN-код'), findsNothing);
  });
}
