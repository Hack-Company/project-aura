# Aura gateway

Servizio sottile in UE tra l'app e il modello AI. Verifica l'abbonamento, limita le richieste, inoltra in streaming. **Non salva né registra i contenuti**: nei log finiscono solo i conteggi dei token per il controllo dei costi.

## Variabili d'ambiente

| Variabile | Default | Note |
|---|---|---|
| `ANTHROPIC_API_KEY` | (obbligatoria) | Da Secret Manager, mai nel codice |
| `AURA_MODEL_FAST` / `AURA_MODEL_SMART` | `claude-haiku-5-5` / `claude-sonnet-5-5` | Modello per tier, modificabile senza aggiornare l'app |
| `AURA_EFFORT_FAST` / `AURA_EFFORT_SMART` | `low` / `medium` | Meno effort = risposta più rapida e più economica |
| `AURA_MAX_TOKENS` | `1024` | Tetto per risposta |
| `AURA_DEV_TOKENS` | vuoto | Token di prova separati da virgola (fino a M6) |
| `AURA_RPM` | `20` | Richieste al minuto per utente |

## Deploy (Cloud Run, Milano)

```sh
gcloud builds submit --tag europe-west8-docker.pkg.dev/PROGETTO/aura/gateway -f gateway/Dockerfile . && \
  gcloud run deploy aura-gateway --image europe-west8-docker.pkg.dev/PROGETTO/aura/gateway --region europe-west8 \
  --set-secrets ANTHROPIC_API_KEY=anthropic-key:latest \
  --set-env-vars AURA_DEV_TOKENS=... --min-instances 0 --concurrency 80
```

Con `--min-instances 0` il costo da fermo è zero. Per eliminare il ritardo di avvio a freddo in produzione: `--min-instances 1`.
