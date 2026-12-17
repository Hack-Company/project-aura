import 'package:aura_app/src/prism/guided_tour.dart';
import 'package:aura_app/src/prism/look_palette.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('tour: through every step to the end', (t) async {
    late Future<bool> done;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => done = openGuidedTour(
              c,
              LookPalette.of(AuraLook.prism, 0),
              desktop: true,
            ),
            child: const Text('apri'),
          ),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
    final n = tourSteps(desktop: true).length;
    expect(n, greaterThan(tourSteps(desktop: false).length));
    for (var i = 0; i < n; i++) {
      await t.tap(find.byKey(const Key('tour-next')));
      await t.pumpAndSettle();
    }
    expect(await done, isTrue);
    expect(find.byKey(const Key('tour-title')), findsNothing);
  });
}
