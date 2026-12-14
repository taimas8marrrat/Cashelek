import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/data/currency.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/ledger_service.dart';
import 'package:cashelek/data/recap.dart';
import 'package:cashelek/features/recap/recap_card.dart';
import 'package:cashelek/l10n/gen/app_localizations.dart';

void main() {
  // The real font, so that the sizes in the test match the phone.
  setUpAll(() async {
    final loader = FontLoader('GolosText');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(File('assets/fonts/GolosText-$weight.ttf')
          .readAsBytes()
          .then((b) => ByteData.view(b.buffer)));
    }
    await loader.load();
  });

  test('totals leave out transfers and follow the chosen banks', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final ledger = LedgerService(db, clock: () => DateTime(2026, 12, 20));
    final kaspi = await ledger.createAccount(name: 'A', bankKey: 'kaspi');
    final halyk = await ledger.createAccount(name: 'B', bankKey: 'halyk');
    Future<void> add(int account, TxType type, int minor, DateTime at) => ledger.addTransaction(
          accountId: account,
          type: type,
          amount: Money(minor),
          occurredAt: at,
        );
    await add(kaspi, TxType.income, 100000, DateTime(2026, 12, 2));
    await add(kaspi, TxType.expense, 25000, DateTime(2026, 12, 3));
    await add(halyk, TxType.income, 100000, DateTime(2026, 12, 4));
    await add(kaspi, TxType.income, 50000, DateTime(2026, 11, 4));
    await add(kaspi, TxType.expense, 25000, DateTime(2026, 11, 5));
    await ledger.createTransfer(
      fromAccountId: kaspi,
      toAccountId: halyk,
      fromAmount: const Money(40000),
      occurredAt: DateTime(2026, 12, 5),
    );

    Future<Recap> recap(Set<String?>? banks) async => buildRecap(
          transactions: await db.select(db.transactions).get(),
          accounts: await db.select(db.accounts).get(),
          converter: const CurrencyConverter('KZT', {}),
          from: DateTime(2026, 12),
          to: DateTime(2027),
          previousFrom: DateTime(2026, 11),
          banks: banks,
        );

    final all = await recap(null);
    expect(all.incomeMinor, 200000);
    expect(all.expenseMinor, 25000);
    expect(all.savedPercent, 88);
    expect(all.previousSavedPercent, 50);
    expect(all.months.length, 6);
    final one = await recap({'kaspi'});
    expect(one.incomeMinor, 100000);
    expect(one.savedPercent, 75);
    expect(one.incomeByBank.single.bank, 'kaspi');
  });

  // The picture has a fixed size: long words and big sums must still fit.
  for (final locale in ['ru', 'kk', 'en']) {
    for (final format in RecapFormat.values) {
      testWidgets('card fits: $locale ${format.label}', (tester) async {
        tester.view.physicalSize = const Size(1080, 1920);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        final recap = Recap(
          incomeMinor: 999999999999,
          expenseMinor: 1999999999999,
          topExpenses: const [
            (categoryId: 1, totalMinor: 900000000000),
            (categoryId: 2, totalMinor: 600000000000),
            (categoryId: 3, totalMinor: 400000000000),
          ],
          otherExpensesMinor: 99999999999,
          incomeByBank: const [
            (bank: 'kaspi', totalMinor: 400000000000),
            (bank: 'halyk', totalMinor: 300000000000),
            (bank: 'freedom', totalMinor: 200000000000),
            (bank: 'Очень длинное название банка', totalMinor: 90000000000),
            (bank: null, totalMinor: 9999999999),
          ],
          months: [
            for (var m = 7; m <= 12; m++) (month: DateTime(2026, m), savedPercent: -100),
          ],
          previousSavedPercent: 100,
          missingRates: const {},
        );
        await tester.pumpWidget(MaterialApp(
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Align(
            alignment: Alignment.topLeft,
            child: RecapCard(
              format: format,
              data: RecapCardData(
                recap: recap,
                periodTitle: '01.01.26 – 31.12.26',
                categoryNames: const ['Очень длинная категория', 'Транспорт', 'Кафе'],
                showAmounts: true,
                goalsCount: 3,
                goalsPercent: 45,
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
