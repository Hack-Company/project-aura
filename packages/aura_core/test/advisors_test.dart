import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  final t0 = DateTime(2026, 12, 8, 9, 0);

  test('calendar: announces an event once, 10 minutes before', () {
    final a = CalendarAdvisor();
    final events = [
      CalendarEvent(
          id: '1',
          title: 'Call con Luca',
          start: t0.add(const Duration(minutes: 8)),
          end: t0.add(const Duration(minutes: 38))),
      CalendarEvent(
          id: '2', title: 'Ferie', start: t0, end: t0.add(const Duration(days: 1)), allDay: true),
    ];
    final first = a.evaluate(events, t0);
    expect(first.map((s) => s.summary),
        ['Nessun impegno in corso', 'Call con Luca tra 8 minuti.']);
    expect(first.last.urgency, 0.75);
    expect(a.evaluate(events, t0.add(const Duration(minutes: 1))), isEmpty);
    final during = a.evaluate(events, t0.add(const Duration(minutes: 9)));
    expect(during.single.data['ongoing'], isTrue);
  });

  test('battery: speaks once per band, silent while charging', () {
    final b = BatteryAdvisor();
    expect(b.evaluate(50, charging: false, now: t0), isNull);
    expect(b.evaluate(14, charging: false, now: t0)!.urgency, 0.5);
    expect(b.evaluate(12, charging: false, now: t0), isNull);
    expect(b.evaluate(4, charging: false, now: t0)!.urgency, 0.8);
    expect(b.evaluate(4, charging: true, now: t0), isNull);
  });

  test('motion: driving detected from speed, only on change', () {
    final m = MotionAdvisor();
    expect(m.evaluate(15, t0)!.data['activity'], 'driving');
    expect(m.evaluate(14, t0), isNull);
    expect(m.evaluate(0, t0)!.data['activity'], 'still');
  });

  test('notifications: names sender, keeps bodies out, throttles', () {
    final n = NotificationAdvisor();
    final s = n.evaluate(package: 'com.whatsapp', title: 'Marco', now: t0)!;
    expect(s.summary, 'Messaggio su WhatsApp da Marco.');
    expect(s.sensitivity, Sensitivity.high);
    expect(n.evaluate(package: 'com.whatsapp', title: 'Marco', now: t0.add(const Duration(seconds: 5))), isNull);
    expect(n.evaluate(package: 'com.random.game', title: 'x', now: t0), isNull);
    expect(n.evaluate(package: 'com.google.android.dialer', title: 'Mamma', now: t0)!.urgency, 0.95);
  });

  test('a call reaches the earbuds even when the user is busy', () async {
    final tts = RecordingTts();
    final brain = AuraBrain(llm: FakeLlm(), tts: tts, clock: FixedClock(t0));
    brain.estimator.set(const UserState(earbudsConnected: true, cognitiveLoad: 0.8));
    final s = NotificationAdvisor()
        .evaluate(package: 'com.google.android.dialer', title: 'Mamma', now: t0)!;
    final d = await brain.onSignal(s);
    expect(d.action, InterventionAction.speak);
    expect(tts.spoken.single.$1, 'Ti sta chiamando Mamma.');
  });
}
