import 'package:flutter_test/flutter_test.dart';
import 'package:cashelek/core/security/app_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('PIN is checked, not stored, and blocked after five mistakes', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime(2026, 12, 1, 12);
    final lock = AppLock(prefs, clock: () => now);

    expect(lock.hasPin, isFalse);
    await lock.setPin('4071');
    expect(lock.hasPin, isTrue);
    expect(prefs.getKeys().map((k) => '${prefs.get(k)}').join(), isNot(contains('4071')));
    expect(await lock.verify('4071'), isTrue);

    for (var i = 0; i < AppLock.maxAttempts; i++) {
      expect(await lock.verify('0000'), isFalse);
    }
    expect(lock.blockedFor, greaterThan(Duration.zero));
    expect(await lock.verify('4071'), isFalse);

    now = now.add(const Duration(seconds: 31));
    expect(await lock.verify('4071'), isTrue);

    await lock.remove();
    expect(lock.hasPin, isFalse);
  });
}
