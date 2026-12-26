# Contract: interfaccia Windows ↔ motore

Un oggetto JSON per riga, UTF-8, senza BOM. Richieste su stdin, risposte ed eventi su stdout, diagnostica su stderr. È un contratto interno: motore e interfaccia escono sempre insieme, quindi non serve compatibilità tra versioni diverse.

## Avvio e fine

1. L'interfaccia avvia il motore e invia `hello` con la propria versione.
2. Il motore risponde con versione, sistema e cartella utente. Se le versioni differiscono, l'interfaccia lo chiude e, in WSL, ricopia il programma.
3. Alla fine di stdin il motore chiude tutte le chat, termina i loro processi ed esce entro 5 secondi.

## Forma dei messaggi

```json
{"id": 7, "method": "chat.open", "params": {"path": "C:\\Progetti\\sito", "session": null}}
{"id": 7, "result": {"chat": "3f0c…", "rev": 1, "fields": {}, "items": []}}
{"id": 7, "error": {"code": "untrusted", "message": "Testo per l'utente"}}
{"event": "chat.changed", "params": {}}
```

- Ogni richiesta riceve una sola risposta. Le risposte possono arrivare in ordine diverso.
- Una richiesta sconosciuta riceve l'errore `unknownMethod`; un evento sconosciuto viene ignorato e registrato.
- I percorsi sono sempre quelli dell'ambiente del motore.
- `message` è già in italiano e si può mostrare.

## Richieste

| Metodo | Parametri → risultato |
|--------|-----------------------|
| `hello` | → `version`, `system`, `home`, `separator` |
| `configure` | `extraFlags`, `displayedChat` (o `null`), `foreground`, `limits: true` per avviare le letture dei limiti; solo i campi da cambiare |
| `claude.status` | → `installed`, `path`, `version`, `outdated`, `minimum` |
| `projects.scan` | `roots` → `count`, `latest`, `missingRoots`; una nuova richiesta annulla la precedente (`cancelled`) |
| `projects.rows` | `search`, `sort`, `favorites`, `collapsed`, `flat` → righe della barra laterale già in ordine, con livello e attività |
| `projects.create` | `name`, `root` → `path` |
| `chats.list` | `path` → chat con titolo, ultimo messaggio e data |
| `folder.trust` | `path`; registra la fiducia, dopo la conferma dell'utente |
| `terminal.command` | `path`, `session` o `pick` → programma, argomenti e cartella per un terminale esterno |
| `chat.open` | `path`, `session`, `title`, `acceptOutdated` → stato completo |
| `chat.snapshot`, `chat.show`, `chat.leave`, `chat.prepare` | stato completo; mostra; torna all'elenco; avvia in anticipo |
| `chat.close` | `confirmed`, se interrompe un lavoro |
| `chat.send`, `chat.interrupt` | `text`, `files`; interruzione |
| `chat.answer` | `request`, `decision` (`allow`, `allowSimilar`, `answer`, `deny`), `answers` |
| `chat.setMode`, `chat.setModel` | modalità di consenso e modello |
| `chat.perform` | `action` di un avviso: `retry`, `reopen`, `login` |
| `chat.loadOlder`, `chat.agent`, `chat.shellOutput`, `chat.stopTask` | messaggi precedenti, agenti, comandi in background |
| `chat.openTerminal`, `chat.closeTerminal`, `chat.terminalTitle`, `chat.terminalEnded` | terminale incorporato; il comando da avviare arriva con l'evento `chat.terminal` |
| `composer.search` | `chat`, `text`, `cursor` → elenco "/" filtrato |
| `code.tokens` | `language` o `path`, `text` → parti da colorare |
| `limits.read`, `limits.state` | nuova lettura; letture e previsione |
| `files.*` | `list`, `newFolder`, `newFile`, `rename`, `copy`, `move`; `delete` è definitiva e chiede `confirmed: true` |

Le conversioni di percorso per WSL (`paths.*`) si aggiungono con la fase 5.

Le richieste della vista Git si aggiungono con lo stesso schema quando la funzione esiste sul Mac.

## Eventi

| Evento | Contenuto |
|--------|-----------|
| `chats.changed` | chat aperte, chat visibile e attività di ogni progetto |
| `chat.changed` | solo i campi cambiati: stato, titolo, modalità, modello, contesto, richieste in attesa, attività |
| `chat.items` | elementi aggiunti o sostituiti per id, id rimossi, ordine se cambia |
| `chat.text` | testo da aggiungere in coda a un elemento |
| `chat.attention` | finita, attende l'utente, fallita: per notifiche e indicatori |
| `limits.changed` | nuove letture |
| `chat.terminal`, `chat.terminalStop` | programma, argomenti, cartella e ambiente del terminale incorporato; richiesta di chiuderlo |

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
- L'ambiente contenuto in `chat.terminal` può contenere segreti: non va scritto su disco né nei registri.
- I registri non contengono testo delle conversazioni.
