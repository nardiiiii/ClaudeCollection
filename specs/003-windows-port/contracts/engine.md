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
| `hello` | → `version`, `system`, `home`, `separator`, `generatedFolders` (nomi delle cartelle il cui contenuto non si cerca e non aggiorna la vista File) |
| `configure` | `extraFlags`, `displayedChat` (o `null`), `foreground`, `limits: true` per avviare le letture dei limiti, `timeZone` (nome IANA, "Europe/Rome"), perché Foundation non riconosce il fuso di un Windows non in inglese; solo i campi da cambiare |
| `claude.status` | → `installed`, `path`, `version`, `outdated`, `minimum` |
| `projects.scan` | `roots` → `count`, `latest`, `missingRoots`; una nuova richiesta annulla la precedente (`cancelled`) |
| `projects.rows` | `search`, `sort`, `favorites`, `collapsed`, `flat` → righe della barra laterale già in ordine, con livello e attività; le chat aperte stanno subito sotto la loro cartella ([contratto](../../006-sidebar-sessions/contracts/projects-rows.md)) |
| `projects.info` | `path` → la riga del progetto, anche se la barra laterale non la mostra, con `root` e `inside` (quanti progetti contiene); `unknownProject` se non è nell'elenco |
| `projects.recent` | → `projects`: gli ultimi 10 con attività, ognuno con `path`, `name` e le ultime 8 chat (`id`, `title` o `null` se non ancora letta, `date`); per il menu dell'area di notifica |
| `projects.create` | `name`, `root` → `path` |
| `chats.list` | `path` → chat con titolo, ultimo messaggio e data |
| `chats.rename` | `path`, `session`, `title` → `title` come è stato salvato; vale per le chat aperte e per quelle salvate |
| `folder.trust` | `path`; registra la fiducia, dopo la conferma dell'utente |
| `terminal.command` | `path`, `session` o `pick` → programma, argomenti e cartella per un terminale esterno |
| `chat.open` | `path`, `session`, `title`, `acceptOutdated` → stato completo |
| `chat.snapshot`, `chat.show`, `chat.leave`, `chat.prepare` | stato completo; mostra; torna all'elenco; avvia in anticipo |
| `chat.close` | `confirmed`, se interrompe un lavoro |
| `chat.send`, `chat.interrupt` | `text`, `files`, in coda se `canQueue`; interruzione |
| `chat.unqueue`, `chat.sendQueued` | `message`: toglie dalla coda; fa leggere subito, anche interrompendo la risposta |
| `chat.answer` | `request`, `decision` (`allow`, `allowSimilar`, `answer`, `deny`), `answers` |
| `chat.setMode`, `chat.setModel` | modalità di consenso e modello |
| `chat.perform` | `action` di un avviso: `retry`, `reopen`, `login` |
| `chat.loadOlder`, `chat.agent`, `chat.shellOutput`, `chat.stopTask` | messaggi precedenti, agenti, comandi in background |
| `chat.openTerminal`, `chat.closeTerminal`, `chat.terminalTitle`, `chat.terminalEnded` | terminale incorporato; il comando da avviare arriva con l'evento `chat.terminal`. `chat.terminalEnded` è dovuta a ogni `chat.terminalStop`, anche per una chat già chiusa o un terminale mai partito |
| `composer.search` | `chat`, `text`, `cursor` → elenco "/" filtrato, con `loading` finché i comandi non sono noti; `exact` è il comando già scritto per intero, o nullo |
| `code.tokens` | `language` o `path`, `text` → parti da colorare |
| `limits.read` | nuova lettura; `availableAt` ("14:35") se è troppo presto, altrimenti nullo |
| `limits.state` | stato dei limiti, sotto; `limits.changed` porta lo stesso oggetto |
| `limits.setHours` | `days` (1 = domenica … 7), `start`, `end` in minuti dalla mezzanotte: le ore attive |
| `files.*` | `list`, `search` (al massimo 500 risultati, da un elenco dei nomi in memoria; `reread: false` se nessun nome è cambiato dall'ultima ricerca, altrimenti l'elenco si rilegge), `newFolder`, `newFile`, `rename`, `copy`, `move`; `delete` è definitiva e chiede `confirmed: true` |

Le conversioni di percorso per WSL (`paths.*`) si aggiungono con la fase 5.

### Vista Git

Il motore legge soltanto, salvo `git.perform`, `git.push`, `git.pull` e il `git fetch` che fa da solo ogni minuto, con le regole di `specs/004-git-view/contracts/git-commands.md`, e tiene aggiornato un solo progetto, finché la vista è sullo schermo.

| Metodo | Parametri → risultato |
|--------|-----------------------|
| `git.show` | `path` → `path`, `fields` con tutti i campi, `rows` con tutta la cronologia letta |
| `git.hide` | `path`; smette di aggiornare |
| `git.filesChanged` | rilegge senza chiedere al remote; lo manda l'interfaccia, che osserva `repository.root` e `gitFolders` |
| `git.follow` | `value`: falso mentre la finestra è nascosta, e allora il motore non controlla né disco né remote |
| `git.refresh` | rilegge e chiede al remote; lo fanno da soli anche `projects.scan` e la fine di un turno di Claude nello stesso repository |
| `git.select` | `commit`, `change` o `file`: id, o `null` |
| `git.setAllBranches` | `value` |
| `git.setRemoteBranches` | `value` |
| `git.setFilter` | `ids` dei soli branch da mostrare; vuoto per tutti |
| `git.find` | `text`, `backwards`, `staying` (resta sul passo scelto se corrisponde) → `place`, `count`; sceglie il passo trovato |
| `git.endComparison` | torna al commit scelto |
| `git.menu` | `step`, `file`, `operation`, oppure niente per il repository → `items`: `kind` (`action`, `submenu`, `divider`), `title`, `symbol`, `isDestructive`, `items`, `action` |
| `git.begin` | `action`, com'era nel menu → `form` (`title`, `text`, `confirm`, `isDestructive`, `head`, `fields`) oppure `outcome` |
| `git.perform` | `action`, `values` (testo per ogni campo), `head` del modulo → `outcome`; può durare minuti |
| `git.older` | altri commit, se `history.hasOlder` |
| `git.push`, `git.pull` | invia o riceve i commit, solo dopo un clic; rispondono subito e l'esito arriva in `transfer` |
| `git.dismissTransfer` | l'utente ha letto perché l'invio o la ricezione non è riuscita |

Campi: `phase` (`loading`, `ready`, `unavailable`), `error`, `problem`, `remoteProblem` (perché il remote non si è potuto controllare), `repository`, `gitFolders`, `isInside`, `head`, `upstream`, `transfer` (nullo, oppure `kind`, `push` o `pull`, e `problem`, nullo finché è in corso), `operation`, `action` (titolo di quella in corso, o nullo), `allBranches`, `remoteBranches`, `branchFilter`, `branches`, `reveal` (sale quando l'elenco deve mostrare il passo scelto), `fileCount`, `changes`, `selectedChange`, `changeContent`, `history`, `selectedCommit`, `commit`, `commitProblem`, `selectedFile`, `fileContent`. `outcome.kind`: `none`, `copy`, `open`, `reveal`, `message`, `terminal`. `commit.comparedWith` non è nullo in un confronto. Le modifiche non ancora in un commit sono la prima riga, con id `uncommitted`.

Le linee del grafo (`incoming`, `outgoing`) sono numeri a gruppi di tre: colonna di partenza, colonna di arrivo, colore. Le righe dei file nuovi si contano solo per i primi 200.

## Eventi

| Evento | Contenuto |
|--------|-----------|
| `chats.changed` | chat aperte, chat visibile e attività di ogni progetto |
| `chat.changed` | solo i campi cambiati: stato, titolo, modalità, modello, contesto, richieste in attesa, attività, `clawd` (che cosa recita Clawd: `specs/005-clawd`) |
| `chat.items` | elementi aggiunti o sostituiti per id, id rimossi, ordine se cambia |
| `chat.text` | testo da aggiungere in coda a un elemento |
| `chat.attention` | finita, attende l'utente, fallita: per notifiche e indicatori |
| `limits.changed` | nuove letture |
| `git.changed` | `path` e solo i campi cambiati |
| `git.history` | `path`, `from`, `rows`: le righe da `from` in poi sostituiscono quelle precedenti |
| `chat.terminal`, `chat.terminalStop` | programma, argomenti, cartella e ambiente del terminale incorporato; richiesta di chiuderlo |

Tra i campi di una chat: `isInterrupting`; `canQueue` e `queue`, i messaggi in coda con `id`, `text` e `isRequested` (già chiesto "Invia subito"); `suggestion`, il probabile prossimo messaggio, o nullo; `mode` e `modes` con `symbol` (nome del simbolo) e `isConfigured` (modalità scelta nelle impostazioni di Claude Code, non selezionabile nell'app); `context.model`; `tasks`, agenti e comandi, con `status` ("al lavoro, 3 azioni").

Regole:

- Ogni evento di una chat porta un numero `rev` crescente. Se ne manca uno, l'interfaccia chiede `chat.snapshot`, che restituisce lo stato completo.
- Applicare gli eventi in ordine dà lo stesso stato di `chat.snapshot`. È la regola principale da provare nei test.
- Gli eventi della stessa chat si raggruppano, al massimo 30 al secondo. Richieste di consenso e fine turno partono subito.
- Le immagini viaggiano come percorso di file, mai dentro il messaggio.

## Modifiche ai file

Ogni riga di `hunks` è `[segno, numero vecchio, numero nuovo, testo]`, più un quinto elemento `[[inizio, lunghezza]]` solo se una parte della riga è cambiata. Le posizioni contano unità UTF-16, come C# e JavaScript.

## Limiti

Tutte le date sono millisecondi dal 1970. Testi e calcoli arrivano pronti: l'interfaccia disegna soltanto.

| Campo | Contenuto |
|-------|-----------|
| `isUpdating`, `isAvailable` | lettura in corso; falso se l'account non ha limiti di abbonamento |
| `critical` | posizione in `windows` del limite da mostrare nel riquadro, o nullo |
| `age` | "2 min fa": l'età della lettura più recente, o vuoto |
| `hours` | `{days, start, end}` |
| `windows` | sempre due: settimana, poi 5 ore |
| `chart` | grafico della settimana, o nullo senza letture |

Ogni voce di `windows`: `name`, `status` (`waiting`, `fresh`, `stale`, `unavailable`), `words` (le poche parole del riquadro), `spoken` (suggerimento completo) e, solo con una lettura:

- `used`, `even`, `projected`: numeri da 0 a 100 (`projected` può superarlo); `percent`: "42%"; `state`: `ok`, `tight`, `over`, `out`; `isOld`;
- `burst`: "3%/h" o nullo; `one`, `two`: le due righe del verdetto; `pace`: "12 sopra il ritmo"; `reset`: "si azzera dom 12:00"; `age`;
- `bar`: testo dentro la barra, o vuoto; `isDry`: se il testo dice quando finisce;
- `ticks`: `[{from, to, label, isNow}]`, giorni o ore, con `from` e `to` da 0 a 1 lungo la barra.

`chart`: `start`, `end`, `now`, `runsOut` (o nullo), `used`, `state`, `isOld`, `hasBreaks`, `isAhead`; `spans` `[[da, a]]` le ore attive; `even`, `usedLine`, `projection` (anche vuota) `[[data, valore]]`; `burst` due punti o nullo; `days` `[{from, to, label}]` con date; `names` `{even, projection, without}`, gli ultimi due nulli se non servono.

## Agenti e comandi in background

- `chat.agent` (`item`, `minimum`, `size`): `title`, `type`, `status` ("al lavoro, 3 azioni"), `outcome`, poi `unchanged: true` se il file ha ancora la grandezza `size`, altrimenti `size`, `hasMore`, `items`, `latestChecklist`. Un elemento può avere `kind: "instructions"` con `text`: ciò che Claude ha scritto all'agente.
- `chat.shellOutput` (`item`, `size`): `title`, `status`, `outcome`, `command`, `canStop`, poi `unchanged: true`, oppure `missing: true`, oppure `text`, `isCut`, `size`.

## Errori

| Codice | Significato |
|--------|-------------|
| `claudeMissing`, `claudeOutdated` | Claude Code assente o troppo vecchio |
| `folderMissing`, `untrusted` | cartella non trovata o non ancora fidata |
| `invalidOptions` | opzioni extra non utilizzabili |
| `staleRequest` | consenso già risolto o annullato: non viene eseguito nulla |
| `nameTaken`, `invalidName`, `fileInUse`, `trashUnavailable` | operazioni sui file |
| `busy` | l'azione interromperebbe un lavoro: serve la conferma dell'utente |
| `terminalOnly` | il comando "/" funziona solo nel terminale incorporato |

## Garanzie di sicurezza

- `chat.answer` vale solo per l'id di una richiesta ancora in attesa e solo dopo un gesto sul controllo nativo. La pagina web non può inviarla.
- Il motore non apre porte di rete.
- L'ambiente contenuto in `chat.terminal` può contenere segreti: non va scritto su disco né nei registri.
- I registri non contengono testo delle conversazioni.
