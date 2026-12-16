import 'package:aura_app/src/accessibility.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('larger text, less motion and contrast reach every page', (
    tester,
  ) async {
    accessibility.value = const AuraSettings(
      largeText: true,
      reduceMotion: true,
      highContrast: true,
    );
    late MediaQueryData seen;
    await tester.pumpWidget(
      MaterialApp(
        theme: auraTheme(highContrast: true),
        builder: withAccessibility,
        home: Builder(
          builder: (context) {
            seen = MediaQuery.of(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(seen.textScaler.scale(10), closeTo(13, 0.01));
    expect(seen.disableAnimations, isTrue);
    expect(seen.highContrast, isTrue);
    accessibility.value = const AuraSettings();
  });
}
