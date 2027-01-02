# Contract: app ↔ Claude Code (aggiunte)

Completa [claude-stream.md di 001](../../001-in-app-chat/contracts/claude-stream.md). Osservato con la versione 2.1.358, salvo dove indicato. Queste richieste non sono documentate ufficialmente: ognuna può mancare e nessun errore deve interrompere la chat.

## Avvio

Alle opzioni della chat si aggiunge `--replay-user-messages`: Claude Code ripete i messaggi ricevuti, con lo stesso `uuid` e `isReplay: true`. Serve a riconoscere i messaggi arrivati da un altro dispositivo.

## Dall'app a Claude

Tutte `control_request`, abbinate alla risposta per `request_id`.

| Scopo | `request` | Risposta |
|-------|-----------|----------|
| Limiti | `{"subtype":"get_usage","skip_behaviors":true}` | `subscription_type`, `rate_limits_available`, `rate_limits` (anche `null`) |
| Contesto | `{"subtype":"get_context_usage","detail":"summary"}` | `totalTokens`, `maxTokens`, `autoWindowAhead`, `model`. La capienza è il minore tra `maxTokens` e `autoWindowAhead`; `percentage` non va usata, perché ignora il secondo |
| Modello | `{"subtype":"set_model","model":"<value>"}` | `model`, il nome completo di quello in uso; errore se non esiste. Vale anche `default` |
| Attiva controllo remoto | `{"subtype":"remote_control","enabled":true,"name":"<titolo>"}` | `session_url`, `bridge_epoch` |
| Disattiva | `{"subtype":"remote_control","enabled":false}` | esito |

I messaggi dell'utente portano un `uuid` scelto dall'app. Un comando "/" si invia come messaggio normale, compreso `/compact`.

## Da Claude all'app

| Messaggio | Uso |
|-----------|-----|
| risposta a `initialize`: `commands` | elenco "/": `name`, `description`, `argumentHint`, `aliases`, `source`, `builtin` |
| risposta a `initialize`: `models` | modelli disponibili: `value`, `resolvedModel`, `displayName`, `overflow` (modelli meno recenti) |
| risposta a `initialize`: `account`, `remote_control_available` | account delle letture; disponibilità del controllo remoto |
| `system` / `commands_changed` | sostituisce l'elenco "/" |
| `system` / `init`: `terminal_slash_commands` | comandi solo da terminale; arriva dal primo turno |
| `system` / `status`: `status` | `requesting`, `compacting` o `null` |
| `system` / `compact_boundary` | conversazione compattata |
| `system` / `task_started`, `task_progress`, `task_updated`, `task_notification` | vita di un agente: `task_id`, `tool_use_id`, `usage.tool_uses`, `status` (`completed`, `failed`, `stopped`) o `patch.status` (anche `killed`). Arrivano anche per i comandi, pure in primo piano: che uno sia in background lo dice il suo risultato |
| `system` / `bridge_state` | controllo remoto: `state` (`ready`, `connected`, `failed`, `policy_disabled`), `bridge_epoch` |
| `stream_event` / `content_block_start` | fase: `content_block.type` è `thinking`, `text` o `tool_use` |
| `rate_limit_event` | `rate_limit_info.unifiedWindows.five_hour` e `.seven_day`: `utilization` da 0 a 1, `resetsAt` in secondi |
| `user` con `tool_use_result` | esito strutturato di un'azione, vedi sotto |
| `user` con `isReplay` | messaggio ripetuto; se l'`uuid` non è dell'app, viene da un altro dispositivo |
| `assistant` con `model: "<synthetic>"` | testo prodotto da Claude Code, come l'esito di un comando "/" |
| `control_cancel_request` | richiesta già risolta altrove |

In `rate_limits` di `get_usage` le percentuali vanno invece da 0 a 100 (`utilization`) e gli orari sono in formato ISO 8601 (`resets_at`), nelle finestre `five_hour` e `seven_day`. Formato osservato in una risposta reale.

### Modifiche ai file

Un'azione rifiutata non è un errore: nel flusso lo dice `tool_result_meta[].non_execution_kind`, nella cronologia salvata `toolDenialKind`. Valgono come rifiuto `user-rejected`, `permission-rule`, `automode-blocked` e `automode-unavailable`; non `interrupted` e `cancelled`.

`tool_use_result` nel flusso, `toolUseResult` nella cronologia salvata:

| Campo | Significato |
|-------|-------------|
| `type` | `create` o `update` per `Write`; assente per `Edit` |
| `filePath` | percorso |
| `structuredPatch` | elenco di `{oldStart, oldLines, newStart, newLines, lines}`; ogni riga inizia con spazio, `+` o `-` |
| `content` | testo del file, per `create`, dove `structuredPatch` è vuoto |

`originalFile` può essere molto grande e non va conservato.

### Contenuti nei risultati

Campi di `tool_use_result` (`toolUseResult` nella cronologia) che l'app mostra; ognuno può mancare.

| Azione | Campi |
|--------|-------|
| `Read` | `file.filePath`, `file.content`, `file.startLine` |
| `WebSearch` | `results[].content[]` con `title` e `url`; `results` contiene anche testo |
| `AskUserQuestion` | `questions[].question`, `answers` (domanda → risposta) |
| `SendUserFile` | `attachments[].path`, `caption` |
| `Bash` | `persistedOutputPath` e `stdout` per un output troppo lungo; `backgroundTaskId` e `backgroundOutputPath` se il comando prosegue in background, anche dopo un timeout |
| `Monitor` | `taskId`, `timeoutMs`; non dice dove si trova l'output |

Le immagini sono blocchi `image` con `source.type: "base64"`, nei risultati e nei messaggi dell'utente. I blocchi `thinking` sono spesso vuoti: dipende dal modello.

### Altri messaggi

- `system` / `api_retry`: `attempt`, `max_retries`. Ricavato dall'app Claude, non ancora osservato dal vivo.
- `system` / `informational`, `away_summary`, `local_command`: testo in `content`. L'ultimo si legge solo dalla cronologia.
- Un messaggio letto a metà di una risposta è salvato solo come `attachment` / `queued_command`, con `commandMode: "prompt"`. `origin.kind` è `"human"`, oppure manca per quelli inviati da questa app.

### Messaggi in coda

Osservato con la versione 2.1.358 e un servizio simulato. `system` / `init` contiene `msg_lifecycle_v1` in `capabilities` se la versione lo prevede; senza, l'app tiene i messaggi per sé fino alla fine del turno.

Un messaggio `user` inviato durante un turno, con un `uuid`, viene letto dopo l'azione in corso, nello stesso turno. Se non ci sono altre azioni apre un turno nuovo, subito dopo `result`, insieme agli altri in coda.

| Messaggio | Uso |
|-----------|-----|
| `command_lifecycle`: `command_uuid`, `state` | `queued`, `started` (letto), `completed`, `cancelled` |
| `{"subtype":"interrupt","send_now":true,"message_uuid":"…"}` | lo fa leggere subito: di solito ferma il turno (`send_now: "stopped"`), annullando anche una richiesta di consenso aperta. Le versioni che non lo conoscono interrompono e basta, con lo stesso effetto |
| `{"subtype":"cancel_async_message","message_uuid":"…"}` | lo toglie dalla coda; risponde `cancelled`, falso se è già stato letto |
| `{"subtype":"interrupt","cancel_queued":true}` | interrompe e svuota la coda. Serve a "Interrompi" e alla chiusura: un `interrupt` semplice farebbe partire il messaggio successivo |

### Suggerimenti

La richiesta `initialize` porta `"promptSuggestions": true`. Uno o due secondi dopo `result` può arrivare `{"type":"prompt_suggestion","suggestion":"…"}`: il probabile prossimo messaggio dell'utente. Si usa questo campo e non l'opzione di avvio `--prompt-suggestions`, che una versione vecchia rifiuterebbe.

Claude Code lo salta in vari casi: cache fredda (osservato: quando l'ultima risposta ha più di circa 10.000 token nuovi, cioè `input_tokens` + `cache_creation_input_tokens` + `output_tokens`; capita spesso nei primi turni e dopo la lettura di file lunghi), errore, modalità Piano, limiti quasi finiti, molti suggerimenti ignorati di seguito. Rispetta `promptSuggestionEnabled` nelle impostazioni dell'utente. Ogni suggerimento è una breve richiesta allo stesso modello e consuma un po' dei limiti.

### Subagenti

L'azione `Agent` che avvia un agente in background riesce subito, con `tool_use_result.status: "async_launched"`; la fine arriva con `task_notification`. Nella cronologia salvata la fine è una riga `queue-operation` il cui `content` inizia con `<task-notification>` e contiene `<tool-use-id>` e `<status>`.

La conversazione di ogni agente è in `<session-id>/subagents/agent-<id>.jsonl`, con lo stesso formato della chat; `agent-<id>.meta.json` la collega all'azione con `toolUseId`. Il rapporto finale può essere l'argomento `message` di un'azione `SubagentHandback`.

### Attività ancora vive

`system` / `background_tasks_changed` porta in `tasks` l'elenco completo delle attività in background (`task_id`), agenti e comandi, a ogni variazione. Chi esce dall'elenco non lavora più, anche se il messaggio della sua fine è andato perso: l'app lo segna come interrotto, perché non sa com'è finito. L'ordine rispetto a `task_started` non è garantito, quindi conta solo chi nell'elenco c'era già. L'elenco riguarda un solo processo e riparte vuoto. Ricavato dalle descrizioni presenti in Claude Code 2.1.358, non ancora osservato dal vivo.

### Comandi in background

Su Windows l'azione può chiamarsi `PowerShell` invece di `Bash`.

La fine si riconosce come per gli agenti, dal vivo e nella cronologia. Il file dell'output sta in una cartella temporanea: dopo un riavvio del Mac può non esserci più. I comandi finiscono con il processo della chat.

Due richieste, ricavate dai nomi presenti in Claude Code 2.1.358 e non ancora osservate dal vivo:

- `{"subtype":"stop_task","task_id":"…"}` ferma il comando; la fine arriva poi con `task_notification` o `task_updated`. Claude ne viene informato e può rispondere.
- `{"subtype":"get_task_output","task_id":"…"}` risponde con `output` (al massimo gli ultimi 8 KB) e `total_bytes`. L'app la usa solo se non conosce il file.

## Lettura dei limiti senza chat

```text
claude -p --safe-mode --no-session-persistence
       --input-format stream-json --output-format stream-json --verbose
```

L'app invia `initialize` e `get_usage`, legge la risposta e chiude stdin. Nessun messaggio, quindi nessun consumo. Cartella di lavoro: una cartella vuota dell'app, mai un progetto. Tempo massimo: 20 secondi.

Se il servizio risponde "troppe richieste", `rate_limits` è `null` e Claude Code non riprova per 5 minuti. L'app conserva l'ultima lettura e allunga l'attesa: 5, 10, 20, 40, poi 60 minuti.

Se il servizio non risponde, per esempio senza rete, Claude Code dà l'ultima risposta che ha conservato su disco, con esito positivo e senza dire che è vecchia (osservato con la 2.1.358). L'app la riconosce se contiene una finestra già azzerata: allora la scarta tutta e la considera una lettura non riuscita.

## Non disponibile

`{"subtype":"dictate"}` riceve `unsupported_request`. Claude Code la offre solo quando è avviato dalla propria estensione per VS Code. L'app non deve dichiararsi un'altra applicazione per ottenerla.
