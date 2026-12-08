import 'package:flutter/material.dart';

import 'src/home_page.dart';
import 'src/services.dart';

void main() {
  runApp(AuraApp(services: AuraServices.create()));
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
