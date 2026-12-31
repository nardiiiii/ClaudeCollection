# Contratto: flusso delle novità

Dal Mac al telefono. Le azioni sono in [actions.md](./actions.md).

## Apertura

```http
GET /api/live?view=<vista>&project=<id>&chat=<id>&item=<id>&path=<percorso>&count=<n>&all=<0|1>&rows=<n>&overview=<versione> HTTP/1.1
Authorization: Bearer <chiave>
```

| `view` | Parametri | Che cosa segue |
|--------|-----------|----------------|
| `none` | - | solo gli elenchi |
| `project` | `project` | le chat del progetto |
| `chat` | `project`, `chat`, `count` | una conversazione |
| `agent` | `project`, `chat`, `item`, `count` | la conversazione di un agente (`item` è il suo elemento) |
| `shell` | `project`, `chat`, `item` | l'output di un comando in background |
| `files` | `project` | le cartelle del progetto |
| `file` | `project`, `path` | un file |
| `git` | `project`, `all`, `rows` | lo stato Git |

- `count`: quanti elementi della conversazione; 80 di default, da 1 a 20.000.
- `all`: 0 mostra solo il branch corrente; altrimenti tutti.
- `rows`: righe della cronologia Git; 200 di default, da 1 a 10.000.
- `overview`: versione degli elenchi già ricevuta.

| Risposta | Quando |
|----------|--------|
| 200, `text/event-stream`, senza `Content-Length` | flusso aperto |
| 401 | telefono non collegato |
| 404 | vista sconosciuta; progetto, chat o file non nell'elenco; `item` mancante per `agent` o `shell`; percorso non valido |
| 421 | `Host` diverso dall'indirizzo del portale |
| 503 | ci sono già 8 flussi e nessuno è dello stesso telefono |

Con 8 flussi aperti, quello più vecchio dello stesso telefono viene chiuso con `bye` `replaced`. `overview` è la versione degli elenchi già ricevuta: se è uguale, non viene rimandata.

## Formato

```text
event: <nome>
data: <JSON su una riga>

```

Una riga che comincia con `:` è un battito, ogni 5 secondi. Se un invio non avanza per 15 secondi, il flusso si chiude. La pagina ignora i nomi che non conosce.

## Eventi comuni

| Evento | Dati |
|--------|------|
| `hello` | `canWrite`, `boot` (cambia a ogni avvio dell'app), `now` (ora del Mac), `isWatched` (falso se la vista non si può sorvegliare) |
| `overview` | `version` e gli stessi dati di `/api/overview`: `accent`, `projects`, `rows`, `favorites`, `limits` |
| `access` | `canWrite`, quando cambia sul Mac |
| `gone` | la vista non esiste più: `reason` da mostrare |
| `bye` | `reason`: `revoked`, `replaced` o `disabled`. Dopo i primi due la pagina non riprova |

`hello` è sempre il primo. Le date sono millisecondi dall'epoca.

## Progetto

| Evento | Dati |
|--------|------|
| `chats` | `project`, `chats`: l'elenco completo, con `id`, `title`, `last`, `date`, `activity` (`working`, `waiting` o nullo) e `isOpen`. Le chat senza titolo non compaiono |

## Chat, agente, chat fuori dall'app

| Evento | Dati |
|--------|------|
| `chat.snapshot` | `fields`, `items`: gli ultimi `count` elementi. Per la chat aperta nell'app anche `chat` e `rev` |
| `chat.text` | `id`, `text` da aggiungere in fondo a quell'elemento (solo chat aperta nell'app) |
| `chat.items` | `set`, `removed`, `order` (nullo se non cambia) |
| `chat.changed` | `fields`: solo quelli cambiati |

Formato di campi ed elementi: quello di `specs/003-windows-port/contracts/engine.md`. Differenze:

- `isLive` è falso per una chat non aperta nell'app. I suoi `fields` sono solo `isLive`, `isBusy`, `hasOlder`, `latestChecklist`, `title`, `status` e `surface` (`chat`, o `terminal` se la chat è aperta nel terminale): mancano coda, consensi, modello e contesto;
- in una chat aperta, `fields.hasOlder` è vero se restano elementi più vecchi di `count`: per averli si riapre la vista con un `count` più alto, fino a 20.000. Non esiste una richiesta per i soli elementi precedenti;
- nella vista di un agente, i messaggi scritti da Claude hanno `kind` `instructions`;
- un testo (`result`, `details` o `code.text`) più lungo di 20.001 caratteri arriva fermo a 20.001 caratteri, senza un campo che lo dica: la pagina lo riconosce dalla lunghezza e chiede il testo intero con `GET /api/text`;
- `pending` contiene la richiesta intera, mai tagliata.

**Regola**: applicando gli eventi in ordine si ottiene lo stesso stato di una nuova `chat.snapshot`.

## Comando in background

`shell.output`: `title`, `command`, `status`, `outcome` e `canStop` sempre. `text`, `isAppend` e `start` solo se c'è testo nuovo; `isMissing` (con `text` vuoto) se il file dell'output non c'è più.

- con `isAppend` vero, `text` si aggiunge a quello già ricevuto a partire da `start`;
- altrimenti `text` sostituisce tutto l'output, e `start` è la posizione nel file in cui comincia.

## File

| Evento | Dati |
|--------|------|
| `files.changed` | `folders`: cartelle da rileggere, relative al progetto (`""` è la radice), in ordine; `all` se vanno rilette tutte (allora `folders` è vuoto); `names` se sono cambiati nomi di file o cartelle |
| `file.changed` | `version` nuova, oppure `isMissing: true` se il file non c'è più. Inviato solo se cambia |

I nomi nascosti non compaiono. Se cambia solo qualcosa di nascosto non parte alcun evento.

## Git

| Evento | Dati |
|--------|------|
| `git.snapshot` | `path`, `fields`, `rows` |
| `git.changed` | `path`, `fields` cambiati |
| `git.history` | `path`, `from`, `rows`: da quella riga in poi la cronologia è sostituita |
| `git.refreshed` | nessun dato: il Mac ha riletto il repository, quindi anche una differenza aperta va riletta |
| `git.transfer` | `kind` (`push` o `pull`), `isRunning`, `problem`; `kind` nullo quando non c'è nulla da mostrare |

Dettagli di commit e differenze si leggono con `/api/git` (parametri `commit`, `file`, `change`, `all`, `rows`); la pagina li richiede di nuovo dopo `git.changed`.

## Letture nuove o cambiate

| Richiesta | Risposta |
|-----------|----------|
| `GET /api/file?project&path&offset&version` | `offset` è un numero, o `end` per l'ultima parte. Con `version` diversa da quella attuale: 409. Risposta con `kind`: `text` (`text`, `firstLine`, `continuesLine`, `start`, `next` nullo alla fine, `size`, `version`); `none` (`text` con il motivo, per esempio file oltre 20 MB o non di testo, e `version`); `picture` (solo `version`; l'immagine si chiede con `GET /api/picture`). I Markdown fino a 1 MB arrivano interi |
| `GET /api/text?project&chat&item&key` | `key` è `result`, `details` o `code`; con `agent` l'elemento è nella conversazione di un agente. Risposta `{text}` |
| `GET /api/shell?project&chat&item&before` | `before` è la posizione in cui finisce la parte già ricevuta. Risposta `{text, start}` della parte precedente |

Ogni richiesta che non trova la chat, l'elemento o il file risponde 404.

`/api/messages` e la richiesta ogni quattro secondi vengono tolti.
