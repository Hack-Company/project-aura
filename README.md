# Project: Aura · AuraOS

Assistente personale vocale h24 di **Hack Company**. Una sola base di codice Flutter per Android, iOS, tablet e, in seguito, desktop e web.

- Architettura: [docs/ARCHITETTURA.md](docs/ARCHITETTURA.md)
- Cervello (Dart puro): `packages/aura_core`
- Client cloud: `packages/aura_cloud`
- App: `apps/aura_app`

## Sviluppo

```sh
flutter pub get                      # dalla radice (workspace)
(cd packages/aura_core && dart test)
(cd packages/aura_cloud && dart test)
(cd apps/aura_app && flutter test && flutter run)
```

Senza `--dart-define=AURA_GATEWAY=https://...` l'app parte in modalità demo (modello finto).

© 2026 Hack Company. Tutti i diritti riservati.
