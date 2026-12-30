import 'description_normalizer.dart';
import 'import_service.dart' show maskPersonalData;
import 'statement_models.dart';

enum RowKind { expense, income, transferOut, transferIn }

/// What a transfer row probably is.
enum TransferHint { none, ownAccount, cash }

/// high: applied automatically. suggested: pre-selected, the user confirms.
/// none: the user has to choose.
enum Confidence { high, suggested, none }

class RuleInput {
  const RuleInput({
    required this.bank,
    required this.bankType,
    required this.amountMinor,
    required this.rawDescription,
    required this.key,
  });

  factory RuleInput.fromRow(StatementBank bank, ParsedRow row) => RuleInput(
        bank: bank,
        bankType: row.bankType,
        amountMinor: row.amountMinor,
        rawDescription: row.description,
        key: normalizeDescription(maskPersonalData(row.description)),
      );

  final StatementBank bank;
  final String bankType;
  final int amountMinor;
  final String rawDescription;

  /// Normalized description (see [normalizeDescription]).
  final String key;

  bool get isIncome => amountMinor > 0;
}

class RuleMatch {
  const RuleMatch({
    required this.ruleId,
    required this.kind,
    this.categoryKey,
    this.confidence = Confidence.none,
    this.hint = TransferHint.none,
  });

  final String ruleId;
  final RowKind kind;

  /// Key of a built-in category (see system_categories.dart).
  final String? categoryKey;
  final Confidence confidence;
  final TransferHint hint;
}

class SeedRule {
  const SeedRule(this.id, this.matches, this.result);

  final String id;
  final bool Function(RuleInput input) matches;
  final RuleMatch Function(RuleInput input) result;
}

/// Whether an operation may be the owner's own money changing its place:
/// cash or a move between cards. The bank name does not matter here.
TransferHint ownMoneyHint(String note, {required bool isIncome}) =>
    classifyWithSeedRules(RuleInput(
      bank: StatementBank.kaspi,
      bankType: '',
      amountMinor: isIncome ? 1 : -1,
      rawDescription: note,
      key: normalizeDescription(note),
    )).hint;

/// True when [key] holds the learned [ruleKey] as whole words. A rule for a
/// person ("АЛИ М") fits only this person, not "ВАЛИ М" or "ДИАС АЛИ М".
bool ruleFits(String ruleKey, String key) {
  if (key == ruleKey) {
    return true;
  }
  const letter = r'[\p{L}\p{N}]';
  final person = RegExp(r'^\p{L}{2,}(?: \p{L}{2,}){0,2} \p{L}$', unicode: true).hasMatch(ruleKey);
  final start = person
      ? '^'
      : RegExp('^$letter', unicode: true).hasMatch(ruleKey)
          ? '(?<!$letter)'
          : '';
  // Long texts were cut when the rule was saved, maybe inside a word.
  final end = ruleKey.length < 119 && RegExp('$letter\$', unicode: true).hasMatch(ruleKey)
      ? '(?!$letter)'
      : '';
  return RegExp('$start${RegExp.escape(ruleKey)}$end', unicode: true).hasMatch(key);
}

bool _any(String key, List<String> parts) => parts.any(key.contains);

final _personName = RegExp(
  r'^[A-ZА-ЯЁƏӘҒҚҢӨҰҮІҺ][a-zа-яёəәғқңөұүіһ]+(?:-[A-ZА-ЯЁƏӘҒҚҢӨҰҮІҺ][a-zа-яёəәғқңөұүіһ]+)?(?: [A-ZА-ЯЁƏӘҒҚҢӨҰҮІҺ][a-zа-яёəәғқңөұүіһ]+(?:-[A-ZА-ЯЁƏӘҒҚҢӨҰҮІҺ][a-zа-яёəәғқңөұүіһ]+)?)?(?: [A-ZА-ЯЁƏӘҒҚҢӨҰҮІҺ]\.?)?$',
);

/// Kaspi shows people as "Name L." or "Name Surname".
bool looksLikePerson(String description) =>
    _personName.hasMatch(description.trim());

RuleMatch _expense(String id, String category, Confidence c) =>
    RuleMatch(ruleId: id, kind: RowKind.expense, categoryKey: category, confidence: c);

RuleMatch _income(String id, String category, Confidence c) =>
    RuleMatch(ruleId: id, kind: RowKind.income, categoryKey: category, confidence: c);

/// Starter rules derived from real statements. Order matters: the first
/// matching rule wins. Merchants that cannot be told by name (private
/// entrepreneurs, unknown shops) have no rule; the user's first choice for
/// such a merchant becomes a personal rule.
final List<SeedRule> seedRules = [
  // ---- movements between own accounts and cash
  SeedRule(
    'cashDepositAtm',
    (i) => i.isIncome && _any(i.key, ['В KASPI БАНКОМАТЕ']),
    (i) => const RuleMatch(
      ruleId: 'cashDepositAtm',
      kind: RowKind.transferIn,
      confidence: Confidence.suggested,
      hint: TransferHint.cash,
    ),
  ),
  SeedRule(
    'cashWithdrawal',
    (i) => !i.isIncome && _any(i.key, ['СНЯТИЕ ДЕНЕГ БЕЗ КАРТЫ', 'СНЯТИЕ НАЛИЧНЫХ']),
    (i) => const RuleMatch(
      ruleId: 'cashWithdrawal',
      kind: RowKind.transferOut,
      confidence: Confidence.high,
      hint: TransferHint.cash,
    ),
  ),
  SeedRule(
    'fromOtherBankCard',
    (i) => i.isIncome && _any(i.key, ['С КАРТЫ ДРУГОГО БАНКА']),
    (i) => const RuleMatch(
      ruleId: 'fromOtherBankCard',
      kind: RowKind.transferIn,
      confidence: Confidence.suggested,
      hint: TransferHint.ownAccount,
    ),
  ),
  SeedRule(
    'toOtherCard',
    (i) =>
        !i.isIncome &&
        _any(i.key, ['ПЕРЕВОД НА ДРУГУЮ КАРТУ', 'ПЕРЕВОД С КАРТЫ НА КАРТУ']),
    (i) => const RuleMatch(
      ruleId: 'toOtherCard',
      kind: RowKind.transferOut,
      confidence: Confidence.suggested,
      hint: TransferHint.ownAccount,
    ),
  ),
  SeedRule(
    'depositorIsOwner',
    (i) => i.isIncome && i.key.contains('ВКЛАДЧИК'),
    (i) => const RuleMatch(
      ruleId: 'depositorIsOwner',
      kind: RowKind.transferIn,
      confidence: Confidence.suggested,
      hint: TransferHint.ownAccount,
    ),
  ),

  // ---- bank reward (cashback) on Freedom: a tiny transfer under a contract
  SeedRule(
    'bankReward',
    (i) => i.isIncome && _any(i.key, ['ПЕРЕВОД ВАЛЮТЫ FREEDOM', 'ПО ДОГОВОРУ']),
    (i) => _income('bankReward', 'bankReward', Confidence.suggested),
  ),

  // ---- transport
  SeedRule(
    'transport',
    (i) =>
        !i.isIncome &&
        _any(i.key, [
          'AVTOBYS',
          'ОПЛАТА ПРОЕЗДА',
          'ASTANA LRT',
          'ONAY',
          'STATION',
        ]),
    (i) => _expense('transport', 'transport', Confidence.high),
  ),

  // ---- groceries and everyday shops
  SeedRule(
    'groceriesSure',
    (i) =>
        !i.isIncome &&
        _any(i.key, [
          'MAGNUM',
          'MINIMARKET',
          'MINI-MARKET',
          'SUPERMARKE',
          'M-MART',
          'MAGNIT',
        ]),
    (i) => _expense('groceriesSure', 'groceries', Confidence.high),
  ),
  SeedRule(
    'groceriesMaybe',
    (i) => !i.isIncome && _any(i.key, ['MAGAZIN', 'ПРОДУКТЫ']),
    (i) => _expense('groceriesMaybe', 'groceries', Confidence.suggested),
  ),

  // ---- food outside home
  SeedRule(
    'cafe',
    (i) =>
        !i.isIncome &&
        _any(i.key, [
          'STOLOVAYA',
          'СТОЛОВАЯ',
          'COFFEE',
          'КОФЕ',
          'BULKA',
          'KONDITERSKAYA',
          'DRINKIT',
          'SHUKR',
        ]),
    (i) => _expense('cafe', 'cafe', Confidence.suggested),
  ),

  // ---- subscriptions, services, leisure, health
  SeedRule(
    'subscriptions',
    (i) =>
        !i.isIncome &&
        _any(i.key, ['GOOGLE *', 'APPLE.COM/BILL', 'NETFLIX', 'SPOTIFY', 'YOUTUBE']),
    (i) => _expense('subscriptions', 'subscriptions', Confidence.high),
  ),
  SeedRule(
    'entertainment',
    (i) => !i.isIncome && _any(i.key, ['AFISHA', 'KOK-TOBE']),
    (i) => _expense('entertainment', 'entertainment', Confidence.suggested),
  ),
  SeedRule(
    'stateServices',
    (i) => !i.isIncome && _any(i.key, ['ЦОН', 'EGOV']),
    (i) => _expense('stateServices', 'stateServices', Confidence.high),
  ),
  SeedRule(
    'health',
    (i) => !i.isIncome && _any(i.key, ['PHARMA', 'APTEKA', 'АПТЕКА']),
    (i) => _expense('health', 'health', Confidence.suggested),
  ),

  // ---- people
  SeedRule(
    'giftTransferOut',
    (i) => !i.isIncome && i.key.contains('БЕЗВОЗМЕЗДНЫЙ ПЕРЕВОД'),
    (i) => _expense('giftTransferOut', 'transfersToPeople', Confidence.high),
  ),
  SeedRule(
    'giftTransferIn',
    (i) => i.isIncome && i.key.contains('БЕЗВОЗМЕЗДНЫЙ ПЕРЕВОД'),
    (i) => _income('giftTransferIn', 'incomeFromPeople', Confidence.suggested),
  ),
  SeedRule(
    'kaspiPersonOut',
    (i) =>
        i.bank == StatementBank.kaspi &&
        !i.isIncome &&
        i.bankType == 'Перевод' &&
        looksLikePerson(i.rawDescription),
    (i) => _expense('kaspiPersonOut', 'transfersToPeople', Confidence.high),
  ),
  SeedRule(
    'kaspiPersonIn',
    (i) =>
        i.bank == StatementBank.kaspi &&
        i.isIncome &&
        i.bankType == 'Пополнение' &&
        looksLikePerson(i.rawDescription),
    (i) => _income('kaspiPersonIn', 'incomeFromPeople', Confidence.suggested),
  ),
  SeedRule(
    'halykTransferIn',
    (i) => i.bank == StatementBank.halyk && i.isIncome && i.bankType == 'Поступление',
    (i) => _income('halykTransferIn', 'incomeFromPeople', Confidence.suggested),
  ),
];

/// Applies the starter rules. Rows without a matching rule keep their
/// direction and get no category.
RuleMatch classifyWithSeedRules(RuleInput input) {
  for (final rule in seedRules) {
    if (rule.matches(input)) {
      return rule.result(input);
    }
  }
  return RuleMatch(
    ruleId: 'none',
    kind: input.isIncome ? RowKind.income : RowKind.expense,
  );
}
