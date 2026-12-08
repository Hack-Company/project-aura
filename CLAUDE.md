# Note per gli agenti

- Leggi docs/ARCHITETTURA.md prima di cambiare struttura.
- `aura_core` e `aura_cloud` restano Dart puro: niente import di Flutter o codice di piattaforma. Le piattaforme si collegano solo tramite le porte in `aura_core/lib/src/ports.dart`, e gli adattatori si scelgono in `apps/aura_app/lib/src/services.dart`.
- Personaggio Aura originale: non copiare nomi, battute, voce o aspetto di personaggi esistenti.
- Regex in Dart: `\b` non funziona dopo lettere accentate (è, à...).
- Testi utente e documenti in italiano; codice e commenti in inglese.
- Verifica: `dart analyze` + `dart test` nei package, `flutter analyze` + `flutter test` nell'app.
