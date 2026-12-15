# Versioni di AuraOS

Un solo numero di versione per tutte le piattaforme. All'inizio di ogni
passaggio numero e codename vengono proposti e approvati, poi scritti in
`apps/aura_app/lib/src/version.dart` e in `version:` di `pubspec.yaml`
(il numero dopo `+` cresce di uno a ogni consegna). Codename: a tema luce
ed energia. Le correzioni (0.x.1, 0.x.2...) tengono il codename della
loro versione.

| Versione | Codename | Data | Contenuto |
|---|---|---|---|
| 0.5.0 | Nucleo | 2026-12-12 | Aura live: conversazione continua, azioni su telefono e PC, Claude, timer, promemoria, riepiloghi, nucleo 3D, Windows verificato |
| 0.6.0 | Plasma | 2026-12-12 | Solo Windows: cervello locale scelto in base al PC (fino a 9B), sulla scheda video dedicata con ricaduta sicura sul processore |
| 0.7.0 | Aurora | 2026-12-12 | Solo Windows: memoria automatica, riconoscimento della voce dell'utente, voce più fluida, azioni sul PC (file, finestre, web, email, calendario), visione dello schermo, più iniziativa |
| 0.7.1 | Aurora | 2026-12-12 | Correzioni: impostazioni a colonne a tutto schermo, download dei modelli che continuano cambiando schermata, notizie vere (Google News), niente avvisi inutili su programmi di sistema, risposte sensate in chat, cervello davvero sulla scheda video (anche in parte), voce neurale Supertonic 3, opzione cervello più intelligente (9B) |
| 0.7.2 | Aurora | 2026-12-12 | Correzione: il cervello sulla scheda video da 4 GB chiudeva l'app all'avvio; ora parti a rischio protette (se si chiude, al riavvio ripiega da sola) e registro in Documenti\\AuraOS\\aura-log.txt |
| 0.7.3 | Aurora | 2026-12-13 | Volume della voce di Aura (cursore nelle Impostazioni e a voce: "parla più piano", "alza la tua voce"), indipendente dal volume di Windows |
| 0.8.0 | Prisma | 2026-12-13 | Grafica fotorealistica con 4 temi a colore regolabile (Nucleo prismatico, Plasma, Fuoco, Squarcio nello spazio) e pannelli live; auto-miglioramento a riposo (spegnibile); 13 nuove funzioni: domande sui documenti, appunti delle riunioni, traduzione dal vivo, cronologia appunti, promemoria di contesto, pomodoro, ricerca approfondita, riordino file, bozze nel tuo stile, lettura ad alta voce, diario serale, guardia del PC, finestre a voce |
| 0.9.0 | Lumen | 2026-12-13 | Di nuovo per PC, telefono e tablet insieme. Widget della home accendibili e spegnibili, con lato e ordine nel menù "Widget" (Ora, Meteo, Oggi, Email, Computer, Mentre riposavo, In riproduzione), pronti per lo Store; sul telefono in una striscia, sul tablet ai lati. Il telefono pensa col cervello del PC di casa in Wi-Fi (cifrato col codice di abbinamento), poi Claude, poi il modello piccolo. Grafica più leggera sul telefono |
| 0.9.1 | Lumen | 2026-12-15 | Correzioni e migliorie su PC e telefono: cervello solo sulla scheda video dedicata (4B tutto sulla RTX), niente più "scheda video spenta" chiudendo l'app; meteo dal widget o dalla posizione del PC, domande sul meteo al servizio meteo; "che impegni ho" dal calendario; risposte e buongiorno più brevi, "zitta" con Esc o a voce; GPU integrata e dedicata nel pannello Computer; widget Sveglie e timer; avviso prima degli impegni col tragitto; note vocali; riepilogo serale; modalità notte; niente iniziative in chiamata o a schermo intero; chat conservata; "dimentica X"; backup cifrato della memoria; profili d'umore a voce; testo selezionato o copiato; email lette per intero; avvisi di memoria o calore, pausa dallo schermo, messaggi Telegram/WhatsApp; scorciatoia Ctrl+Alt+A |
| 0.9.2 | Lumen | 2026-12-15 | Meteo e calendario senza errori tecnici (secondo servizio meteo di riserva), cervello 4B tutto sulla RTX (memoria video letta bene), app sulla scheda video dedicata, timer chiari, risposte brevi dopo le azioni; lista della spesa condivisa telefono/PC, spese e rinnovi degli abbonamenti, abitudini e obiettivi, promemoria legati al luogo, avvisi sulle spedizioni dalle email, modalità guida, coach di concentrazione, appunti automatici delle videochiamate, ricerca nei ricordi, diario riassunto la sera, notiziario personalizzato, meteo che cambia i piani e preparazione nell'avviso degli impegni, conversazione che continua dal telefono al PC, navigazione a piedi o in bici, sonno e passi per disturbare meno, Alexa e Google Home tramite Home Assistant |

Prima della 0.5.0 le build avevano solo data e commit.
