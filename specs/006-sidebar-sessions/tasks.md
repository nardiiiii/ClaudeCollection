# Tasks: Sessioni attive sotto i progetti

**Input**: [Design documents](./)

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/projects-rows.md](./contracts/projects-rows.md), [quickstart.md](./quickstart.md)

**Tests**: seguono le regole di `CLAUDE.md`: un solo test nuovo, scritto ed eseguito con la suite completa nell'ultima fase. Durante il lavoro si controlla solo che il codice compili.

**Organization**: attività raggruppate per storia. "R1"–"R7" rimandano alle sezioni di research.md, "regola 1"–"regola 5" a data-model.md, "contratto" a contracts/projects-rows.md, "prova" alla tabella di quickstart.md.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: eseguibile in parallelo, su file diversi e senza dipendenze da attività incomplete
- **[Story]**: storia di appartenenza (US1, US2, US3)
- **(principale)**: resta alla sessione principale; le altre si possono affidare a subagenti Haiku, mai due sullo stesso file. I subagenti non compilano

---

## Phase 1: Setup

- [X] T001 (principale) Verificare con `git status` e `git fetch` ramo attivo e allineamento con GitHub, senza creare rami. Stabilire con l'utente come compilare (R7): installare Swift 6.4.4 e .NET SDK 10 per `scripts/build-windows.ps1`, oppure affidarsi a GitHub. Senza nessuna delle due, dichiarare non verificata ogni attività seguente

---

## Phase 2: Foundational

**Purpose**: la regola condivisa e i suoi dati per Windows. Blocca tutte le storie.

- [X] T002 (principale) Creare `Sources/Projects/SidebarRow.swift`, solo con Foundation: tipo generico `SidebarRow` con i casi cartella e chat (con la sua cartella e `isLast`) e funzione pura `rows` che, date le cartelle visibili in ordine e le chat aperte, inserisce le chat secondo le regole 1–5; raggruppare una volta sola per `Paths.key`, senza scorrere tutte le chat per ogni cartella (R1; FR-001, FR-003, FR-005, FR-007, FR-008)
- [X] T003 (principale) In `Sources/Engine/Engine.swift` far passare da `SidebarRow.rows` i tre elenchi di `rows(_:)`, cioè preferiti, elenco unico e albero, e scrivere le righe delle chat come da contratto, con lo stato da `EngineMessages.name`. `total` e `containers` non cambiano (R2; FR-009)
- [X] T004 [P] Aggiornare la riga `projects.rows` in `specs/003-windows-port/contracts/engine.md`: contiene anche le chat aperte, con rimando a `specs/006-sidebar-sessions/contracts/projects-rows.md`

**Checkpoint**: il motore compila e senza chat aperte le righe sono identiche a prima.

---

## Phase 3: User Story 1 - Vedere e aprire le sessioni dal loro progetto (Priority: P1) 🎯 MVP

**Goal**: sotto ogni progetto le sue chat aperte, con linea, titolo e stato; un clic le apre

**Independent Test**: prove 1, 4, 5, 8, 10 e 11

### Mac

- [X] T005 [US1] In `Sources/Chat/OpenChatsPanel.swift` rendere utilizzabili da altri file `Highlight` e `ChatStatusIcon`, compresa l'etichetta dello stato, e spostare `isCurrent` in `Store` (`Sources/App.swift`) come unica regola della chat sullo schermo. L'aspetto del riquadro non cambia (FR-012, FR-015)
- [X] T006 [US1] Creare `Sources/Chat/SidebarChatRow.swift`: vista che osserva la sua `LiveChat` e riceve profondità, `isLast`, se è quella sullo schermo e l'azione. Un solo `Button` in stile semplice, con tutta la riga come etichetta: avatar, titolo su una riga, `ChatStatusIcon`; titolo completo e stato in `help` e per i lettori di schermo. Linea con gomito in colore di separatore, sotto l'icona della cartella, che sborda per coprire i margini di `List` e si ferma al gomito se `isLast` (R5, R6; FR-002, FR-006, FR-010, FR-014). Dipende da T005
- [X] T007 [US1] (principale) In `Sources/App.swift` far passare da `SidebarRow.rows` preferiti, elenco unico e `treeRows()`, osservando `ChatManager`. Un solo `ForEach` per sezione, con id di un tipo proprio e mai `String`; righe delle chat con `selectionDisabled`, senza `tag` né `badge`; il clic chiama `Store.showChat` (R3; FR-004, FR-009, FR-011). Dipende da T002 e T006

### Windows

- [X] T008 [P] [US1] In `Windows/App/Views/OpenChatsPanel.cs` rendere utilizzabili da `Sidebar` `Avatar`, `RowStatus`, `TitleOf` e `Words`, senza cambiare il riquadro (FR-015)
- [X] T009 [US1] In `Windows/App/Views/Sidebar.cs` estendere `Row` e `Read` con i campi `chat`, `status` e `isLast` del contratto e con l'evidenza della chat sullo schermo (`window.ShowsChats` e `store.VisibleChat`). In `Fill` disegnare la riga: linea con gomito sotto l'icona della cartella, avatar, titolo troncato, `RowStatus`; titolo e stato nel suggerimento e in `ToString`, letto dai lettori di schermo; colori per nome con `Ui.Themed` (R5, R6; FR-002, FR-006, FR-010, FR-014). Dipende da T003 e T008
- [X] T010 [US1] (principale) In `Windows/App/Views/Sidebar.cs` aprire la chat con `IsItemClickEnabled` e `ItemClick` tramite `store.ShowOpenChat`; in `SelectionChanged` una riga di chat riporta la selezione al progetto senza aprire nulla; `Select()` ignora le righe con `chat`. Aggiornare l'evidenza su `SelectionChanged` e `TabChanged`, sostituendo solo le righe che cambiano (R4; FR-011, FR-012). Dipende da T009

**Checkpoint**: entrambe le edizioni compilano; prove 1, 4, 5, 8, 10 e 11 superate.

---

## Phase 4: User Story 2 - Trovare le sessioni anche nelle cartelle con sottocartelle (Priority: P1)

**Goal**: sessioni della cartella prima delle sottocartelle e visibili da compressa

**Independent Test**: prove 2, 3, 6 e 7

La posizione è già garantita da T002: qui si cura ciò che dipende dalle cartelle annidate.

- [X] T011 [US2] In `Sources/Chat/SidebarChatRow.swift` e `Sources/App.swift` allineare linea e rientro a ogni profondità, tenendo conto dello spazio di `SidebarArrow` nell'albero e della sua assenza negli elenchi piatti; con sottocartelle visibili sotto, la linea si ferma all'ultima chat. Comprimere ed espandere mantiene l'animazione attuale (FR-006, FR-007, FR-008). Dipende da T007
- [X] T012 [P] [US2] In `Windows/App/Views/Sidebar.cs` stessa cosa, con la larghezza della prima colonna usata oggi per albero ed elenchi piatti (FR-006, FR-007, FR-008). Dipende da T010

**Checkpoint**: prove 2, 3, 6 e 7 superate su entrambe le edizioni.

---

## Phase 5: User Story 3 - Chiudere una sessione dall'elenco (Priority: P3)

**Goal**: "Chiudi chat" dal menu contestuale, con conferma se Claude è occupato

**Independent Test**: prova 9

- [X] T013 [US3] In `Sources/Chat/OpenChatsPanel.swift` estrarre in un modificatore di vista la conferma di chiusura e la voce "Chiudi chat", con gli stessi testi, e usarlo nel riquadro e in `Sources/App.swift` sulle righe delle chat, con una sola finestra di conferma per l'intero elenco (FR-013). Dipende da T011
- [X] T014 [P] [US3] In `Windows/App/Views/OpenChatsPanel.cs` rendere utilizzabile da fuori `CloseChat` con la sua conferma, e in `Windows/App/Views/Sidebar.cs` dare alle righe delle chat un menu contestuale con "Chiudi chat" al posto di `ProjectMenu` (FR-013). Dipende da T012

**Checkpoint**: prova 9 superata su entrambe le edizioni.

---

## Phase 6: Polish & Cross-Cutting Concerns

- [X] T015 (principale) Aggiungere a `Tests/EngineTests.swift` il test descritto in "Test" di plan.md, con `FakeWorld`, `folder.trust`, `chat.open` e una cartella temporanea come nei test vicini: chat su una cartella compressa e su un preferito, poi cartella espansa
- [X] T016 [P] In `Windows/SmokeTest/run.ps1` aggiungere, mentre una chat è aperta e la finestra è visibile, una schermata della barra laterale con la riga della chat; controllare che le ricerche per nome esistenti non trovino la riga nuova al posto del loro elemento
- [X] T017 [P] Aggiornare `README.md` (voce "più chat insieme") e la voce "Sidebar" di `CLAUDE.md`: `SidebarRow` mette le chat dopo `visible`, quindi restano a cartella compressa
- [X] T018 (principale) Rivedere tutte le modifiche e confrontare le due edizioni con la skill `confronta-edizioni`; una differenza voluta va in `README.md`
- [ ] T019 (principale) Eseguire una volta i controlli automatici di `specs/006-sidebar-sessions/quickstart.md` sui sistemi disponibili, correggere e ripetere solo ciò che fallisce, poi la suite un'ultima volta
- [ ] T020 Far eseguire all'utente le 11 prove e il controllo di SC-004 di `specs/006-sidebar-sessions/quickstart.md` su Mac e Windows, indicando chiaramente che cosa resta non provato
- [ ] T021 (principale) Prima di un eventuale push, controllare che `CFBundleShortVersionString` in `Info.plist` sia ancora superiore all'ultima release: oggi è 1.9.0 contro 1.8.4, quindi non va alzata

---

## Dependencies & Execution Order

```text
T001 → T002 → T003 ─────────────┐
         │                      ├→ T009 → T010 → T012 → T014   (Windows)
         │              T008 ───┘
         └→ T007 → T011 → T013                                  (Mac)
T005 → T006 ┘
T004: in qualsiasi momento dopo T001
T013 e T014 → fase 6
```

- **US1**: dipende solo dalla fase 2.
- **US2**: usa le righe di US1; la regola che la realizza è già in T002.
- **US3**: aggiunge il menu alle righe di US1; può precedere US2, ma tocca gli stessi file.
- Mac e Windows procedono in parallelo dopo la fase 2, perché non hanno file in comune. All'interno di ciascuna edizione si va in sequenza.

## Parallel Example

```text
US1: T005 → T006 (Mac)    insieme a    T008 (Windows)
US2: T011 (Mac)           insieme a    T012 (Windows)
US3: T013 (Mac)           insieme a    T014 (Windows)
Fine: T015, T016 e T017, su file diversi
```

## Implementation Strategy

1. **MVP**: fasi 1–3. Mostra già le sessioni nella posizione giusta, anche a cartella compressa.
2. **US2**, poi **US3**: allineamento ai vari livelli, poi chiusura dal menu.
3. **Chiusura**: test, documenti, confronto tra le edizioni, prove a mano. La funzione è finita solo quando c'è su Mac e su Windows.

## Stato al 2026-12-29

- **Windows**: compilata; 172 test della logica superati. In una copia isolata con un motore finto sono stati provati posizione, linea, stati, apertura, selezione e compressione.
- **Mac**: codice scritto e controllato solo nella sintassi. Mancano `swift build` e le prove a mano, quindi i checkpoint delle fasi 3–5 non sono raggiunti sul Mac.
- **T018**: confronto limitato a questa funzione, leggendo le due versioni.
- **Restano**: T019 per il Mac, T020 e T021. Su Windows sono da provare a mano frecce della tastiera, menu "Chiudi chat", tema chiaro, elenco unico, ricerca e SC-004.
