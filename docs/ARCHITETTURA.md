# Project: Aura (AuraOS) · Architettura

Hack Company · versione 0.1 · 8 dicembre 2026

## 1. Principi

1. **Una sola base di codice.** Flutter/Dart per Android e iOS (phone e tablet) oggi, desktop (Windows, macOS, Linux) e web domani, senza riscrivere nulla.
2. **Il cervello non conosce la piattaforma.** Tutta la logica è in Dart puro (`aura_core`). Ogni dispositivo fornisce solo *adattatori* per interfacce fisse (*porte*). Un nuovo dispositivo = nuovi adattatori, zero modifiche al cervello.
3. **Privacy per costruzione.** Tutto ciò che si può fare sul dispositivo si fa sul dispositivo. Al cloud arriva solo il minimo, già anonimizzato.
4. **Latenza percepita < 1 s.** Risposte locali istantanee, streaming dal modello, voce che parte alla prima frase.
5. **Costo per utente minimo.** Il cloud si usa solo quando serve, col modello più economico adatto, con cache del prompt.
6. **Interviene solo quando serve.** Una politica locale decide se parlare, vibrare, rimandare o tacere.

## 2. Struttura del repository

```
apps/aura_app/        App Flutter (UI + composizione degli adattatori)
packages/aura_core/   Cervello in Dart puro: modelli, porte, router, persona,
                      politica di intervento, orchestratore. Testato al 100% senza Flutter.
packages/aura_cloud/  Client streaming verso il gateway (Dart puro, gira ovunque)
gateway/              Gateway EU (Dart, Cloud Run): auth abbonamento, rate limit, proxy LLM
native/watchos/       (M5) App Apple Watch, Swift
native/wearos/        (M5) App Wear OS, Kotlin
docs/                 Questo documento e le decisioni
```

Workspace Dart (pub workspaces): un solo `pub get`, versioni condivise.

## 3. Flusso di una richiesta

```
Attivazione (parola "Aura" | tasto auricolari | schermo | orologio)
  → STT on-device in streaming (VAD chiude il turno)
  → IntentRouter locale
      ├─ intent locale (ora, data, vivavoce, silenzio, stop, cancella memoria...)
      │     → risposta immediata, 0 € e 0 dati in uscita
      └─ cloud: tier "fast" (default) o "smart" (pianificare, analizzare, testi lunghi)
            → Redactor (email, telefoni, IBAN, carte, codice fiscale)
            → ultimi 8 turni + contesto a bassa sensibilità
            → gateway EU → modello in streaming
            → SentenceChunker → TTS frase per frase
  → Uscita: auricolari | vivavoce SOLO se chiesto | testo silenzioso
```

Interruzione (barge-in): se l'utente parla o dice "stop", la generazione in corso viene annullata subito.

## 4. Componenti on-device

| Funzione | Scelta | Motivo |
|---|---|---|
| Parola di attivazione | sherpa-onnx keyword spotting (modello "Aura" custom) | Open source (Apache 2.0), nessuna royalty per utente, gira su Android/iOS/desktop/web |
| VAD + STT | Riconoscimento del sistema (on-device dove c'è) oppure "Ascolto offline": Silero VAD + Parakeet TDT 0.6B v3 int8 via sherpa-onnx | Privacy e latenza; nessun costo cloud |
| TTS | Voce del sistema oppure "Voce di Aura": Kokoro v1.0 via sherpa-onnx, stile miscelato solo per Aura | Voce di proprietà, nessun costo per carattere |
| Cervello offline | Qwen3.5 2B instruct Q4_K_M (Apache 2.0, 1,3 GB; sul telefono anche Qwen3.5 0.8B, 0,5 GB, "leggero") via llama.cpp (`llamadart`), da scaricare dalle impostazioni | Gratis, privato, funziona senza rete; con il cloud attivo fa da riserva |
| Memoria | File cifrato AES-256-GCM (crittografia in Dart puro), chiave nel Keychain/Keystore | Dati solo sul dispositivo; stesso codice su desktop e web; export e cancellazione GDPR in un tocco |
| Stato utente | `StateEstimator` locale da battito, HRV, sonno, calendario, movimento, schermo | I dati sanitari grezzi non escono mai |

Tutte dietro le porte di `aura_core/lib/src/ports.dart`, quindi sostituibili.

Stato M2b: la voce di Aura e l'ascolto offline sono modelli da scaricare una volta dalle impostazioni (circa 330 MB e 650 MB, da GitHub releases di sherpa-onnx, gratis). Finché non sono scaricati si usano i motori del sistema.

- **Voce di Aura.** Kokoro v1.0 (Apache 2.0) con lo stile miscelato 70% `if_sara` + 30% `bf_emma`, calcolato sul dispositivo (`auraVoiceBlend`). La miscela rende la voce esclusiva di Aura. sherpa-onnx non ha la fonetica italiana per Kokoro, quindi il testo diventa IPA con `ItalianG2p` in `aura_core` (regole, eccezioni di accento, numeri e orari). Il round-trip voce → riconoscitore dà circa il 10% di errori, dovuti quasi tutti a cifre e forestierismi, pari o meglio di espeak.
- **Ascolto offline.** Silero VAD (MIT) chiude la frase dopo 0,8 s di silenzio, poi Parakeet TDT 0.6B v3 int8 (CC-BY-4.0, 25 lingue europee) trascrive tutto sul dispositivo. La licenza CC-BY richiede l'attribuzione a NVIDIA nei crediti dell'app.
- Scartate: le voci Piper italiane "paola" (derivata da lessac, licenza non commerciale) e "riccardo" (qualità bassa).
- **Ascolto in background (M2c).** Su Android il servizio di `audio_service` parte in primo piano con tipo `mediaPlayback|microphone`, solo dopo che il permesso del microfono è concesso e con l'app aperta, come richiede Android 14. Il motore Flutter resta vivo con lo schermo spento, quindi la parola chiave continua a funzionare. Su iOS la sessione audio playAndRecord resta attiva. Con lo schermo spento conviene l'ascolto offline: il riconoscitore di sistema di Android può rifiutare richieste in background.
- Sintesi e riconoscimento girano in isolate separati, quindi l'interfaccia resta fluida. Verifica con i modelli veri: `test/models/speech_models_test.dart`.

Stato M8: **cervello offline.** Dalle impostazioni ("Cervello") si scarica una volta Qwen3.5 2B quantizzato a 4 bit (1,3 GB, da Hugging Face, licenza Apache 2.0, buon italiano). Gira con llama.cpp tramite `llamadart` su Android, iOS, Windows, macOS e Linux (solo il runtime llama.cpp, niente LiteRT-LM né generazione di immagini: vedi `hooks.user_defines` nel `pubspec.yaml` di radice). Riceve lo stesso prompt della persona e gli stessi turni del cloud, con il ragionamento nascosto disattivato per rispondere subito, e lo streaming va alla voce frase per frase. Composizione in `services.dart`: senza gateway il cervello offline fa tutto; con il gateway il cloud resta il principale e `FallbackLlmClient` (in `aura_core`) passa al modello locale se il cloud non risponde prima di aver detto qualcosa. Il web non lo usa. Gira solo su CPU (4 thread) tranne che su Apple (Metal): i driver GPU sono la causa tipica di crash. Sul telefono contesto 2k e risposte più corte. Misure su CPU di CI (2 vCPU): 2B prima frase 7-13 s, 0.8B 3-4 s ma qualità scarsa (sbaglia i calcoli). Requisiti: iOS 16.4 e macOS 14.0. Verifica con il modello vero: workflow "Offline brain" (`test/models/offline_brain_test.dart`).

**Modelli conservati.** I modelli scaricati (cervello, voce, ascolto) restano nella cartella privata dell'app e sopravvivono agli aggiornamenti: su Android tutte le build di prova sono firmate con la stessa chiave di test (`android/app/aura-test.keystore`), quindi un nuovo APK si installa sopra il vecchio. Con `hasFragileUserData` Android chiede, alla disinstallazione, se tenere i dati dell'app: rispondendo sì, reinstallando i modelli ci sono già. Su Windows (AppData dell'utente) e macOS (container dell'app in Libreria) la cartella resta anche cancellando l'app. Le impostazioni predefinite usano i modelli del dispositivo appena sono presenti, così vengono ritrovati anche se la memoria cifrata riparte da zero (la chiave del Keystore non sopravvive alla disinstallazione).

Stato M2: STT e TTS usano per ora i motori del sistema (riconoscimento on-device dove disponibile), per partire senza download. La parola di attivazione usa un modello sherpa-onnx generico inglese con la parola "Aura" (5 MB, incluso nell'app). Prima del lancio va addestrato un modello dedicato con pronuncia italiana. In M2 l'ascolto è attivo con l'app aperta. L'ascolto con lo schermo spento arriva in M2b.

## 5. Cloud (solo quando serve)

- **Gateway** sottile ospitato in UE: verifica l'abbonamento, applica limiti, inoltra al provider. Le chiavi del provider non stanno mai nell'app. Nessun contenuto salvato, solo metriche di consumo.
- **Modello**: interfaccia indipendente dal provider. Implementazione attuale: Claude via API Anthropic, modello e livello di "effort" configurabili per tier dal gateway senza aggiornare l'app (scelta del titolare: `claude-haiku-5-5` per il tier veloce con effort `low`, `claude-sonnet-5-5` per i compiti complessi). L'API Anthropic oggi non offre l'elaborazione vincolata all'UE: per la residenza UE dei dati si valuterà Claude su Vertex AI/Bedrock in regione europea, cambiando solo il gateway. Default: modello veloce ed economico per il tier `fast`, modello più capace per `smart`, con prompt caching del prompt di sistema (stabile e corto). Preferenza per endpoint con elaborazione in regione UE e zero retention contrattuale.
- **Budget per utente**: `max_tokens` adattivo (120 se l'utente è impegnato, 300 di base), solo ultimi 8 turni, intent locali per le richieste frequenti. Obiettivo: costo AI medio sotto il 15% del prezzo dell'abbonamento.

## 6. Proattività: "intervenire solo quando utile"

`InterventionPolicy` assegna a ogni segnale un punteggio: urgenza meno carico cognitivo, conversazione in corso, guida, frequenza degli ultimi interventi. Le emergenze passano sempre.

- ≥ 0,60 → **parla** (se ci sono gli auricolari, altrimenti vibra/notifica)
- ≥ 0,35 → **nudge** silenzioso (notifica, vibrazione sull'orologio)
- ≥ 0,15 → **rimanda** al prossimo momento libero
- sotto → **scarta**

Sonno e modalità concentrazione bloccano tutto tranne le emergenze. Soglie regolabili dall'utente.

## 7. Personaggio

**Aura** è un personaggio originale di Hack Company: ironia secca da maggiordomo britannico moderno, risposte brevi e parlate, prima l'aiuto e poi la battuta, livello di ironia regolabile. Identità visiva: sfera luminosa astratta che "respira" e cambia colore per stato. Voce: da creare con un doppiatore sotto contratto di cessione diritti, o con un modello TTS con licenza commerciale. **Divieto**: nessun nome, battuta, voce, aspetto o riferimento a personaggi esistenti (videogiochi, film, libri), né nel prodotto né nel marketing.

## 8. Sorgenti di dati e limiti delle piattaforme

| Dato | Android | iOS | Soluzione su iOS |
|---|---|---|---|
| Calendario, promemoria | ✅ | ✅ EventKit | |
| Posizione, movimento | ✅ | ✅ CoreLocation/CoreMotion | |
| Salute, sonno, battito, HRV | ✅ Health Connect | ✅ HealthKit | |
| Notifiche di altre app | ✅ NotificationListener | ❌ vietato | Comandi Rapidi/automazioni che inviano eventi ad Aura (App Intents), filtri Focus |
| SMS / messaggi | ✅ (permessi speciali Play) | ❌ vietato | Intent "leggi/rispondi" via Siri e Comandi Rapidi; nessuna lettura passiva |
| Email | ✅ via OAuth Gmail/Outlook/IMAP, sul dispositivo | ✅ idem | Stessa soluzione, nessun server in mezzo |
| Uso app / tempo schermo | ✅ UsageStats | ⚠️ solo Screen Time API aggregata | Solo indicatori aggregati |
| Tasto auricolari | ✅ MediaSession | ⚠️ solo con sessione audio attiva | Sessione audio silenziosa mentre Aura è "in ascolto" |
| Ascolto continuo parola chiave | ✅ servizio in primo piano | ⚠️ possibile con audio in background, indicatore arancione, rischio revisione App Store | Modalità "sempre attiva" opzionale + attivazione da tasto/Action Button/orologio |

Nota Play Store: SMS e NotificationListener richiedono una dichiarazione d'uso e una motivazione forte. Le funzioni proibite da una piattaforma sono semplicemente "non disponibili" lì (`ContextSource.isAvailable()`), il cervello si adatta.

## 9. Wearable

- **Apple Watch**: app nativa SwiftUI (Flutter non supporta watchOS). Ruolo: tasto di attivazione, vibrazioni per i nudge, dati salute via HealthKit, mini risposte testuali. Comunica col telefono via WatchConnectivity.
- **Wear OS / Galaxy Watch**: app Kotlin (Compose for Wear OS) con Health Services e Wearable Data Layer.
- Entrambe parlano col telefono con lo stesso protocollo di messaggi JSON (attivazione, segnale, uscita), definito una volta in `aura_core`.

## 10. Privacy e GDPR

- Sensibilità per segnale: `low` (può andare in cloud), `medium` (solo dopo redazione), `high` (mai fuori dal dispositivo).
- Memoria cifrata solo locale; backup cifrato end-to-end opzionale.
- Pannello "I miei dati": cosa sa Aura, export JSON, cancella tutto (anche a voce: "dimentica tutto").
- Nessun tracciamento pubblicitario. Analytics solo aggregate e opt-in.
- Da preparare prima del lancio: informativa, DPIA (dati sanitari = categoria particolare, art. 9), registro dei trattamenti, DPA con provider LLM e hosting.

## 11. Abbonamento

Italia/UE. Gestione tramite RevenueCat (gratis fino a 2.500 $/mese di ricavi) sopra gli acquisti in-app nativi: una sola integrazione per iOS, Android e poi web/desktop (Stripe). Il gateway verifica il diritto d'uso a ogni sessione. Proposta: prova gratuita 7 giorni, piano mensile e annuale; livello gratuito limitato agli intent locali.

## 12. Build e test senza account store

- **CI GitHub Actions** (Linux, economica): analisi, test, APK Android di prova scaricabile e installabile a mano.
- **iOS**: build per simulatore su macOS solo su richiesta manuale (i minuti macOS costano 10 volte tanto). Su iPhone reale servirà l'account Apple (TestFlight).
- Il PC dell'utente non è necessario.

## 13. Roadmap

| Milestone | Contenuto |
|---|---|
| M1 ✅ | Architettura, workspace, cervello (router, persona, proattività, redazione, streaming per frasi), client gateway, app con UI demo, CI |
| M2 ✅ | Ciclo vocale a mani libere (`VoiceController`), parola "Aura" on-device (sherpa-onnx), STT/TTS dei motori del sistema in italiano, rilevamento auricolari, tasto auricolari (MediaSession / comandi remoti iOS) |
| M2b ✅ | Voce originale di Aura (Kokoro, miscela esclusiva) e ascolto offline (Parakeet), scaricabili dalle impostazioni |
| M2c ✅ | Ascolto in background: servizio in primo piano Android di tipo media + microfono (notifica "Aura è in ascolto"), sessione audio iOS playAndRecord attiva con UIBackgroundModes audio |
| M2d ✅ | Parola chiave "Aura" dedicata con pronuncia italiana: openWakeWord (mel + embedding, Apache 2.0) + classificatore nostro `aura_it.onnx` addestrato su voce sintetica (Kokoro, voci miscelate a caso), eseguito via onnxruntime già incluso in sherpa (`ort_lite.dart`). Soglia 0.95 per 2 passi consecutivi; ricade sul modello sherpa se il nostro non si carica. Script di addestramento in `tools/wake_word/` |
| M8 ✅ | Cervello offline sul dispositivo (Qwen3.5 2B via llama.cpp) su telefono, tablet e PC: gratis senza cloud, riserva quando manca la rete |
| M3 ✅ | Gateway in Dart (`gateway/`): auth, limite richieste, streaming SSE, prompt caching, log dei soli token; pronto per Cloud Run Milano. Manca solo il deploy con account e chiave |
| M4 ✅ | Sorgenti dati: calendario, batteria, movimento (dalla velocità GPS, posizione mai salvata), battito e sonno (HealthKit/Health Connect), notifiche di messaggi e chiamate (solo Android, nessun testo dei messaggi). Logica in `aura_core/advisors.dart`, adattatori in `apps/aura_app/lib/src/adapters/device_context.dart` |
| M4b ✅ | Memoria cifrata AES-256-GCM sul dispositivo (chiave nel Keychain/Keystore), "Aura, ricordati che..." / "cosa sai di me" / "dimentica tutto" gestiti in locale, pannello "I miei dati" (elenco, cancella singolo, esporta JSON, cancella tutto) |
| M4c | Email via OAuth sul dispositivo, entitlement HealthKit (richiede account Apple) |
| M5 ✅ (Wear OS) | App Wear OS in Kotlin/Compose (`native/wearos`): tocco = parla con Aura, mostra l'ultima risposta e lo stato, vibrazione per gli avvisi. Ponte Data Layer nel telefono (`MainActivity.kt` + `watch_bridge.dart`), protocollo unico in `aura_core/watch_protocol.dart` |
| M5b | Apple Watch (SwiftUI + WatchConnectivity, richiede Mac/account Apple per compilare), ricezione dal Wear OS anche con l'app del telefono in background |
| M6a ✅ | Primo avvio guidato (5 passi, permessi chiesti solo dopo), impostazioni: livello di ironia e quanto spesso Aura interviene (le emergenze passano sempre), salvate nella memoria cifrata |
| M6 | Abbonamento (RevenueCat), informative, preparazione store |
| M7 ✅ | Desktop Windows, macOS e Linux dallo stesso codice: chat, memoria cifrata, impostazioni, privacy; voce di sistema su Windows/macOS. Build Linux in CI |
| M7b ✅ | Voce e parola di attivazione su desktop (Windows, macOS, Linux), voce di Aura e ascolto offline anche su PC |
| M7c ✅ | Versione web: stessa app, memoria cifrata nel browser, tasto microfono con il riconoscimento del browser (niente parola chiave), CanvasKit incluso senza CDN |
