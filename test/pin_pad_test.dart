import 'package:cashelek/core/theme/app_theme.dart';
import 'package:cashelek/features/lock/pin_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final screen in const [Size(393, 873), Size(360, 640), Size(320, 480)]) {
    testWidgets('PIN screen fits ${screen.width.toInt()}x${screen.height.toInt()}', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? entered;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: PinPad(
            title: 'Введите PIN-код',
            onBiometric: () {},
            onComplete: (pin) async => entered = pin,
            footer: TextButton(onPressed: () {}, child: const Text('Забыли PIN-код?')),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      for (final d in ['1', '2', '3', '0']) {
        await tester.ensureVisible(find.byKey(ValueKey('pin$d')));
        await tester.tap(find.byKey(ValueKey('pin$d')));
        await tester.pump();
      }
      expect(entered, '1230');
      final key = tester.getSize(find.byKey(const ValueKey('pin5')));
      expect(key.width, greaterThanOrEqualTo(60));
      if (screen.height > 800) {
        expect(key.width, 88);
      }
    });
  }
}
