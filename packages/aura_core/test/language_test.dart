import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test(
    'the chosen language reaches the instructions and survives a save',
    () async {
      final store = InMemoryStore();
      await const AuraSettings(
        language: AuraLanguage.de,
        reduceMotion: true,
        largeText: true,
      ).save(store);
      final s = await AuraSettings.load(store);
      expect(s.language, AuraLanguage.de);
      expect(s.reduceMotion, isTrue);
      expect(s.largeText, isTrue);
      expect(s.highContrast, isFalse);
      final p = Persona(language: s.language.name);
      final prompt = p.systemPrompt(const UserState());
      expect(prompt, contains('Parli in tedesco'));
      expect(prompt, contains('Rispondi SEMPRE in tedesco'));
      expect(
        const Persona().systemPrompt(const UserState()),
        isNot(contains('Rispondi SEMPRE')),
      );
    },
  );
}
