# Quickstart: verifica della chat nell'app

## Prerequisiti

- macOS 26 o successivo, chip Apple, Command Line Tools
- Claude Code 2.1.358 o successivo, con accesso effettuato
- Una cartella progetti con almeno due progetti di prova, senza dati importanti

## Compilare e provare

```sh
swift test        # test automatici, senza usare Claude
./scripts/dev.sh          # sviluppo: copia separata, riavviata a ogni salvataggio
./scripts/build.sh        # compila e installa l'app
```

`build.sh` chiude l'app in esecuzione: terminare prima le chat al lavoro. La copia di `dev.sh` ha preferenze proprie: negli scenari usare `local.claudeprojects.dev` al posto di `local.claudeprojects`.

## Scenari

Per provare i consensi, scegliere "Chiedi sempre" nella chat: una configurazione personale con modalità `auto` può approvare azioni senza chiedere.

| # | Passi | Risultato atteso | Copre |
|---|-------|------------------|-------|
| 1 | Rimuovere la scelta con `defaults delete local.claudeprojects terminal`, poi avviare una chat | Domanda con "App" preselezionata, una sola volta | FR-017 |
| 2 | Nuova chat in una cartella mai usata con Claude | Richiesta di fiducia prima dell'avvio | FR-011 |
| 3 | Chiedere di creare `prova.txt`, rifiutare; ripetere e approvare | Il file esiste solo dopo l'approvazione | SC-003, SC-005 |
| 4 | "Accetta le modifiche ai file", poi chiedere un'altra modifica | Nessuna richiesta per il file | FR-028 |
| 5 | "Pianificazione", poi chiedere una modifica | Piano da approvare, nessun file modificato prima | FR-028 |
| 6 | Chiedere un testo lungo e premere Esc, poi scrivere ancora | Il testo parziale resta e la chat risponde | FR-007 |
| 7 | Riprendere nell'app una chat del terminale e viceversa, anche con "Continua ultima" | Contesto intatto, chat corretta | SC-004 |
| 8 | Aprire l'elenco come popover, poi impostare la barra laterale | Comportamento descritto nel [contratto UI](./contracts/ui.md) | FR-035…040 |
| 9 | Avviare un lavoro in tre progetti e passare dall'uno all'altro | Indicatori corretti, nessun messaggio nella chat sbagliata | SC-007 |
| 10 | Passare a un'altra applicazione durante una risposta | Notifica entro 5 s; il clic apre quella chat | SC-009 |
| 11 | Passare al terminale incorporato, scrivere, tornare | Conversazione completa in entrambe le viste | SC-008 |
| 12 | Uscire dall'app con Claude al lavoro | Richiesta di conferma; dopo l'uscita nessun processo `claude` avviato dall'app resta attivo | FR-023 |
| 13 | Inserire `--bogus` nelle opzioni extra | Errore leggibile con rimando alle Impostazioni | FR-024 |
| 14 | Aprire una conversazione con oltre 500 messaggi | Ultimi messaggi entro 2 s, scorrimento fluido | SC-006 |
| 15 | Impostare Terminale, poi iTerm, e ripetere da ogni punto di avvio | Tutto funziona come prima della modifica | FR-016, FR-018 |
| 16 | Avviare l'app con `claude` non raggiungibile, per esempio rinominando temporaneamente il collegamento | Spiegazione chiara, nessuna chat vuota | FR-024 |
| 17 | Disconnettere la rete e inviare un messaggio, poi riconnettere | Errore nella chat, nuovo invio riuscito | FR-024 |
| 18 | Terminare da Monitoraggio Attività il processo `claude` di una chat | Interruzione segnalata, ripresa con contesto intatto | FR-024 |
| 19 | Rinominare la cartella di un progetto di prova e avviare una chat dalla barra dei menu prima dell'aggiornamento | Cartella segnalata come non disponibile | FR-024 |
| 20 | Negare le notifiche in Impostazioni di Sistema e ripetere lo scenario 10 | Chat e indicatori funzionano, le Impostazioni spiegano come riattivarle | FR-033 |
| 21 | Uscire dall'account con `claude auth logout`, avviare una chat, poi accedere di nuovo | Accesso proposto nel terminale, poi la chat funziona | FR-024 |
| 22 | Lasciare una chat pronta e non visibile oltre 30 minuti (in debug l'intervallo è riducibile), poi scrivere | Processo chiuso nell'attesa, contesto intatto alla ripresa | FR-042 |
| 23 | Chiudere la finestra con Claude al lavoro e riaprirla dalla barra dei menu | Il lavoro è proseguito | FR-021 |
| 24 | Inserire `--no-session-persistence` nelle opzioni extra | Opzione segnalata prima dell'avvio | FR-019 |
