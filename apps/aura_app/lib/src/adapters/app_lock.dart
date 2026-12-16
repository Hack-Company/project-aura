/// Unlock with fingerprint, face or the device PIN (Touch ID on the
/// Mac). Two separate choices: lock the whole app, and
/// protect Aura's memory pages (what she knows and learned about you).
library;

import 'dart:io' show Platform;

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart';

class AppLock {
  AppLock._();
  static final instance = AppLock._();

  static const appKey = 'setting:appLock';
  static const memoryKey = 'setting:memoryLock';

  /// How long the app may stay in the background before asking again.
  static const grace = Duration(minutes: 2);

  LocalAuthPlatform get _auth => LocalAuthPlatform.instance;
  DateTime? _unlockedAt;

  /// Test hook: replaces the system prompt.
  @visibleForTesting
  Future<bool> Function(String reason)? prompt;

  /// Is there anything to unlock with on this device?
  Future<bool> supported() async {
    if (prompt != null) return true;
    // Android, iPhone/iPad and Mac (Touch ID); not Windows or Linux yet.
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      return false;
    }
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  Future<bool> appLocked(MemoryStore m) async =>
      await m.recall(appKey) == 'true';
  Future<bool> memoryLocked(MemoryStore m) async =>
      await m.recall(memoryKey) == 'true';

  Future<void> set(MemoryStore m, String key, bool on) =>
      on ? m.remember(key, 'true') : m.forget(key);

  /// Recently unlocked: no second prompt right after the first.
  bool get fresh =>
      _unlockedAt != null && DateTime.now().difference(_unlockedAt!) < grace;

  void expire() => _unlockedAt = null;

  /// Asks for fingerprint, face or PIN. True if unlocked.
  Future<bool> unlock(String reason) async {
    if (fresh) return true;
    var ok = false;
    try {
      ok =
          await (prompt?.call(reason) ??
              _auth.authenticate(
                localizedReason: reason,
                authMessages: const [AndroidAuthMessages(), IOSAuthMessages()],
                options: const AuthenticationOptions(
                  stickyAuth: true,
                  useErrorDialogs: false,
                ),
              ));
    } catch (_) {
      ok = false;
    }
    if (ok) _unlockedAt = DateTime.now();
    return ok;
  }

  /// For the memory pages: passes through when the protection is off.
  Future<bool> guardMemory(MemoryStore m) async {
    if (!await memoryLocked(m)) return true;
    return unlock('Sblocca per vedere cosa so di te');
  }
}
