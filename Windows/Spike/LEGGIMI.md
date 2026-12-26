# Prova tecnica per Windows

Verifica che la logica di ClaudeCollection funzioni in Windows e in WSL, prima di costruire l'app. Non installa nulla.

## Che cosa serve

- Windows 11 a 64 bit
- Claude Code 2.1.358 o successivo, con accesso già effettuato, in Windows
- WSL 2 con una distribuzione, per esempio Ubuntu, e Claude Code anche lì

I comandi segnati con € usano un po' dell'abbonamento, con il modello Haiku.

## Passi

1. Scarica `prova-windows` dalla pagina dell'esecuzione su GitHub ed estrai tutto in una cartella. Il programma non è firmato: se Windows mostra un avviso, scegli "Ulteriori informazioni" e poi "Esegui comunque".
2. Apri il Terminale in quella cartella (tasto destro, "Apri nel terminale").
3. Scrivi `wsl --list` e annota il nome della distribuzione. Nei comandi sotto metti quel nome al posto di `Ubuntu`.
4. Esegui, uno alla volta:

```powershell
.\spike.exe processi
.\spike.exe claude                               # €
.\spike.exe chiusura                             # €
.\spike.exe wsl Ubuntu .\spike-linux claude      # €
```

Ogni comando scrive `[ok]` o `[NO]` accanto a ogni verifica e salva un file `rapporto-….md` nella stessa cartella. Servono quei quattro file. Non contengono testi delle conversazioni, dati dell'account né il tuo nome utente.

Per sapere con certezza se l'elenco delle distribuzioni ne avvia qualcuna, prima dell'ultimo comando esegui `wsl --shutdown`. **Chiude tutto ciò che è aperto in WSL**: salva prima il tuo lavoro.

## Che cosa lascia

- Le conversazioni di prova vengono cancellate da `.claude\projects`; restano piccole cartelle `spike-…` tra i file temporanei.
- In WSL resta `~/.cache/claudecollection-spike`, che si può cancellare.

## Per chi sviluppa

`./prepare.sh` copia la logica da `Sources/`, poi `swift test` e `swift run spike processi`. Le differenze di Foundation trovate finora sono in `Support/FoundationGaps.swift`.
