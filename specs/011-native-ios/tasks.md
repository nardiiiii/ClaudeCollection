# Tasks: App nativa per iPhone e iPad, con la logica condivisa

**Input**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: secondo `CLAUDE.md` si scrivono e si eseguono alla fine di ogni parte che si pubblica; durante il lavoro si controlla solo la compilazione. Fanno eccezione T017 e T026, mirati: novità, ricerca e chiavi sono difficili da verificare leggendo, e tutto il resto ne dipende.

**Formato**: `[ID] [P?] [Storia] Descrizione`. **[P]** = si può svolgere insieme ad altre attività: file diversi e nessuna dipendenza aperta.

**Regole per tutte le attività**: nessun branch né copia del progetto; i subagenti non compilano; mai due subagenti sullo stesso file. La sessione principale tiene `Sources/Link/`, `Sources/Remote/`, `Sources/Phone/` e i consensi; le schermate vanno ai subagenti. In `iOS/Native/` nessuna regola su *che cosa* mostrare: se manca, si aggiunge alla logica condivisa ([shared-code.md](./contracts/shared-code.md)). Le aggiunte al Mac non tolgono né cambiano nulla di ciò che legge l'app 1.0.1.

**Chiusura (2027-01-02)**: la specifica è chiusa per decisione dell'utente. Le attività senza spunta non sono state fatte: T074–T079, le notifiche ad app chiusa, sono rimandate e ripartono dalla prova P; T059 e T083 restano non verificate, perché richiedono un iPhone vero, e si correggono i problemi che emergono dall'uso.

**Ordine delle storie**: la 7 viene prima della 6, perché la nuova app si pubblica appena fa ciò che fa quella attuale. Le notifiche ad app chiusa (storia 4) stanno in una fase propria, dopo la prova P.

---

## Phase 1: Preparazione

**Scopo**: un secondo target che si compila, accanto all'app attuale.

- [X] T001 Aggiungere a `iOS/ClaudeCollection.xcodeproj` il target e lo schema condiviso `Nativa`: cartelle sincronizzate `iOS/Native/`, `Sources/Link/` e `Sources/Remote/`, identificativo `local.claudeprojects.ios.dev`, iPhone e iPad, iOS 26, `Resources/web` incluso, nessun team salvato (R7)
- [X] T002 [P] Creare `iOS/Native/Info.plist` con i testi di `iOS/App/Info.plist`, più quelli per foto e scatti da allegare, e `iOS/Native/Assets.xcassets` con l'icona attuale
- [X] T003 Creare `iOS/Native/NativeApp.swift` con una schermata vuota e compilare lo schema con il comando di `quickstart.md`
- [X] T004 [P] Compilare anche lo schema `Nativa` in `.github/workflows/ios.yml`, senza pubblicarlo (FR-011)

---

## Phase 2: Fondamenta

**Scopo**: tipi e disegno comuni, aggiunte di base sul Mac. ⚠️ Nessuna storia può iniziare prima. Nessuna regola cambia.

- [X] T005 Spostare `JSONObject` da `Sources/Chat/ClaudeProtocol.swift` a `Sources/Platform/Json.swift`, e creare `Sources/Platform/Look.swift` con i nomi comuni di colori e immagini, escluso dal motore in `Package.swift` (R2)
- [X] T006 [P] Rendere compilabili per iOS `Sources/Chat/Highlighter.swift`, `Markdown.swift`, `AnsiText.swift`, `WebRenderer.swift` e `ClawdScript.swift`, separando ciò che è solo del Mac. Se uno non si adatta, condividerne la parte senza vista (R2, FR-002)
- [X] T007 [P] Creare `Sources/Projects/ChatGroups.swift` con i gruppi per data oggi in `Sources/Chat/ChatListPanel.swift`, e usarlo lì
- [X] T008 Aggiungere al target `Nativa`, uno per uno, i file condivisi di R1, e a `scripts/make_ipa.sh` il controllo che ferma la preparazione se ne trova uno vietato (`contracts/shared-code.md`, regola 4, FR-008, FR-009, FR-014)
- [X] T009 Aggiungere a `Sources/Phone/PhoneServer.swift` `name` e `features` in `/api/mac`, e a `Sources/Phone/PhoneContent.swift` `openChats` in `overview` (`contracts/mac-api.md`)
- [X] T010 Tenere in `Sources/Phone/PhoneContent.swift` l'ultimo avviso di ogni chat aperta, da `ChatManager.onEvent` in `Sources/App.swift`, secondo `data-model.md`, `Avviso.id`, `Avviso.kind`, `Avviso.date` e le regole di quando si toglie (R10)
- [X] T011 Verificare `swift build`, il motore e i due schemi di `iOS/ClaudeCollection.xcodeproj` (FR-012)

**Controllo**: app per Mac e app 1.0.1 si comportano come prima.

---

## Phase 3: Storia 2 - Vedere le stesse cose su ogni edizione (P1)

**Obiettivo**: il client riceve e applica ciò che manda il Mac, una volta sola e in modo provato.

**Prova indipendente**: T017; poi, con le schermate, confronto affiancato tra Mac e iPhone (`quickstart.md`, "Per storia", 2).

- [X] T012 [P] [US2] Creare `Sources/Remote/RemoteModels.swift`: elementi, campi, richieste, differenze, limiti e Git nel formato di `specs/003-windows-port/contracts/engine.md`, fuori dal motore in `Package.swift`. Un `kind` ignoto diventa `unknown` e resta visibile (`data-model.md`, "RemoteChat, RemoteGit, RemoteOverview")
- [X] T013 [US2] Creare `Sources/Remote/RemoteChat.swift`: istantanea, `chat.text`, `chat.items`, `chat.changed`, agenti e output dei comandi (FR-010)
- [X] T014 [P] [US2] Creare `Sources/Remote/RemoteGit.swift`: istantanea, cronologia da una riga in poi, campi cambiati, trasferimenti
- [X] T015 [P] [US2] Creare `Sources/Remote/RemoteOverview.swift`: progetti, righe, preferiti, chat aperte, limiti; righe visibili secondo livelli e righe chiuse, con le chat aperte sempre mostrate (R5)
- [X] T016 [US2] Creare `Sources/Remote/LiveFeed.swift`: legge il flusso da `MacConnection`, riconosce battito, `hello`, `bye` e `gone`, e segnala il silenzio entro 15 secondi
- [X] T017 [US2] Scrivere `Tests/RemoteTests.swift` contro il `PhoneServer` vero: stesso stato di una nuova istantanea, ogni elemento di `EngineMessages` letto, righe uguali a `SidebarNode.visible`. Sostituire il finto telefono di `Tests/PhoneStreamTests.swift`. Eseguire solo `swift test --filter RemoteTests`

**Controllo**: il client vero segue una chat del server vero senza interfaccia.

---

## Phase 4: Storia 4 - Avere tutti i Mac in un solo elenco (P1)

**Obiettivo**: più Mac collegati insieme, ognuno come una cartella che si espande.

**Prova indipendente**: app installata e app di sviluppo come due Mac (`quickstart.md`, "Che cosa serve"): espandere entrambi, spegnerne uno.

- [X] T018 [US4] Estendere `Sources/Link/MacFinder.swift` e la verifica in `Sources/Link/MacConnection.swift` alla ricerca di più identità in un solo giro, senza inviare nulla, con "non trovato" per ciascun Mac alla fine dei suoi indirizzi. L'app 1.0.1 usa ancora la forma attuale (R4, FR-030)
- [X] T019 [P] [US4] Creare `iOS/Native/Link/Keychain.swift`: un elemento per Mac secondo `data-model.md`, `Mac ricordato.identity`, `Mac ricordato.key`, `Mac ricordato.port`, `Mac ricordato.address`, `Mac ricordato.networks`, `Mac ricordato.name`, `Mac ricordato.ownName`, `Mac ricordato.order`, `Mac ricordato.added`
- [X] T020 [P] [US4] Creare `iOS/Native/LocalState.swift`: file protetto e fuori dai backup con `data-model.md`, `Stato locale.view`, `Stato locale.expanded`, `Stato locale.drafts`, `Stato locale.mutedMacs`; cancellazione per Mac (FR-007, FR-017)
- [X] T021 [US4] Creare `Sources/Remote/MacSession.swift`: un Mac con gli stati di `data-model.md`, `MacSession.state`, un solo flusso, richieste con la sola chiave di quel Mac, `MacSession.overview`, `MacSession.canWrite`, `MacSession.boot`, `MacSession.features`, `MacSession.version` e `MacSession.lastData` (FR-029, FR-030)
- [X] T022 [US4] Creare `Sources/Remote/MacList.swift`: tutte le sessioni, ricerca comune, vista di dettaglio solo sul Mac davanti, righe con il Mac al livello 0, ricerca tra tutti i Mac con quelli esclusi (FR-019, FR-027, FR-032, FR-033)
- [X] T023 [P] [US4] Creare `iOS/Native/Link/PairView.swift`: fotocamera, aggiunta di un Mac senza toccare gli altri, stesso Mac inquadrato due volte, messaggi di errore di oggi
- [X] T024 [P] [US4] Creare `iOS/Native/List/MacListView.swift` e `iOS/Native/List/ListRow.swift`: righe di `data-model.md`, "Riga dell'elenco"; espandi e comprimi, attività e avvisi anche a Mac compresso, riordino, nome sul telefono, scollega con conferma (FR-028)
- [X] T025 [P] [US4] Creare `iOS/Native/Link/MacHelpView.swift`: motivo per cui un Mac non si trova, "Riprova", indirizzo a mano, revocato, versioni non compatibili, per il solo Mac interessato
- [X] T026 [US4] Aggiungere a `Tests/RemoteTests.swift` i casi di più Mac del piano: chiave mai al Mac sbagliato anche con indirizzi scambiati, Mac muto che non ritarda l'altro, due Mac trovati in un giro, stesso percorso su due Mac. Eseguire solo questi
- [X] T027 [US4] Creare `iOS/Native/RootView.swift`: navigazione che affianca elenco e contenuto quando c'è spazio, ritorno alla vista salvata, flussi chiusi in secondo piano

**Controllo**: due Mac nell'elenco, uguali a ciascun Mac; spegnerne uno non tocca l'altro.

---

## Phase 5: Storia 1, lettura - Seguire una chat in un'app vera (P1) 🎯 MVP

**Obiettivo**: leggere e seguire qualsiasi chat.

**Prova indipendente**: prova A di `quickstart.md`.

- [X] T028 [P] [US1] Creare `iOS/Native/Chat/ChatListView.swift`: chat di un progetto a gruppi, con `ChatGroups` e filtro
- [X] T029 [US1] Creare `iOS/Native/Chat/ConversationList.swift`: `LazyVStack` con righe confrontabili, posizione conservata, messaggi precedenti, "vai in fondo" (R6)
- [X] T030 [P] [US1] Creare `iOS/Native/Chat/MessageRows.swift`: messaggi dell'utente e di Claude, ragionamento, avvisi, elementi sconosciuti; selezione, copia e condivisione (FR-004)
- [X] T031 [P] [US1] Creare `iOS/Native/Chat/ToolRow.swift`: azioni con esito, elenchi di attività, fonti, risposte, immagini, codice, testi lunghi con il resto su richiesta; HTML solo come codice (FR-021)
- [X] T032 [P] [US1] Creare `iOS/Native/Chat/DiffView.swift`: differenze leggibili su schermo stretto, parti cambiate in evidenza
- [X] T033 [P] [US1] Creare `iOS/Native/Chat/Pictures.swift`: ingrandimento, immagini del Mac, immagini su internet solo dopo avere mostrato l'indirizzo completo (FR-018); link aperti nel browser
- [X] T034 [US1] Creare `iOS/Native/Chat/ChatView.swift`: titolo con progetto e Mac, stato del collegamento con l'ora degli ultimi dati, vista non più disponibile (FR-001)
- [X] T035 [US1] Preparare con uno script una chat di prova da 2.000 messaggi con ogni tipo di contenuto in `scripts/make_long_chat.py`, e provarla nel simulatore

**⛔ T036 decide se continuare**

- [X] T036 [US1] Eseguire **con l'utente** la prova A di `quickstart.md` su un iPhone vero e scriverne gli esiti in `specs/011-native-ios/quickstart.md`. Se scorrimento o selezione non riescono, applicare l'alternativa di R6 in `iOS/Native/Chat/ConversationList.swift` e ripetere

---

## Phase 6: Storia 1, scrittura - Guidare una chat (P1)

**Obiettivo**: scrivere, rispondere ai consensi, interrompere.

**Prova indipendente**: `quickstart.md`, "Per storia", 1, anche con VoiceOver e testo massimo.

- [X] T037 [US1] Creare `Sources/Remote/RemoteActions.swift`: `data-model.md`, `Azione.id` e `Azione.stato`; esito chiesto dopo 15 secondi, mai una ripetizione, rifiuto immediato senza collegamento. Ogni azione resta legata alla sessione da cui nasce
- [X] T038 [US1] Creare `iOS/Native/Chat/RequestView.swift`: consensi, piani e domande con contenuto intero e differenze, Mac e progetto in vista, pulsanti fuori dalla conversazione e raggiungibili con il testo massimo (FR-022, FR-031)
- [X] T039 [P] [US1] Creare `iOS/Native/Chat/ComposerView.swift`: campo che cresce, bozza salvata, coda, "Invia subito", interrompi; sola lettura spiegata
- [X] T040 [P] [US1] Creare `iOS/Native/Chat/ChatOptions.swift`: modalità, modello, contesto, rinomina; accesso completo mai offerto
- [X] T041 [P] [US1] Creare `iOS/Native/Chat/TaskViews.swift`: agenti e comandi in background, con output dal vivo e arresto
- [X] T042 [US1] Collegare le nuove viste in `iOS/Native/Chat/ChatView.swift`, compresi nuova chat, ripresa di una salvata e avviso `inUse`

**Controllo**: una sessione intera di lavoro dal telefono, senza toccare il Mac.

---

## Phase 7: Storia 3 - Agire solo attraverso il Mac (P1)

**Obiettivo**: il telefono non lavora né decide da solo.

**Prova indipendente**: `quickstart.md`, "Per storia", 3.

- [X] T043 [US3] Verificare che nell'eseguibile iOS non ci siano i file vietati e che ogni richiesta di `iOS/Native/` e `Sources/Remote/` passi da `Sources/Link/MacConnection.swift`, tranne le immagini scelte dall'utente in `iOS/Native/Chat/Pictures.swift` (FR-013–FR-016, FR-018)
- [X] T044 [US3] Scrivere in `Tests/RemoteTests.swift` i casi di azione con risposta persa, e in `Tests/PhoneServerTests.swift` la compatibilità: i campi letti dall'app 1.0.1 ci sono ancora (FR-024)

---

## Phase 8: Storia 5 - Consultare e gestire file e Git (P2)

**Obiettivo**: viste File, Git e limiti complete.

**Prova indipendente**: le prove delle storie 6, 7 e 8 di `specs/009-phone-live`.

- [X] T045 [US5] Creare `Sources/Remote/RemoteFiles.swift`: cartelle aperte, ricerca, lettura a parti con versione, novità del disco
- [X] T046 [P] [US5] Creare `iOS/Native/Files/FilesView.swift`: elenco, ricerca, menu della pressione lunga con crea, rinomina, duplica, sposta, Cestino con conferma
- [X] T047 [P] [US5] Creare `iOS/Native/Files/FileView.swift`: testo a parti fino a 20 MB, Markdown, immagini, file cambiato o sparito
- [X] T048 [P] [US5] Creare `iOS/Native/Git/GitView.swift` e `iOS/Native/Git/GraphColumn.swift`: intestazione, modifiche, cronologia con grafo, push e pull con conferma ed esito
- [X] T049 [P] [US5] Creare `iOS/Native/Git/CommitView.swift`: messaggio, tutti i branch e tag, file e differenze con `iOS/Native/Chat/DiffView.swift`
- [X] T050 [P] [US5] Creare `iOS/Native/Limits/LimitsView.swift`: limiti di ogni Mac con testi, barre e grafico ricevuti, aperti dalla riga del Mac
- [X] T051 [US5] Unire Chat, File e Git nella vista del progetto in `iOS/Native/ProjectView.swift`, conservando posizione e cartelle aperte

---

## Phase 9: Storia 7 - Passare alla nuova app senza accorgersene (P2)

**Obiettivo**: pubblicare la nuova app al posto di quella attuale.

**Prova indipendente**: `quickstart.md`, "Per storia", 7.

- [X] T052 [P] [US7] Creare `iOS/Native/Notices.swift`: notifica locale per ogni avviso nuovo, non per quelli già presenti all'apertura né per la chat davanti; tocco che apre la chat dopo il blocco; rimozione quando l'avviso non vale più (FR-040, FR-042, R10)
- [X] T053 [P] [US7] Portare `iOS/App/AppLock.swift` in `iOS/Native/AppLock.swift` senza cambiarne le regole (`data-model.md`, `Preferenze.isLocked`), e coprire anche fogli e pannelli
- [X] T054 [P] [US7] Creare `iOS/Native/SettingsView.swift`: Mac collegati, blocco, notifiche per tutti (`data-model.md`, `Preferenze.notificationsEnabled`) o per Mac, versione; dice per ogni Mac se gli avvisi arrivano ad app chiusa e perché (FR-044)
- [X] T055 [US7] Aggiungere a `iOS/Native/Link/Keychain.swift` il passaggio dall'elemento `mac`/`linked`, tolto solo dopo avere riletto il nuovo (R8, FR-023, FR-024)
- [X] T056 [US7] Sostituire `iOS/App/` con `iOS/Native/` in `iOS/ClaudeCollection.xcodeproj`: un solo target, identificativo `local.claudeprojects.ios`, versione 2.0.0; aggiornare `.github/workflows/ios.yml` e `scripts/make_ipa.sh` (FR-003)
- [X] T057 [US7] Togliere `Resources/web/phone/` e le sue esclusioni in `scripts/build.sh`, `scripts/dev.sh`, `scripts/make_dmg.sh` e `Windows/App/ClaudeCollection.csproj`; lasciare sul Mac le richieste usate dall'app 1.0.1
- [X] T058 [P] [US7] Aggiornare `README.md`, `iOS/novita.txt` e le regole dell'app iPhone in `CLAUDE.md` (FR-026)
- [ ] T059 **Non verificata** [US7] Eseguire `swift test`, il motore e la compilazione iOS; poi **con l'utente** l'aggiornamento sopra la 1.0.1 su un iPhone vero, le combinazioni di versioni e le prove delle storie 1–5 di `specs/011-native-ios/quickstart.md` (FR-025, SC-001, SC-008, SC-010)

**Controllo**: app iPhone 2.0.0 pronta. La pubblicazione avviene con il push, che si chiede all'utente.

---

## Phase 10: Storia 6 - Fare dal telefono ciò che oggi si fa solo sul Mac (P2)

**Obiettivo**: funzioni aggiunte a quelle dell'app attuale (FR-020); ogni gruppo si pubblica da solo, alzando la versione dell'app e di `Info.plist`.

**Prova indipendente**: `quickstart.md`, "Per storia", 6.

**Allegati**

- [X] T060 [US6] Creare `Sources/Phone/PhoneUploads.swift` e accettare `POST /api/attachment` in `Sources/Phone/PhoneServer.swift`: controlli prima del corpo, pezzi, ripresa, pulizia, chiusura dopo 60 secondi senza progressi (`contracts/mac-api.md`; `data-model.md`, "Allegati ricevuti")
- [X] T061 [US6] Accettare `attachments` e `files` in `chat.send` in `Sources/Phone/PhoneActions.swift`, spostando i file tra gli allegati solo all'invio (FR-034)
- [X] T062 [US6] Creare `Sources/Remote/Uploads.swift`: `data-model.md`, `Allegato in invio.stato`, limiti di numero e dimensione della stessa sezione, ripresa dal punto ricevuto, messaggio solo con tutti gli allegati pronti
- [X] T063 [P] [US6] Creare `iOS/Native/Chat/AttachmentPicker.swift`: foto, scatto, file del telefono e del progetto, HEIC convertite in JPEG, anteprime e avanzamento

**Campo di testo e chat**

- [X] T064 [US6] Aggiungere `GET /api/commands` in `Sources/Phone/PhoneContent.swift` e `chat.close` e `chat.perform` in `Sources/Phone/PhoneActions.swift` (`contracts/mac-api.md`)
- [X] T065 [US6] Aggiungere a `iOS/Native/Chat/ComposerView.swift` l'elenco "/" con `SlashSearch`, i messaggi già inviati con `PromptHistory`, il messaggio suggerito; e a `iOS/Native/Chat/ChatView.swift` chiusura, ripresa dopo un errore e "Continua ultima chat" (FR-039)
- [X] T066 [P] [US6] Creare `iOS/Native/Chat/ClawdView.swift` e `iOS/Native/Chat/ClawdWardrobeView.swift` con `ClawdScript`, fermo se il sistema riduce il movimento, con interruttore in `iOS/Native/SettingsView.swift` (`data-model.md`, `Preferenze.showsClawd`, `Preferenze.clawdOutfit`)

**Progetti, file e Git**

- [X] T067 [US6] Estrarre in `Sources/Projects/ProjectActions.swift` le regole su nome, Cestino, duplicazione e creazione oggi in `Sources/App.swift` e `Sources/ProjectFiles.swift`, senza cambiare le finestre del Mac (R13)
- [X] T068 [US6] Aggiungere `project.create`, `project.rename`, `project.duplicate`, `project.trash`, `project.favorite` e `git.fetch` in `Sources/Phone/PhoneActions.swift`, con fiducia solo per la cartella appena creata (FR-021, FR-035, FR-036, FR-038) — **`git.fetch` è sostituita da `specs/013-git-actions`**
- [X] T069 [P] [US6] Creare `iOS/Native/List/ProjectMenu.swift` con nuovo progetto, nome, duplica, Cestino e preferiti, conferme e avvisi del Mac
- [X] T070 [US6] Aggiungere `GET /api/download` in `Sources/Phone/PhoneContent.swift` e la ricezione su file in `Sources/Link/MacConnection.swift`; anteprima, condivisione e pulizia delle copie in `iOS/Native/Files/ShareFile.swift` (FR-037)
- [X] T071 [P] [US6] Aggiungere "Controlla il remoto" a `iOS/Native/Git/GitView.swift`, con il motivo del rifiuto — **fatto con "Fetch…" nel menu Git di `specs/013-git-actions`**
- [X] T072 [US6] Scrivere `Tests/PhoneUploadsTests.swift` e i casi sui progetti in `Tests/PhoneActionsTests.swift` secondo il piano, poi eseguire `swift test` una volta

---

## Phase 11: Storia 4, notifiche ad app chiusa (P1, dopo la prova)

**Obiettivo**: avvisi anche a telefono bloccato, per chi ha l'account a pagamento.

**Prova indipendente**: prova P di `quickstart.md`.

- [X] T073 [US4] Creare `Sources/Link/NoticeBox.swift` (AES-GCM) e una versione di prova dell'estensione in `iOS/Notice/`, con la chiave di `data-model.md`, "Chiave degli avvisi", nel Portachiavi condiviso (R11)

**⛔ T074 decide se continuare**

- [ ] T074 **Rimandata** [US4] Eseguire **con l'utente** la prova P, con un account a pagamento, e scriverne gli esiti in `specs/011-native-ios/quickstart.md`. Solo testo generico: togliere `iOS/Notice/`. Nessun avviso: fermarsi e riparlarne
- [ ] T075 **Rimandata** [US4] Creare `Sources/Phone/PhonePush.swift`: file di `data-model.md`, `Chiave per le notifiche.keyID`, `Chiave per le notifiche.teamID`, `Chiave per le notifiche.p8` e `Dati per gli avvisi.push`; JWT, invio, risposte di Apple, regole di quando parte (`contracts/push.md`, FR-041–FR-043)
- [ ] T076 **Rimandata** [US4] Accettare `POST /api/push` in `Sources/Phone/PhoneServer.swift`, anche in sola lettura; cancellare i dati con la revoca
- [ ] T077 **Rimandata** [P] [US4] Aggiungere a `Sources/Phone/PhoneSheet.swift` chiave, Key ID, Team ID, "Invia una prova" e "Togli"
- [ ] T078 **Rimandata** [US4] Registrare il telefono presso ogni Mac in `iOS/Native/Notices.swift`, leggendo identificativo e ambiente dal profilo, e mostrare lo stato vero in `iOS/Native/SettingsView.swift` (FR-044)
- [ ] T079 **Rimandata** [US4] Scrivere `Tests/PhonePushTests.swift` secondo il piano, eseguire `swift test` una volta e spiegare in `README.md` come attivare le notifiche, per chi non programma

---

## Phase 12: Storia 8 - Usare bene l'iPad (P3)

**Obiettivo**: elenco accanto al contenuto, tastiera fisica, schermi pieghevoli.

**Prova indipendente**: `quickstart.md`, "Per storia", 8.

- [X] T080 [US8] Rifinire in `iOS/Native/RootView.swift` il passaggio tra una e due colonne con rotazione, finestra stretta e iPhone Duo, senza perdere vista e bozza (FR-006)
- [X] T081 [P] [US8] Aggiungere in `iOS/Native/Keys.swift` invio con ⌘↩, ricerca, nuova chat, interruzione e cambio tra Chat, File e Git

---

## Phase 13: Rifiniture

- [X] T082 [P] Rivedere ogni schermata di `iOS/Native/` con la skill `apple-design`: aspetto chiaro e scuro, testo massimo, VoiceOver, movimento ridotto (FR-004, FR-005, SC-006) — **senza VoiceOver**, mai provato
- [ ] T083 **Non verificata** Misurare SC-004, SC-005, SC-007, SC-011 e SC-014 e scrivere i risultati in `specs/011-native-ios/quickstart.md` — **in parte**: SC-007 solo per pochi minuti nel simulatore; il resto richiede un iPhone vero
- [X] T084 Rivedere la sicurezza di `Sources/Phone/` e `Sources/Remote/` con la skill `security-review`, poi eseguire tutti i controlli automatici di `specs/011-native-ios/quickstart.md`

---

## Dipendenze

```text
Preparazione → Fondamenta → US2 → US4 → US1 lettura → ⛔ prova A
                                                        ├→ US1 scrittura ─┐
                                                        └→ US5 ───────────┴→ US3 → US7 (app 2.0.0)
                                                                                   ├→ US6, a gruppi
                                                                                   ├→ ⛔ prova P → notifiche ad app chiusa
                                                                                   └→ US8
```

- T043 e T044 si chiudono dopo la storia 5, così comprendono anche file e Git.
- T005 viene prima di T006; T012 prima di T013–T015; T018 prima di T022.
- T041 usa T013; T049 usa T032; T065 usa T039; T069 usa T068.
- T055 prima di T056, e T056 prima di T057. T057 solo dopo che le prove di T036 e delle storie 1–5 sono riuscite.
- `PhoneServer.swift`, `PhoneContent.swift` e `PhoneActions.swift` ricorrono in più fasi: lì si lavora in sequenza.

## Attività in parallelo

| Fase | Insieme |
|------|---------|
| 2 | T006, T007 |
| Storia 2 | T014, T015 |
| Storia 4 | T019, T020; poi T023, T024, T025 |
| Storia 1, lettura | T028, T030, T031, T032, T033 |
| Storia 1, scrittura | T039, T040, T041 |
| Storia 5 | T046, T047, T048, T049, T050 |
| Storia 7 | T052, T053, T054 |
| Storia 6 | T063, T066; T069, T071 |

Sono quasi tutte schermate, ognuna in un file suo: adatte ai subagenti Haiku, con i modelli di `Sources/Remote/` già pronti.

## Strategia

1. **MVP**: fasi 1–5. Si leggono le chat di più Mac in un'app nativa. Non si pubblica: serve a decidere con la prova A.
2. **Prima pubblicazione**: fasi 6–9. L'app 2.0.0 fa tutto ciò che fa quella attuale, più i Mac insieme e le notifiche ad app aperta.
3. **Aggiunte**: fasi 10–12, ognuna pubblicabile da sola.

Alla fine di ogni fase si compila tutto e si fa un commit, con la versione di `Info.plist` alzata. Il push si chiede sempre all'utente.
