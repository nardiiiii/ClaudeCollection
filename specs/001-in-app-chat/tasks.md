---

description: "Task list per la chat con Claude dentro l'app"
---

# Tasks: Chat con Claude dentro l'app

**Input**: [Design documents](./)

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: inclusi, perché il piano li prevede per protocollo, cronologia, stati e opzioni extra. Usano Swift Testing e messaggi registrati, senza chiamare Claude. Il resto si verifica con gli scenari di quickstart.md.

**Organization**: attività raggruppate per storia utente, in ordine di priorità.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: eseguibile in parallelo (file diversi, nessuna dipendenza da attività incomplete)
- **[Story]**: storia utente di appartenenza (US1…US5)
- "R1…R12" rimanda alle sezioni di research.md

## Phase 1: Setup

**Purpose**: passare a Swift Package Manager senza cambiare il comportamento dell'app

- [X] T001 Creare `Package.swift`: eseguibile `ClaudeCollection` con `path: "Sources"`, target di test `ClaudeCollectionTests` con `path: "Tests"` e `Fixtures` come risorsa, macOS 26, modalità linguaggio Swift 5, nessuna dipendenza esterna (R7)
- [X] T002 Creare `Tests/SessionScannerTests.swift` con test per `SessionScanner.encode` e `Launcher.shellQuote`, e verificare che `swift test` passi
- [X] T003 [P] Aggiornare `scripts/build.sh` perché componga l'app dall'eseguibile di `swift build -c release`
- [X] T004 [P] Aggiornare `scripts/make_dmg.sh` allo stesso modo
- [X] T005 [P] Aggiornare `scripts/dev.sh` perché usi `swift build` di debug e osservi anche `Package.swift`, conservando ricompilazione al salvataggio, copia in `.dev/` e bundle ID separato
- [X] T006 [P] Aggiungere `.build/` a `.gitignore`
- [X] T007 Provare con un bundle temporaneo a parte, fuori dal repository, se un'app con firma ad hoc riceve il permesso e mostra notifiche; annotare l'esito in `specs/001-in-app-chat/research.md` (R10)

**Checkpoint**: l'app si compila con tutti e tre gli script e si comporta come prima.

---

## Phase 2: Foundational

**Purpose**: dialogo con Claude Code, necessario a tutte le storie

**⚠️ CRITICAL**: nessuna storia può iniziare prima della fine di questa fase

- [X] T008 [P] Registrare in `Tests/Fixtures/` i messaggi di contracts/claude-stream.md (turno semplice, azione, consenso, domanda, piano, interruzione, errori, tipo sconosciuto), sostituendo percorsi, id e ogni dato personale
- [X] T009 Registrare da una sessione reale in cartella di prova i suggerimenti di "Approva simili" per i comandi di shell, verificare che con destinazione `session` valgano solo per la chat, e aggiornare `Tests/Fixtures/` e `specs/001-in-app-chat/contracts/claude-stream.md` (T008)
- [X] T010 Scrivere `Tests/ClaudeProtocolTests.swift`: decodifica di ogni registrazione, codifica di ogni messaggio dell'app, tolleranza a righe non valide e tipi sconosciuti (T008, T009)
- [X] T011 [P] Scrivere `Tests/ClaudeLocatorTests.swift`: suddivisione delle opzioni extra con virgolette, opzioni in conflitto anche in forma breve, precedenza di `--permission-mode`, confronto delle versioni, lettura della fiducia da un file di prova
- [X] T012 [P] Implementare `Sources/Chat/ClaudeProtocol.swift` secondo contracts/claude-stream.md; è l'unico file che conosce il formato dei messaggi (T008, T010)
- [X] T013 [P] Implementare `Sources/Chat/ClaudeLocator.swift`: ricerca dell'eseguibile e ambiente tramite shell di login (R8), versione minima (R11), suddivisione e controllo delle opzioni extra (R9), fiducia nella cartella in sola lettura (R3) (T011)
- [X] T014 Implementare `Sources/Chat/ClaudeProcess.swift`: avvio con gli argomenti del contratto, scrittura su stdin, lettura continua di stdout e stderr fuori dal thread principale, chiusura con fine di stdin, rilevamento dell'uscita inattesa, risposta di errore alle `control_request` sconosciute (T012, T013)
- [X] T015 Definire in `Sources/Chat/LiveChat.swift` i tipi `ChatItem`, `PendingRequest` e `PermissionMode`, rispettando data-model.md `ChatItem.assistant`, `ChatItem.tool`, `ChatItem.notice`, `PendingRequest.requestId`, `PendingRequest.kind`, `PendingRequest.input`, `PendingRequest.suggestions` e la tabella `PermissionMode` di data-model.md

**Checkpoint**: `swift test` passa e il protocollo è coperto da test.

---

## Phase 3: User Story 1 - Nuova chat nell'app (Priority: P1) 🎯 MVP

**Goal**: avviare una chat nell'app, vedere risposte e azioni, dare o negare i consensi, interrompere.

**Independent Test**: con destinazione "App", chiedere di creare un file, approvare e verificare che il file esista senza che si sia aperto un terminale (quickstart, scenari 2-6, 13, 16-19, 21 e 24).

### Tests for User Story 1

> Scriverli prima dell'implementazione e verificare che falliscano

- [X] T016 [P] [US1] Scrivere `Tests/LiveChatTests.swift`: transizioni di stato, testo progressivo sostituito senza duplicati, azioni collegate al loro esito, messaggi accodati, una sola risposta per richiesta, richieste decadute dopo un'interruzione, interruzione non mostrata come errore
- [X] T017 [P] [US1] Scrivere `Tests/ChatManagerTests.swift`: una sola chat per id e nessun avvio senza cartella, eseguibile o fiducia

### Implementation for User Story 1

- [X] T018 [US1] Implementare lo stato della chat in `Sources/Chat/LiveChat.swift`, rispettando data-model.md `LiveChat.id`, `LiveChat.projectPath`, `LiveChat.title`, `LiveChat.items`, `LiveChat.state`, `LiveChat.mode`, `LiveChat.pending`, `LiveChat.queued` e `LiveChat.hasTranscript` (T015, T016)
- [X] T019 [US1] Implementare `Sources/Chat/ChatManager.swift`: creazione con `--session-id`, unicità secondo data-model.md `LiveChat.id`, chat visibile per progetto, chiusura (T017, T018)
- [X] T020 [P] [US1] Implementare `Sources/Chat/MessageViews.swift`: testo formattato (titoli, elenchi, tabelle, collegamenti, codice) selezionabile e copiabile, azioni compatte con dettagli apribili, avvisi con azione proposta (T015)
- [X] T021 [P] [US1] Implementare `Sources/Chat/RequestViews.swift`: consenso, domanda e piano secondo contracts/ui.md. "Approva simili" compare secondo data-model.md `PendingRequest.suggestions`, dice se cambia modalità e usa solo la destinazione `session`; nessun pulsante risponde a ↩ (T015, T009)
- [X] T022 [US1] Implementare `Sources/Chat/ChatView.swift`: conversazione che segue il testo in arrivo, stato sempre visibile, campo su più righe con ↩, ⇧↩ ed Esc, chiusura con conferma se Claude lavora (T018, T020, T021)
- [X] T023 [US1] Aggiungere a `Sources/Chat/ChatView.swift` il selettore della modalità secondo la tabella `PermissionMode` di data-model.md, compresa la voce "Da configurazione" e l'avviso per `bypassPermissions` (T022)
- [X] T024 [US1] In `Sources/App.swift` aggiungere la destinazione "App" al selettore delle Impostazioni, creare `ChatManager` e avviare la ricerca dell'eseguibile in secondo piano; riprendi e continua restano nel Terminale fino alla fase 4 (T019)
- [X] T025 [US1] In `Sources/App.swift` instradare la nuova chat in `Store.launch` e mostrare `ChatView` al posto dell'elenco quando il progetto ha una chat aperta (T022, T024)
- [X] T026 [US1] Aggiungere in `Sources/Chat/ChatView.swift` la conferma di fiducia nella cartella, salvata secondo data-model.md `Preferenze.trustedPaths`, prima di ogni primo avvio (FR-041) (T013, T025)
- [X] T027 [US1] Gestire in `Sources/Chat/ChatView.swift` gli errori della specifica: Claude Code assente o vecchio, accesso scaduto (apre il Terminale fino alla fase 7), limite o rete, uscita inattesa con ripresa, cartella mancante, opzioni extra non valide (T025)
- [ ] T028 [US1] Eseguire gli scenari 2-6, 13, 16-19, 21 e 24 di `specs/001-in-app-chat/quickstart.md` e verificare che nessun processo `claude` resti attivo quando `dev.sh` riavvia l'app (T023, T026, T027). **Parziale**: provati 2-6, 13, 18 e 21 (accesso simulato); 16, 19 e 24 solo con test automatici; manca 17

**Checkpoint**: MVP utilizzabile per le nuove chat.

---

## Phase 4: User Story 2 - Riprendere una chat precedente (Priority: P2)

**Goal**: riaprire nell'app le chat esistenti e passare da una all'altra con il pulsante dell'elenco.

**Independent Test**: riprendere una chat iniziata nel terminale, verificare messaggi e contesto, poi cambiare chat dal popover e dalla barra laterale (scenari 7, 8 e 14).

### Tests for User Story 2

- [X] T029 [P] [US2] Scrivere `Tests/TranscriptReaderTests.swift`: lettura dalla fine a blocchi, righe più lunghe di un blocco, caratteri a cavallo tra blocchi, righe non valide o di servizio, file che cresce, ultimi messaggi di un file generato da almeno 200 MB senza caricarlo tutto

### Implementation for User Story 2

- [X] T030 [US2] Implementare `Sources/Chat/TranscriptReader.swift`: elementi più recenti e pagine precedenti su richiesta, nell'ordine di data-model.md `LiveChat.items` (R5, T029)
- [X] T031 [US2] Estendere `Sources/Chat/LiveChat.swift` e `Sources/Chat/ChatManager.swift` con la ripresa tramite `--resume`, scelta secondo data-model.md `LiveChat.hasTranscript`; una chat già aperta viene mostrata, non riavviata (T030)
- [X] T032 [US2] Aggiungere a `Sources/Chat/ChatView.swift` il caricamento dei messaggi precedenti scorrendo verso l'alto, senza salti di posizione (T031)
- [X] T033 [US2] Spostare l'elenco delle chat da `Sources/App.swift` a `Sources/Chat/ChatListPanel.swift` come vista unica per area, popover e barra laterale: stessi gruppi, filtro e azioni, chat corrente evidenziata, stato delle chat al lavoro o in attesa, un clic per aprire nelle ultime due
- [X] T034 [US2] Aggiungere a `Sources/Chat/ChatView.swift` il pulsante di sola icona con SF Symbol `list.bullet`, suggerimento ed etichetta "Elenco chat", che apre il popover o la barra laterale (T033)
- [X] T035 [US2] Aggiungere alle Impostazioni in `Sources/App.swift` la scelta tra popover e barra laterale, secondo data-model.md `Preferenze.chatListStyle`, con effetto immediato (T034)
- [X] T036 [US2] In `Sources/App.swift` instradare nell'app "Riprendi" e "Continua ultima", usando sempre l'id della chat più recente, e aggiornare l'elenco quando una chat termina un turno (T031)
- [ ] T037 [US2] Eseguire gli scenari 7, 8 e 14 di `specs/001-in-app-chat/quickstart.md`, compresa la finestra alla dimensione minima con la barra laterale aperta (T032, T035, T036). **Parziale**: provati 8 e la ripresa nell'app; mancano 7 dal Terminale esterno e 14 nell'interfaccia

**Checkpoint**: le chat esistenti si riprendono nell'app e dal terminale.

---

## Phase 5: User Story 3 - Scegliere dove aprire le chat (Priority: P3)

**Goal**: ogni punto di avvio rispetta la destinazione, con una domanda iniziale per chi non ha mai scelto.

**Independent Test**: provare le tre destinazioni da ogni punto di avvio (scenari 1 e 15).

### Tests for User Story 3

- [X] T038 [P] [US3] Scrivere `Tests/DestinationTests.swift`: scelta assente, valori esistenti `Terminal` e `iTerm` conservati, annullamento che non salva, argomenti di "Continua ultima" verso il terminale con `--resume <id>`

### Implementation for User Story 3

- [X] T039 [US3] In `Sources/App.swift` distinguere la scelta assente secondo data-model.md `Preferenze.terminal` e mostrare la domanda una sola volta, con "App" preselezionata; annullando la chat non si apre; fino alla scelta le Impostazioni mostrano "Chiedi alla prima chat" (T038)
- [X] T040 [US3] In `Sources/App.swift` far passare anche `NewProjectSheet` da `Store.launch`, così tutti i punti di avvio di contracts/ui.md usano la stessa funzione (T039)
- [X] T041 [US3] In `Sources/App.swift` usare l'id della chat più recente al posto di `--continue` anche verso Terminale e iTerm (R4, T038)
- [X] T042 [US3] In `Sources/App.swift` aprire e portare in primo piano la finestra principale quando la chat parte dalla barra dei menu, anche se la finestra era chiusa (T040)
- [X] T043 [US3] In `Sources/App.swift` nascondere "Scegli dal selettore di Claude" con destinazione "App" (T039)
- [ ] T044 [US3] Eseguire gli scenari 1 e 15 di `specs/001-in-app-chat/quickstart.md` (T041, T042, T043). **Parziale**: provato 1; manca 15 con Terminale e iTerm

**Checkpoint**: chi usa Terminale o iTerm lavora come prima.

---

## Phase 6: User Story 4 - Più chat in parallelo (Priority: P4)

**Goal**: lasciare Claude al lavoro in più progetti e sapere quando serve una risposta.

**Independent Test**: tre lavori in tre progetti, con indicatori, notifiche e conferma all'uscita corretti (scenari 9, 10, 12, 20, 22 e 23).

### Tests for User Story 4

- [X] T045 [P] [US4] Estendere `Tests/ChatManagerTests.swift`: messaggi mai scambiati tra chat, indicatore per progetto con l'attesa prevalente, notifica solo se la chat non è visibile, testo della notifica privo di contenuti della conversazione, sospensione delle sole chat pronte e non visibili

### Implementation for User Story 4

- [X] T046 [US4] Aggiungere a `Sources/Chat/ChatManager.swift` lo stato riassuntivo per progetto e l'elenco delle chat al lavoro (T045)
- [X] T047 [US4] Implementare in `Sources/Chat/ChatManager.swift` e `Sources/Chat/LiveChat.swift` la sospensione delle chat inattive secondo FR-042 e data-model.md `LiveChat.state`, con intervallo riducibile in debug (T046)
- [X] T048 [US4] Mostrare in `ProjectRow` di `Sources/App.swift` gli indicatori "al lavoro" e "in attesa", con etichette accessibili (T046)
- [X] T049 [P] [US4] Implementare `Sources/Chat/Notifier.swift`: permesso alla prima chat nell'app, testi di contracts/ui.md, apertura della chat dal clic (T045, T007)
- [X] T050 [US4] Aggiungere alle Impostazioni in `Sources/App.swift` l'interruttore secondo data-model.md `Preferenze.notificationsEnabled` e l'indicazione quando macOS nega il permesso (T049)
- [X] T051 [US4] Aggiungere in `Sources/App.swift` un delegato dell'applicazione che chieda conferma all'uscita se una chat lavora o attende, poi chiuda tutti i processi (T046)
- [ ] T052 [US4] Eseguire gli scenari 9, 10, 12, 20, 22 e 23 di `specs/001-in-app-chat/quickstart.md` (T048, T047, T050, T051). **Parziale**: provato 9; mancano 10, 12, 20, 22 e 23 nell'app

**Checkpoint**: più chat lavorano insieme senza perdere messaggi.

---

## Phase 7: User Story 5 - Passare al terminale incorporato (Priority: P5)

**Goal**: proseguire la stessa conversazione nell'interfaccia testuale di Claude Code e tornare.

**Independent Test**: messaggi nella chat, poi nel terminale, poi di nuovo nella chat, senza perdite (scenario 11).

### Tests for User Story 5

- [X] T053 [P] [US5] Estendere `Tests/LiveChatTests.swift`: mai due viste attive, scelta tra `--resume` e `--session-id`, conferma richiesta se Claude lavora, fallimento del passaggio che riporta alla vista precedente

### Implementation for User Story 5

- [X] T054 [US5] Aggiungere SwiftTerm con versione esatta 1.99.6 a `Package.swift`, versionare `Package.resolved` e verificare `build.sh`, `make_dmg.sh` e `dev.sh`
- [X] T055 [US5] Implementare in `Sources/Chat/EmbeddedTerminal.swift` la vista SwiftTerm con eseguibile, ambiente, cartella e opzioni extra della chat; la vista resta attiva quando si cambia progetto (T054)
- [X] T056 [US5] Implementare in `Sources/Chat/LiveChat.swift` il passaggio nei due sensi secondo data-model.md `LiveChat.surface`: attesa dell'uscita del primo processo prima di avviare il secondo, modalità conservata, rilettura della cronologia al ritorno (T053, T055)
- [X] T057 [US5] Verificare se SwiftTerm segnala in modo affidabile il lavoro in corso; se no, chiedere sempre conferma al ritorno. Applicare l'esito in `Sources/Chat/EmbeddedTerminal.swift` a indicatori, notifiche e uscita dall'app, e annotarlo in `specs/001-in-app-chat/research.md` (T056)
- [X] T058 [US5] Aggiungere a `Sources/Chat/ChatView.swift` il pulsante di passaggio con un SF Symbol esistente e la conferma, e usare il terminale incorporato per l'accesso scaduto al posto del Terminale (T056, T057)
- [ ] T059 [US5] Eseguire lo scenario 11 di `specs/001-in-app-chat/quickstart.md`, compreso il passaggio con una chat ancora senza messaggi (T058). **Parziale**: provati passaggio e ritorno; manca scrivere un messaggio nel terminale incorporato

**Checkpoint**: tutte le storie sono complete.

---

## Phase 8: Polish & Cross-Cutting Concerns

- [X] T060 [P] Aggiornare `README.md`: chat nell'app, requisiti, compilazione, struttura dei file
- [X] T061 [P] Aggiornare `CLAUDE.md`: comandi, architettura della chat, `swift test`, rimozione delle note su `swiftc`
- [X] T062 [P] Includere la licenza MIT di SwiftTerm nell'app tramite `build.sh` e `make_dmg.sh`
- [ ] T063 Controllare accessibilità e testi italiani di tutte le viste in `Sources/Chat/` con VoiceOver e solo tastiera
- [ ] T064 Misurare SC-001, SC-006, SC-007, SC-008 e SC-009 su una build di release e correggere i valori fuori soglia, compreso il limite di 100 ms in `Sources/Chat/`
- [ ] T065 Eseguire tutti gli scenari di `specs/001-in-app-chat/quickstart.md` sull'app installata con `build.sh`
- [ ] T066 Prima di distribuire il DMG ad altri, ottenere da Anthropic un chiarimento su accesso in abbonamento, uso del nome, lettura dei limiti dell'account e controllo remoto da un'app di terzi, e annotare l'esito in `specs/001-in-app-chat/research.md` (R12); richiede l'intervento dell'utente e non blocca l'uso personale

---

## Dependencies & Execution Order

### Phase Dependencies

```text
Setup → Foundational → US1 ─┬→ US2 ─┬→ US3 (T041 e destinazione completa)
                            │       └→ US5
                            └→ US4
tutte le storie → Polish
```

- **US1** dipende solo dalle fondamenta.
- **US2** estende la chat di US1.
- **US3** richiede US2, perché "App" deve valere anche per riprendi e continua.
- **US4** richiede US1 e può procedere accanto a US2.
- **US5** richiede US2, per rileggere la cronologia al ritorno. Se US4 non è completa, la parte di T057 su indicatori e notifiche si applica quando lo sarà.

Tra parentesi, alla fine di ogni attività, sono indicate le dipendenze dirette. T003, T004 e T005 richiedono T001; T006 è indipendente.

### Within Each User Story

- Test prima dell'implementazione, stato prima delle viste, scenari di verifica alla fine.
- `Sources/App.swift` e `Sources/Chat/ChatView.swift` sono toccati da più storie: una modifica alla volta.

### Parallel Opportunities

- **Setup**: T003, T004, T005 e T006 dopo T001
- **Foundational**: T008 e T011; poi, dopo T010, T012 e T013
- **US1**: T016 e T017; poi T020 e T021
- **US4**: T049 accanto a T046 e T048
- **Polish**: T060, T061 e T062

---

## Parallel Example: User Story 1

```text
Insieme:  T016 Tests/LiveChatTests.swift
          T017 Tests/ChatManagerTests.swift

Insieme:  T020 Sources/Chat/MessageViews.swift
          T021 Sources/Chat/RequestViews.swift
```

---

## Implementation Strategy

### MVP First

1. Completare le fasi 1 e 2.
2. Completare la fase 3 (US1).
3. **Fermarsi e provare**: nuove chat nell'app, con riprendi e continua ancora nel Terminale.

### Incremental Delivery

US2 rende la funzione adatta all'uso quotidiano. US3 la rende adatta a chi aggiorna: non pubblicare una nuova versione prima di averla completata. US4 e US5 si aggiungono senza cambiare le precedenti.

## Notes

- Un commit per attività o gruppo logico, solo su richiesta dell'utente.
- `build.sh` chiude e sostituisce l'app installata: durante lo sviluppo usare `dev.sh`.
- Gli scenari con Claude consumano l'utilizzo dell'abbonamento: usare progetti di prova e richieste brevi.
