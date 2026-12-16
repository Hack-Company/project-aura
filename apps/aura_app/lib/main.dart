import 'dart:async';
import 'dart:ui' show AppExitResponse, PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import 'package:aura_core/aura_core.dart';

import 'src/accessibility.dart';
import 'src/adapters/crash_guard.dart';
import 'src/home_page.dart';
import 'src/lock_gate.dart';
import 'src/onboarding_page.dart';
import 'src/services.dart';
import 'src/version.dart';

// Kept alive for the whole run.
// ignore: unused_element
AppLifecycleListener? _exit;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // First of all: the log, and what a crash at the last start left open.
  CrashGuard.version = auraVersion;
  await AuraLog.init();
  AuraLog.write('--- AuraOS $auraVersion avvio ---');
  await CrashGuard.checkLastRun();
  FlutterError.onError = (d) {
    AuraLog.write('errore: ${d.exceptionAsString()}');
    FlutterError.presentError(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    AuraLog.write('errore: $e');
    return false;
  };
  final services = await AuraServices.forPlatform();
  final settings = await AuraSettings.load(services.memory);
  settings.applyTo(services.brain);
  accessibility.value = settings;
  // Closing the window in the middle of an answer is not a crash.
  _exit = AppLifecycleListener(
    onExitRequested: () async {
      await CrashGuard.closing();
      return AppExitResponse.exit;
    },
    onDetach: () => unawaited(CrashGuard.closing()),
  );
  runApp(AuraApp(services: services, onboarded: settings.onboarded));
  // Permission prompts only after onboarding, over a visible app.
  if (settings.onboarded) await services.start();
}

class AuraApp extends StatelessWidget {
  const AuraApp({super.key, required this.services, this.onboarded = true});
  final AuraServices services;
  final bool onboarded;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: accessibility,
      builder: (context, a, _) => MaterialApp(
        title: 'AuraOS',
        debugShowCheckedModeBanner: false,
        theme: auraTheme(highContrast: a.highContrast),
        builder: withAccessibility,
        home: onboarded
            ? LockGate(
                memory: services.memory,
                child: HomePage(services: services),
              )
            : Builder(
                builder: (context) => OnboardingPage(
                  onDone: () async {
                    final s = await AuraSettings.load(services.memory);
                    await s.copyWith(onboarded: true).save(services.memory);
                    if (context.mounted) {
                      await Navigator.of(context).pushReplacement(
                        MaterialPageRoute<void>(
                          builder: (_) => HomePage(services: services),
                        ),
                      );
                    }
                    await services.start();
                  },
                ),
              ),
      ),
    );
  }
}
