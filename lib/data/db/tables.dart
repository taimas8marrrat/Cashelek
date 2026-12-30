import 'package:drift/drift.dart';

/// Who an account belongs to. "shared" and "person" are only labels:
/// data never leaves the phone and nothing is synchronized.
enum OwnerKind { mine, shared, person }

enum CategoryKind { income, expense }

/// Transfers are stored as two rows (transferOut and transferIn) that share
/// the same transferGroupId. Amounts are always positive, in the minor units
/// of the account currency.
enum TxType { income, expense, transferOut, transferIn }

/// What a transfer to a person was, in the user's words. [own]: the user's
/// money on another account, so neither income nor spending. [lent] is only
/// kept on single operations, never as a habit of a person.
enum TransferMeaning { help, shared, purchase, lent, own, other }

@DataClassName('PersonRow')
class People extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF0F766E))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

@DataClassName('AccountRow')
class Accounts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();

  /// Bank key such as "kaspi", "halyk", "freedom"; null for cash and others.
  TextColumn get bankKey => text().nullable()();
  TextColumn get currency => text().withLength(min: 3, max: 3)();
  IntColumn get openingMinor => integer().withDefault(const Constant(0))();
  TextColumn get ownerKind => textEnum<OwnerKind>()();
  IntColumn get ownerPersonId =>
      integer().nullable().references(People, #id)();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  BoolColumn get isArchived =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  /// Counted in "how much is free". Null means yes.
  BoolColumn get forSpending => boolean().nullable()();
}

@DataClassName('CategoryRow')
class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Key of a built-in category; its title comes from localization.
  TextColumn get nameKey => text().nullable()();

  /// Title of a user-made category.
  TextColumn get name => text().nullable()();
  TextColumn get kind => textEnum<CategoryKind>()();
  TextColumn get iconKey =>
      text().withDefault(const Constant('category'))();
  IntColumn get colorValue =>
      integer().withDefault(const Constant(0xFF607D8B))();
  BoolColumn get isArchived =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

@DataClassName('TransactionRow')
@TableIndex(name: 'tx_account_date', columns: {#accountId, #occurredAt})
@TableIndex(name: 'tx_group', columns: {#transferGroupId})
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get accountId => integer().references(Accounts, #id)();
  TextColumn get type => textEnum<TxType>()();
  IntColumn get amountMinor =>
      integer().check(amountMinor.isBiggerThanValue(0))();
  DateTimeColumn get occurredAt => dateTime()();
  IntColumn get categoryId =>
      integer().nullable().references(Categories, #id)();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get transferGroupId => text().nullable()();

  /// A balance correction: changes the balance but is not income or expense.
  BoolColumn get isAdjustment => boolean().withDefault(const Constant(false))();
  IntColumn get forPersonId =>
      integer().nullable().references(People, #id)();

  /// Dedup hash for imported rows.
  TextColumn get importHash => text().nullable()();

  /// Set for rows created by a statement import; used to undo the import.
  IntColumn get importBatchId =>
      integer().nullable().references(ImportBatches, #id)();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  /// Overrides the usual meaning of transfers to this person.
  TextColumn get meaning => textEnum<TransferMeaning>().nullable()();

  /// The planned payment this expense has paid.
  IntColumn get deadlineId =>
      integer().nullable().references(Deadlines, #id)();
}

/// Append-only change log. Rows are written in the same database
/// transaction as the change they describe.
@DataClassName('AuditRow')
class AuditLog extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// account, category, person, transaction or transfer.
  TextColumn get entityType => text()();

  /// Row id as text, or the transfer group id.
  TextColumn get entityRef => text()();

  /// create, update, delete or restore.
  TextColumn get action => text()();
  TextColumn get detailsJson => text()();
  DateTimeColumn get createdAt => dateTime()();
}

/// One statement import. Undoing a batch removes its rows (soft delete).
@DataClassName('ImportBatchRow')
class ImportBatches extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get accountId => integer().references(Accounts, #id)();
  TextColumn get bankKey => text()();
  IntColumn get rowCount => integer()();
  DateTimeColumn get importedAt => dateTime()();
  DateTimeColumn get undoneAt => dateTime().nullable()();
}

/// "If the description contains [matchKey], use [categoryId]". Created from
/// the user's own choices during import; wins over the built-in rules.
@DataClassName('UserRuleRow')
class UserRules extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Normalized description fragment (see normalizeDescription).
  TextColumn get matchKey => text().withLength(min: 2, max: 120)();
  TextColumn get direction => textEnum<CategoryKind>()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Monthly spending limit for one expense category, in the base currency.
@DataClassName('BudgetRow')
class Budgets extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get categoryId => integer().references(Categories, #id)();
  IntColumn get limitMinor =>
      integer().check(limitMinor.isBiggerThanValue(0))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// A savings goal. The saved amount is the sum of its entries.
@DataClassName('GoalRow')
class Goals extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  IntColumn get targetMinor =>
      integer().check(targetMinor.isBiggerThanValue(0))();
  TextColumn get currency => text().withLength(min: 3, max: 3)();
  DateTimeColumn get dueDate => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  /// The saved money lies on the accounts counted in "how much is free".
  /// Null: not asked yet.
  BoolColumn get inAccounts => boolean().nullable()();
}

/// Deposits into (positive) or withdrawals from (negative) a goal.
@DataClassName('GoalEntryRow')
class GoalEntries extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get goalId => integer().references(Goals, #id)();
  IntColumn get amountMinor => integer()();
  DateTimeColumn get occurredAt => dateTime()();
  TextColumn get note => text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime()();
}

/// A payment or task with a due date (rent, loan, subscription renewal).
@DataClassName('DeadlineRow')
class Deadlines extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withLength(min: 1, max: 80)();
  IntColumn get amountMinor => integer().nullable()();
  TextColumn get currency => text().withLength(min: 3, max: 3)();
  DateTimeColumn get dueDate => dateTime()();
  BoolColumn get repeatMonthly =>
      boolean().withDefault(const Constant(false))();

  /// Day of month a monthly deadline is meant for (31 stays 31 after
  /// February).
  IntColumn get repeatDay => integer().nullable()();
  DateTimeColumn get doneAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// Manual exchange rate: how many base-currency units one unit of
/// [currency] costs, multiplied by 1 000 000.
@DataClassName('RateRow')
class ExchangeRates extends Table {
  TextColumn get currency => text().withLength(min: 3, max: 3)();
  IntColumn get rateMicro =>
      integer().check(rateMicro.isBiggerThanValue(0))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {currency};
}

/// recorded: became an operation. matched: that operation was already here.
/// unrecognised: the form of the text is not known, nothing was recorded.
/// dismissed: taken back or hidden by the user.
enum CaptureStatus { recorded, matched, unrecognised, dismissed }

/// Bank notifications that were read, to never record one twice.
@DataClassName('CapturedRow')
class CapturedNotifications extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get bankKey => text()();

  /// SHA-256 of the text: enough to notice a repeat.
  TextColumn get textHash => text()();

  /// Only for unrecognised ones.
  TextColumn get rawText => text().nullable()();
  DateTimeColumn get postedAt => dateTime()();
  TextColumn get status => textEnum<CaptureStatus>()();
  IntColumn get transactionId =>
      integer().nullable().references(Transactions, #id)();

  /// The user has seen it, even if it stays without a category.
  BoolColumn get reviewed => boolean().withDefault(const Constant(false))();

  /// Names a shop, so the chosen category can be remembered for it.
  BoolColumn get learnable => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
}

/// What the user has told about transfers to one person. The name itself is
/// not copied here from the operations, only the key made of it.
@DataClassName('CounterpartyRow')
class Counterparties extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// See personKey.
  TextColumn get matchKey => text().unique()();
  TextColumn get meaning => textEnum<TransferMeaning>().nullable()();

  /// When the question was answered or skipped; it is asked once.
  DateTimeColumn get askedAt => dateTime()();
  DateTimeColumn get createdAt => dateTime()();
}
