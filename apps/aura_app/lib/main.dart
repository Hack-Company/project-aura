import 'package:material_ui/material_ui.dart';

import 'package:aura_core/aura_core.dart';

import 'src/home_page.dart';
import 'src/onboarding_page.dart';
import 'src/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = await AuraServices.forPlatform();
  final settings = await AuraSettings.load(services.memory);
  settings.applyTo(services.brain);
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
    return MaterialApp(
      title: 'AuraOS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF4FD8FF),
        scaffoldBackgroundColor: const Color(0xFF070A14),
      ),
      home: onboarded
          ? HomePage(services: services)
          : Builder(
              builder: (context) => OnboardingPage(onDone: () async {
                final s = await AuraSettings.load(services.memory);
                await s.copyWith(onboarded: true).save(services.memory);
                if (context.mounted) {
                  await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
                      builder: (_) => HomePage(services: services)));
                }
                await services.start();
              }),
            ),
    );
  }
}
