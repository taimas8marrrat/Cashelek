import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/money/money.dart';
import 'package:cashelek/features/common/widgets.dart';

void main() {
  final f = ThousandsFormatter(allowNegative: true);
  TextEditingValue type(String text, [int? cursor]) => f.formatEditUpdate(
        TextEditingValue.empty,
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: cursor ?? text.length),
        ),
      );

  test('groups thousands and the amount still parses', () {
    expect(type('1000000').text, '1\u00A0000\u00A0000');
    expect(type('123').text, '123');
    expect(type('1234,5').text, '1\u00A0234,5');
    expect(type('1234.567').text, '1\u00A0234.56');
    expect(type('-12345').text, '-12\u00A0345');
    expect(type('abc').text, '');
    expect(Money.tryParse(type('1234567,89').text)!.minor, 123456789);
    expect(type('12345678901234567').text.replaceAll('\u00A0', '').length, 13);
  });

  test('cursor stays after the typed digit', () {
    // 1 000|0 typed in the middle: cursor after the 4th digit.
    final v = type('10000', 4);
    expect(v.text, '10\u00A0000');
    expect(v.selection.baseOffset, 5);
    expect(type('1234', 0).selection.baseOffset, 0);
  });
}
