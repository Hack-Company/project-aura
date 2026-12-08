# Addestramento parola chiave "Aura"

Script usati per addestrare `apps/aura_app/assets/wake/aura_it.onnx` (giro 4).
Non fanno parte dell'app: servono solo a riprodurre o migliorare il modello.

1. `gen4.py`: genera frasi con Kokoro (voci miscelate a caso), fonemi dal G2P
   italiano di `aura_core` (`tool/g2p.dart`).
2. `train5.py`: calcola le caratteristiche in streaming, identiche a quelle
   dell'app (`feats.stream_emb`): ogni 1280 campioni, mel sugli ultimi 12512,
   embedding a 96 dimensioni, classificatore sugli ultimi 16.
3. `fit4.py`: addestra la rete (`fit_model.py`) con estrazione dei negativi difficili.
4. `export4.py`: esporta in ONNX (ingresso `input` [1,16,96], uscita `output`).
5. `eval3.py` / `eval4.py`: misure di riconoscimento e falsi allarmi.

Dipendenze: sherpa-onnx, torch, onnxruntime, numpy. I percorsi `/tmp/...` vanno
adattati.

Risultati giro 4 (soglia 0.95, 2 passi): riconoscimento 93% sulle voci pure,
96% su voci miscelate nuove, 93% su "Aura, <domanda>". Parole quasi identiche
("Aula", "Paura", "l'aura", "ora" isolato) possono ancora attivarlo.
