# Contratto: aggiunte tra app e Mac

Valgono [phone-link.md](../../010-ios-app/contracts/phone-link.md), [live-stream.md](../../009-phone-live/contracts/live-stream.md) e [actions.md](../../009-phone-live/contracts/actions.md). Qui ci sono solo le **aggiunte**: l'app 1.0.1 le ignora e continua a funzionare. `LinkProtocol` resta 1.

## `GET /api/mac`

Due campi in più, solo per chi ha una chiave valida:

```json
{"name": "Mac di casa", "features": ["openChats", "attention", "attachments", "projects", "composer", "download", "gitFetch", "push"]}
```

- Senza `openChats` e `attention` il Mac è troppo vecchio per la nuova app: "Aggiorna ClaudeCollection sul Mac".
- Le altre funzioni mancanti si nascondono, con la stessa spiegazione dove l'utente le cercherebbe.

## Evento `overview`

In più `openChats`, nell'ordine della barra laterale del Mac:

```json
{"id":"…","project":"…","title":"…","activity":"waiting","attention":{"id":"…","kind":"needsAnswer","date":1798800000000}}
```

`attention` è nullo se non c'è nulla da segnalare. `kind`: `needsAnswer`, `finished`, `failed`.

## Azioni nuove

Tutte passano da `PhoneActions.perform`, con identificativo, permesso di scrittura ed esito come le altre.

| Azione | Parametri | Regole |
|--------|-----------|--------|
| `chat.send` | in più `attachments` (identificativi) e `files` (percorsi relativi al progetto) | un identificativo ignoto o incompleto: `attachmentMissing`, il messaggio non parte. `files` passa da `PhoneContent.resolve`; un percorso assoluto è `notAllowed` |
| `chat.open` | come prima | avvia anche Claude Code se la chat era aperta senza il suo processo: solo allora si conoscono i comandi "/" |
| `chat.close` | `project`, `chat`, `confirmed` | se Claude lavora e manca `confirmed`: `needsConfirmation`. Già chiusa: riuscita |
| `chat.perform` | `action`: `retry` o `reopen` | ogni altra, `login` compreso, è `notAllowed`: si fa sul Mac. Se la chat non offre più quel rimedio: `changed` |
| `project.create` | `project` (la cartella che lo conterrà), `name` | solo in una cartella base o che contiene progetti. Nome già usato: `nameTaken`, e la fiducia non cambia. Risultato `{project}`, già attendibile |
| `project.rename` | `project`, `name`, `confirmed` | `needsConfirmation` avverte che le chat salvate non compariranno più. `busy` con chat aperte; `notAllowed` per le cartelle base e quelle che le contengono |
| `project.duplicate` | `project` | nome libero; `notAllowed` solo per le cartelle base, come sul Mac |
| `project.trash` | `project`, `confirmed` | sempre nel Cestino; stessi rifiuti di `project.rename` |
| `project.favorite` | `project`, `value` | vale anche sul Mac |

Il fetch su richiesta non ha un'azione sua: è "Fetch…" nei menu Git di `specs/013-git-actions` (`git.begin`, `git.perform`).

In `overview` ogni progetto ha in più `isRoot` (cartella base) e `isFixed` (cartella base o che ne contiene una: non si rinomina né si cestina).

## Letture nuove

| Richiesta | Risposta |
|-----------|----------|
| `GET /api/commands?project&chat` | i comandi "/" della chat, `{loading, commands}` nel formato di `composer.search`, con in più `aliases`; `loading` finché Claude Code non li ha detti. Annunciata da `commands` in `features`, con `chat.close` e `chat.perform`; il filtro lo fa l'app con `SlashSearch`. 404 se la chat non è aperta |
| `GET /api/download?project&path` | il file intero, con `Content-Length`. 404 per file nascosti o fuori dal progetto |

## Invio di un allegato

```http
POST /api/attachment?id=<32 cifre>&name=<nome>&size=<byte totali>&offset=<byte> HTTP/1.1
Content-Type: application/octet-stream
```

Corpo: un pezzo, al massimo 4 MB. Risposta: `{"received": <byte>}`.

- `offset` diverso da quanto già ricevuto: 409 con `received`, da cui riprendere. Ripetere l'ultimo pezzo non fa danni.
- 403 se il telefono non può scrivere, 413 oltre 50 MB o oltre 500 MB in attesa, 507 se il disco non basta. Questi controlli avvengono **prima** di leggere il corpo.
- Il nome serve solo a chiamare il file: barre, caratteri di controllo, virgolette e un punto iniziale si tolgono.

Il limite di 400 KB resta per ogni altra richiesta. Invii e scaricamenti si chiudono dopo 60 secondi senza progressi.

## Registrazione per le notifiche

`POST /api/push`, permessa anche in sola lettura perché non cambia nulla del lavoro dell'utente:

```json
{"isOn": true, "token": "<esadecimale>", "topic": "local.claudeprojects.ios.ABCDE12345", "environment": "development", "key": "<32 byte, base64>"}
```

Risposta `{"link": "…", "state": "ready"}`; `state` può essere anche `noKey` (manca la chiave sul Mac) o `refused` con `reason`. Con `isOn` falso il Mac cancella tutto.

## Garanzie

- Nessuna richiesta nuova accetta percorsi assoluti.
- Non esistono richieste per accesso completo, fiducia verso una cartella esistente, terminale, impostazioni del Mac o altri telefoni.
- Il Mac non riceve mai notizie sugli altri Mac.
