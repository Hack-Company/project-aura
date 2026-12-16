# Firma delle app (predisposta)

La CI firma le build **solo se** i segreti qui sotto esistono in
GitHub › Settings › Secrets and variables › Actions del repository.
Senza segreti tutto funziona come oggi (firma di prova). Le chiavi non vanno
**mai** nel repository: è pubblico.

| Piattaforma | Segreti | Cosa serve prima |
|---|---|---|
| Android (Play Store) | `AURA_ANDROID_KEYSTORE_B64` (file .jks in base64), `AURA_ANDROID_STORE_PASSWORD`, `AURA_ANDROID_KEY_ALIAS`, `AURA_ANDROID_KEY_PASSWORD` | Account Google Play Console. La chiave di caricamento si crea con `keytool -genkey -v -keystore upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload`. |
| Windows | `AURA_WIN_CERT_B64` (.pfx in base64), `AURA_WIN_CERT_PASSWORD` | Certificato di firma del codice (Microsoft Trusted Signing o un certificato OV/EV). |
| macOS | `AURA_MAC_CERT_B64` (.p12 Developer ID Application in base64), `AURA_MAC_CERT_PASSWORD`, `AURA_MAC_IDENTITY` (es. `Developer ID Application: Hack Company (TEAMID)`), `AURA_APPLE_ID`, `AURA_APPLE_APP_PASSWORD`, `AURA_APPLE_TEAM_ID` | Account Apple Developer (99 €/anno). La CI firma, notarizza e "graffa" l'app. |
| iPhone / Apple Watch | (da aggiungere col primo account) | Account Apple Developer: profili di provisioning e distribuzione TestFlight. |

Nota Android: un APK firmato con la chiave dello store **non** si installa
sopra le build di prova (chiave diversa): la prima volta va disinstallata
la versione di prova. I modelli scaricati vanno riscaricati.

Per codificare un file in base64: `base64 -w0 upload.jks` (Linux),
`certutil -encode aura.pfx out.txt` (Windows), `base64 -i aura.p12` (Mac).
