import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/settings_controller.dart';

const pinLength = 4;

/// The PIN is never stored: only a salted, repeatedly hashed value.
class AppLock {
  AppLock(this._prefs, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static const _hash = 'lock.hash';
  static const _salt = 'lock.salt';
  static const _biometric = 'lock.biometric';
  static const _fails = 'lock.fails';
  static const _until = 'lock.until';

  /// Wrong attempts before a pause.
  static const maxAttempts = 5;
  static const pause = Duration(seconds: 30);

  bool get hasPin => _prefs.getString(_hash) != null;

  bool get biometricEnabled => _prefs.getBool(_biometric) ?? false;

  Future<void> setBiometric(bool value) => _prefs.setBool(_biometric, value);

  /// How long input is still blocked after too many wrong attempts.
  Duration get blockedFor {
    final until = _prefs.getInt(_until);
    if (until == null) {
      return Duration.zero;
    }
    final left = DateTime.fromMillisecondsSinceEpoch(until).difference(_now());
    if (left.isNegative) {
      return Duration.zero;
    }
    // The phone clock was set back: keep the pause, but never longer than one.
    if (left > pause) {
      _prefs.setInt(_until, _now().add(pause).millisecondsSinceEpoch);
      return pause;
    }
    return left;
  }

  Future<void> setPin(String pin) async {
    final random = Random.secure();
    final salt = base64Encode(List<int>.generate(16, (_) => random.nextInt(256)));
    await _prefs.setString(_salt, salt);
    await _prefs.setString(_hash, _digest(pin, salt));
    await _prefs.remove(_fails);
    await _prefs.remove(_until);
  }

  Future<bool> verify(String pin) async {
    final salt = _prefs.getString(_salt);
    final hash = _prefs.getString(_hash);
    if (salt == null || hash == null || blockedFor > Duration.zero) {
      return false;
    }
    if (_digest(pin, salt) == hash) {
      await _prefs.remove(_fails);
      await _prefs.remove(_until);
      return true;
    }
    final fails = (_prefs.getInt(_fails) ?? 0) + 1;
    await _prefs.setInt(_fails, fails);
    if (fails >= maxAttempts) {
      await _prefs.setInt(_until, _now().add(pause).millisecondsSinceEpoch);
    }
    return false;
  }

  Future<void> remove() async {
    for (final key in [_hash, _salt, _biometric, _fails, _until]) {
      await _prefs.remove(key);
    }
  }

  static String _digest(String pin, String salt) {
    List<int> bytes = utf8.encode('$salt:$pin');
    for (var i = 0; i < 10000; i++) {
      bytes = sha256.convert(bytes).bytes;
    }
    return base64Encode(bytes);
  }
}

/// Fingerprint or face, as far as the phone offers them to apps.
class BiometricAuth {
  const BiometricAuth();

  Future<bool> isAvailable() async {
    if (kIsWeb) {
      return false;
    }
    try {
      return (await LocalAuthentication().getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticate(String reason) async {
    try {
      return await LocalAuthentication().authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
    } catch (_) {
      return false;
    }
  }
}

final appLockProvider = Provider<AppLock>((ref) {
  return AppLock(ref.watch(sharedPreferencesProvider));
});

final biometricProvider = Provider<BiometricAuth>((ref) => const BiometricAuth());
