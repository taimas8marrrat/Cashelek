import 'package:cashelek/data/currency.dart';
import 'package:cashelek/data/db/app_database.dart';
import 'package:cashelek/data/outlook.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

const k = 100000; // 1 000 tenge in minor units
final now = DateTime(2026, 12, 30, 15);
var _id = 0;

AccountRow acc(int id, int opening, {OwnerKind owner = OwnerKind.mine, String currency = 'KZT', bool? counted}) =>
    AccountRow(
      id: id, name: 'A$id', currency: currency, openingMinor: opening, ownerKind: owner,
      sortOrder: 0, isArchived: false, createdAt: now, forSpending: counted,
    );

TransactionRow tx(int amount, DateTime at,
        {TxType type = TxType.expense, int account = 1, int? category, String note = '',
        int? deadline, TransferMeaning? meaning, bool fix = false, int? batch, DateTime? created}) =>
    TransactionRow(
      id: ++_id, accountId: account, type: type, amountMinor: amount, occurredAt: at,
      categoryId: category, note: note, isAdjustment: fix, importBatchId: batch,
      createdAt: created ?? at, updatedAt: at, deadlineId: deadline, meaning: meaning,
    );

DeadlineRow bill(int? amount, DateTime due, {bool monthly = false, int? day, String currency = 'KZT'}) =>
    DeadlineRow(
      id: ++_id, title: 'Аренда', amountMinor: amount, currency: currency, dueDate: due,
      repeatMonthly: monthly, repeatDay: day ?? (monthly ? due.day : null), createdAt: DateTime(2026, 1),
    );

GoalRow goal(int target, {DateTime? due, bool? inside, String currency = 'KZT', DateTime? created}) => GoalRow(
      id: 1, name: 'Ноутбук', targetMinor: target, currency: currency, dueDate: due,
      createdAt: created ?? DateTime(2026, 1), inAccounts: inside,
    );

GoalEntryRow put(int amount, DateTime at) =>
    GoalEntryRow(id: ++_id, goalId: 1, amountMinor: amount, occurredAt: at, note: '', createdAt: at);

Outlook look({
  List<AccountRow>? accounts,
  List<TransactionRow> txs = const [],
  List<DeadlineRow> bills = const [],
  List<GoalRow> goals = const [],
  List<GoalEntryRow> entries = const [],
  DateTime? income,
  DateTime? at,
  Map<String, int> rates = const {},
  Set<String> notPayments = const {},
}) =>
    computeOutlook(
      now: at ?? now,
      accounts: accounts ?? [acc(1, 300 * k)],
      transactions: txs,
      deadlines: bills,
      goals: goals,
      goalEntries: entries,
      converter: CurrencyConverter('KZT', rates),
      incomeDate: income,
      notPayments: notPayments,
    );

void main() {
  final rent = bill(120 * k, DateTime(2027, 1, 3));
  final pay = DateTime(2027, 1, 19);
  // 60 000 saved by November, 120 000 left over six months: 20 000 a month.
  final laptop = goal(180 * k, due: DateTime(2027, 5, 31), inside: true);
  final saved = put(60 * k, DateTime(2026, 11, 10));

  test('the figures of the finance review', () {
    final o = look(bills: [rent], goals: [laptop], entries: [saved], income: pay);
    expect(o.days, 20);
    expect(o.billsMinor, 120 * k);
    expect(o.savedMinor, 60 * k);
    // 20 000 for the rest of December and 18 of 31 days of January.
    expect(o.contributionMinor, (20 * k + 20 * k * 18 / 31).ceil());
    expect(o.perDayMinor ~/ 100, 4419);
    expect(o.state, OutlookState.free);
  });

  test('putting money aside does not change what is free', () {
    final before = look(bills: [rent], goals: [laptop], entries: [saved], income: pay);
    final after = look(
        bills: [rent], goals: [laptop], entries: [saved, put(20 * k, now)], income: pay);
    expect(after.freeMinor, before.freeMinor);
  });

  test('a paid and linked bill does not make free money', () {
    final before = look(bills: [rent]);
    final done = rent.copyWith(doneAt: Value(now));
    final after = look(bills: [done], txs: [tx(120 * k, now, deadline: rent.id)]);
    expect(after.freeMinor, before.freeMinor);
  });

  test('no jump at the end of the month without an income date', () {
    final o = look(bills: [rent]);
    expect(o.lastDay, DateTime(2027, 1, 28));
    expect(o.days, 30);
    expect(o.billsMinor, 120 * k);
  });

  test('an income that came early puts the date aside', () {
    final o = look(
      accounts: [acc(1, 60 * k)],
      txs: [tx(500 * k, now, type: TxType.income)],
      bills: [bill(120 * k, DateTime(2027, 1, 5))],
      income: DateTime(2026, 12, 31),
    );
    expect(o.incomeDateKnown, isFalse);
    expect(o.askIncomeDate, isTrue);
    expect(o.perDayMinor ~/ 100, 14666);
  });

  test('an income typed in for tomorrow is not money yet', () {
    final o = look(txs: [tx(500 * k, DateTime(2026, 12, 31, 9), type: TxType.income)]);
    expect(o.balanceMinor, 300 * k);
  });

  test('monthly payments are counted by date; the 31st stays the 31st', () {
    final o = look(
      at: DateTime(2027, 1, 30, 12),
      accounts: [acc(1, 300 * k).copyWith(createdAt: DateTime(2027, 1, 29))],
      bills: [bill(10 * k, DateTime(2027, 1, 31), monthly: true)],
    );
    expect(o.billsMinor, 20 * k);
  });

  test('a goal due within the period needs all that is left', () {
    final o = look(
      goals: [goal(100 * k, due: DateTime(2027, 1, 10), created: DateTime(2026, 12, 20))],
      income: pay,
    );
    expect(o.contributionMinor, 100 * k);
  });

  test('a goal made at the end of a month does not ask for the whole month', () {
    final o = look(goals: [goal(120 * k, due: DateTime(2027, 11, 30), created: now)]);
    // 120 000 over eleven and a bit months, two days of December.
    expect(o.contributionMinor, lessThan(12 * k));
  });

  test('a goal kept in dollars elsewhere is converted and not subtracted', () {
    final o = look(
      goals: [goal(130000, due: DateTime(2027, 6, 30), currency: 'USD')],
      entries: [put(40000, DateTime(2026, 11, 1))],
      income: pay,
      rates: {'USD': 500000000},
    );
    expect(o.savedMinor, 0);
    // 900 dollars over seven months (December to June).
    expect(o.goalPerMonthMinor, (90000 / 7).ceil() * 500);
    expect(look(goals: [goal(130000, due: DateTime(2027, 6, 30), currency: 'USD')]).gap!.kind,
        GapKind.rate);
  });

  test('only own, counted tenge accounts are added up', () {
    final o = look(accounts: [
      acc(1, 100 * k),
      acc(2, 100 * k, owner: OwnerKind.person),
      acc(3, 100 * k, owner: OwnerKind.shared),
      acc(4, 100 * k, currency: 'USD'),
      acc(5, 100 * k, counted: false),
    ]);
    expect(o.balanceMinor, 100 * k);
    expect(o.notCounted, hasLength(4));
    expect(o.state, OutlookState.nothingPlanned);
    expect(look(accounts: [acc(5, k, counted: false)]).state, OutlookState.noAccounts);
  });

  group('asks before it concludes', () {
    test('about a payment without an amount, an old one and a probable payment', () {
      expect(look(bills: [bill(null, DateTime(2027, 1, 3))]).gap!.kind, GapKind.billAmount);
      expect(look(bills: [bill(40 * k, DateTime(2026, 11, 28), monthly: true)]).gap!.kind,
          GapKind.oldBill);
      final t = tx(120 * k, DateTime(2026, 12, 29));
      final o = look(bills: [rent], txs: [t]);
      expect(o.gap!.kind, GapKind.maybePaid);
      expect(look(bills: [rent], txs: [t], notPayments: {'${rent.id}:${t.id}'}).gap, isNull);
    });

    test('about old records, a missing amount far away does not matter', () {
      final old = DateTime(2026, 12, 20);
      final o = look(accounts: [acc(1, k).copyWith(createdAt: old)], bills: [rent]);
      expect(o.gap!.kind, GapKind.stale);
      expect(look(bills: [bill(null, DateTime(2027, 6))]).gap, isNull);
    });

    test('where goal money lies, only when the answer matters', () {
      final g = goal(180 * k, due: DateTime(2027, 5, 31));
      expect(look(goals: [g], entries: [saved]).gap, isNull);
      final o = look(accounts: [acc(1, 50 * k)], goals: [g], entries: [saved]);
      expect(o.gap!.kind, GapKind.goalPlace);
    });
  });

  test('states when money is short', () {
    expect(look(accounts: [acc(1, 100 * k)], bills: [rent]).state, OutlookState.billsShort);
    final savings =
        look(accounts: [acc(1, 150 * k)], bills: [rent], goals: [laptop], entries: [saved]);
    expect(savings.state, OutlookState.usesSavings);
    expect(savings.shortMinor, 30 * k);
    expect(
        look(accounts: [acc(1, 185 * k)], bills: [rent], goals: [laptop], entries: [saved]).state,
        OutlookState.goalShort);
  });

  group('usual pace', () {
    List<TransactionRow> month(int perDay) => [
          for (var i = 1; i <= 28; i++)
            tx(perDay, DateTime(2026, 12, 30 - i, 12)),
        ];

    test('leaves out planned payments, loans and own transfers', () {
      final o = look(bills: [rent], txs: [
        ...month(2 * k),
        tx(120 * k, DateTime(2026, 12, 4)),
        tx(50 * k, DateTime(2026, 12, 10), meaning: TransferMeaning.lent),
        tx(50 * k, DateTime(2026, 12, 11), meaning: TransferMeaning.own),
      ]);
      // The rent of 4 December is not within a week of 3 January.
      expect(o.paceMinor, 2 * k + 120 * k ~/ 28);
      final monthly = bill(120 * k, DateTime(2027, 1, 3), monthly: true);
      expect(
          look(bills: [monthly], txs: [...month(2 * k), tx(120 * k, DateTime(2026, 12, 4))])
              .paceMinor,
          2 * k);
    });

    test('fine, tight and short; no warning without an income date', () {
      Outlook at(int left, {DateTime? income}) => look(
            accounts: [acc(1, left + 56 * k)],
            txs: month(2 * k),
            bills: [bill(k, DateTime(2027, 3))],
            income: income,
          );
      expect(at(40 * k, income: pay).state, OutlookState.fine);
      expect(at(35 * k, income: pay).state, OutlookState.tight);
      final low = at(20 * k, income: pay);
      expect(low.state, OutlookState.paceShort);
      expect(low.shortMinor, 20 * k);
      expect(at(20 * k).state, OutlookState.free);
    });
  });

  test('a statement loaded after a correction raises a doubt', () {
    final fix = tx(k, DateTime(2026, 12, 20), fix: true);
    final late = tx(k, DateTime(2026, 12, 10), batch: 1, created: now);
    expect(look(txs: [fix, late]).balanceDoubt, hasLength(1));
    expect(look(txs: [fix]).balanceDoubt, isEmpty);
  });

  group('ideas', () {
    final cafe = CategoryRow(
        id: 7, nameKey: 'cafe', kind: CategoryKind.expense, iconKey: '', colorValue: 0,
        isArchived: false, createdAt: now);
    final health = cafe.copyWith(id: 8, nameKey: const Value('health'));
    final fees = cafe.copyWith(id: 9, nameKey: const Value('fees'));
    List<TransactionRow> history(int category, int lastMonth) => [
          for (var m = 9; m <= 11; m++)
            for (var d = 1; d <= 10; d++) tx(2 * k, DateTime(2026, m, d), category: category),
          for (var d = 1; d <= 10; d++) tx(lastMonth, DateTime(2026, 12, d), category: category),
        ];
    Idea? idea(List<TransactionRow> txs, {List<GoalRow>? goals, Set<String> answered = const {}}) {
      final g = goals ?? [laptop];
      return pickIdea(
        now: now,
        outlook: look(accounts: [acc(1, 900 * k)], txs: txs, goals: g),
        transactions: txs,
        accounts: [acc(1, 900 * k)],
        categories: [cafe, health, fees],
        goals: g,
        converter: const CurrencyConverter('KZT', {}),
        answered: answered,
      );
    }

    test('more than usual, with the price for the goal', () {
      // The last record is of 10 December: add one for today.
      final txs = [...history(7, 3 * k), tx(100, now, category: 7)];
      final i = idea(txs)!;
      expect(i.kind, IdeaKind.categoryAboveUsual);
      expect(i.amountMinor, 10 * k + 100);
      expect(i.goalDays, greaterThan(0));
      expect(idea(txs, answered: {i.key}), isNull);
    });

    test('silent about health, small changes and unsorted spending', () {
      expect(idea([...history(8, 5 * k), tx(100, now, category: 8)]), isNull);
      expect(idea([...history(7, 2 * k + 10000), tx(100, now, category: 7)]), isNull);
      expect(idea([...history(7, 3 * k), tx(20 * k, now)]), isNull);
    });

    test('fees, and a reserve when there is no goal', () {
      final txs = [...history(7, 2 * k), tx(60000, now, category: 9), tx(60000, now, category: 9)];
      expect(idea(txs)!.kind, IdeaKind.fees);
      final calm = [
        ...history(7, 2 * k),
        for (final d in [15, 16]) tx(100, DateTime(2026, 12, d), category: 7),
        tx(100, now, category: 7),
      ];
      expect(idea(calm), isNull);
      final reserve = idea(calm, goals: [])!;
      expect(reserve.kind, IdeaKind.cushion);
      expect(reserve.amountMinor % k, 0);
    });
  });
}
