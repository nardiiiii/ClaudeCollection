# Contract: interfaccia Windows ↔ motore

Un oggetto JSON per riga, UTF-8, senza BOM. Richieste su stdin, risposte ed eventi su stdout, diagnostica su stderr. È un contratto interno: motore e interfaccia escono sempre insieme, quindi non serve compatibilità tra versioni diverse.

## Avvio e fine

1. L'interfaccia avvia il motore e invia `hello` con la propria versione.
2. Il motore risponde con versione, sistema e cartella utente. Se le versioni differiscono, l'interfaccia lo chiude e, in WSL, ricopia il programma.
3. Alla fine di stdin il motore chiude tutte le chat, termina i loro processi ed esce entro 5 secondi.

## Forma dei messaggi

```json
{"id": 7, "method": "chat.open", "params": {"path": "C:\\Progetti\\sito", "session": null}}
{"id": 7, "result": {"chat": "3f0c…"}}
{"id": 7, "error": {"code": "untrusted", "message": "Testo per l'utente"}}
{"event": "chat.changed", "params": {}}
```

- Ogni richiesta riceve una sola risposta. Le risposte possono arrivare in ordine diverso.
- Una richiesta sconosciuta riceve l'errore `unknownMethod`; un evento sconosciuto viene ignorato e registrato.
- I percorsi sono sempre quelli dell'ambiente del motore.
- `message` è già in italiano e si può mostrare.

## Richieste

| Metodo | Scopo |
|--------|-------|
| `hello`, `configure` | versione; opzioni extra, cartelle base, finestra in primo piano |
| `projects.scan` | progetti sotto le cartelle base; una nuova richiesta annulla la precedente |
| `chats.list` | chat di una cartella, con titolo e ultimo messaggio |
| `claude.status` | percorso, versione, ragione per cui manca |
| `folder.trust` | registra la fiducia, dopo la conferma dell'utente |
| `chat.open`, `chat.close`, `chat.prepare` | apre, chiude, avvia in anticipo |
| `chat.send`, `chat.interrupt` | testo e allegati; interruzione |
| `chat.answer` | risposta a una richiesta: `allow`, `allowSimilar`, `deny`, risposte alle domande |
| `chat.setMode`, `chat.setModel` | modalità di consenso e modello |
| `chat.loadOlder`, `chat.agent`, `chat.shellOutput`, `chat.stopTask` | messaggi precedenti, agenti, comandi in background |
| `chat.terminalCommand` | ferma il processo della chat e restituisce programma, argomenti, cartella e ambiente per il terminale |
| `chat.terminalEnded` | il terminale è uscito: la chat rilegge la conversazione |
| `composer.search` | elenco "/" filtrato |
| `code.tokens` | parti da colorare di un testo |
| `limits.read`, `limits.forecast` | letture e previsione |
| `files.*` | elenco, nuova cartella, rinomina, copia, spostamento, eliminazione definitiva solo con `confirmed: true` |
| `paths.fromWindows`, `paths.toWindows` | conversione, solo in WSL |

Le richieste della vista Git si aggiungono con lo stesso schema quando la funzione esiste sul Mac.

## Eventi

| Evento | Contenuto |
|--------|-----------|
| `projects.changed` | elenco completo dei progetti |
| `chat.changed` | solo i campi cambiati: stato, titolo, modalità, modello, contesto, richieste in attesa, attività |
| `chat.items` | elementi aggiunti o sostituiti per id, id rimossi, ordine se cambia |
| `chat.text` | testo da aggiungere in coda a un elemento |
| `chat.attention` | finita, attende l'utente, fallita: per notifiche e indicatori |
| `limits.changed` | nuove letture |

Regole:

- Ogni evento di una chat porta un numero `rev` crescente. Se ne manca uno, l'interfaccia chiede `chat.snapshot`, che restituisce lo stato completo.
- Applicare gli eventi in ordine dà lo stesso stato di `chat.snapshot`. È la regola principale da provare nei test.
- Gli eventi della stessa chat si raggruppano, al massimo 30 al secondo. Richieste di consenso e fine turno partono subito.
- Le immagini viaggiano come percorso di file, mai dentro il messaggio.

## Errori

| Codice | Significato |
|--------|-------------|
| `claudeMissing`, `claudeOutdated` | Claude Code assente o troppo vecchio |
| `folderMissing`, `untrusted` | cartella non trovata o non ancora fidata |
| `invalidOptions` | opzioni extra non utilizzabili |
| `staleRequest` | consenso già risolto o annullato: non viene eseguito nulla |
| `nameTaken`, `invalidName`, `fileInUse`, `trashUnavailable` | operazioni sui file |
| `busy` | l'azione interromperebbe un lavoro: serve la conferma dell'utente |

## Garanzie di sicurezza

- `chat.answer` vale solo per l'id di una richiesta ancora in attesa e solo dopo un gesto sul controllo nativo. La pagina web non può inviarla.
- Il motore non apre porte di rete.
- L'ambiente restituito da `chat.terminalCommand` può contenere segreti: non va scritto su disco né nei registri.
- I registri non contengono testo delle conversazioni.
