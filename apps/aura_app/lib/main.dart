import 'package:material_ui/material_ui.dart';

import 'src/home_page.dart';
import 'src/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = await AuraServices.forPlatform();
  runApp(AuraApp(services: services));
  // Mic and wake word start after the first frame, so permission prompts
  // appear over a visible app.
  await services.start();
}

class AuraApp extends StatelessWidget {
  const AuraApp({super.key, required this.services});
  final AuraServices services;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AuraOS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFF6C7BFF),
        scaffoldBackgroundColor: const Color(0xFF0B0D17),
      ),
      home: HomePage(services: services),
    );
  }
}
