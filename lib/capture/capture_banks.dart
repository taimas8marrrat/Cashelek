import '../core/money/money.dart';
import '../import/statement_models.dart';

/// One payment read from a bank notification.
class CapturedPayment {
  const CapturedPayment({
    required this.isIncome,
    required this.amountMinor,
    required this.bankType,
    required this.description,
    this.balanceMinor,
  });

  final bool isIncome;

  /// Always positive.
  final int amountMinor;

  /// Named as in the statements of the same bank, so that the category rules
  /// of the statement import work here too.
  final String bankType;

  /// Shop or person; empty when the bank does not name them.
  final String description;

  /// "Доступно" of the notification.
  final int? balanceMinor;
}

/// A bank whose notifications can be read. To add one: write a parser from
/// real notification texts and add the bank to [captureBanks].
class CaptureBank {
  const CaptureBank({
    required this.bank,
    required this.title,
    required this.packageName,
    required this.markers,
    required this.parse,
  });

  final StatementBank bank;
  final String title;

  /// Android application id of the bank's app.
  final String packageName;

  /// Words that only payments have. The Android side uses them to decide
  /// whether the evening reminder is needed before the app has been opened.
  final List<String> markers;

  /// Returns null when the text is not a payment of a known form. Such texts
  /// are shown to the user and never recorded by guess.
  final CapturedPayment? Function(String text) parse;

  /// Same key as in [AccountRow.bankKey].
  String get key => bank.name;
}

const captureBanks = <CaptureBank>[
  CaptureBank(
    bank: StatementBank.kaspi,
    title: 'Kaspi',
    packageName: 'kz.kaspi.mobile',
    markers: ['Покупка:', 'Перевод:', 'Пополнение:'],
    parse: parseKaspiNotification,
  ),
  CaptureBank(
    bank: StatementBank.halyk,
    title: 'Halyk',
    packageName: 'kz.kkb.homebank',
    markers: ['Оплата *', 'Перевод:', 'Отправил вам'],
    parse: parseHalykNotification,
  ),
];

/// Reads the payment from a notification. The operation may be named in the
/// title or in the text, so both forms are tried.
CapturedPayment? parseNotification(CaptureBank bank, String title, String text) =>
    bank.parse(_oneLine('$title $text')) ?? bank.parse(_oneLine(text));

// Line breaks differ between phones, so they carry no meaning.
String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

const _amount = r'(\d[\d ]*(?:[.,]\d{1,2})?) ?₸';

/// Declined and cancelled payments must not be recorded as made.
final _notDone = RegExp(
  r'отклон|отказ|отмен|недостаточно|не выполнен|не прош|не удал|ошибк|возврат(?! доступен)',
  caseSensitive: false,
);

final _kaspi = RegExp(
  '^(Покупка|Перевод|Пополнение): ?$_amount ?(.*?) ?(?:Доступно: ?$_amount.*)?\$',
);

/// "Покупка: 5 640 ₸ / shop / Доступно: 637,50 ₸". In Kaspi "Перевод" is
/// always outgoing: money from people comes as "Пополнение" (the same words
/// as in Kaspi statements).
CapturedPayment? parseKaspiNotification(String text) {
  final m = _notDone.hasMatch(text) ? null : _kaspi.firstMatch(text);
  final amount = _minor(m?.group(2));
  if (m == null || amount == null) {
    return null;
  }
  return CapturedPayment(
    isIncome: m.group(1) == 'Пополнение',
    amountMinor: amount,
    bankType: m.group(1)!,
    description: m.group(3)!,
    balanceMinor: _minor(m.group(4)),
  );
}

final _halykPayment = RegExp(
  '^Оплата \\*(\\d{4}) на сумму: ?$_amount(?: ?Доступно: ?$_amount)?',
);
final _halykOut = RegExp('^Перевод: ?$_amount ?Получатель: ?(.+)\$');
final _halykIn = RegExp('^(.{0,80}?) ?Отправила? вам: ?$_amount');

/// Card payments ("Оплата *2156 на сумму: 110 ₸ Доступно: …", no shop name),
/// outgoing transfers ("Перевод: … Получатель: …") and incoming ones
/// ("Имя Отправил вам: …"). An advert may follow the payment text.
CapturedPayment? parseHalykNotification(String text) {
  if (_notDone.hasMatch(text)) {
    return null;
  }
  final payment = _halykPayment.firstMatch(text);
  if (payment != null) {
    final amount = _minor(payment.group(2));
    return amount == null
        ? null
        : CapturedPayment(
            isIncome: false,
            amountMinor: amount,
            bankType: 'Оплата',
            description: '',
            balanceMinor: _minor(payment.group(3)),
          );
  }
  final out = _halykOut.firstMatch(text);
  if (out != null) {
    final amount = _minor(out.group(1));
    return amount == null
        ? null
        : CapturedPayment(
            isIncome: false,
            amountMinor: amount,
            bankType: 'Перевод',
            description: out.group(2)!,
          );
  }
  final incoming = _halykIn.firstMatch(text);
  final amount = _minor(incoming?.group(2));
  return incoming == null || amount == null
      ? null
      : CapturedPayment(
          isIncome: true,
          amountMinor: amount,
          bankType: 'Поступление',
          description: incoming.group(1)!,
        );
}

int? _minor(String? text) {
  final money = text == null ? null : Money.tryParse(text);
  return money == null || money.minor < 0 ? null : money.minor;
}
