import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/money/money.dart';
import '../../data/db/app_database.dart';
import '../../data/ledger_service.dart';
import '../../l10n/gen/app_localizations.dart';

const _symbols = {'KZT': '₸', 'USD': r'$', 'EUR': '€', 'RUB': '₽', 'CNY': '¥'};

String currencySymbol(String code) => _symbols[code] ?? code;

/// "1 234,50 ₸" in the language of the interface.
String formatMoney(BuildContext context, int minor, [String currency = 'KZT']) {
  final locale = Localizations.localeOf(context).toString();
  return Money(minor).format(locale: locale, symbol: currencySymbol(currency));
}

/// Like [formatMoney], but a whole sum has no ",00".
String formatShort(BuildContext context, int minor, [String currency = 'KZT']) {
  final text = formatMoney(context, minor, currency);
  return minor % 100 == 0 ? text.replaceFirst(RegExp(r'[.,]00(?!\d)'), '') : text;
}

/// "90 000 из 600 000 ₸" needs the currency once: the first sum, without it.
String formatPlain(BuildContext context, int minor, [String currency = 'KZT']) =>
    formatShort(context, minor, currency).replaceFirst(currencySymbol(currency), '').trim();

/// "1 234 ₸": whole units, for sentences.
String formatWhole(BuildContext context, int minor) {
  final locale = Localizations.localeOf(context).toString();
  final sign = minor < 0 ? '−' : '';
  return '$sign${NumberFormat.decimalPattern(locale).format((minor.abs() / 100).round())}\u00A0₸';
}

String formatDay(BuildContext context, DateTime date) {
  final locale = Localizations.localeOf(context).toString();
  final pattern = date.year == DateTime.now().year ? 'd MMMM' : 'd MMMM y';
  return DateFormat(pattern, locale).format(date);
}

/// The year only matters for a date that is far away.
String formatNearDay(BuildContext context, DateTime date) {
  if (date.difference(DateTime.now()).inDays.abs() >= 180) {
    return formatDay(context, date);
  }
  return DateFormat('d MMMM', Localizations.localeOf(context).toString()).format(date);
}

/// The system text is so large that a sum no longer fits beside a name.
bool hasLargeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) >= 13;

String formatMonth(BuildContext context, DateTime month) {
  final locale = Localizations.localeOf(context).toString();
  final text = DateFormat('LLLL y', locale).format(month);
  return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// Title of a category: built-in ones follow the interface language.
String categoryTitle(AppLocalizations l10n, CategoryRow? category) {
  if (category == null) {
    return l10n.labelNone;
  }
  final key = category.nameKey;
  if (key != null) {
    switch (key) {
      case 'groceries':
        return l10n.catGroceries;
      case 'transport':
        return l10n.catTransport;
      case 'cafe':
        return l10n.catCafe;
      case 'subscriptions':
        return l10n.catSubscriptions;
      case 'education':
        return l10n.catEducation;
      case 'communication':
        return l10n.catCommunication;
      case 'health':
        return l10n.catHealth;
      case 'entertainment':
        return l10n.catEntertainment;
      case 'stateServices':
        return l10n.catStateServices;
      case 'transfersToPeople':
        return l10n.catTransfersToPeople;
      case 'fees':
        return l10n.catFees;
      case 'expenseOther':
        return l10n.catExpenseOther;
      case 'salary':
        return l10n.catSalary;
      case 'bankReward':
        return l10n.catBankReward;
      case 'incomeFromPeople':
        return l10n.catIncomeFromPeople;
      case 'incomeOther':
        return l10n.catIncomeOther;
    }
  }
  return category.name ?? key ?? '';
}

const _icons = <String, IconData>{
  'shopping_basket': Icons.shopping_basket_outlined,
  'directions_bus': Icons.directions_bus_outlined,
  'restaurant': Icons.restaurant_outlined,
  'subscriptions': Icons.subscriptions_outlined,
  'school': Icons.school_outlined,
  'phone_android': Icons.phone_android_outlined,
  'medical_services': Icons.medical_services_outlined,
  'sports_esports': Icons.sports_esports_outlined,
  'account_balance': Icons.account_balance_outlined,
  'send': Icons.send_outlined,
  'percent': Icons.percent,
  'work': Icons.work_outline,
  'redeem': Icons.redeem_outlined,
  'savings': Icons.savings_outlined,
  'category': Icons.category_outlined,
};

IconData categoryIcon(CategoryRow? category) =>
    _icons[category?.iconKey] ?? Icons.category_outlined;

/// Text for a business-rule error from the data layer.
String errorMessage(AppLocalizations l10n, Object error) {
  if (error is LedgerException) {
    switch (error.code) {
      case 'ownerRequired':
        return l10n.errOwnerRequired;
      case 'personInUse':
        return l10n.errPersonInUse;
      case 'invalidName':
        return l10n.errInvalidName;
      case 'invalidAmount':
        return l10n.errInvalidAmount;
      case 'sameAccount':
        return l10n.errSameAccount;
      case 'amountRequired':
        return l10n.errAmountRequired;
      case 'invalidRate':
        return l10n.errInvalidRate;
      case 'invalidCurrency':
        return l10n.errInvalidCurrency;
      case 'categoryKindMismatch':
        return l10n.errCategoryKind;
      case 'invalidBackup':
        return l10n.errInvalidBackup;
      case 'nothingToImport':
        return l10n.errNothingToImport;
      case 'accountNotFound':
      case 'categoryNotFound':
      case 'transactionNotFound':
      case 'goalNotFound':
      case 'deadlineNotFound':
        return l10n.errNotFound;
    }
  }
  return l10n.errGeneric;
}

void showError(BuildContext context, Object error) {
  final l10n = AppLocalizations.of(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(errorMessage(l10n, error))));
}

void showMessage(BuildContext context, String text, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), action: action, persist: false));
}
