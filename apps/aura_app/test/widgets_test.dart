import 'package:aura_app/main.dart';
import 'package:aura_app/src/prism/home_widgets.dart';
import 'package:aura_app/src/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('home widgets: on, off, side, remembered', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('home-widget-ora')), findsOneWidget);
    expect(find.byKey(const Key('home-widget-meteo')), findsOneWidget);
    expect(
      find.text('Dimmi in che città sei, o impostala in Collegamenti.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('widgets')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('widget-ora')));
    await tester.pump();
    await tester.tap(find.text('Dx').at(1)); // meteo to the right
    await tester.pump();
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('home-widget-ora')), findsNothing);

    final saved = await WidgetLayout.load(
      services.memory,
      builtInWidgets(desktop: false),
    );
    expect(saved.isOn('ora'), isFalse);
    expect(saved.side['meteo'], WidgetSide.right);
    expect(
      saved
          .shown(builtInWidgets(desktop: false), WidgetSide.right)
          .map((w) => w.id),
      containsAllInOrder(['meteo', 'riposo']),
    );
  });

  testWidgets('phone: widgets in a strip, header fits', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    // Every widget of the strip is built, also those past the screen edge.
    for (final id in ['ora', 'meteo', 'oggi', 'email', 'riposo']) {
      expect(find.byKey(Key('home-widget-$id')), findsOneWidget, reason: id);
    }
    expect(find.byKey(const Key('widgets')), findsOneWidget);
    expect(find.byKey(const Key('home-widget-computer')), findsNothing);
  });

  testWidgets('tablet: widgets on the sides', (tester) async {
    tester.view.physicalSize = const Size(2560, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final services = AuraServices.create(llm: FakeLlm(delay: Duration.zero));
    await tester.pumpWidget(AuraApp(services: services));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    final ora = tester.getCenter(find.byKey(const Key('home-widget-ora')));
    final riposo = tester.getCenter(
      find.byKey(const Key('home-widget-riposo')),
    );
    expect(ora.dx, lessThan(400));
    expect(riposo.dx, greaterThan(880));
  });
}
