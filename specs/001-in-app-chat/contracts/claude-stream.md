# Contract: app ↔ Claude Code

Osservato con la versione 2.1.358. Solo una parte è documentata ufficialmente (vedi [research.md](../research.md), R1). Un oggetto JSON per riga, UTF-8.

## Avvio

```text
claude -p --input-format stream-json --output-format stream-json --verbose
       --include-partial-messages --permission-prompt-tool stdio
       (--session-id <uuid> | --resume <uuid>) [opzioni extra]
```

Cartella di lavoro: il progetto. Ambiente: quello della shell di login. `--permission-mode` si passa solo se l'utente ha scelto una modalità per quella chat, o con `auto` se la sua configurazione non ne indica nessuna; in tal caso sostituisce quella eventualmente presente nelle opzioni extra.

## Dall'app a Claude

| Scopo | Messaggio |
|-------|-----------|
| Inizializzare | `{"type":"control_request","request_id":"…","request":{"subtype":"initialize"}}` |
| Inviare testo | `{"type":"user","message":{"role":"user","content":"…"},"parent_tool_use_id":null}` |
| Cambiare modalità | `control_request` con `{"subtype":"set_permission_mode","mode":"acceptEdits"}` |
| Interrompere | `control_request` con `{"subtype":"interrupt"}` |
| Chiudere | `interrupt`, poi fine di stdin; uscita attesa con codice 0. Senza `interrupt` Claude finisce prima il turno in corso |

Risposta a una richiesta di consenso:

```json
{"type":"control_response","response":{"subtype":"success","request_id":"…","response":{"behavior":"allow","updatedInput":{}}}}
```

| Scelta | Contenuto di `response.response` |
|--------|----------------------------------|
| Approva | `behavior: "allow"`, `updatedInput`: input ricevuto |
| Approva simili | come sopra, più `updatedPermissions`: suggerimenti con `destination: "session"`, senza `setMode` se c'è una regola |
| Rifiuta | `behavior: "deny"`, `message`: motivo |
| Risposta a una domanda | `allow`, con `updatedInput` = input ricevuto più `answers`: `{"<domanda>": "<etichetta>"}` |

## Da Claude all'app

| Messaggio | Uso |
|-----------|-----|
| `control_response` | esito di una richiesta dell'app, abbinato per `request_id`; quella di `initialize` contiene `current_permission_mode` e `claude_code_version` |
| `system` / `init` | id, modalità, versione; arriva a ogni turno, non solo all'avvio |
| `system` / `status` | se contiene `permissionMode`, aggiorna la modalità |
| `stream_event` | testo progressivo in `event.delta.text` quando `event.delta.type` è `text_delta` |
| `assistant` | blocchi completi `text`, `tool_use`, `thinking`; più messaggi possono avere lo stesso `message.id` |
| `user` | blocchi `tool_result`, collegati da `tool_use_id`, con `is_error` |
| `control_request` / `can_use_tool` | richiesta di consenso: `tool_name`, `input`, `permission_suggestions` |
| `result` | fine del turno |
| altro | ignorato |

`can_use_tool` ha due casi speciali: `AskUserQuestion` (domanda con opzioni) ed `ExitPlanMode` (approvazione del piano, testo in `input.plan`).

## Errori

| Situazione | Segnale |
|------------|---------|
| Turno fallito | `result` con `is_error: true`, anche se `subtype` è `success` |
| Turno interrotto dall'utente | `result` con `subtype: "error_during_execution"` dopo una richiesta `interrupt`: non è un errore da mostrare |
| Accesso mancante o scaduto | `assistant` con `error: "authentication_failed"`, poi `result` con `is_error: true` |
| Id già usato con `--session-id` | uscita con codice 1 |
| Conversazione inesistente | `result` con `is_error: true` subito dopo l'avvio |
| Opzione non valida | uscita con codice 1 e testo su stderr |
| Uscita inattesa | fine di stdout senza chiusura richiesta dall'app |

## Garanzie dell'app

- Mai due processi attivi sulla stessa conversazione.
- Nessuna approvazione senza una scelta dell'utente.
- stderr viene sempre letto, per non bloccare il processo.
- Messaggi o campi sconosciuti non interrompono la chat. Una `control_request` di tipo sconosciuto riceve una risposta di errore, così Claude non resta in attesa.
