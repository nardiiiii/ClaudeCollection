---

description: "Task list per la parità della chat con Claude Code"
---

# Tasks: Parità della chat con Claude Code

**Input**: [Design documents](./)

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: previsti dal piano, ma tutti nella fase finale: `CLAUDE.md` chiede di scriverli ed eseguirli una sola volta a fine lavoro. Durante le storie si controlla solo `swift build`; un singolo test mirato è ammesso per la logica difficile da verificare leggendo.

**Organization**: attività raggruppate per storia utente, nell'ordine del piano. La storia 8 (dettatura) è rimandata e non ha attività.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: eseguibile in parallelo (file diversi, nessuna dipendenza da attività incomplete)
- **[Story]**: storia utente di appartenenza (US1…US9)
- "R1…R12" rimanda alle sezioni di research.md; "contratto" e "ui.md" ai file in `contracts/`
- I nomi `Entità.campo` rimandano alle regole di data-model.md, che non vengono ripetute qui

## Phase 1: Setup

**Purpose**: procurarsi i messaggi reali che mancano

- [X] T001 Registrare con Claude Code, in una cartella temporanea, un turno con una modifica (`Edit`), un file nuovo e una sovrascrittura (`Write`), e salvare i messaggi ripuliti da percorsi e dati personali in `Tests/Fixtures/modifica-con-diff.jsonl` (R1). Consuma l'abbonamento: chiedere prima conferma all'utente **Registrata** il 24/12/2026 con Haiku
- [X] T002 [P] Creare `Tests/Fixtures/comandi.jsonl` con risposta a `initialize`, `commands_changed` e `init` con `terminal_slash_commands`, ridotti a poche voci e con account inventato, secondo `specs/002-chat-parity/contracts/claude-stream.md`

---

## Phase 2: Foundational

**Purpose**: richieste con risposta e nuovi eventi, necessari a più storie

- [X] T003 Aggiungere a `Sources/Chat/ClaudeProtocol.swift` le richieste `get_usage` e `get_context_usage` e la decodifica delle risposte abbinate per `request_id`, compresi errori e `unsupported_request`
- [X] T004 Aggiungere a `Sources/Chat/ClaudeProtocol.swift` gli eventi del contratto: `commands` e `account` da `initialize`, `commands_changed`, `terminal_slash_commands`, `status`, `compact_boundary`, inizio di un blocco, percentuali di `rate_limit_event`, `tool_use_result`. Campi assenti o sconosciuti non devono produrre errori
- [X] T005 Aggiungere a `Sources/Chat/LiveChat.swift` l'invio di una richiesta con esito asincrono, tempo massimo e risultato "non disponibile", che si chiude anche se il processo termina (R12, FR-050)

**Checkpoint**: `swift build` riesce e la chat si comporta come prima.

---

## Phase 3: User Story 1 - Vedere che cosa cambia nei file (Priority: P1) 🎯 MVP

**Goal**: diff di ogni modifica, prima del consenso e dopo l'esecuzione

**Independent Test**: scenario 1 di quickstart.md, confrontando i diff con le modifiche reali sul disco

- [X] T006 [US1] Creare in `Sources/Chat/FileDiff.swift` il modello secondo data-model.md: `FileDiff.path`, `FileDiff.kind`, `FileDiff.hunks`, `FileDiff.added`, `FileDiff.removed`, `FileDiff.source`, `FileDiff.unavailable`; `DiffHunk.oldStart`, `DiffHunk.newStart`, `DiffHunk.lines`; `DiffLine.kind`, `DiffLine.text`, `DiffLine.oldNumber`, `DiffLine.newNumber`, `DiffLine.changed`
- [X] T007 [US1] Implementare in `Sources/Chat/FileDiff.swift` il confronto tra testi con `CollectionDifference`, prima sulle righe e poi sulle parole delle righe accoppiate, con contesto e limiti di dimensione di data-model.md (R2, FR-005)
- [X] T008 [US1] Implementare in `Sources/Chat/FileDiff.swift` il diff proposto per `Edit` (compreso `replace_all`) e `Write`, leggendo il file fuori dal thread principale; se il file non è leggibile o il testo da sostituire non si trova, mostrare vecchio e nuovo senza numeri di riga (R1, FR-002)
- [X] T009 [US1] Implementare in `Sources/Chat/FileDiff.swift` la conversione dell'esito strutturato, compreso `create` con `structuredPatch` vuoto, senza conservare `originalFile`
- [X] T010 [US1] Collegare il diff applicato all'azione corrispondente in `Sources/Chat/LiveChat.swift` e quello proposto alla richiesta di consenso; gli esiti `failed` e `denied` restano non applicati (FR-007)
- [X] T011 [P] [US1] Leggere `toolUseResult` in `Sources/Chat/TranscriptReader.swift`, così che le chat riprese mostrino i diff
- [X] T012 [P] [US1] Creare `Sources/Chat/DiffView.swift`: percorso, conteggi, numeri, segni `+`/`−`, parti cambiate, righe ridotte, "Mostra tutte le N righe", chiusura e riapertura, messaggi per file binari o troppo grandi, descrizioni per le tecnologie assistive (FR-001, FR-003, FR-004, FR-006, ui.md)
- [X] T013 [US1] Mostrare `DiffView` nelle azioni, aperto a 20 righe e con l'indicazione di modifica non applicata, in `Sources/Chat/MessageViews.swift`
- [X] T014 [US1] Mostrare `DiffView` nelle richieste di consenso, fino a 400 righe e prima dei pulsanti, in `Sources/Chat/RequestViews.swift`

**Checkpoint**: storia 1 utilizzabile da sola.

---

## Phase 4: User Story 2 - Capire che Claude sta lavorando (Priority: P1)

**Goal**: indicatore con fase, tempo trascorso e modo di interrompere

**Independent Test**: scenario 2 di quickstart.md

- [X] T015 [US2] Implementare in `Sources/Chat/LiveChat.swift` `ChatActivity.phase` e `ChatActivity.startedAt` con le transizioni di data-model.md, compresi più azioni insieme, consensi in attesa, interruzione, errore e uscita del processo (R4)
- [X] T016 [US2] Mostrare l'indicatore in fondo alla conversazione in `Sources/Chat/ChatView.swift` con i testi di ui.md, sostituendo l'eventuale indicatore attuale; animazione assente con la riduzione del movimento e annuncio solo al cambio di fase (FR-008–FR-011)

**Checkpoint**: storie 1 e 2 indipendenti e funzionanti.

---

## Phase 5: User Story 3 - Sapere se i limiti basteranno (Priority: P1)

**Goal**: riquadro in alto a sinistra con percentuali e previsione

**Independent Test**: scenario 3 di quickstart.md

- [X] T017 [US3] Riprovare la lettura dei limiti senza chat, con il comando del contratto e una sola richiesta dopo almeno un'ora senza altre, e annotare esito e formato in `specs/002-chat-parity/research.md` (R5). Se riesce, salvare la risposta ripulita in `Tests/Fixtures/limiti.jsonl`. Se fallisce, **fermarsi e chiedere all'utente** se rivedere FR-020 e aggiornare i limiti solo durante le chat; in quel caso T021 non si realizza **Esito**: riuscita; la risposta è riprodotta nel test `limitsUseTheSameScaleFromBothSources` invece che in una fixture
- [X] T018 [P] [US3] Creare `Sources/Limits/Forecast.swift`, solo calcolo: `ActiveHours.days`, `ActiveHours.start`, `ActiveHours.end`; `Forecast.evenPace`, `Forecast.elapsed`, `Forecast.projected`, `Forecast.runsOutAt`, `Forecast.burst`, `Forecast.state`, tutti secondo data-model.md, più la scelta del limite più critico (R6, FR-016, FR-018)
- [X] T019 [US3] Creare in `Sources/Limits/LimitStore.swift` il modello salvato secondo data-model.md: `LimitReading.account`, `LimitReading.window`, `LimitReading.used`, `LimitReading.resetsAt`, `LimitReading.readAt`, con regole di accettazione, conservazione, scrittura atomica e permessi del file
- [X] T020 [US3] Aggiungere a `Sources/Limits/LimitStore.swift` gli stati `waiting`, `fresh`, `stale`, `unavailable` e la ricezione delle letture dalle chat, collegandola in `Sources/Chat/LiveChat.swift` e `Sources/Chat/ChatManager.swift` (FR-021–FR-023)
- [X] T021 [US3] Aggiungere a `Sources/Limits/LimitStore.swift` la lettura con `get_usage` tramite una chat pronta o un processo breve in una cartella vuota dell'app, con tempo massimo, intervallo minimo di 5 minuti, attese crescenti dopo un rifiuto e nessuna richiesta in secondo piano (R5, FR-020)
- [X] T022 [US3] Creare `Sources/Limits/LimitsView.swift`: riquadro, forma ridotta e popover con dettaglio, grafico settimanale in Swift Charts e "Aggiorna", con testi e stati di ui.md (FR-013–FR-015, FR-019) **Rivista** su richiesta dell'utente per somigliare al widget di herdr power tools (ui.md); il grafico usa `Canvas`
- [X] T023 [US3] Inserire in `Sources/App.swift` il riquadro sopra la ricerca, la forma ridotta con barra laterale nascosta e la sezione "Limiti" nelle Impostazioni; prima ricontrollare il file, perché altre sessioni lo modificano (FR-012, FR-017)

**Checkpoint**: prima versione utile completa (storie 1–3).

---

## Phase 6: User Story 5 - Leggere il codice a colori (Priority: P2)

**Goal**: codice colorato in risposte, diff e dettagli delle azioni

**Independent Test**: scenario 5 di quickstart.md

- [X] T024 [US5] Creare `Sources/Chat/Highlighter.swift`: analizzatore a tabelle per i 20 linguaggi di FR-029, riconoscimento da nome o estensione, colori per i due temi, cache e limite di dimensione (R3, FR-028, FR-030, ui.md)
- [X] T025 [P] [US5] Usare i colori nei blocchi completi in `Sources/Chat/Markdown.swift`; "Copia" restituisce il testo originale (FR-031)
- [X] T026 [P] [US5] Usare i colori in `Sources/Chat/DiffView.swift`, mantenendo leggibili sfondi e parti cambiate
- [X] T027 [P] [US5] Usare i colori nei dettagli delle azioni in `Sources/Chat/MessageViews.swift`

**Checkpoint**: storia 5 funzionante; i diff restano corretti.

---

## Phase 7: User Story 4 - Tenere d'occhio il contesto (Priority: P2)

**Goal**: percentuale di contesto per ogni chat, con avviso e compattazione

**Independent Test**: scenario 4 di quickstart.md

- [X] T028 [US4] Implementare in `Sources/Chat/LiveChat.swift` `ContextUsage.used`, `ContextUsage.capacity`, `ContextUsage.percentage` e `ContextUsage.model` secondo data-model.md, con aggiornamento a chat pronta, a fine turno, al cambio di modello e dopo una compattazione (R7)
- [X] T029 [US4] Aggiungere in `Sources/Chat/LiveChat.swift` l'avviso `ChatNotice` di tipo `compaction` e mostrarlo in `Sources/Chat/MessageViews.swift` (FR-026)
- [X] T030 [P] [US4] Riconoscere le compattazioni salvate in `Sources/Chat/TranscriptReader.swift`, senza mostrare come messaggio dell'utente il riassunto generato
- [X] T031 [US4] Mostrare in `Sources/Chat/ChatView.swift` l'indicatore e il popover con "Compatta la conversazione" e "Nuova chat"; avviso dall'80% e nessuna percentuale se il valore è ignoto (FR-024, FR-025, FR-027)
- [X] T032 [US4] Confrontare il valore con `/context` su almeno due modelli e correggere la regola di `ContextUsage.capacity` in `specs/002-chat-parity/data-model.md` se non regge (SC-007). Il cambio di modello non deve richiedere messaggi a Claude

**Checkpoint**: storia 4 funzionante.

---

## Phase 8: User Story 6 - Richiamare i messaggi già inviati (Priority: P2)

**Goal**: ↑ e ↓ scorrono i messaggi inviati senza perdere la bozza

**Independent Test**: scenario 6 di quickstart.md

- [X] T033 [US6] Estrarre il campo di testo da `Sources/Chat/ChatView.swift` in `Sources/Chat/Composer.swift` senza cambiarne il comportamento
- [X] T034 [P] [US6] Creare `Sources/Chat/PromptHistory.swift` con `PromptHistory.prompts`, `PromptHistory.position` e `PromptHistory.savedDraft` secondo data-model.md
- [X] T035 [US6] Riconvertire in `Sources/Chat/TranscriptReader.swift` i comandi "/" salvati dentro etichette nel testo scritto dall'utente ed escludere i testi non suoi (R10, FR-035)
- [X] T036 [US6] Gestire ↑ e ↓ in `Sources/Chat/Composer.swift` secondo la tabella di ui.md, leggendo dal campo attivo riga a schermo, selezione e composizione, e caricando la pagina precedente della cronologia quando serve (R11, FR-032–FR-034)

**Checkpoint**: storia 6 funzionante, ↩, ⇧↩ ed Esc invariati.

---

## Phase 9: User Story 7 - Trovare comandi e skill con "/" (Priority: P2)

**Goal**: elenco filtrabile delle voci richiamabili nella chat

**Independent Test**: scenario 7 di quickstart.md

- [X] T037 [US7] Creare in `Sources/Chat/SlashCommands.swift` il modello secondo data-model.md (`SlashCommand.name`, `SlashCommand.description`, `SlashCommand.argumentHint`, `SlashCommand.aliases`, `SlashCommand.origin`, `SlashCommand.terminalOnly`) e la ricerca con il suo ordine dei risultati (FR-054)
- [X] T038 [US7] Conservare in `Sources/Chat/LiveChat.swift` l'elenco della chat, aggiornarlo con `commands_changed` e salvare nella preferenza `terminalOnlyCommands` l'ultimo elenco dei comandi solo da terminale (R10, FR-052)
- [X] T039 [US7] Creare in `Sources/Chat/SlashCommands.swift` la vista dell'elenco: 8 voci visibili, provenienza, contrassegno "solo nel terminale", caricamento in corso, nessun risultato, uso con il puntatore e descrizioni assistive (FR-053, FR-055, ui.md)
- [X] T040 [US7] Aprire l'elenco in `Sources/Chat/Composer.swift` solo con "/" iniziale e cursore nella prima parola, con i tasti di ui.md e la precedenza sulle frecce della storia 6 (FR-051); aprirlo avvia il processo della chat
- [X] T041 [US7] Proporre il terminale incorporato per i comandi solo da terminale, sia scelti dall'elenco sia scritti per intero, in `Sources/Chat/Composer.swift` (FR-056)

**Checkpoint**: storie 6 e 7 convivono sugli stessi tasti.

---

## Phase 10: User Story 9 - Continuare la chat da un altro dispositivo (Priority: P3)

**Goal**: controllo remoto attivabile per singola chat

**Independent Test**: scenario 8 di quickstart.md

- [ ] T042 [US9] Provare con il telefono dell'utente, tramite uno script temporaneo fuori dal repository, messaggi e consensi in entrambe le direzioni (punti 1 e 2 dello scenario 8), con `--replay-user-messages`, e annotare l'esito in `specs/002-chat-parity/research.md` (R8). Consuma l'abbonamento e richiede la presenza dell'utente. **Se non riesce, la storia viene rimandata e T043–T048 non si realizzano** **Da fare con l'utente**
- [ ] T043 [US9] Aggiungere a `Sources/Chat/ClaudeProtocol.swift` `--replay-user-messages`, `uuid` nei messaggi, richiesta `remote_control`, `bridge_state`, `isReplay` e `remote_control_available`
- [ ] T044 [US9] Creare in `Sources/Chat/RemoteControl.swift` lo stato secondo data-model.md: `RemoteLink.state`, `RemoteLink.url`, `RemoteLink.epoch`, con le sue transizioni
- [ ] T045 [US9] Collegare in `Sources/Chat/LiveChat.swift` attivazione, spegnimento, messaggi arrivati da altri dispositivi senza duplicati e richieste già risolte altrove, senza cambiare la modalità di consenso (FR-041, FR-043, FR-045)
- [ ] T046 [US9] Aggiungere in `Sources/Chat/RemoteControl.swift` spiegazione alla prima attivazione (preferenza `remoteExplained`), popover con stato, collegamento, codice generato con Core Image, "Copia collegamento" e "Disattiva", e i motivi di indisponibilità (FR-042, FR-047); pulsante nell'intestazione in `Sources/Chat/ChatView.swift`
- [ ] T047 [US9] Escludere dalla sospensione le chat collegate e chiedere conferma prima di chiuderle o passare al terminale in `Sources/Chat/ChatManager.swift` (FR-044, FR-046)
- [ ] T048 [US9] Mostrare il collegamento attivo nella riga del progetto e chiedere conferma all'uscita dall'app in `Sources/App.swift` e `Sources/Chat/ChatView.swift` (FR-044, FR-046)

**Checkpoint**: tutte le storie previste funzionano.

---

## Phase 11: Polish & Cross-Cutting Concerns

**Purpose**: test, documentazione e verifiche, una sola volta a fine lavoro

- [X] T049 [P] Creare `Tests/FileDiffTests.swift`: confronto, `replace_all`, file nuovo, esito strutturato dalla fixture di T001, limiti di dimensione
- [X] T050 [P] Creare `Tests/ForecastTests.swift`: ore attive, prime ore della settimana, impennata, cambio dell'ora legale, scarto di SC-006
- [X] T051 [P] Creare `Tests/LimitStoreTests.swift`: calo da confermare, account separati, finestra azzerata, file illeggibile, attese crescenti se T021 è stata realizzata
- [X] T052 [P] Aggiornare `Tests/ClaudeProtocolTests.swift` con le fixture nuove, risposte mancanti e `unsupported_request`
- [X] T053 [P] Aggiornare `Tests/LiveChatTests.swift`: transizioni della fase, tempo massimo delle richieste, capienza del contesto e, se realizzata la storia 9, messaggi remoti non duplicati e consensi risolti altrove
- [X] T054 [P] Aggiornare `Tests/TranscriptReaderTests.swift`: diff salvati, comandi "/" riconvertiti, compattazione
- [X] T055 [P] Creare `Tests/ComposerTests.swift`: scorrimento con bozza conservata e ordine dei risultati "/"
- [X] T056 [P] Creare `Tests/HighlighterTests.swift`: stringhe e commenti che contengono parole chiave, testo originale invariato, linguaggio sconosciuto
- [ ] T057 Se realizzata la storia 9, verificare in `Tests/ChatManagerTests.swift` che una chat collegata non venga sospesa **Non applicabile finché la storia 9 non è realizzata**
- [X] T058 Eseguire `swift test` completo su `Tests/`, correggere rilanciando solo i test falliti, poi un'ultima esecuzione completa
- [X] T059 Misurare apertura e scorrimento di una chat di 500 messaggi con codice e diff e i tempi di indicatore ed elenco "/" con 200 voci; correggere in `Sources/Chat/` ciò che supera SC-003, SC-008 e SC-013 **Esito**: 501 elementi, tutti codice e diff: apertura 0,1 s, scorrimento medio 18 ms a passo, 110 ms nel caso peggiore; ricerca su 200 comandi circa 1 ms
- [X] T060 [P] Aggiornare `README.md` con le nuove funzioni e `CLAUDE.md` con architettura e puntatore a `specs/002-chat-parity`
- [ ] T061 Eseguire gli scenari di `specs/002-chat-parity/quickstart.md` su `./scripts/dev.sh`, compresi tastiera, VoiceOver e icone solo di sistema (FR-048, FR-049); confermare prima con l'utente quelli che usano l'abbonamento e annotare lì quelli non provati **In parte**: provati con il vero Claude diff, rifiuto, riapertura, fasi, interruzione, skill del progetto, compattazione e limiti (uguali a `/usage`). Corretti due difetti: un'azione rifiutata tornava "Non riuscita" riaprendo la chat; la conversazione non seguiva la risposta quando finiva sotto il campo di testo. Restano VoiceOver, riduzione del movimento, assenza di rete e app in secondo piano
- [X] T062 Aggiungere limiti dell'account e controllo remoto al chiarimento con Anthropic già aperto in T066 di `specs/001-in-app-chat/tasks.md`; da chiudere, da parte dell'utente, prima di distribuire l'app **Chiarimento aggiunto in T066; la risposta di Anthropic è a cura dell'utente**

---

## Dependencies & Execution Order

### Fasi

- **Setup (1)**: nessuna dipendenza. T001 serve a T009 e T011.
- **Foundational (2)**: blocca tutte le storie.
- **Storie (3–10)**: dopo la fase 2. In sequenza conviene l'ordine del documento.
- **Polish (11)**: dopo le storie che si decide di realizzare.

### Dipendenze tra storie

```text
Fondamenta ─┬─ US1 diff ──── US5 colori (solo T026 richiede DiffView)
            ├─ US2 attesa
            ├─ US3 limiti
            ├─ US4 contesto
            ├─ US6 frecce ── US7 comandi "/" (stesso campo di testo)
            └─ US9 controllo remoto (dopo la prova T042)
```

US2, US3, US4 e US9 non dipendono da altre storie, ma modificano in parte gli stessi file (`LiveChat.swift`, `ChatView.swift`): vanno integrate una alla volta.

### Punti di arresto

| Attività | Se non riesce |
|----------|---------------|
| T017 | Decide l'utente se rivedere FR-020; T018–T020, T022 e T023 restano valide |
| T042 | Storia 9 rimandata, come deciso nei chiarimenti |

## Parallel Example

```text
Setup:  T002 mentre si registra T001
US1:    dopo T009, T011 (cronologia) e T012 (vista)
US3:    T018 (calcolo) mentre si attende l'esito di T017
US5:    dopo T024, T025, T026 e T027 su tre file diversi
US4:    T030 (cronologia) insieme a T028
US6:    T034 (scorrimento) insieme a T033 (estrazione del campo)
Polish: T049–T056 su file diversi; T060 con i test
```

US2, US7 e US9 procedono in sequenza: le loro attività si appoggiano l'una all'altra.

## Implementation Strategy

1. **MVP**: Setup, Foundational e US1. Fermarsi e provare i diff.
2. **Prima versione utile**: aggiungere US2 e US3.
3. **Incrementi**: US5, US4, poi US6 e US7 insieme.
4. **Per ultima** US9, solo se la prova con il telefono riesce.
5. Dopo ogni attività `swift build`; test e scenari completi solo nella fase 11.
