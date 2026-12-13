import 'package:drift/drift.dart';

import 'app_database.dart';
import 'tables.dart';

/// Built-in categories. [key] is the localization key, so titles follow the
/// interface language. Seeded once when the database is created.
class SystemCategory {
  const SystemCategory(this.key, this.kind, this.iconKey, this.colorValue);

  final String key;
  final CategoryKind kind;
  final String iconKey;
  final int colorValue;
}

const systemCategories = <SystemCategory>[
  SystemCategory('groceries', CategoryKind.expense, 'shopping_basket', 0xFF43A047),
  SystemCategory('transport', CategoryKind.expense, 'directions_bus', 0xFF1E88E5),
  SystemCategory('cafe', CategoryKind.expense, 'restaurant', 0xFFFB8C00),
  SystemCategory('subscriptions', CategoryKind.expense, 'subscriptions', 0xFF8E24AA),
  SystemCategory('education', CategoryKind.expense, 'school', 0xFF3949AB),
  SystemCategory('communication', CategoryKind.expense, 'phone_android', 0xFF00ACC1),
  SystemCategory('health', CategoryKind.expense, 'medical_services', 0xFFE53935),
  SystemCategory('entertainment', CategoryKind.expense, 'sports_esports', 0xFFD81B60),
  SystemCategory('stateServices', CategoryKind.expense, 'account_balance', 0xFF6D4C41),
  SystemCategory('transfersToPeople', CategoryKind.expense, 'send', 0xFF546E7A),
  SystemCategory('fees', CategoryKind.expense, 'percent', 0xFF757575),
  SystemCategory('expenseOther', CategoryKind.expense, 'category', 0xFF607D8B),
  SystemCategory('salary', CategoryKind.income, 'work', 0xFF2E7D32),
  SystemCategory('bankReward', CategoryKind.income, 'redeem', 0xFF00897B),
  SystemCategory('incomeFromPeople', CategoryKind.income, 'savings', 0xFF558B2F),
  SystemCategory('incomeOther', CategoryKind.income, 'category', 0xFF607D8B),
];

Future<void> seedSystemCategories(AppDatabase db, DateTime now) async {
  await db.batch((batch) {
    batch.insertAll(db.categories, [
      for (final c in systemCategories)
        CategoriesCompanion.insert(
          nameKey: Value(c.key),
          kind: c.kind,
          iconKey: Value(c.iconKey),
          colorValue: Value(c.colorValue),
          createdAt: now,
        ),
    ]);
  });
}
