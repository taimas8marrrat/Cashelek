import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/money/money.dart';

void main() {
  group('Money.tryParse', () {
    test('Kaspi style: space thousands, comma decimal, currency sign', () {
      expect(Money.tryParse('- 110,00 ₸'), const Money(-11000));
      expect(Money.tryParse('+ 12 345,00 ₸'), const Money(1234500));
      expect(Money.tryParse('200 000,00'), const Money(20000000));
    });

    test('Freedom style: comma thousands, dot decimal', () {
      expect(Money.tryParse('-25,000.00 ₸'), const Money(-2500000));
      expect(Money.tryParse('+22.61 ₸'), const Money(2261));
    });

    test('Halyk style with non-breaking space', () {
      expect(Money.tryParse('4 000,00'), const Money(400000));
    });

    test('single separator rules', () {
      expect(Money.tryParse('1,500'), const Money(150000));
      expect(Money.tryParse('12,5'), const Money(1250));
      expect(Money.tryParse('1.5'), const Money(150));
      expect(Money.tryParse('1 000'), const Money(100000));
    });

    test('true minus sign', () {
      expect(Money.tryParse('−490'), const Money(-49000));
    });

    test('invalid input returns null', () {
      expect(Money.tryParse(''), isNull);
      expect(Money.tryParse('abc'), isNull);
      expect(Money.tryParse(','), isNull);
      expect(Money.tryParse('1,50,00'), isNull);
      expect(Money.tryParse('1-2'), isNull);
      expect(Money.tryParse('1e5'), isNull);
      expect(Money.tryParse('12abc34'), isNull);
      expect(Money.tryParse('0,001'), isNull);
      expect(Money.tryParse('0.005'), isNull);
      expect(Money.tryParse('99999999999999999999'), isNull);
    });
  });

  group('Money.format', () {
    test('english', () {
      expect(const Money(123450).format(locale: 'en'), '1,234.50 ₸');
    });

    test('negative uses true minus', () {
      expect(const Money(-49000).format(locale: 'en'), '−490.00 ₸');
    });

    test('russian uses decimal comma', () {
      expect(const Money(123450).format(locale: 'ru'), contains(',50'));
    });
  });

  group('Money arithmetic', () {
    test('add, subtract, compare', () {
      expect(const Money(100) + const Money(50), const Money(150));
      expect(const Money(100) - const Money(150), const Money(-50));
      expect(const Money(100).compareTo(const Money(50)), greaterThan(0));
      expect(const Money(-1).isNegative, isTrue);
    });
  });
}
