# Tasks: Portale del telefono completo, in tempo reale e in scrittura

**Input**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: secondo `CLAUDE.md`, i test si scrivono e si eseguono alla fine. Durante il lavoro si controlla solo la compilazione. Fanno eccezione i test mirati T023, T033 e T044, perché quella logica è difficile da verificare leggendo. Se un passo si pubblica prima della fine, prima del push si scrivono i test della fase 12 che lo riguardano e si esegue l'intera suite.

**Formato**: `[ID] [P?] [Storia] Descrizione`. **[P]** = si può svolgere insieme ad altre attività: file diversi e nessuna dipendenza aperta.

**Regole per tutte le attività**: nessun branch né copia del progetto; i subagenti non compilano; mai due subagenti sullo stesso file. `phone.js`, `PhoneServer.swift`, `PhoneFeeds.swift` e `PhoneActions.swift` ricorrono in più fasi: lì si lavora in sequenza.

---

## Phase 1: Preparazione

**Scopo**: togliere le incertezze prima di costruirci sopra.

- [X] T001 Provare nel simulatore iOS i tre punti incerti (flusso con `fetch`, riquadro isolato, Mermaid) seguendo il passo 0 di `specs/009-phone-live/quickstart.md`; simulatore e server temporanei, fuori dal progetto, da eliminare alla fine
- [X] T002 Riportare gli esiti in `specs/009-phone-live/research.md` (R1, R6) e, se una prova fallisce, fermarsi e concordare il ripiego con l'utente
- [X] T003 [P] Far seguire a `scripts/dev.sh` anche le modifiche nelle sottocartelle di `Resources/web/`, oggi ignorate

---

## Phase 2: Fondamenta

**Scopo**: ciò che serve a tutte le storie. ⚠️ Nessuna storia può iniziare prima.

- [X] T004 Aggiungere a `Sources/Engine/ChatBridge.swift` la finestra sugli ultimi elementi e l'invio solo quando c'è posto (R2, R3); senza questi parametri Windows deve comportarsi come oggi
- [X] T005 Includere `Engine/ChatBridge.swift` nell'app del Mac in `Package.swift` e verificare le due compilazioni (`swift build` e `COLLECTION_ENGINE=1 swift build --scratch-path .build-engine`)
- [X] T006 [P] Permettere a chi usa `Sources/FolderWatcher.swift` di scegliere il filtro; quello predefinito resta `FileIndex.matters`
- [X] T007 Creare `Sources/Phone/PhoneStream.swift`: eventi SSE, un solo invio in corso (`data-model.md`, `PhoneStream.isSending` e `PhoneStream.isDirty`), battito ogni 5 s, chiusura dopo 15 s senza progressi (`data-model.md`, `PhoneStream.lastProgress`) (FR-018)
- [X] T008 Aprire i flussi in `Sources/Phone/PhoneServer.swift` con `GET /api/live`: nessun limite di 60 s, controllo di `Host`, numero massimo di flussi e chiusura per telefono (`data-model.md`, `PhoneStream.device`), eventi `hello` e `bye` di `contracts/live-stream.md`
- [X] T009 Creare `Sources/Phone/PhoneFeeds.swift`: dalla vista richiesta (`data-model.md`, `PhoneStream.view`) alla sorgente da seguire, con avvio, fine e rilascio delle sorveglianze; per ora `none` e l'evento `overview` (FR-023, FR-026)
- [X] T010 Passare a `PhoneSource` in `Sources/App.swift` ciò che i flussi osservano: `ChatManager`, `LimitStore` e i cambiamenti dei progetti
- [X] T011 [P] Creare `Resources/web/phone/live.js`: lettura del flusso con `fetch`, eventi, stati del collegamento di `data-model.md`, nuovi tentativi (R3), chiusura a pagina nascosta e ripresa al ritorno
- [X] T012 Isolare la conversazione in `Resources/web/phone/host.js` e `Resources/web/phone/phone.js`: `sandbox="allow-scripts"`, solo messaggi, immagini come dati (R6)
- [X] T013 Servire da `Sources/Phone/PhoneServer.swift` i nuovi file della pagina e permettere al riquadro isolato di leggere icone, stili e caratteri, mai i dati di `/api/`

**Controllo**: il telefono apre un flusso, riceve gli elenchi e una conversazione si vede come prima.

---

## Phase 3: Storia 1 - Seguire una chat mentre Claude lavora (P1) 🎯 MVP

**Obiettivo**: la chat aperta sul telefono cresce insieme a quella del Mac.

**Prova indipendente**: passo 1 di `quickstart.md`, punti 1, 2 e 6.

- [X] T014 [US1] Seguire in `Sources/Phone/PhoneFeeds.swift` le chat aperte nell'app con un `ChatBridge` per flusso: fotografia degli ultimi 80 elementi, poi le novità (FR-001, FR-002, FR-004)
- [X] T015 [US1] Seguire in `Sources/Phone/PhoneFeeds.swift` le chat condotte fuori dall'app: sorveglianza della cartella e invio degli elementi cambiati nello stesso formato (FR-005); passare all'altra sorgente se la chat viene aperta o chiusa nell'app
- [X] T016 [US1] Leggere i messaggi precedenti riaprendo il flusso della chat con un `count` più alto (fino a 20.000), in `Sources/Phone/PhoneFeeds.swift`, senza cambiare la chat mostrata sul Mac
- [X] T017 [US1] Mostrare in `Resources/web/phone/phone.js` fotografia e novità della chat, conservando la posizione; togliere la richiesta ogni quattro secondi e `/api/messages` da `Sources/Phone/PhoneContent.swift`
- [X] T018 [US1] Mostrare in `Resources/web/phone/phone.js` e `Resources/web/phone/phone.css` attività, coda, modello, modalità di consenso, contesto, agenti e comandi in corso (FR-004)
- [X] T019 [US1] Mostrare in `Resources/web/phone/phone.js`, fuori dal riquadro, il testo intero di consensi e domande con "Rispondi sul Mac" (FR-003)

---

## Phase 4: Storia 2 - Fidarsi di ciò che si vede (P1)

**Obiettivo**: si sa sempre se i dati sono attuali e la pagina si rimette in pari da sola.

**Prova indipendente**: passo 1 di `quickstart.md`, punti 3, 4, 5 e 7.

- [X] T020 [US2] Mostrare in `Resources/web/phone/phone.js` e `Resources/web/phone/phone.css` lo stato del collegamento e l'ora degli ultimi dati, tenendo visibile il contenuto (FR-019); "Aggiorna" resta e funziona anche senza flusso (FR-022)
- [X] T021 [US2] Confrontare in `Resources/web/phone/phone.js` la nuova fotografia con ciò che è mostrato, conservando posizione, sezioni aperte e filtri (FR-020, FR-021)
- [X] T022 [US2] Chiudere in `Sources/Phone/PhoneServer.swift` i flussi alla revoca, alla disattivazione e al cambio di rete, con il motivo in `bye`; la pagina lo spiega e non riprova (FR-024)
- [X] T023 [US2] Test mirato in `Tests/PhoneStreamTests.swift`: le novità applicate in ordine danno lo stesso stato di una nuova fotografia, anche con un telefono lento e con la finestra sugli ultimi elementi

**Controllo**: prima versione pubblicabile, in sola lettura. Richiede la prova dell'utente su un iPhone vero, con WireGuard, rete mobile e icona sulla schermata Home.

---

## Phase 5: Storia 3 - Controllare quali telefoni possono scrivere (P1)

**Obiettivo**: ogni telefono scrive da subito e dal Mac si può togliere il permesso.

**Prova indipendente**: passo 2 di `quickstart.md`, punti 1 e 7.

- [X] T024 [US3] Aggiungere il permesso ai telefoni in `Sources/Phone/PhoneServer.swift` (`data-model.md`, `PhoneDevice.isReadOnly`), con effetto immediato ed evento `access`
- [X] T025 [US3] Creare `Sources/Phone/PhoneActions.swift`: unico ingresso delle azioni, controlli nell'ordine di `contracts/actions.md`, esiti e identificativi (`data-model.md`, `Azione.id`, `Azione.name` e `Azione.params`), salvataggio in `phoneActions` senza contenuti (R9) (FR-025, FR-029, FR-030)
- [X] T026 [US3] Collegare `POST /api/action` e `GET /api/action` in `Sources/Phone/PhoneServer.swift`; cancellare le azioni di un telefono alla revoca
- [X] T027 [US3] Aggiornare `Sources/Phone/PhoneSheet.swift`: permesso per ogni telefono, avviso unico per quelli già collegati (`phoneWriteNoticeShown`), testi su scrittura, WireGuard e rischio in casa (FR-027, FR-028)
- [X] T028 [US3] Inviare le azioni da `Resources/web/phone/live.js`: identificativo con `crypto.getRandomValues`, esito richiesto dopo 15 s, nessuna ripetizione automatica; nascondere i comandi in sola lettura

---

## Phase 6: Storia 4 - Rispondere e scrivere a Claude (P1)

**Obiettivo**: consensi, domande, messaggi, interruzione e nuove chat dal telefono.

**Prova indipendente**: passo 2 di `quickstart.md`, punti da 2 a 6.

- [X] T029 [US4] Spostare le azioni sulle chat da `Sources/Engine/Engine.swift` al nuovo `Sources/Engine/ChatRequests.swift`, senza cambiarne il comportamento; includerlo nell'app del Mac in `Package.swift`
- [X] T030 [US4] Permettere a `Sources/Chat/ChatManager.swift` di aprire una chat senza cambiare quella mostrata sul Mac, con una modalità iniziale scelta e senza le opzioni di accesso completo (R7) (FR-033, FR-034)
- [X] T031 [US4] Aggiungere a `Sources/Phone/PhoneActions.swift` le azioni `chat.*` di `contracts/actions.md`; modalità ammesse solo da `PermissionMode.selectable`, rifiuti spiegati per fiducia e versione, conferma se la chat sembra in uso altrove (R12) (FR-031, FR-032, FR-033)
- [X] T032 [US4] Collegare in `Sources/App.swift` l'apertura delle chat dal telefono, così compaiono tra quelle aperte sul Mac
- [X] T033 [US4] Test mirati in `Tests/PhoneActionsTests.swift`: azione ripetuta, copia in ritardo dopo "non arrivata", permesso tolto, accesso completo rifiutato e tolto anche da opzioni e configurazione
- [X] T034 [US4] Creare `Resources/web/phone/compose.js` e i suoi stili in `Resources/web/phone/phone.css`: campo del messaggio che conserva il testo non arrivato, coda, "Interrompi", menu di modello e modalità con avviso per l'accesso completo già attivo
- [X] T035 [US4] Aggiungere a `Resources/web/phone/compose.js` consensi e domande, sempre fuori dal riquadro: contenuto e differenze interi prima dei pulsanti, chiusura se si risponde dal Mac
- [X] T036 [US4] Aggiungere a `Resources/web/phone/phone.js` nuova chat, ripresa e cambio di nome, e caricare `compose.js` da `Resources/web/phone/index.html`

**Controllo**: seconda versione pubblicabile. Storie 3 e 4 escono insieme. Prima della prova, eseguire `EngineTests` senza modificarli.

---

## Phase 7: Storia 5 - Leggere una conversazione per intero (P2)

**Obiettivo**: nessun contenuto obbliga a tornare al Mac, tranne le pagine HTML.

**Prova indipendente**: passo 3 di `quickstart.md`, punto 1.

- [X] T037 [P] [US5] Creare `Resources/web/phone/diagram.html` e `Resources/web/phone/diagram.js`: Mermaid in un riquadro isolato e nascosto, caricato al primo diagramma (R6)
- [X] T038 [US5] Rendere indipendente da `Engine` il dettaglio di agenti e comandi in `Sources/Engine/BackgroundRequests.swift` e includerlo nell'app del Mac in `Package.swift`
- [X] T039 [US5] Seguire agenti e comandi in `Sources/Phone/PhoneFeeds.swift`, con l'evento `shell.output` (FR-002, FR-006)
- [X] T040 [US5] Aggiungere `GET /api/text` e `GET /api/shell` a `Sources/Phone/PhoneContent.swift` e segnare i testi tagliati con `isCut` (FR-007)
- [X] T041 [US5] Mostrare in `Resources/web/phone/conversation.js` "Mostra tutto", i disegni e la spiegazione dei contenuti che si aprono solo sul Mac; l'HTML resta codice (FR-008)
- [X] T042 [US5] Aggiungere a `Resources/web/phone/phone.js` la pagina dei comandi, i diagrammi e la conferma con l'indirizzo intero prima di aprire un'immagine su internet

---

## Phase 8: Storia 6 - Seguire e leggere i file (P2)

**Obiettivo**: elenchi e file aperti seguono il disco; i file grandi si leggono fino in fondo.

**Prova indipendente**: passo 3 di `quickstart.md`, punti 2, 3 e 4.

- [X] T043 [US6] Leggere i file a parti in `Sources/Phone/PhoneContent.swift` (R11), con la versione definita in `data-model.md`, "Versione di un file", e risposta 409 se cambia (FR-011)
- [X] T044 [US6] Test mirato in `Tests/PhoneServerTests.swift`: le parti unite danno l'originale, anche con caratteri di più byte e senza l'ultimo a capo
- [X] T045 [US6] Seguire progetto e file aperto in `Sources/Phone/PhoneFeeds.swift`, senza mai inviare nomi nascosti (FR-009, FR-010, FR-012)
- [X] T046 [US6] Aggiornare in `Resources/web/phone/phone.js` elenco e ricerca dopo `files.changed`, conservando cartelle aperte e posizione
- [X] T047 [US6] Mostrare in `Resources/web/phone/phone.js` i file a parti, con al massimo 20 parti nella pagina, "Vai alla fine" e avviso se il file è stato eliminato

---

## Phase 9: Storia 7 - Gestire i file (P2)

**Obiettivo**: creare, rinominare, duplicare, spostare e mettere nel Cestino.

**Prova indipendente**: passo 4 di `quickstart.md`, punti 1 e 2.

- [X] T048 [US7] Aggiungere a `Sources/Phone/PhoneActions.swift` le azioni `file.*` di `contracts/actions.md`, con `FileOps` e il solo Cestino: percorsi controllati, versione confrontata, blocco se nella cartella c'è una chat aperta (FR-035, FR-036)
- [X] T049 [US7] Avvisare la vista File e l'elenco dei progetti del Mac in `Sources/App.swift` dopo un'azione dal telefono
- [X] T050 [US7] Aggiungere a `Resources/web/phone/phone.js` il menu di file e cartelle, la scelta della destinazione e la conferma per il Cestino

---

## Phase 10: Storia 8 - Seguire lo stato Git, inviare e ricevere commit (P2)

**Obiettivo**: la vista Git segue ogni programma e permette push e pull.

**Prova indipendente**: passo 4 di `quickstart.md`, punti 3, 4 e 5.

- [X] T051 [P] [US8] Ottenere la cartella comune dei worktree in `Sources/Git/GitCommand.swift`
- [X] T052 [P] [US8] Limitare in `Sources/Engine/GitRequests.swift` le righe inviate anche nelle novità; senza limite Windows resta come oggi
- [X] T053 [US8] Seguire in `Sources/Phone/PhoneFeeds.swift` cartella di lavoro e cartella Git, saltando `objects` e `.lock`: una lettura alla volta, al massimo una al secondo, mai annullando quella in corso (R4, FR-013, FR-015)
- [X] T054 [US8] Aggiungere a `Sources/Phone/PhoneActions.swift` push e pull con un registro per repository (`data-model.md`, "Trasferimento Git"): branch confermato, prosecuzione a telefono bloccato, evento `git.transfer`, aggiornamento della vista del Mac (R13, FR-037)
- [X] T055 [US8] Aggiornare in `Resources/web/phone/phone.js` grafo, intestazione, modifiche e differenze conservando la posizione; mostrare tutti i branch e tag nella pagina del commit (FR-014)
- [X] T056 [US8] Aggiungere a `Resources/web/phone/phone.js` push e pull, con conferma di branch e destinazione, avanzamento ed errore

---

## Phase 11: Storia 9 - Capire quale progetto guardare (P3)

**Obiettivo**: gli elenchi mostrano attività, chat nuove e limiti aggiornati.

**Prova indipendente**: passo 5 di `quickstart.md`.

- [X] T057 [US9] Seguire in `Sources/Phone/PhoneFeeds.swift` la cartella delle chat di Claude Code e aggiornare conteggi, date e titoli solo per il telefono; inviare l'elenco delle chat per la vista `project` (FR-016)
- [X] T058 [US9] Inviare i limiti a ogni nuova lettura del Mac in `Sources/Phone/PhoneFeeds.swift`, senza provocarne altre (FR-017)
- [X] T059 [US9] Aggiornare in `Resources/web/phone/phone.js` barra laterale, elenco delle chat e pagina dei limiti conservando posizione, filtro e cartelle chiuse

---

## Phase 12: Rifinitura

- [X] T060 [P] Completare `Tests/PhoneServerTests.swift`: telefoni della versione precedente che possono scrivere, revoca che chiude il flusso, `Host` estraneo rifiutato, nomi nascosti mai inviati
- [X] T061 [P] Completare `Tests/PhoneActionsTests.swift`: consenso scaduto che non ne approva un altro; scritture rifiutate fuori dal progetto, su elementi nascosti, sulla cartella del progetto e su file cambiati
- [X] T062 [P] Completare `Tests/PhoneStreamTests.swift`: un commit fatto da fuori arriva al flusso; `objects` e `.lock` non provocano letture
- [X] T063 [P] Aggiornare `README.md`: scrittura dal telefono, tempo reale, WireGuard, differenze con Windows
- [X] T064 [P] Aggiornare `CLAUDE.md`: architettura di `Sources/Phone/`, riquadro isolato, ingresso unico delle azioni, `ChatRequests`
- [X] T065 Verificare le due compilazioni ed eseguire l'intera suite in `Tests/` con `swift test`; correggere e ripetere una volta alla fine
- [ ] T066 Eseguire tutte le prove di `specs/009-phone-live/quickstart.md`, con l'utente per quelle sull'iPhone, e misurare i consumi di SC-007. **Fatte nel simulatore** (portale vero, Claude finto): tempo reale, scorrimento, 20 interruzioni, segnalazione della perdita, ritorno sulla pagina, consensi, domande, piano, coda, comandi e agenti, permesso, revoca, file, Git con push, consumo per un minuto a pagina ferma. **Restano sull'iPhone**: WireGuard, rete mobile, icona sulla schermata Home, blocco dello schermo, un'ora di consumo, una chat con il Claude vero
- [X] T067 Rivedere la sicurezza di `Sources/Phone/` e `Resources/web/phone/`: chiave, riquadro isolato, percorsi, permesso, accesso completo

Ogni commit alza `CFBundleShortVersionString` in `Info.plist`: numero centrale per le funzioni nuove.

---

## Dipendenze

```text
Preparazione → Fondamenta → US1 → US2 ─┬→ US3 → US4 ─┬→ US7 (anche US6)
                                       │             └→ push e pull di US8
                                       ├→ US5
                                       ├→ US6
                                       ├→ US8 (sola lettura: T051-T053, T055)
                                       └→ US9
```

- US4 richiede US3: nessuna azione si pubblica senza permesso.
- US7 richiede US3 e US6; T054 e T056 richiedono US3.
- US5, US6, US9 e la lettura di US8 non dipendono tra loro, ma toccano `PhoneFeeds.swift` e `phone.js`: conviene procedere in ordine.

## Lavoro in parallelo

| Fase | Insieme |
|------|---------|
| Preparazione | T003 con T001 |
| Fondamenta | T004, T006 e T011 |
| US1 | T016 con T014, poi T017-T019 in sequenza |
| US3 | T027 con T025 |
| US4 | T034 con T030, dopo T029 |
| US5 | T037 con T038 |
| US6 | T043 con T045 |
| US7 | T050 con T048, sul contratto già scritto |
| US8 | T051 con T052 |
| Rifinitura | T060, T061, T062, T063 e T064 |

Restano alla sessione principale, perché delicate: T004, T007, T012, T015, T025, T029, T030, T031, T053 e T054. Le altre si possono affidare a subagenti Haiku, rivedendo ogni modifica.

## Strategia

1. **MVP**: fasi 1-3, la chat dal vivo in sola lettura. Con la fase 4 diventa affidabile e pubblicabile.
2. **Scrittura nelle chat**: fasi 5 e 6, pubblicate insieme.
3. **Contenuti e file**: fasi 7 e 8.
4. **Azioni sui file e Git**: fasi 9 e 10.
5. **Elenchi e chiusura**: fasi 11 e 12.

Dopo ogni gruppo ci si ferma per la prova dell'utente.
