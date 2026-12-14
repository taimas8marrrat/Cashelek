import 'package:cashelek/l10n/gen/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Порядок аргументов в сгенерированных методах должен совпадать с порядком
// в вызовах: без явного описания генератор может переставить их местами.
void main() {
  test('порядок подстановок в сообщениях с двумя значениями', () async {
    for (final code in ['ru', 'kk', 'en']) {
      final l10n = await AppLocalizations.delegate.load(Locale(code));
      for (final text in [
        l10n.budgetSpent('AAA', 'BBB'),
        l10n.goalSaved('AAA', 'BBB'),
        l10n.importMismatch('AAA', 'BBB'),
      ]) {
        expect(text.indexOf('AAA'), lessThan(text.indexOf('BBB')), reason: '$code: $text');
      }
    }
  });
}
