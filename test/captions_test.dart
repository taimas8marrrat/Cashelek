import 'package:cashelek/core/theme/app_theme.dart';
import 'package:cashelek/features/common/format.dart';
import 'package:cashelek/features/common/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Widget child, {double scale = 1}) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: child),
        ),
      ),
    );

void main() {
  testWidgets('a whole sum has no tiyn, a broken one keeps them', (tester) async {
    await _pump(tester, const SizedBox());
    final context = tester.element(find.byType(Scaffold));
    String plain(String s) => s.replaceAll(RegExp(r'\s'), ' ');
    expect(plain(formatShort(context, 12000000)), isNot(contains('00.00')));
    expect(plain(formatShort(context, 12000050)), contains('.50'));
    expect(formatPlain(context, 9000000), isNot(contains('₸')));
  });

  testWidgets('a sum moves under the name with large text', (tester) async {
    const tile = SumTile(title: 'Аренда', caption: '4 января', sum: '120 000 ₸');
    await _pump(tester, tile);
    expect(tester.getTopLeft(find.text('120 000 ₸')).dx,
        greaterThan(tester.getTopRight(find.text('Аренда')).dx));
    await _pump(tester, tile, scale: 1.5);
    expect(tester.getTopLeft(find.text('120 000 ₸')).dy,
        greaterThan(tester.getTopLeft(find.text('4 января')).dy));
  });

  testWidgets('the rest of an explanation opens on tap', (tester) async {
    await _pump(tester, const MoreInfo(label: 'Подробнее', children: [HintText('Остальное')]));
    expect(find.text('Остальное'), findsNothing);
    await tester.tap(find.text('Подробнее'));
    await tester.pump();
    expect(find.text('Остальное'), findsOneWidget);
  });
}
