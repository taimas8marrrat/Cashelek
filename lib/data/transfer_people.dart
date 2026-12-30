import 'package:drift/drift.dart';

import '../core/money/money.dart';
import 'audit.dart';
import 'db/app_database.dart';

final _name = RegExp(
  r'^((?:[A-ZА-ЯЁӘҒҚҢӨҰҮІҺ][A-Za-zА-Яа-яЁёӘәҒғҚқҢңӨөҰұҮүІіҺһ]+(?:-[A-Za-zА-Яа-яЁёӘәҒғҚқҢңӨөҰұҮүІіҺһ]+)?)'
  r'(?: [A-ZА-ЯЁӘҒҚҢӨҰҮІҺ][A-Za-zА-Яа-яЁёӘәҒғҚқҢңӨөҰұҮүІіҺһ]+(?:-[A-Za-zА-Яа-яЁёӘәҒғҚқҢңӨөҰұҮүІіҺһ]+)?){0,2}'
  r'(?: [A-ZА-ЯЁӘҒҚҢӨҰҮІҺ])?)(?=$|[\s.,])',
);

final _notPerson = RegExp(
  r'^(?:НА|СО?|ПО|ДЛЯ|ИЗ|ОТ|В)(?: |$)|KASPI|HALYK|FREEDOM|JUSAN|FORTE|BANK|БАНК|КАРТ|СЧ[ЕЁ]Т|ДЕПОЗИТ|ПЕРЕВОД|ПОПОЛНЕНИ|ОПЛАТА|ПОКУПКА|GOLD|DEPOSIT',
);

final _unnamed = RegExp(r'^\s*перевод (?:на другую карту|с карты на карту)', caseSensitive: false);

/// The name as the bank shows it ("Сауле Д."), or null when the text does
/// not start with a name.
String? personLabel(String note) {
  final text = note
      .replaceAll('ə', 'ә')
      .replaceAll('Ə', 'Ә')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final label = _name.firstMatch(text)?.group(1);
  if (label == null || _notPerson.hasMatch(label.toUpperCase())) {
    return null;
  }
  // The dot of a shortened surname belongs to the name.
  final end = label.length;
  final isShort = RegExp(r' [^ ]$').hasMatch(label);
  return isShort && end < text.length && text[end] == '.' ? '$label.' : label;
}

/// The same for all spellings of one name. "Иван П." and "Иван Иванович П."
/// stay two people: only the user could tell.
String? personKey(String note) => personLabel(note)
    ?.toUpperCase()
    .replaceAll('Ё', 'Е')
    .replaceAll('.', '');

class PersonTransfers {
  PersonTransfers(this.key, this.label);

  final String key;
  final String label;
  final operations = <TransactionRow>[];
  int totalMinor = 0;
  int get count => operations.length;
}

class TransferStats {
  const TransferStats({
    required this.count,
    required this.totalMinor,
    required this.people,
    required this.unknownCount,
    required this.unknownMinor,
    required this.lentMinor,
    required this.missingRates,
  });

  final int count;
  final int totalMinor;

  /// Largest sum first.
  final List<PersonTransfers> people;

  /// The bank did not say who got the money.
  final int unknownCount;
  final int unknownMinor;
  final int lentMinor;
  final Set<String> missingRates;

  /// Who gets money most often, if anyone gets it more than once.
  PersonTransfers? get mostFrequent {
    PersonTransfers? best;
    for (final p in people) {
      if (p.count > 1 && (best == null || p.count > best.count)) {
        best = p;
      }
    }
    return best;
  }
}

/// Knows which operations are transfers to and from people and what the user
/// has said about them.
class TransferPeople {
  const TransferPeople({this.outCategory, this.inCategory, this.answers = const {}});

  final int? outCategory;
  final int? inCategory;

  /// By [personKey].
  final Map<String, CounterpartyRow> answers;

  static Future<TransferPeople> load(AppDatabase db) async {
    final categories = {
      for (final c in await (db.select(db.categories)
            ..where((c) => c.nameKey.isIn(const ['transfersToPeople', 'incomeFromPeople'])))
          .get())
        c.nameKey!: c.id,
    };
    return TransferPeople(
      outCategory: categories['transfersToPeople'],
      inCategory: categories['incomeFromPeople'],
      answers: {for (final c in await db.select(db.counterparties).get()) c.matchKey: c},
    );
  }

  /// Money that went to a person, or "to a card" without a name.
  bool isOutgoing(TransactionRow t) =>
      t.type == TxType.expense &&
      !t.isAdjustment &&
      t.deletedAt == null &&
      ((t.categoryId != null && t.categoryId == outCategory) ||
          (t.categoryId == null && _unnamed.hasMatch(t.note)));

  TransferMeaning? meaningOf(TransactionRow t) {
    if (t.meaning != null) {
      return t.meaning;
    }
    final between = t.categoryId != null &&
        ((t.type == TxType.expense && t.categoryId == outCategory) ||
            (t.type == TxType.income && t.categoryId == inCategory));
    return between && answers.isNotEmpty ? answers[personKey(t.note)]?.meaning : null;
  }

  /// The user's own money that only changed its place.
  bool isOwn(TransactionRow t) => meaningOf(t) == TransferMeaning.own;

  /// [value] turns an operation into the base currency; null: no rate.
  TransferStats stats(
    Iterable<TransactionRow> transactions,
    ({int? minor, String currency}) Function(TransactionRow t) value,
  ) {
    final people = <String, PersonTransfers>{};
    final missing = <String>{};
    var count = 0, total = 0, unknown = 0, unknownSum = 0, lent = 0;
    for (final t in transactions) {
      if (!isOutgoing(t)) {
        continue;
      }
      final v = value(t);
      final minor = v.minor;
      if (minor == null) {
        missing.add(v.currency);
        continue;
      }
      final own = isOwn(t);
      if (!own) {
        count++;
        total += minor;
      }
      if (t.meaning == TransferMeaning.lent) {
        lent += minor;
      }
      final key = personKey(t.note);
      if (key != null) {
        (people[key] ??= PersonTransfers(key, personLabel(t.note)!))
          ..operations.add(t)
          ..totalMinor += minor;
      } else if (!own) {
        unknown++;
        unknownSum += minor;
      }
    }
    return TransferStats(
      count: count,
      totalMinor: total,
      people: people.values.toList()..sort((a, b) => b.totalMinor.compareTo(a.totalMinor)),
      unknownCount: unknown,
      unknownMinor: unknownSum,
      lentMinor: lent,
      missingRates: missing,
    );
  }

  /// The person whose transfers are worth one question: at least three on
  /// different days in 90 days, or one that is three times the usual size.
  PersonTransfers? question(TransferStats last90Days, DateTime now) {
    // One question a week at most.
    if (answers.values.any((a) => now.difference(a.askedAt) < const Duration(days: 7))) {
      return null;
    }
    final sizes = [
      for (final p in last90Days.people)
        for (final t in p.operations) t.amountMinor,
    ]..sort();
    final median = sizes.isEmpty ? 0 : sizes[sizes.length ~/ 2];
    for (final p in last90Days.people) {
      if (answers.containsKey(p.key) || p.operations.any((t) => t.meaning != null)) {
        continue;
      }
      final days = {
        for (final t in p.operations)
          DateTime(t.occurredAt.year, t.occurredAt.month, t.occurredAt.day),
      };
      final large = sizes.length >= 8 && p.operations.any((t) => t.amountMinor >= median * 3);
      if (days.length >= 3 || large) {
        return p;
      }
    }
    return null;
  }
}

/// Saves what the user says about transfers to a person.
class TransferPeopleService {
  TransferPeopleService(this._db, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;

  /// [meaning] null: "do not ask". A loan is written on [operations] only,
  /// so that a later gift to the same person is not called a loan.
  Future<void> answer(
    String key,
    TransferMeaning? meaning,
    List<TransactionRow> operations,
  ) {
    final lent = meaning == TransferMeaning.lent;
    return _db.transaction(() async {
      final now = _now();
      final old = await (_db.select(_db.counterparties)..where((c) => c.matchKey.equals(key)))
          .getSingleOrNull();
      final habit = Value(lent ? null : meaning);
      final int id;
      if (old == null) {
        id = await _db.into(_db.counterparties).insert(CounterpartiesCompanion.insert(
              matchKey: key,
              meaning: habit,
              askedAt: now,
              createdAt: now,
            ));
      } else {
        id = old.id;
        // A changed answer is not a new question: askedAt stays.
        await (_db.update(_db.counterparties)..where((c) => c.id.equals(id)))
            .write(CounterpartiesCompanion(meaning: habit));
      }
      await (_db.update(_db.transactions)
            ..where((t) => t.id.isIn([for (final o in operations) o.id])))
          .write(TransactionsCompanion(
        meaning: Value(lent ? TransferMeaning.lent : null),
        updatedAt: Value(now),
      ));
      // The name does not go into the log.
      await writeAudit(_db, now, 'counterparty', '$id', old == null ? 'create' : 'update', {
        'meaning': meaning?.name,
        'operations': operations.length,
      });
    });
  }
}

/// Rounded for a sentence: exact kopecks only look like precision.
Money roundedDown(int minor) => Money(minor <= 0 ? 0 : minor ~/ 10000 * 10000);
Money roundedUp(int minor) => Money(minor <= 0 ? 0 : (minor + 9999) ~/ 10000 * 10000);
