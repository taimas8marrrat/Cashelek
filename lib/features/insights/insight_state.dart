import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/settings/settings_controller.dart';
import '../../data/db/app_database.dart';
import '../../data/outlook.dart';
import '../../data/planning_service.dart';
import '../../data/providers.dart';
import '../../data/queries.dart';
import '../../data/transfer_people.dart';

/// Small answers of the user that the conclusion depends on.
@immutable
class InsightAnswers {
  const InsightAnswers({
    this.incomeDate,
    this.incomeDateSetAt,
    this.notPayments = const {},
    this.answeredIdeas = const {},
    this.lastIdeaAt,
  });

  final DateTime? incomeDate;
  final DateTime? incomeDateSetAt;

  /// "deadlineId:transactionId".
  final Set<String> notPayments;
  final Set<String> answeredIdeas;
  final DateTime? lastIdeaAt;
}

class InsightAnswersController extends Notifier<InsightAnswers> {
  static const _income = 'insights.incomeDate';
  static const _incomeSetAt = 'insights.incomeDateSetAt';
  static const _notPayments = 'insights.notPayments';
  static const _ideas = 'insights.answeredIdeas';
  static const _lastIdea = 'insights.lastIdeaAt';
  static const _all = [_income, _incomeSetAt, _notPayments, _ideas, _lastIdea];

  @override
  InsightAnswers build() {
    final prefs = ref.read(sharedPreferencesProvider);
    DateTime? date(String key) => DateTime.tryParse(prefs.getString(key) ?? '');
    return InsightAnswers(
      incomeDate: date(_income),
      incomeDateSetAt: date(_incomeSetAt),
      notPayments: {...?prefs.getStringList(_notPayments)},
      answeredIdeas: {...?prefs.getStringList(_ideas)},
      lastIdeaAt: date(_lastIdea),
    );
  }

  Future<void> setIncomeDate(DateTime? date) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (date == null) {
      await prefs.remove(_income);
      await prefs.remove(_incomeSetAt);
    } else {
      await prefs.setString(_income, date.toIso8601String());
      await prefs.setString(_incomeSetAt, DateTime.now().toIso8601String());
    }
    ref.invalidateSelf();
  }

  Future<void> notPayment(int deadlineId, int transactionId) async {
    await ref
        .read(sharedPreferencesProvider)
        .setStringList(_notPayments, [...state.notPayments, '$deadlineId:$transactionId']);
    ref.invalidateSelf();
  }

  Future<void> answerIdea(String key) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setStringList(_ideas, [...state.answeredIdeas, key]);
    await prefs.setString(_lastIdea, DateTime.now().toIso8601String());
    ref.invalidateSelf();
  }

  /// The data they belong to is gone or replaced: ids mean other rows now.
  Future<void> clear() async {
    final prefs = ref.read(sharedPreferencesProvider);
    for (final key in _all) {
      await prefs.remove(key);
    }
    ref.invalidateSelf();
  }
}

final insightAnswersProvider =
    NotifierProvider<InsightAnswersController, InsightAnswers>(InsightAnswersController.new);

final transferPeopleServiceProvider = Provider<TransferPeopleService>(
  (ref) => TransferPeopleService(ref.watch(appDatabaseProvider)),
);

class Insights {
  const Insights({required this.outlook, this.question, this.idea});

  final Outlook outlook;

  /// The person to ask about, with the transfers of the last 90 days.
  final PersonTransfers? question;
  final Idea? idea;
}

final insightsProvider = FutureProvider<Insights>((ref) async {
  ref.watch(revisionProvider);
  final answers = ref.watch(insightAnswersProvider);
  final db = ref.watch(appDatabaseProvider);
  final now = DateTime.now();
  final transactions =
      await (db.select(db.transactions)..where((t) => t.deletedAt.isNull())).get();
  final accounts = await db.select(db.accounts).get();
  final goals = await db.select(db.goals).get();
  final converter = await ref.watch(planningServiceProvider).converter();
  final people = await TransferPeople.load(db);
  final outlook = computeOutlook(
    now: now,
    accounts: accounts,
    transactions: transactions,
    deadlines: await db.select(db.deadlines).get(),
    goals: goals,
    goalEntries: await db.select(db.goalEntries).get(),
    converter: converter,
    people: people,
    incomeDate: answers.incomeDate,
    incomeDateSetAt: answers.incomeDateSetAt,
    notPayments: answers.notPayments,
  );
  final own = {
    for (final a in accounts)
      if (a.ownerKind == OwnerKind.mine) a.id: a.currency,
  };
  final since = DateTime(now.year, now.month, now.day - 90);
  final last90 = people.stats(
    transactions.where((t) =>
        own.containsKey(t.accountId) &&
        !t.occurredAt.isBefore(since) &&
        !t.occurredAt.isAfter(now)),
    (t) => (
      minor: converter.toBase(t.amountMinor, own[t.accountId]!),
      currency: own[t.accountId]!,
    ),
  );
  // Not more than one new idea a week.
  final last = answers.lastIdeaAt;
  final rest = last != null && now.difference(last) < const Duration(days: 7);
  return Insights(
    outlook: outlook,
    question: people.question(last90, now),
    idea: rest
        ? null
        : pickIdea(
            now: now,
            outlook: outlook,
            transactions: transactions,
            accounts: accounts,
            categories: (await db.select(db.categories).get())
                .where((c) => c.deletedAt == null)
                .toList(),
            goals: goals,
            converter: converter,
            people: people,
            answered: answers.answeredIdeas,
          ),
  );
});

/// Transfers to people in one month, from the user's own accounts.
final transferStatsProvider =
    FutureProvider.autoDispose.family<({TransferStats stats, TransferPeople people}), DateTime>(
        (ref, month) async {
  ref.watch(revisionProvider);
  final db = ref.watch(appDatabaseProvider);
  final converter = await ref.watch(planningServiceProvider).converter();
  final people = await TransferPeople.load(db);
  final own = {
    for (final a in await db.select(db.accounts).get())
      if (a.ownerKind == OwnerKind.mine) a.id: a.currency,
  };
  final rows = await ref.watch(ledgerServiceProvider).listTransactions(
        from: DateTime(month.year, month.month),
        to: DateTime(month.year, month.month + 1),
      );
  return (
    people: people,
    stats: people.stats(
      rows.where((t) => own.containsKey(t.accountId)),
      (t) => (
        minor: converter.toBase(t.amountMinor, own[t.accountId] ?? baseCurrency),
        currency: own[t.accountId] ?? baseCurrency,
      ),
    ),
  );
});
