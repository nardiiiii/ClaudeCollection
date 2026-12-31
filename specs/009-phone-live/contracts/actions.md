# Contratto: azioni

Dal telefono al Mac.

## Richiesta

```http
POST /api/action HTTP/1.1
Authorization: Bearer <chiave>
Content-Type: application/json

{"id":"<32 cifre esadecimali>","name":"chat.send","params":{"project":"…","chat":"…","text":"…"}}
```

Controlli, in quest'ordine: `Host`, chiave, `Content-Type` JSON, permesso di scrittura, identificativo e nome, poi i parametri. Il corpo può arrivare a 400 KB. Il permesso si controlla di nuovo subito prima di eseguire (`readOnly` se è stato tolto nel frattempo).

Un identificativo già usato da questo telefono non viene rieseguito: arriva l'esito di allora (o `running`). Se appartiene a un altro telefono, 404.

## Risposta

| Stato HTTP | Corpo | Significato |
|------------|-------|-------------|
| 200 | `{"state":"done","result":{…}}` | riuscita; `result` è `{}` se l'azione non restituisce nulla |
| 200 | `{"state":"refused","code":"…","message":"…"}` | rifiutata; `message` è per l'utente |
| 400 | - | JSON non valido, `id` che non è di 32 cifre esadecimali, o nome mancante |
| 401 | - | telefono non collegato |
| 403 | - | telefono in sola lettura |
| 405 | - | metodo diverso da GET e POST |
| 413 | - | corpo oltre 400 KB |
| 415 | - | `Content-Type` non JSON |
| 421 | - | `Host` diverso dall'indirizzo del portale |

Codici di `refused`: `invalidRequest` (parametro mancante o non valido, con il nome nel messaggio), `unknownMethod` (nome non previsto), `unknownProject` (progetto non più nell'elenco), `unknownChat` (chat non nell'elenco; per le azioni su una chat aperta, anche chat non più aperta sul Mac), `readOnly`, `modeNotAllowed`, `inUse`, `staleRequest`, `busy`, `terminalOnly`, `needsConfirmation`, `notAllowed`, `changed`, `nameTaken`, `invalidName`, `untrusted`, `claudeOutdated`, `claudeMissing`, `invalidOptions`, `folderMissing`, `failed`.

`GET /api/action?id=…` restituisce lo stesso corpo oppure:

- `running`: ancora in corso;
- `unknown`: non arrivata. Da quel momento l'identificativo è annullato, anche per una richiesta tardiva;
- `interrupted`: l'app si è chiusa mentre la eseguiva; da controllare sul Mac. Dopo la riapertura dell'app, un'azione riuscita dà `done` con `result: {}`, una rifiutata `refused` con `failed`.

Un identificativo malformato dà 400, uno di un altro telefono 404. La pagina chiede l'esito se la risposta non arriva entro 15 secondi e non ripete mai da sola un'azione.

## Chat

`project` è sempre richiesto. Se c'è `chat`, dev'essere nell'elenco, altrimenti `unknownChat`.

| Azione | Parametri | Regole |
|--------|-----------|--------|
| `chat.open` | `project`, `chat` facoltativo, `confirmed` | nuova (senza `chat`) o ripresa; se la chat è già aperta sul Mac la restituisce; non cambia la chat mostrata sul Mac. `inUse` se è stata usata da poco fuori dall'app e manca `confirmed`. Risultato `{chat}` |
| `chat.send` | `text`, `project`, `chat`, `confirmed` | su una chat salvata apre prima la chat, con le regole di `chat.open`. In coda se Claude lavora; `busy` se la chat non può ricevere. `terminalOnly` se il testo è uno dei comandi che funzionano solo nel terminale. Risultato `{chat}` |
| `chat.unqueue`, `chat.sendQueued` | `message` | solo chat aperta sul Mac |
| `chat.interrupt` | - | solo chat aperta; la coda resta in attesa |
| `chat.answer` | `request`, `decision`, `answers` | solo chat aperta. `decision`: `allow`, `allowSimilar` (solo se offerto, altrimenti `invalidRequest`), `answer` (con `answers`, un oggetto di testi), `deny`. `staleRequest` se la richiesta non è più in attesa. `busy` ("Preparo le differenze…") per `allow` e `allowSimilar` finché le differenze non sono pronte |
| `chat.setMode` | `mode`: `default`, `acceptEdits`, `auto`, `plan` | solo chat aperta. `manual` vale come `default`. Ogni altro valore, compreso quello di accesso completo, è rifiutato con `modeNotAllowed` |
| `chat.setModel` | `model` | solo chat aperta; solo tra i valori offerti da Claude Code, altrimenti `invalidRequest` |
| `chat.stopTask` | `item` | solo chat aperta; `item` è un comando in background. `failed` se Claude Code non lo interrompe |
| `chat.rename` | `chat`, `title` | anche per una chat non aperta. Risultato `{title}` |

Le altre azioni di chat danno `{}`.

Rifiuti all'apertura: `untrusted` e `claudeOutdated` si risolvono solo sul Mac; `claudeMissing`, `invalidOptions` e `folderMissing` anche altrove.

Non disponibili: terminale incorporato, allegati, accesso completo, chiusura delle chat.

## File

Percorsi relativi al progetto; `""` è la cartella del progetto. Rifiuto `notAllowed` per elementi nascosti, fuori dal progetto o link che portano fuori. Il `path` non può essere la cartella del progetto; `folder` sì. Un nome che inizia con un punto è `notAllowed`; un nome non valido è `invalidName`.

| Azione | Parametri | Regole |
|--------|-----------|--------|
| `file.create` | `folder`, `name`, `isFolder` facoltativo | nome già usato: ne riceve uno libero |
| `file.rename` | `path`, `name`, `version` | altro elemento con quel nome: `nameTaken` |
| `file.duplicate` | `path` | copia con nome libero; non controlla `version` |
| `file.move` | `path`, `folder`, `version` | nome libero; stessa cartella: nessuna modifica; dentro sé stessa: `notAllowed` |
| `file.trash` | `path`, `version`, `confirmed` | sempre nel Cestino; senza `confirmed`: `needsConfirmation` |

Per rename, move e trash: `changed` se `version` non corrisponde più o l'elemento non c'è; `busy` se c'è una chat aperta in quella cartella o se è una delle cartelle scelte nelle impostazioni del Mac.

`result.path` è il percorso finale, tranne per `file.trash`, che dà `{}`.

## Git

| Azione | Parametri | Regole |
|--------|-----------|--------|
| `git.push`, `git.pull` | `project`, `branch`, `confirmed` | senza `confirmed`: `needsConfirmation`; `changed` se il branch corrente non è più `branch`; `busy` se un trasferimento è in corso; `failed` se Git non parte |
| `git.dismissTransfer` | `project` | chiude il messaggio di errore; `{}` |

La risposta `done` significa "avviato"; l'esito arriva con `git.transfer`. Il pull avanza soltanto e il push non è mai forzato.
