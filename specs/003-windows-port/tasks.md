---

description: "Task list per ClaudeCollection per Windows"
---

# Tasks: ClaudeCollection per Windows

**Input**: [Design documents](./)

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: quelli nuovi stanno nella fase finale, come chiede `CLAUDE.md`. Durante il lavoro si controlla che il codice compili. Due eccezioni: nelle fasi 1 e 2 i test esistenti si eseguono su Windows e Linux, perché la portabilità è proprio ciò che si verifica; T032 è un test mirato su una logica difficile da controllare leggendo.

**Organization**: fase 1 = tappa 0 del piano, fase 2 = tappa 1, poi una fase per storia. Le fasi 1 e 2 sono dettagliate; le successive vanno rilette dopo T012, perché la prova può cambiarle.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: eseguibile in parallelo (file diversi, nessuna dipendenza da attività incomplete)
- **[Story]**: storia utente di appartenenza (US1…US7)
- **(PC)**: richiede Windows 11; **(PC, Claude)**: consuma anche l'abbonamento, quindi chiedere prima conferma
- "R1…R9" rimanda a research.md; `Entità.campo` alle regole di data-model.md, non ripetute qui

## Phase 1: Setup - prova tecnica (tappa 0)

**Purpose**: sapere se la strada regge prima di toccare il codice dell'app. Usa solo file nuovi in `Windows/Spike/`, quindi può procedere insieme alla vista Git

- [X] T001 Creare `Windows/Spike/prepare.sh`, che copia da `Sources/` la sola logica elencata in R1 in `Windows/Spike/Sources/ClaudeCollection/`, separa le parti miste e applica i segnaposto, senza modificare gli originali; escludere la cartella generata in `.gitignore`
- [X] T002 Creare `Windows/Spike/Package.swift` e `Windows/Spike/Support/` con il sostituto di `ObservableObject`/`@Published`, SHA-256 interno, varianti per sistema di `fcntl`, `kill` e `realpath`; verificare che `swift build` riesca sul Mac
- [X] T003 Creare `Windows/Spike/Sources/spike/main.swift` e, in `Windows/Spike/Support/`, `Spike.swift`, `Conversation.swift`, `Wsl.swift` e `Report.swift`: un programma da riga di comando che esegue le verifiche 2–5 di R9 usando `LiveChat` e scrive un rapporto senza testo delle conversazioni, nome utente o dati dell'account
- [X] T004 [P] Creare `Windows/Spike/CPlatform/windows.c`: avvio con `CreateProcessW`, pipe e job object `KILL_ON_JOB_CLOSE` (R6). In C perché Swift non importa le macro necessarie; argomenti citati in `Windows/Spike/Support/ChildProcess.swift`. Compilato e provato su Windows in T006
- [X] T005 [P] Creare `Windows/Spike/CPlatform/posix.c`: avvio in un gruppo di processi proprio, chiusura del gruppo e dei discendenti rimasti alla fine di stdin (R6). Provato sul Mac e, in T006, su Linux
- [X] T006 Eseguire `.github/workflows/spike-windows.yml` (già scritto; parte a ogni invio sul ramo `windows`): compila la prova e i test della logica su Windows e Linux e allega i due programmi pronti all'uso, così sul PC non servono strumenti di sviluppo.
- [X] T007 Risolvere in `Windows/Spike/Support/` ciò che non compila o fallisce in T006, annotando ogni differenza di Foundation (R9, verifica 1)
- [ ] T008 (PC, Claude) Eseguire la verifica 2 di `specs/003-windows-port/quickstart.md` in Windows e in WSL: testo, consenso, rifiuto, interruzione, limiti, contesto, `stop_task` (`spike.exe claude`, istruzioni in `Windows/Spike/LEGGIMI.md`). **Riuscita in Windows secondo l\'utente; resta WSL**
- [ ] T009 (PC, Claude) Eseguire la verifica 3 di `specs/003-windows-port/quickstart.md`: posizione e codifica delle cronologie, anche con lettera dell'unità, accenti e percorso lungo
- [ ] T010 (PC, Claude) Eseguire la verifica 4 di `specs/003-windows-port/quickstart.md`: chiusura normale e forzata con un comando in background, in Windows e in WSL (`spike.exe chiusura`, istruzioni in `Windows/Spike/LEGGIMI.md`)
- [ ] T011 (PC) Eseguire la verifica 5 di `specs/003-windows-port/quickstart.md`: elenco delle distribuzioni senza avviarle, riga da 10 MB, avvio del motore copiato nella distribuzione (`spike.exe wsl`, istruzioni in `Windows/Spike/LEGGIMI.md`)
- [X] T012 Scrivere gli esiti in `specs/003-windows-port/research.md` (R9), decidere con l'utente se proseguire e aggiornare `specs/003-windows-port/plan.md` e le fasi seguenti di questo file

**Checkpoint**: le cinque verifiche hanno un esito scritto. Se in Windows i consensi non funzionano, il lavoro si ferma qui.

---

## Phase 2: Foundational - logica comune e motore (tappa 1)

**Purpose**: la stessa logica per Mac, Windows e Linux, comandata da un contratto

**⚠️ CRITICAL**: iniziare solo con T012 concluso e con la vista Git (`specs/004-git-view`) in un commit. L'app Mac non deve cambiare comportamento

### Separare la logica dalle viste

- [X] T013 Spostare da `Sources/App.swift` a `Sources/Projects/Projects.swift` i modelli di progetto e chat, `SessionScanner`, `ProjectScanner`, `SortMode` e `SidebarNode`, senza cambiarne il contenuto
- [X] T014 [P] Spostare da `Sources/Files.swift` a `Sources/Projects/FileOps.swift` `FileNode` e le operazioni di `FileOps` che non usano AppKit; lasciare nel file originale Cestino e appunti
- [X] T015 [P] Spostare `MessageAttachments` da `Sources/Chat/Attachments.swift` a `Sources/Chat/MessageAttachments.swift`
- [X] T016 [P] Spostare modello e ricerca da `Sources/Chat/SlashCommands.swift` a `Sources/Chat/SlashSearch.swift`
- [X] T017 [P] Separare in `Sources/Chat/CodeTokens.swift` l'analisi del codice, lasciando colori e testo formattato in `Sources/Chat/Highlighter.swift`
- [X] T018 [P] Spostare i testi delle azioni (`ToolDescription`) da `Sources/Chat/MessageViews.swift` a `Sources/Chat/ToolDescription.swift` e quelli dei limiti (`LimitsText`) da `Sources/Limits/LimitsView.swift` a `Sources/Limits/LimitsText.swift`
- [X] T019 [P] Spostare la lettura dell'output dei comandi da `Sources/Chat/ShellViews.swift` a `Sources/Chat/ShellOutput.swift`
- [X] T020 Togliere da `Sources/Chat/ChatManager.swift` la dipendenza da AppKit e la creazione diretta di `ClaudeTerminal`, spostando quest'ultima in `Sources/Chat/EmbeddedTerminal.swift`

### Adattare ai sistemi

- [X] T021 Creare `Sources/Platform/ChildProcess.swift`, con le varianti Windows e Linux nate da T004 e T005, e usarlo in `Sources/Chat/ClaudeProcess.swift`; sul Mac resta il codice attuale
- [X] T022 [P] Creare `Sources/Platform/Digest.swift` (CryptoKit su Apple, SHA-256 interno altrove) e usarlo in `Sources/Chat/ClaudeProtocol.swift` e `Sources/Chat/ToolDetails.swift`
- [X] T023 [P] Creare `Sources/Platform/Paths.swift` con confronto, percorso reale, cartelle escluse, file solo online e collegamenti per ogni sistema, secondo R7; usarlo in `Sources/Projects/Projects.swift` (FR-006, FR-008)
- [X] T024 Adattare `Sources/Chat/ClaudeLocator.swift` a Windows: `PATH` riletto dal sistema, solo `.exe`, `\` nelle opzioni extra, percorsi delle impostazioni gestite (R6, R7, FR-009, FR-013)
- [X] T025 [P] Accettare percorsi di Windows in `Sources/Chat/MessageAttachments.swift` (R7)
- [X] T026 [P] Cercare in `Sources/Chat/FileDiff.swift` il testo da sostituire anche con i ritorni a capo `\r\n` del file (R7); vale anche per il Mac

### Motore

- [X] T027 Modificare `Package.swift`: con `COLLECTION_ENGINE` o fuori dal Mac, dichiarare libreria comune e programma `collection-engine` con l'elenco dei file di R2; senza variabile, l'app Mac deve risultare identica
- [X] T028 Creare `Sources/Engine/Observation.swift`, il sostituto di `ObservableObject`/`@Published` che segnala l'oggetto cambiato (R2)
- [X] T029 Creare `Sources/Engine/EngineMessages.swift` con lettura e scrittura di richieste, risposte, eventi ed errori di `specs/003-windows-port/contracts/engine.md`
- [X] T030 Creare `Sources/Engine/EngineMain.swift`, `Sources/Engine/Engine.swift` ed `EngineMain/Main/main.swift`: ciclo di lettura, `hello`, `configure`, `projects.scan`, `chats.list`, `claude.status`, `folder.trust`, fine ordinata con chiusura dei processi
- [X] T031 Creare `Sources/Engine/ChatBridge.swift`: richieste `chat.*` ed eventi `chat.changed`, `chat.items`, `chat.text`, `chat.attention`, `chat.snapshot`, con `rev` e raggruppamento a 30 al secondo; rifiutare i consensi non più in attesa
- [X] T032 Creare `Tests/EngineTests.swift`, test mirato: applicando gli eventi in ordine alle fixture esistenti si ottiene lo stesso stato di `chat.snapshot`
- [X] T033 [P] Creare `Sources/Engine/FileRequests.swift` con `files.*` e gli errori relativi, eliminazione definitiva solo con `confirmed`
- [X] T034 [P] Aggiungere a `Sources/Engine/Engine.swift` `limits.*`, `composer.search` e `code.tokens`
- [X] T035 Creare `.github/workflows/windows.yml`, separato da `release.yml`, con i lavori `engine-linux` e `windows`, secondo `specs/003-windows-port/contracts/release.md`; eseguire i test esistenti su tutti i sistemi
- [X] T036 Eliminare `Windows/Spike/` e `.github/workflows/spike-windows.yml`
- [ ] T037 Verificare sul Mac la sezione "Il Mac non deve cambiare" di `specs/003-windows-port/quickstart.md`, con `./scripts/dev.sh` e una prova manuale dell'utente

**Checkpoint**: motore compilato e test esistenti verdi sui tre sistemi, app Mac come prima. Prima del push alzare la versione in `Info.plist`.

---

> **Nota sulle fasi 3–9**: l'interfaccia è in C# senza file XAML (R4). Dove si legge `Nome.xaml`, il file è `Nome.cs`; `ChatState` sta in `Store.cs`, `LaunchDialogs` in `Dialogs.cs` e `MainWindow.cs`, l'istanza unica in `Program.cs`.

## Phase 3: User Story 1 - Trovare progetti e chat su Windows (Priority: P1) 🎯 MVP

**Goal**: installare l'app, scegliere le cartelle base e vedere progetti e chat

**Independent Test**: scenario 1 di quickstart.md, confrontando l'elenco con il disco

- [X] T038 [US1] Creare `Windows/ClaudeCollection.sln`, `Windows/App/ClaudeCollection.csproj` e `Windows/Directory.Packages.props` con le versioni fissate nel piano, versione letta da `Info.plist`, icona convertita dalla `AppIcon.icns` esistente. **Fatto senza soluzione né `Directory.Packages.props`, superflui con un solo progetto; versione letta da `Info.plist` in `scripts/build-windows.ps1`**
- [X] T039 [US1] Creare `scripts/build-windows.ps1`: motore, interfaccia autonoma e, su richiesta, pacchetto installabile per utente (FR-001); usarlo nel lavoro `windows` di `.github/workflows/release.yml`. **Il pacchetto è in `scripts/pack-windows.ps1`; il lavoro sta in `windows.yml`**
- [X] T040 [US1] Creare `Windows/App/Engines/EngineClient.cs`: avvio del motore in un job object, richieste con risposta, eventi in ordine sul thread dell'interfaccia, un solo riavvio automatico (`Ambiente.stato` in data-model.md)
- [ ] T041 [P] [US1] Creare `Windows/App/Model/Place.cs` ed `Environment.cs` secondo `Luogo.ambiente`, `Luogo.percorso`, `Luogo.percorsoWindows`, `Ambiente.id`, `Ambiente.nome`, `Ambiente.inUso` e `Ambiente.claude` di data-model.md. **`Place` è in `Preferences.cs`; il resto serve solo con WSL (fase 5)**
- [X] T042 [P] [US1] Creare `Windows/App/Model/Preferences.cs` secondo la sezione "Preferenze dell'interfaccia" di data-model.md (`roots`, `favorites`, `collapsed`, `chatEnvironment`, `terminal`, `extraFlags`), con scrittura atomica e file illeggibile messo da parte
- [X] T043 [US1] Creare `Windows/App/Model/Store.cs`: motori, progetti, selezione, chat lette solo per il progetto aperto, aggiornamento quando l'app torna attiva
- [X] T044 [US1] Creare `Windows/App/MainWindow.xaml` e `Windows/App/Views/Sidebar.xaml`: albero o elenco unico, preferiti, ricerca, ordinamento, cartelle base non disponibili segnalate e conservate
- [X] T045 [US1] Creare `Windows/App/Views/ProjectPage.xaml`: intestazione, elenco delle chat con titolo, ultimo messaggio e data, stato vuoto
- [X] T046 [P] [US1] Creare `Windows/App/Views/SettingsPage.xaml` con cartelle base, destinazione delle chat e opzioni extra
- [X] T047 [P] [US1] Creare `Windows/App/Views/NewProjectDialog.xaml`: controllo dei nomi non ammessi da Windows e `CLAUDE.md` iniziale
- [ ] T048 [US1] (PC) Verificare lo scenario 1 di `specs/003-windows-port/quickstart.md` e i tempi di SC-005 con 200 progetti

**Checkpoint**: l'app elenca progetti e chat su un PC.

---

## Phase 4: User Story 2 - Chattare con Claude nell'app (Priority: P1)

**Goal**: chat completa nell'app, con consensi e diff, e apertura nel terminale

**Independent Test**: scenario 2 di quickstart.md

- [X] T049 [US2] Creare `Windows/App/Model/ChatState.cs`: applica gli eventi di una chat e chiede `chat.snapshot` se manca un `rev`
- [X] T050 [US2] Creare `Windows/App/Web/conversation.html`, `conversation.js` e `conversation.css`: messaggi, testo progressivo, azioni apribili, avvisi, indicatore di attesa, scorrimento con 500 messaggi; librerie incluse in `Windows/App/Web/lib/` con le licenze
- [X] T051 [US2] Creare `Windows/App/Views/ConversationView.cs`: WebView2 con le protezioni di R4 (nessuna rete, navigazione bloccata, HTML ripulito, soli messaggi previsti)
- [X] T052 [P] [US2] Creare `Windows/App/Web/diff.js`: righe aggiunte e tolte, conteggi, parti cambiate, codice colorato, prime 20 righe e resto su richiesta. **Fatto dentro `conversation.js`**
- [X] T053 [US2] Creare `Windows/App/Views/Composer.xaml`: testo su più righe, invio, interruzione, modalità di consenso e modello
- [X] T054 [US2] Creare `Windows/App/Views/RequestPanel.xaml` con controlli nativi: comando o diff completo, approva, approva simili, rifiuta, domande e piani (FR-011, R4)
- [X] T055 [US2] Creare `Windows/App/Views/LaunchDialogs.cs`: prima scelta della destinazione, fiducia nella cartella, Claude Code assente o vecchio, opzioni non valide
- [X] T056 [US2] Creare `Windows/App/Views/ChatPage.xaml` e collegarla a `Windows/App/Views/ProjectPage.xaml`: nuova chat, ripresa, elenco, chiusura con la scelta se interrompere
- [X] T057 [P] [US2] Creare `Windows/App/Terminal/ExternalTerminal.cs`: `wt.exe` o console di sistema, argomenti separati e `;` protetto (R5, FR-013)
- [X] T058 [US2] Gestire in `Windows/App/App.xaml.cs` una sola istanza dell'app, conferma di chiusura con lavori in corso e fine dei motori (FR-012)
- [ ] T059 [US2] (PC, Claude) Verificare lo scenario 2 e il "Controllo di sicurezza" di `specs/003-windows-port/quickstart.md`, compresi 500 messaggi e tre chat insieme

**Checkpoint**: si può lavorare un giorno intero solo in Windows.

---

## Phase 5: User Story 3 - Lavorare con Claude Code dentro WSL (Priority: P2)

> **Sospesa** il 27 dicembre 2026 su richiesta dell'utente: per ora non si lavora a WSL. Restano sospese anche le parti su WSL di T008, T010, T011, T041, T070 e T094.

**Goal**: progetti e chat di WSL come quelli di Windows, ognuno nel proprio ambiente

**Independent Test**: scenario 3 di quickstart.md, anche su un PC senza WSL

- [ ] T060 [US3] Creare `Windows/App/Engines/WslDistributions.cs`: elenco in UTF-8 senza avviare nulla, esclusione di WSL 1 e distribuzioni di servizio, `Ambiente.inUso` di data-model.md (R3, FR-028)
- [ ] T061 [US3] Creare `Windows/App/Engines/WslEngine.cs`: copia del motore da stdin, controllo dell'impronta, avvio con `--exec`, attesa massima e stati di `Ambiente.stato` in data-model.md
- [ ] T062 [US3] Creare `Sources/Engine/WslPaths.swift` con `paths.fromWindows` e `paths.toWindows` tramite `wslpath`, e copia in `Allegati` dei file non raggiungibili (R3, FR-029)
- [ ] T063 [US3] Estendere `Windows/App/Model/Place.cs` ai percorsi `\\wsl.localhost\…`, `\\wsl$\…` e `/mnt/…`, con il confronto di `Luogo.percorso` in data-model.md, così che un progetto compaia una sola volta
- [ ] T064 [US3] Estendere `Windows/App/Model/Store.cs` a più motori: chat unite per data, ripresa secondo `Chat.ambiente` e nuove chat secondo `Progetto.ambienteChat` di data-model.md (FR-024, FR-025)
- [ ] T065 [US3] Mostrare l'ambiente e la scelta per progetto in `Windows/App/Views/Sidebar.xaml`, `ProjectPage.xaml` e `SettingsPage.xaml`, solo se WSL è installato (FR-023, FR-026)
- [ ] T066 [P] [US3] Aprire il terminale nella distribuzione e cartella giuste in `Windows/App/Terminal/ExternalTerminal.cs`
- [ ] T067 [US3] Includere il motore di `engine-linux` nel pacchetto, in `scripts/build-windows.ps1` e `.github/workflows/release.yml`
- [ ] T068 [US3] (PC, Claude) Verificare lo scenario 3 di `specs/003-windows-port/quickstart.md`, compresi arresto della distribuzione e SC-012

**Checkpoint**: Windows e WSL usati insieme senza confusione.

---

## Phase 6: User Story 4 - Avere tutte le funzioni del Mac (Priority: P2)

**Goal**: ogni funzione del `README.md` presente o dichiarata assente con il motivo

**Independent Test**: scenario 4 di quickstart.md, con Mac e PC affiancati

- [X] T069 [US4] Creare `Windows/App/Terminal/PseudoConsole.cs`, `Windows/App/Views/TerminalView.cs` e `Windows/App/Web/terminal.html`: ConPTY e xterm.js, passaggio dalla chat e ritorno tramite `chat.terminal` e `chat.terminalEnded`, senza scrivere l'ambiente su disco
- [X] T070 [P] [US4] Creare `Windows/App/Views/LimitsPanel.cs`: limiti, previsione, grafico settimanale e un riquadro per account secondo la sezione "Limiti" di data-model.md; contesto in `Windows/App/Views/ChatPage.cs`. **Fatti riquadro, dettaglio (`LimitsDetail.cs`), grafico, ore attive e contesto; manca un riquadro per account, che serve solo con WSL (fase 5)** **Il riquadro per account è rimandato con WSL**
- [X] T071 [P] [US4] Agenti e comandi in background: striscia in `Windows/App/Views/ChatPage.cs`, conversazione dal vivo in `AgentDetail.cs`, output e interruzione in `ShellDetail.cs`; dati in `Sources/Engine/BackgroundRequests.swift`
- [X] T072 [US4] Creare `Windows/App/Web/rich.js`: formule e Mermaid da `Resources/web/`, SVG, immagini, fonti, elenchi di attività, ragionamento; immagini remote dopo un clic. Fatti: formule, Mermaid (`Windows/App/Views/DiagramRenderer.cs`, in una pagina a parte), SVG e immagini remote (`Windows/App/Views/RemotePictures.cs`)
- [X] T073 [US4] Anteprima HTML isolata, senza rete né file (R4): `HtmlPreview` in `Windows/App/Views/MessagePage.cs` e riquadri in `Windows/App/Web/conversation.js`
- [ ] T074 [US4] Aggiungere a `Windows/App/Views/Composer.xaml` elenco "/", richiamo con ↑ e ↓, allegati da selezione, trascinamento e appunti, screenshot compresi. **Fatto in `Composer.cs`; da provare trascinamento e appunti su un PC**
- [X] T075 [P] [US4] Creare `Windows/App/Views/OpenChatsPanel.cs`: chat aperte con stato, e indicatori nella barra laterale
- [X] T076 [P] [US4] Creare `Windows/App/Views/FilesPage.cs`: navigazione, nuova cartella, rinomina, copia, spostamento, trascinamento, anteprima con spazio. **Da provare su un PC: trascinamento e appunti con Esplora file**
- [X] T077 [US4] Creare `Sources/Engine/GitRequests.swift` e `Windows/App/Views/GitPage.cs` per la vista Git di `specs/004-git-view/spec.md`, con `git` cercato nell'ambiente del progetto
- [ ] T078 [US4] (PC, Claude) Confrontare ogni voce del `README.md` tra Mac e PC e scrivere lì le differenze dichiarate con il motivo (FR-004, SC-010)

**Checkpoint**: parità raggiunta.

---

## Phase 7: User Story 5 - Le due edizioni avanzano insieme (Priority: P2)

**Goal**: una sola versione, controlli su entrambi i sistemi, Mac mai bloccato da Windows

**Independent Test**: scenario 5 di quickstart.md, in una copia di prova del repository

- [X] T079 [US5] Aggiungere a `.github/workflows/release.yml` il lavoro `release-windows`: dopo `release` e `windows`, solo con `WINDOWS_RELEASE` uguale a `true`, `releases.win.json` caricato per ultimo (contratto release.md, FR-020)
- [X] T080 [US5] Aggiungere a `.github/workflows/release.yml` l'avvio manuale con il tag da completare, che compila solo Windows e rifiuta un tag già completo
- [ ] T081 [US5] Verificare in una copia di prova del repository, non su quello vero, i casi di `specs/003-windows-port/contracts/release.md`: Windows fallito, Windows in ritardo, Mac fallito, completamento successivo. Creare la copia solo con il consenso dell'utente

**Checkpoint**: un errore di Windows si vede, ma il DMG esce comunque.

---

## Phase 8: User Story 6 - Sentirsi a casa su Windows (Priority: P2)

**Goal**: convenzioni di Windows al posto di quelle del Mac

**Independent Test**: tabella di FR-014, voce per voce

- [X] T082 [P] [US6] Creare `Windows/App/Model/RecycleBin.cs`: Cestino di Windows, conferma esplicita dove non esiste; usarlo in `Windows/App/Views/FilesPage.cs` (FR-017)
- [X] T083 [P] [US6] Creare `Windows/App/Shell/Notifications.cs`: fine, errore e attesa solo per chat non visibili, senza testo della conversazione, clic che apre la chat. **Il clic e la comparsa si verificano solo su un PC: su GitHub i programmi girano come amministratore e Windows non mostra notifiche (T087)**
- [X] T084 [P] [US6] Creare `Windows/App/Shell/TrayIcon.cs`: menu con progetti e chat recenti, app attiva a finestra chiusa, "Esci" e `--quit`
- [X] T085 [P] [US6] Creare `Windows/App/Shell/Shortcuts.cs`: scorciatoie con Ctrl, Esplora file, VS Code e copia del percorso (VS Code in `CodeEditor.cs`)
- [X] T086 [US6] Applicare tema chiaro e scuro, ingrandimento e Segoe Fluent Icons in `Windows/App/Themes/` e `Windows/App/Web/conversation.css` (FR-015, FR-016). **Senza cartella `Themes/`: i colori presi per nome si aggiornano con `Ui.Themed`**
- [ ] T087 [US6] (PC) Verificare lo scenario 6 di `specs/003-windows-port/quickstart.md`, con due schermi a ingrandimento diverso

**Checkpoint**: l'app si comporta come un'app di Windows.

---

## Phase 9: User Story 7 - Aggiornare l'app su Windows (Priority: P3)

**Goal**: aggiornamento con un clic, senza perdere preferenze né la versione funzionante

**Independent Test**: scenario 7 di quickstart.md

- [X] T088 [US7] Creare `Windows/App/Updates/Updater.cs` con Velopack: controllo all'avvio, ogni 15 minuti e su richiesta; silenzioso se una release non contiene Windows; conferma se Claude lavora (R8, FR-021)
- [X] T089 [US7] Aggiungere avviso e avanzamento in `Windows/App/Views/UpdateNotice.cs` e il controllo manuale in `Windows/App/Views/MainWindow.cs`
- [ ] T090 [US7] (PC) Verificare lo scenario 7 di `specs/003-windows-port/quickstart.md` con interruzioni a metà, e che la disinstallazione conservi progetti, chat e preferenze (FR-022)
- [ ] T091 [US7] Se T090 lascia l'app inutilizzabile, aggiungere in `Windows/App/Updates/Updater.cs` copia e ripristino della versione precedente, poi ripetere T090; altrimenti segnare l'attività come non necessaria

**Checkpoint**: aggiornamento affidabile tra due versioni di prova.

---

## Phase 10: Polish & Cross-Cutting Concerns

- [X] T092 [P] Aggiungere a `Tests/` i casi Swift del piano ancora scoperti, aggiornando i test esistenti dove la regola c'è già: opzioni extra e allegati con percorsi Windows, codifica, `\r\n`, SHA-256, consenso scaduto **Regole già coperte dai test esistenti, che girano anche su Windows; aggiunto quello di `projects.info`**
- [ ] T093 [P] Creare `Windows/Tests/ClaudeCollection.Tests.csproj` con i casi C# del piano: fixture in `Tests/Fixtures/engine/`, argomenti del terminale, scelta dell'ambiente, preferenze illeggibili
- [X] T094 [P] Aggiornare `README.md`: requisiti, installazione con l'avviso di Windows, WSL, compilazione, struttura e differenze **Fatto, con WSL dichiarato assente**
- [X] T095 [P] Aggiornare `CLAUDE.md`: motore, contratto, cartelle, comandi, regola sulle web view limitata al Mac, funzioni nuove da portare in entrambe le edizioni **Fatto**
- [X] T096 Eseguire la suite completa sui tre sistemi tramite `.github/workflows/release.yml`; correggere, ripetere i soli test falliti e poi una volta tutto
- [ ] T097 (PC, Claude) Ripetere per intero `specs/003-windows-port/quickstart.md` con il pacchetto installato e controllare SC-001…SC-012
- [ ] T098 Decidere con l'utente la firma dell'app e, se scelta, aggiungerla a `.github/workflows/release.yml` con il certificato nei segreti
- [X] T099 Con il consenso dell'utente, alzare la versione in `Info.plist`, impostare `WINDOWS_RELEASE` a `true` e pubblicare la prima versione per Windows

---

## Dependencies & Execution Order

```text
Fase 1 (prova) ─ T012: si prosegue? ─┐
Vista Git in un commit ──────────────┴─► Fase 2 (logica e motore)
                                              │
                                              ▼
                                         US1 ─► US2 ─┬─► US3 ─► US4 ─► US6
                                                     └─► US5 (T079–T080)
                                         US1, US5 ─► US7
                                         tutte ─► Fase 10
```

- **Fase 1**: T001 → T002 → T003 → T006 → T007 → T008–T011 → T012. T004 e T005 servono prima di T006.
- **Fase 2**: T013–T020 → T021–T026 → T027 → T028–T034 → T035–T037. T032 dopo T031.
- **US2** dipende da US1 per finestra e motore. **US3** riusa entrambe.
- **US4** può iniziare dopo US2 per le parti senza WSL, ma T078 richiede US3.
- **US6**: T083–T085 possono iniziare dopo US2; T082 dopo T076.
- **US7** richiede un pacchetto (T039) e i file di release (T079).
- Nessuna versione va pubblicata prima di T099 (FR-002).

## Parallel Opportunities

Due agenti non lavorano mai sullo stesso file.

- **Fase 1**: T004 e T005.
- **Fase 2**: T014–T019 insieme; poi T022, T023 e T025, T026; poi T033 e T034.
- **US1**: T041 e T042; poi T046 e T047.
- **US2**: T052 e T057 mentre procede T050–T051.
- **US3**: T066 mentre procede T062.
- **US4**: T070, T071, T075 e T076, integrando `ChatPage.xaml` nella sessione principale.
- **US6**: T082–T085 insieme.
- **Fase 10**: T092–T095 insieme.

Protocollo, processi, consensi e protezioni della pagina (T021, T024, T029–T031, T051, T054, T061) restano alla sessione principale.

## Implementation Strategy

1. **Prima la prova**: fase 1, poi una decisione. Costa poco rispetto al resto e può fermare tutto.
2. **MVP interno**: fase 2, US1 e US2. È la prima versione con cui lavorare, ma non si pubblica.
3. **Incrementi**: US3, US4, US5, US6 e US7, ognuna chiusa da una prova su PC.
4. **Pubblicazione**: solo dopo la fase 10.
