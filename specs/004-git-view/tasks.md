# Tasks: Vista Git del progetto

**Input**: [Design documents](./)

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/git-commands.md](./contracts/git-commands.md), [quickstart.md](./quickstart.md)

**Tests**: seguono le regole di `CLAUDE.md`. Durante il lavoro si usa `swift build`; un test mirato si scrive e si esegue subito solo per protezione dei comandi, parser e grafo, difficili da verificare leggendo. Gli altri test e la suite completa stanno nell'ultima fase.

**Organization**: attività raggruppate per storia. "R1"–"R8" rimandano a research.md, "contratto" a contracts/git-commands.md. I vincoli dei campi sono definiti in data-model.md e qui solo citati come `Entità.campo`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: eseguibile in parallelo, su file diversi e senza dipendenze da attività incomplete
- **[Story]**: storia di appartenenza (US1, US2, US3)
- **(principale)**: resta alla sessione principale; le altre si possono affidare a subagenti Haiku, mai due sullo stesso file

---

## Phase 1: Setup

- [X] T001 Verificare con `git status` e `git fetch` ramo attivo e allineamento con GitHub, rileggere `Sources/App.swift` per eventuali modifiche di altre sessioni e controllare che `swift build` riesca prima di iniziare. Non creare rami

---

## Phase 2: Foundational

**Purpose**: comandi protetti, stato condiviso e vista raggiungibile. Blocca tutte le storie.

- [X] T002 Creare `Sources/Git/GitCommand.swift` (principale): ricerca di `git` e versione minima (R1), ambiente e opzioni comuni del contratto, lettura contemporanea di uscita ed errori, ingresso facoltativo, tempo massimo, annullamento del solo processo lanciato, errori tradotti secondo la tabella "Errori" del contratto (FR-004, FR-023, FR-024)
- [X] T003 Aggiungere a `Sources/Git/GitCommand.swift` (principale) l'apertura del repository con `rev-parse` e lo svuotamento dei filtri `local` e `worktree` tramite `GIT_CONFIG_COUNT`, sempre prima di `status` e `diff`; se la lettura dei filtri fallisce con un codice diverso da 1, fermarsi (R2, FR-025). Produce `GitRepository.root`, `GitRepository.gitDirectory`, `GitRepository.isShallow` secondo data-model.md
- [X] T004 Creare `Tests/GitCommandTests.swift` (principale) con una funzione che crea repository temporanei isolati dalla configurazione dell'utente, e il test di sicurezza: con filtri (anche con `=` nel nome e di tipo `process`), `fsmonitor`, diff esterno, `textconv` e hook ostili, nessuna lettura del contratto li esegue e l'indice resta identico. Dare un tempo massimo a ogni comando ed eseguire `swift test --filter GitCommandTests`
- [X] T005 [P] Creare in `Sources/Git/GitParser.swift` i tipi `GitRepository`, `GitStatus`, `GitChange`, `GitCommit`, `GitCommitDetail` e `GitReference` di data-model.md, senza ancora le funzioni di lettura
- [X] T006 Creare `Sources/Git/GitStore.swift` (principale): stati della vista di data-model.md, annullamento della lettura precedente e al cambio di progetto, scarto dei risultati superati, ultimi dati conservati in caso di errore (R8, FR-026)
- [X] T007 Creare `Sources/Git/GitView.swift` con barra, contenitore a due colonne ridimensionabili e messaggi per ogni stato non disponibile: git assente o vecchio, nessun repository (con invito a scegliere un progetto contenuto se `Project.isContainer`), senza copia di lavoro, proprietà dubbia, errore (FR-004)
- [X] T008 Aggiungere `DetailTab.git` in `Sources/App.swift`: selettore nella barra, testo di aiuto, menu Vista con ⌘3 e `GitView` nel `switch` di `ProjectDetail`; usare un SF Symbol esistente per i rami. Verificare che il passaggio non chiuda le chat (FR-001, FR-002, FR-027)

**Checkpoint**: `swift build` riesce, il test di sicurezza passa, ⌘3 apre la vista e un progetto senza repository mostra la spiegazione.

---

## Phase 3: User Story 1 - Vedere che cosa è cambiato nel progetto (Priority: P1) 🎯 MVP

**Goal**: elenco dei file cambiati per gruppo, con il diff di ciascuno

**Independent Test**: scenari 1, 2, 3, 6, 7 e 8 di quickstart.md, confrontando con `git status`, `git diff` e `git diff --cached`

- [X] T009 [US1] Implementare in `Sources/Git/GitParser.swift` la lettura di `status --porcelain=v2 -z` in `GitStatus.head`, `GitStatus.upstream`, `GitStatus.changes` e in `GitChange.group`, `GitChange.path`, `GitChange.oldPath`, `GitChange.kind`, secondo data-model.md: due voci per i file in entrambi i gruppi, conflitti solo nel proprio, sottomoduli e repository annidati come singola voce (FR-005, FR-006, FR-007)
- [X] T010 [US1] Implementare in `Sources/Git/GitParser.swift` la lettura di `--numstat -z`, comprese rinomine e file binari, in `GitChange.lines` secondo data-model.md
- [X] T011 [P] [US1] Estendere `Sources/Chat/FileDiff.swift`: tipi "eliminato" e "rinominato" in `FileDiff.Kind`, e il diff di un file nuovo da `compare` con testo iniziale vuoto e i limiti di dimensione esistenti, senza seguire i collegamenti simbolici. Il comportamento nella chat non cambia (R7)
- [X] T012 [US1] Implementare in `Sources/Git/GitParser.swift` la lettura della patch di un file e il passaggio a `FileDiff.applied`: ignorare ciò che precede `@@`, riconoscere file binari, solo permessi e assenza dell'a capo finale (contratto, "Formati")
- [X] T013 [US1] Creare `Tests/GitParserTests.swift` (principale) per stato e patch come da plan.md, "Test": rinomina, file in due gruppi, conflitto, nomi con spazi, accenti e a capo; eliminazione, binario, solo permessi, a capo finale. Eseguire `swift test --filter GitParserTests`
- [X] T014 [US1] Caricare in `Sources/Git/GitStore.swift` (principale) stato e conteggi insieme, riconoscere `GitStatus.operation` dai file di R4, calcolare `GitChange.isOutsideProject` e il totale dei percorsi distinti secondo data-model.md (FR-003, FR-008)
- [X] T015 [US1] Aggiungere a `Sources/Git/GitStore.swift` (principale) il diff della voce selezionata: patch con vecchio e nuovo percorso, file nuovi letti dal disco, file attuale per i conflitti, messaggio se la modifica non c'è più o il contenuto non è sul Mac; conteggio delle righe dei file nuovi solo per le voci visibili (R3, R4)
- [X] T016 [US1] Estendere `Sources/Chat/DiffView.swift` con l'uso senza intestazione e a tutta altezza, 400 righe e il resto su richiesta, e le etichette "File eliminato" e "File rinominato". Aggiornare `==`; l'aspetto nella chat non cambia (FR-009)
- [X] T017 [US1] Costruire in `Sources/Git/GitView.swift` l'elenco delle modifiche: selettore "Modifiche (n)", gruppi "In conflitto", "Pronte per il commit" e "Non pronte", tipo, conteggi, vecchio percorso, segno per i file esterni al progetto, stato senza modifiche. Elenco pigro, utilizzabile con migliaia di file (FR-006, FR-007, FR-008)
- [X] T018 [US1] Mostrare in `Sources/Git/GitView.swift` il diff della selezione, con i messaggi per binario, troppo grande, solo permessi e contenuto assente, e i comandi "Apri" e "Mostra nel Finder" se il file esiste (FR-009, FR-010)
- [X] T019 [US1] Mostrare in `Sources/Git/GitView.swift`, nella barra, ramo o commit corrente, nome del repository se diverso dal progetto e operazione a metà (FR-003)
- [X] T020 [US1] Collegare gli aggiornamenti (principale) in `Sources/Git/GitStore.swift` e `Sources/App.swift`: apertura, `didBecomeActive`, ⌘R ed evento `finished` o `failed` in `Store.chatChanged` per le chat dello stesso repository; conservare la selezione per gruppo e percorso (R8, FR-021, FR-022)

**Checkpoint**: storia 1 utilizzabile da sola; è la prima versione dimostrabile.

---

## Phase 4: User Story 2 - Scorrere i commit e il loro contenuto (Priority: P1)

**Goal**: cronologia a pagine, riferimenti, dettaglio e diff di ogni commit

**Independent Test**: scenario 4 di quickstart.md, confrontando con `git log --date-order`

- [X] T021 [US2] Implementare in `Sources/Git/GitParser.swift` la lettura di riferimenti e cronologia: `GitReference.name`, `GitReference.kind`, `GitReference.target`, `GitReference.isCurrent`; `GitCommit.id`, `GitCommit.parents`, `GitCommit.author`, `GitCommit.date`, `GitCommit.subject`, `GitCommit.references`, secondo data-model.md (FR-012)
- [X] T022 [US2] Implementare in `Sources/Git/GitParser.swift` la lettura di `GitCommitDetail` e di `--raw --numstat -z` nei file del commit, secondo data-model.md (FR-013)
- [X] T023 [US2] Caricare in `Sources/Git/GitStore.swift` (principale) la cronologia a pagine da 10.000 con le punte fissate su `--stdin`, senza stash. Ripartire solo se cambiano punte o ambito, ricaricando almeno le righe già mostrate; nessun comando senza commit (R5, FR-011, FR-014, FR-022)
- [X] T024 [US2] Aggiungere a `Sources/Git/GitStore.swift` il dettaglio del commit selezionato e il diff di un suo file con `--first-parent` (R7)
- [X] T025 [US2] Costruire in `Sources/Git/GitView.swift` l'elenco della cronologia: righe ad altezza fissa con riferimenti distinguibili per tipo, titolo, autore, data e identificativo breve; commit corrente evidenziato; pagina successiva in fondo; avviso di cronologia parziale con `GitRepository.isShallow`; stato senza commit (FR-012, FR-014, FR-019)
- [X] T026 [US2] Costruire in `Sources/Git/GitView.swift` il dettaglio del commit: messaggio completo, autore, data, identificativo copiabile, file con conteggi e diff, "Apri" e "Mostra nel Finder" se il file esiste, avviso per i commit di unione (FR-010, FR-013)
- [X] T027 [US2] Mostrare in `Sources/Git/GitView.swift`, nella barra, i commit da inviare e da ricevere, con la precisazione che il confronto usa l'ultimo stato noto sul Mac (FR-016)

**Checkpoint**: storie 1 e 2 utilizzabili; insieme formano la prima versione utile.

---

## Phase 5: User Story 3 - Capire rami e unioni dal grafo (Priority: P2)

**Goal**: grafo allineato alle righe della cronologia e scelta dei rami

**Independent Test**: scenario 5 di quickstart.md, confrontando con `git log --graph`

- [X] T028 [P] [US3] Creare `Sources/Git/GitGraph.swift` (principale): `GraphRow.lane`, `GraphRow.incoming`, `GraphRow.outgoing` e `GraphState` con le regole di data-model.md, proseguendo da una pagina all'altra senza cambiare le righe già calcolate (R6, FR-017, FR-018)
- [X] T029 [US3] Creare `Tests/GitGraphTests.swift` (principale): ogni commit collegato a tutti i genitori con unioni di tre rami, colonne coerenti tra righe vicine, stesso risultato in una o più pagine. Eseguire `swift test --filter GitGraphTests`
- [X] T030 [US3] Calcolare le righe del grafo in `Sources/Git/GitStore.swift` (principale), fuori dal thread principale, a ogni pagina; aggiungere l'ambito "Tutti i rami" o "Solo ramo attivo" salvato in `gitAllBranches` (FR-015)
- [X] T031 [US3] Provare in `Sources/Git/GitView.swift` (principale) il disegno di linee continue tra le righe di `List`; se si spezzano, passare a `ScrollView` con `LazyVStack` a righe fisse, conservando selezione e frecce (plan.md, "Rischi")
- [X] T032 [US3] Completare in `Sources/Git/GitView.swift` il disegno del grafo: punto, linee colorate per ramo, commit corrente evidenziato, larghezza massima di 8 colonne con le altre attenuate nell'ultima (FR-018, FR-019, FR-020)
- [X] T033 [US3] Aggiungere in `Sources/Git/GitView.swift` la scelta tra tutti i rami e il solo ramo attivo (FR-015)

**Checkpoint**: tutte le storie funzionano.

---

## Phase 6: Polish & Cross-Cutting Concerns

- [X] T034 [P] Aggiungere a `Tests/GitCommandTests.swift` i test della cronologia: gli stash non compaiono e un commit nuovo tra due pagine non salta né ripete righe
- [X] T035 [P] Creare `Tests/GitStoreTests.swift`: una risposta lenta del progetto precedente non sostituisce i dati di quello nuovo
- [X] T036 [P] Aggiornare `README.md`: vista Git tra le funzioni, requisito Git 2.31, tabella dei file
- [X] T037 [P] Aggiornare `CLAUDE.md`: `Sources/Git/` nell'architettura, regola che solo `GitCommand` lancia Git e perché i filtri si svuotano, `specs/004-git-view` in "Specs"
- [X] T038 Portare `CFBundleShortVersionString` in `Info.plist` a 1.3.0, se l'ultima release su GitHub non è già successiva
- [X] T039 Rivedere con `git diff` tutte le modifiche a `Sources/`, togliere il superfluo ed eseguire la suite completa con `swift test`; correggere e rieseguire solo i test falliti, poi la suite un'ultima volta
- [X] T040 Misurare con `scripts/dev.sh` i tempi di SC-004, SC-005 e SC-006 su un repository generato con 10.000 commit e 5.000 file, creato in una cartella temporanea
- [ ] T041 Eseguire gli scenari di `specs/004-git-view/quickstart.md`, compreso il controllo che indice, configurazione e riferimenti restino identici. Lo scenario 3 usa l'abbonamento: chiedere prima all'utente. Elencare ciò che resta da provare a mano **Fatti: 1, 2, 4–8, 10 e il controllo del repository invariato. Restano: 3 (usa l'abbonamento) e 9**

- [X] T042 Unire modifiche e cronologia in `Sources/Git/GitStore.swift` e `Sources/Git/GitView.swift`: le modifiche in corso sono il primo passo del grafo, senza selettore (richiesta dell'utente, FR-005). Sostituisce il selettore di T017

---

## Dependencies & Execution Order

- **Fase 1 → Fase 2 → storie → Fase 6**.
- **Fase 2**: T002 → T003 → T004; T005 in parallelo con T002; T006 dopo T003 e T005; T007 dopo T006; T008 dopo T007.
- **US1**: dipende solo dalla fase 2. T009 → T010 → T012 → T013; T012 richiede T011; T014 → T015; T017 → T018 → T019; T018 richiede T016; T020 alla fine.
- **US2**: T021 → T022, T023 → T024, T025 → T026 → T027. Usa la lettura delle patch (T012) e `DiffView` (T016) di US1.
- **US3**: T028 è indipendente da US2 e si può anticipare; T030–T033 richiedono la cronologia di US2.
- `GitParser.swift`, `GitStore.swift` e `GitView.swift` ricevono più attività: sullo stesso file si procede in sequenza.

## Parallel Examples

```text
Fase 2:  T002 GitCommand.swift   |  T005 tipi in GitParser.swift
US1:     T009 GitParser.swift    |  T011 FileDiff.swift    |  T016 DiffView.swift (dopo T011)
US2:     T021 GitParser.swift    |  T028 GitGraph.swift (US3, anticipata)
US2:     T024 GitStore.swift     |  T025 GitView.swift, dopo T023
Fase 6:  T034  |  T035  |  T036  |  T037
```

## Implementation Strategy

1. **MVP**: fasi 1–3. Fermarsi, provare la storia 1 nell'app di sviluppo e mostrarla all'utente.
2. **Prima versione utile**: aggiungere la fase 4.
3. **Completa**: aggiungere il grafo, poi la fase 6. Il push arriva solo su richiesta dell'utente e dopo la fase 6: su `main` pubblica una release.

Dopo ogni attività basta `swift build`; dopo ogni fase, una prova a mano nell'app di sviluppo.
