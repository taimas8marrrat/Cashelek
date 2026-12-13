import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/import/pdf_layout.dart';
import 'package:cashelek/import/statement_detector.dart';

/// Lays out [text] starting at x0, 5 units per char, spaces left as gaps.
List<LayoutChar> word(String text, double x0, double top, {double size = 10}) {
  final out = <LayoutChar>[];
  var x = x0;
  for (final ch in text.split('')) {
    if (ch != ' ') {
      out.add(LayoutChar(ch, x, x + 5, top, size));
    }
    x += 5;
  }
  return out;
}

void main() {
  test('words stay together and columns are far apart', () {
    final page = [
      ...word('11.12.26', 40, 100),
      ...word('- 110,00', 120, 100),
      ...word('Покупка', 220, 100),
      ...word('Билет Avtobys', 300, 100),
    ];
    final lines = rebuildLayoutLines([page]);
    expect(lines.first.split(RegExp(r'\s{2,}')), [
      '11.12.26',
      '- 110,00',
      'Покупка',
      'Билет Avtobys',
    ]);
  });

  test('big vertical gap makes a blank line, normal pitch does not', () {
    final page = [
      for (var i = 0; i < 6; i++) ...word('line$i', 40, 100.0 + i * 10),
      ...word('far', 40, 160 + 40),
    ];
    final lines = rebuildLayoutLines([page]);
    expect(lines.sublist(0, 7), [
      'line0', 'line1', 'line2', 'line3', 'line4', 'line5', '',
    ]);
    expect(lines[7], 'far');
  });

  test('characters of one row are ordered left to right', () {
    final page = [
      ...word('B', 45, 100),
      ...word('A', 40, 100.5),
    ];
    expect(rebuildLayoutLines([page]).first, 'AB');
  });

  test('a rebuilt Kaspi-like page is parsed', () {
    final page = <LayoutChar>[
      ...word('Kaspi Gold', 40, 40),
      ...word('Доступно на 01.12.26   + 100,00 ₸', 40, 60),
      ...word('Доступно на 11.12.26   + 90,00 ₸', 40, 76),
      ...word('Покупки   - 10,00 ₸', 40, 92),
      ...word('11.12.26', 40, 120),
      ...word('- 10,00 ₸', 130, 120),
      ...word('Покупка', 230, 120),
      ...word('Avtobys. Пополнение баланса', 320, 120),
    ];
    final lines = rebuildLayoutLines([page]);
    final s = parseStatement(lines);
    expect(s.rows.length, 1);
    expect(s.rows.single.amountMinor, -1000);
    expect(s.rows.single.description, 'Avtobys. Пополнение баланса');
  });

  test('tight glyph boxes keep punctuation on its line', () {
    // Like the real engine: letters are tall, dots and commas are tiny and
    // low, a hyphen is flat and in the middle.
    List<LayoutChar> tight(String text, double x0, double baseline) {
      final out = <LayoutChar>[];
      var x = x0;
      for (final ch in text.split('')) {
        final (rise, height) = switch (ch) {
          '.' => (1.0, 1.0),
          ',' => (0.5, 2.0),
          '-' => (3.0, 0.8),
          _ => (7.0, 7.0),
        };
        out.add(LayoutChar(ch, x, x + (ch == ' ' ? 3 : 4), baseline - rise, height));
        x += ch == ' ' ? 3 : 4.5;
      }
      return out;
    }

    const br = LayoutChar('\n', 0, 0, 0, 0);
    final page = [
      ...tight('11.12.26', 40, 100),
      br,
      ...tight('- 110,00', 120, 100),
      br,
      ...tight('Kaspi.kz', 220, 100),
      br,
      ...tight('next', 40, 112),
    ];
    final lines = rebuildLayoutLines([page]);
    expect(lines.first.split(RegExp(r'\s{2,}')), ['11.12.26', '- 110,00', 'Kaspi.kz']);
    expect(lines[1], 'next');
  });
}
