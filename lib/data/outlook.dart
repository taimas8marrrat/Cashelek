import 'dart:math' as math;

import 'currency.dart';
import 'db/app_database.dart';
import 'planning_service.dart';
import 'transfer_people.dart';

/// What the main sentence of the home screen says.
enum OutlookState {
  /// No own tenge account is counted.
  noAccounts,

  /// A conclusion would be a guess: see [Outlook.gap].
  unknown,

  /// Nothing is planned yet, so nothing can be said beyond the balance.
  nothingPlanned,

  /// The accounts hold less than the planned payments.
  billsShort,

  /// Payments are covered only by taking money saved for a goal.
  usesSavings,

  /// Payments are covered, this period's part for the goal is not.
  goalShort,

  /// At the usual pace the money does not last.
  paceShort,

  /// A little less than usual is enough.
  tight,

  /// Enough at the usual pace.
  fine,

  /// Something is free, and it is too early to compare it with a habit.
  free,
}

enum GapKind { stale, billAmount, rate, oldBill, maybePaid, negativeBalance, goalPlace }

/// The one thing to clear up before a conclusion.
class OutlookGap {
  const OutlookGap(this.kind, {this.deadline, this.transaction, this.goal, this.account, this.currency, this.date});

  final GapKind kind;
  final DeadlineRow? deadline;
  final TransactionRow? transaction;
  final GoalRow? goal;
  final AccountRow? account;
  final String? currency;

  /// stale: the date of the last record.
  final DateTime? date;
}

/// All amounts are in the base currency, minor units.
class Outlook {
  const Outlook({
    required this.state,
    this.gap,
    this.balanceMinor = 0,
    this.billsMinor = 0,
    this.savedMinor = 0,
    this.contributionMinor = 0,
    this.shortMinor = 0,
    this.days = 30,
    this.paceMinor,
    required this.lastDay,
    required this.billsTo,
    this.incomeDateKnown = false,
    this.askIncomeDate = false,
    this.goal,
    this.goalsCount = 0,
    this.goalPerMonthMinor,
    this.pastGoals = const [],
    this.nextBill,
    this.notCounted = const [],
    this.balanceDoubt = const [],
  });

  final OutlookState state;
  final OutlookGap? gap;

  final int balanceMinor;
  final int billsMinor;

  /// Saved for goals and lying on the counted accounts.
  final int savedMinor;

  /// Still to be put aside until [lastDay] to keep the goals on time.
  final int contributionMinor;

  /// How much is missing in the "short" states.
  final int shortMinor;

  /// Days the free money has to last.
  final int days;

  /// Usual spending a day; null until there are 28 days of records.
  final int? paceMinor;
  final DateTime lastDay;
  final DateTime billsTo;
  final bool incomeDateKnown;

  /// An income has come already, so the saved date is out of date.
  final bool askIncomeDate;

  /// The goal the sentence names: the one with the nearest date.
  final GoalRow? goal;

  /// Goals with a date that take part in the calculation.
  final int goalsCount;

  /// What [goal] needs a month; the price of a purchase "in days of saving".
  final int? goalPerMonthMinor;
  final List<GoalRow> pastGoals;

  /// The first payment after [billsTo].
  final DeadlineRow? nextBill;
  final List<AccountRow> notCounted;

  /// A statement was loaded after the balance had been corrected: the same
  /// operations may be counted twice.
  final List<AccountRow> balanceDoubt;

  int get goalPartMinor => savedMinor + contributionMinor;
  int get freeMinor => balanceMinor - billsMinor - goalPartMinor;
  int get perDayMinor => freeMinor <= 0 ? 0 : freeMinor ~/ days;
  bool get isShort =>
      state == OutlookState.billsShort ||
      state == OutlookState.usesSavings ||
      state == OutlookState.goalShort ||
      state == OutlookState.paceShort;
}

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _plus(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// Whole days from [a] to [b]; not affected by a change of the clocks.
int daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day)
    .difference(DateTime.utc(a.year, a.month, a.day))
    .inDays;

bool _isIn(TransactionRow t) => t.type == TxType.income || t.type == TxType.transferIn;

/// Dates on which [d] has to be paid, up to [to]. A payment that was not
/// ticked stays on its date, and the monthly ones after it are due as well.
List<DateTime> _dates(DeadlineRow d, DateTime to) {
  final result = <DateTime>[];
  var date = _day(d.dueDate);
  final day = d.repeatDay ?? date.day;
  while (!date.isAfter(to)) {
    result.add(date);
    if (!d.repeatMonthly) {
      break;
    }
    final last = DateTime(date.year, date.month + 2, 0).day;
    date = DateTime(date.year, date.month + 1, math.min(day, last));
  }
  return result;
}

/// True when an expense of this size and date is probably the payment of
/// [d], this month's or an earlier one's.
bool _paysFor(TransactionRow t, DeadlineRow d) {
  if (t.amountMinor != d.amountMinor || d.currency != baseCurrency) {
    return false;
  }
  if (!d.repeatMonthly) {
    return daysBetween(t.occurredAt, d.dueDate).abs() <= 7;
  }
  final day = d.repeatDay ?? d.dueDate.day;
  return [-1, 0, 1].any((shift) {
    final last = DateTime(t.occurredAt.year, t.occurredAt.month + shift + 1, 0).day;
    final due = DateTime(t.occurredAt.year, t.occurredAt.month + shift, math.min(day, last));
    return daysBetween(t.occurredAt, due).abs() <= 7;
  });
}

/// Works out one conclusion from what is recorded. Income that has not come
/// yet is never counted. [transactions] and [deadlines] may hold deleted and
/// done rows; they are sorted out here.
Outlook computeOutlook({
  required DateTime now,
  required List<AccountRow> accounts,
  required List<TransactionRow> transactions,
  required List<DeadlineRow> deadlines,
  required List<GoalRow> goals,
  required List<GoalEntryRow> goalEntries,
  required CurrencyConverter converter,
  TransferPeople people = const TransferPeople(),
  DateTime? incomeDate,
  DateTime? incomeDateSetAt,

  /// "deadlineId:transactionId" pairs the user has said are not the same.
  Set<String> notPayments = const {},
}) {
  final today = _day(now);
  final tomorrow = _plus(today, 1);

  // ------------------------------------------------------------- accounts
  final active = accounts.where((a) => a.deletedAt == null && !a.isArchived);
  final counted = [
    for (final a in active)
      if (a.ownerKind == OwnerKind.mine &&
          a.currency == baseCurrency &&
          a.forSpending != false)
        a,
  ];
  final countedIds = {for (final a in counted) a.id};
  final notCounted = [for (final a in active) if (!countedIds.contains(a.id)) a];
  final alive = [for (final t in transactions) if (t.deletedAt == null) t];
  final mine = [
    for (final t in alive)
      if (countedIds.contains(t.accountId) && t.occurredAt.isBefore(tomorrow)) t,
  ];
  final balances = {for (final a in counted) a.id: a.openingMinor};
  for (final t in mine) {
    balances[t.accountId] =
        balances[t.accountId]! + (_isIn(t) ? t.amountMinor : -t.amountMinor);
  }
  final balance = balances.values.fold(0, (s, v) => s + v);

  // -------------------------------------------------------------- horizon
  final date = incomeDate == null ? null : _day(incomeDate);
  final dateAhead = date != null && date.isAfter(today) && daysBetween(today, date) <= 45;
  final arrived = dateAhead &&
      mine.any((t) =>
          t.type == TxType.income &&
          !t.isAdjustment &&
          !people.isOwn(t) &&
          !t.occurredAt.isBefore(_plus(date, -7)) &&
          (incomeDateSetAt == null || t.createdAt.isAfter(incomeDateSetAt)) &&
          t.amountMinor * 4 >= balance);
  final known = dateAhead && !arrived;
  final lastDay = known ? _plus(date, -1) : _plus(today, 29);
  // Pay may come a little late.
  final billsTo = known ? _plus(date, 2) : lastDay;
  final days = math.max(7, daysBetween(today, lastDay) + 1);

  // ---------------------------------------------------------------- bills
  final open = [
    for (final d in deadlines)
      if (d.deletedAt == null && d.doneAt == null) d,
  ]..sort((a, b) => a.dueDate.compareTo(b.dueDate));
  OutlookGap? gap;
  void need(OutlookGap g) => gap ??= g;

  final spending = [
    for (final t in mine)
      if (t.type == TxType.expense && !t.isAdjustment && !people.isOwn(t)) t,
  ];
  for (final a in counted) {
    if (balances[a.id]! < 0) {
      need(OutlookGap(GapKind.negativeBalance, account: a));
    }
  }
  var bills = 0;
  DeadlineRow? nextBill;
  for (final d in open) {
    final dates = _dates(d, billsTo);
    if (dates.isEmpty) {
      nextBill ??= d;
      continue;
    }
    if (daysBetween(dates.first, today) > 30) {
      need(OutlookGap(GapKind.oldBill, deadline: d));
      continue;
    }
    final amount = d.amountMinor;
    if (amount == null) {
      need(OutlookGap(GapKind.billAmount, deadline: d));
      continue;
    }
    final paid = spending
        .where((t) =>
            t.deadlineId == null &&
            t.amountMinor == amount &&
            d.currency == baseCurrency &&
            daysBetween(t.occurredAt, dates.first).abs() <= 7 &&
            !notPayments.contains('${d.id}:${t.id}'))
        .firstOrNull;
    if (paid != null) {
      need(OutlookGap(GapKind.maybePaid, deadline: d, transaction: paid));
    }
    final value = converter.toBase(amount, d.currency);
    if (value == null) {
      need(OutlookGap(GapKind.rate, currency: d.currency));
      continue;
    }
    bills += value * dates.length;
  }

  // ---------------------------------------------------------------- goals
  final monthStart = DateTime(today.year, today.month);
  var saved = 0;
  var contribution = 0;
  GoalRow? named;
  int? perMonth;
  var dated = 0;
  final past = <GoalRow>[];
  GoalRow? unplaced;
  final livingGoals = [for (final g in goals) if (g.deletedAt == null) g];
  for (final g in livingGoals) {
    final entries = goalEntries.where((e) => e.goalId == g.id);
    final has = entries.fold<int>(0, (s, e) => s + e.amountMinor);
    final inside = g.inAccounts ?? g.currency == baseCurrency;
    if (inside && has > 0) {
      final value = converter.toBase(has, g.currency);
      if (value == null) {
        need(OutlookGap(GapKind.rate, currency: g.currency));
      } else {
        saved += value;
        if (g.inAccounts == null) {
          unplaced ??= g;
        }
      }
    }
    final left = g.targetMinor - has;
    final due = g.dueDate == null ? null : _day(g.dueDate!);
    if (due == null || left <= 0) {
      continue;
    }
    if (due.isBefore(today)) {
      past.add(g);
      continue;
    }
    final since = _day(g.createdAt).isAfter(monthStart) ? _day(g.createdAt) : monthStart;
    final putThisMonth = entries
        .where((e) => !e.occurredAt.isBefore(monthStart))
        .fold<int>(0, (s, e) => s + e.amountMinor);
    // Counted from the start of the month, so that putting money aside does
    // not raise what is asked for in the same month.
    final months = math.max(1, GoalStatus.monthsUntil(due, since));
    final monthly = ((left + putThisMonth) / months).ceil();
    var part = 0.0;
    if (!due.isAfter(lastDay)) {
      part = left.toDouble();
    } else {
      final monthEnd = DateTime(today.year, today.month + 1, 0);
      final until = lastDay.isBefore(monthEnd) ? lastDay : monthEnd;
      // A goal made in the middle of a month needs only the rest of it.
      final quota = monthly * (daysBetween(since, monthEnd) + 1) / monthEnd.day;
      part = math.max(0.0, quota - putThisMonth) *
          (daysBetween(today, until) + 1) /
          (daysBetween(today, monthEnd) + 1);
      for (var m = DateTime(today.year, today.month + 1);
          !m.isAfter(lastDay);
          m = DateTime(m.year, m.month + 1)) {
        final end = DateTime(m.year, m.month + 1, 0);
        final to = lastDay.isBefore(end) ? lastDay : end;
        part += monthly * to.day / end.day;
      }
    }
    final value = converter.toBase(math.min(left, part.ceil()), g.currency);
    final month = converter.toBase(monthly, g.currency);
    if (value == null || month == null) {
      need(OutlookGap(GapKind.rate, currency: g.currency));
      continue;
    }
    contribution += value;
    dated++;
    if (named == null || due.isBefore(named.dueDate!)) {
      named = g;
      perMonth = month;
    }
  }

  // ----------------------------------------------------------------- pace
  final from = _plus(today, -28);
  final window = [
    for (final t in mine)
      if (!t.occurredAt.isBefore(from) && t.occurredAt.isBefore(today)) t,
  ];
  int? pace;
  if (mine.any((t) => t.occurredAt.isBefore(_plus(from, 1))) &&
      {for (final t in window) _day(t.occurredAt)}.length >= 10) {
    final planned = [for (final d in deadlines) if (d.deletedAt == null) d];
    final usual = spending.where((t) =>
        !t.occurredAt.isBefore(from) &&
        t.occurredAt.isBefore(today) &&
        t.deadlineId == null &&
        t.meaning != TransferMeaning.lent &&
        !planned.any((d) => _paysFor(t, d)));
    // Planned payments are already taken away; here they would count twice.
    pace = usual.fold<int>(0, (s, t) => s + t.amountMinor) ~/ 28;
  }

  // ---------------------------------------------------------------- state
  DateTime? newest;
  for (final t in mine) {
    for (final at in [t.occurredAt, t.createdAt]) {
      if (newest == null || at.isAfter(newest)) {
        newest = at;
      }
    }
  }
  for (final a in counted) {
    if (newest == null || a.createdAt.isAfter(newest)) {
      newest = a.createdAt;
    }
  }
  if (newest != null && daysBetween(newest, today) > 7) {
    need(OutlookGap(GapKind.stale, date: newest));
  }

  final free = balance - bills - saved - contribution;
  final OutlookState state;
  var short = 0;
  if (counted.isEmpty) {
    state = OutlookState.noAccounts;
  } else if (gap != null) {
    state = OutlookState.unknown;
  } else if (open.isEmpty && livingGoals.isEmpty) {
    state = OutlookState.nothingPlanned;
  } else if (balance < bills) {
    state = OutlookState.billsShort;
    short = bills - balance;
  } else if (free < 0 && unplaced != null) {
    // The answer decides whether anything is missing at all.
    state = OutlookState.unknown;
    gap = OutlookGap(GapKind.goalPlace, goal: unplaced);
  } else if (balance - bills < saved) {
    state = OutlookState.usesSavings;
    short = saved - (balance - bills);
  } else if (free < 0) {
    state = OutlookState.goalShort;
    short = -free;
  } else if (pace == null || pace == 0) {
    state = OutlookState.free;
  } else if (free >= pace * days) {
    state = OutlookState.fine;
  } else if (!known) {
    // Without a date of income a warning would be a false alarm for anyone
    // who lives from pay to pay.
    state = OutlookState.free;
  } else if (free * 10 >= pace * days * 8) {
    state = OutlookState.tight;
  } else {
    state = OutlookState.paceShort;
    short = pace * days - free;
  }

  return Outlook(
    state: state,
    gap: gap,
    balanceMinor: balance,
    billsMinor: bills,
    savedMinor: saved,
    contributionMinor: contribution,
    shortMinor: short,
    days: days,
    paceMinor: pace,
    lastDay: lastDay,
    billsTo: billsTo,
    incomeDateKnown: known,
    askIncomeDate: incomeDate != null && !known,
    goal: named,
    goalsCount: dated,
    goalPerMonthMinor: perMonth,
    pastGoals: past,
    nextBill: nextBill,
    notCounted: notCounted,
    balanceDoubt: [
      for (final a in counted)
        if (_doubtful([for (final t in mine) if (t.accountId == a.id) t])) a,
    ],
  );
}

bool _doubtful(List<TransactionRow> rows) {
  TransactionRow? fix;
  for (final t in rows) {
    if (t.isAdjustment && (fix == null || t.createdAt.isAfter(fix.createdAt))) {
      fix = t;
    }
  }
  final last = fix;
  return last != null &&
      rows.any((t) =>
          t.importBatchId != null &&
          t.createdAt.isAfter(last.createdAt) &&
          t.occurredAt.isBefore(last.occurredAt));
}

// -------------------------------------------------------------- suggestions

enum IdeaKind { categoryAboveUsual, fees, cushion }

/// One thing worth offering. The user decides whether it matters.
class Idea {
  const Idea(this.kind, this.key, {this.categoryId, this.amountMinor = 0, this.goalDays});

  final IdeaKind kind;

  /// Remembered when the user has answered.
  final String key;
  final int? categoryId;
  final int amountMinor;

  /// The amount as days of saving for the goal, when there is a dated one.
  final int? goalDays;
}

/// Spending that is nobody's business to call too much.
const _neverJudged = {
  'health',
  'groceries',
  'education',
  'transfersToPeople',
  'fees',
  'stateServices',
};

/// The first idea that has enough records behind it and was not answered.
/// Thresholds are starting values, to be tuned on real use.
Idea? pickIdea({
  required DateTime now,
  required Outlook outlook,
  required List<TransactionRow> transactions,
  required List<AccountRow> accounts,
  required List<CategoryRow> categories,
  required List<GoalRow> goals,
  required CurrencyConverter converter,
  TransferPeople people = const TransferPeople(),
  Set<String> answered = const {},
}) {
  if (outlook.state == OutlookState.noAccounts ||
      outlook.state == OutlookState.unknown ||
      outlook.state == OutlookState.billsShort) {
    return null;
  }
  final own = {
    for (final a in accounts)
      if (a.deletedAt == null && a.ownerKind == OwnerKind.mine) a.id: a.currency,
  };
  final month = DateTime(now.year, now.month);
  final tag = '${month.year}-${month.month}';
  final spent = <({DateTime month, int day, int? category, int value})>[];
  final activeDays = <DateTime, Set<int>>{};
  final skipped = <DateTime>{};
  DateTime? first;
  for (final t in transactions) {
    final currency = own[t.accountId];
    if (t.deletedAt != null || currency == null || t.occurredAt.isAfter(now)) {
      continue;
    }
    if (first == null || t.occurredAt.isBefore(first)) {
      first = t.occurredAt;
    }
    final m = DateTime(t.occurredAt.year, t.occurredAt.month);
    (activeDays[m] ??= {}).add(t.occurredAt.day);
    if (t.type != TxType.expense || t.isAdjustment || people.isOwn(t)) {
      continue;
    }
    final value = converter.toBase(t.amountMinor, currency);
    if (value == null) {
      skipped.add(m);
      continue;
    }
    spent.add((month: m, day: t.occurredAt.day, category: t.categoryId, value: value));
  }
  final keys = {for (final c in categories) c.id: c.nameKey};

  // More than usual: this month so far against three whole months.
  final before = [for (var i = 1; i <= 3; i++) DateTime(now.year, now.month - i)];
  bool reliable(DateTime m) {
    final rows = spent.where((s) => s.month == m);
    final all = rows.fold<int>(0, (s, r) => s + r.value);
    final none = rows.where((r) => r.category == null).fold<int>(0, (s, r) => s + r.value);
    return !skipped.contains(m) && none * 100 <= all * 15;
  }

  if (reliable(month) &&
      before.every((m) => reliable(m) && (activeDays[m]?.length ?? 0) >= 10)) {
    Idea? best;
    for (final c in categories) {
      final key = 'category:${c.id}:$tag';
      if (c.kind != CategoryKind.expense ||
          _neverJudged.contains(c.nameKey) ||
          answered.contains(key)) {
        continue;
      }
      final rows = spent.where((s) => s.category == c.id && s.month == month);
      final current = rows.fold<int>(0, (s, r) => s + r.value);
      final sums = [
        for (final m in before)
          spent
              .where((s) => s.category == c.id && s.month == m)
              .fold<int>(0, (s, r) => s + r.value),
      ]..sort();
      final extra = current - sums[1];
      if (sums[1] == 0 ||
          rows.length < 3 ||
          extra < 500000 ||
          extra * 5 < sums[1] ||
          extra <= (best?.amountMinor ?? 0)) {
        continue;
      }
      final monthly = outlook.goalPerMonthMinor;
      final goalDays = monthly == null || monthly == 0 ? null : (extra * 30 / monthly).round();
      best = Idea(
        IdeaKind.categoryAboveUsual,
        key,
        categoryId: c.id,
        amountMinor: extra,
        goalDays: goalDays == 0 ? null : goalDays,
      );
    }
    if (best != null) {
      return best;
    }
  }

  // Bank fees can often be avoided.
  final fees = spent.where((s) => s.month == month && keys[s.category] == 'fees');
  final feeSum = fees.fold<int>(0, (s, r) => s + r.value);
  if (fees.length >= 2 && feeSum >= 100000 && !answered.contains('fees:$tag')) {
    return Idea(IdeaKind.fees, 'fees:$tag', amountMinor: feeSum);
  }

  // No goal yet, and something is left: two weeks of usual spending.
  final pace = outlook.paceMinor;
  if (pace != null &&
      pace > 0 &&
      goals.every((g) => g.deletedAt != null) &&
      !outlook.isShort &&
      outlook.balanceMinor > outlook.billsMinor &&
      first != null &&
      daysBetween(first, now) >= 60 &&
      !answered.contains('cushion')) {
    return Idea(
      IdeaKind.cushion,
      'cushion',
      amountMinor: math.max(1, (pace * 14 / 100000).round()) * 100000,
    );
  }
  return null;
}
