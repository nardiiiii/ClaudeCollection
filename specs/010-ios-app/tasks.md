# Tasks: App per iPhone al posto del portale web

**Input**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/](./contracts/), [quickstart.md](./quickstart.md)

**Tests**: secondo `CLAUDE.md`, i test si scrivono e si eseguono alla fine, e durante il lavoro si controlla solo la compilazione. Fa eccezione T031, da fare prima della prova su iPhone: verifica e ricerca sono difficili da controllare leggendo e da loro dipende la sicurezza. Prima di ogni push si esegue l'intera suite.

**Formato**: `[ID] [P?] [Storia] Descrizione`. **[P]** = si può svolgere insieme ad altre attività: file diversi e nessuna dipendenza aperta.

**Regole per tutte le attività**: nessun branch né copia del progetto; i subagenti non compilano; mai due subagenti sullo stesso file. `PhoneServer.swift`, `PhoneSheet.swift`, `MacLink.swift` e `phone.js` ricorrono in più fasi: lì si lavora in sequenza. Certificato, verifica, chiavi, inoltro delle pagine e dati salvati restano alla sessione principale.

**Ordine delle storie**: la storia 6 (P2) viene prima della 4 (P1), perché i suoi suggerimenti servono alla prova su iPhone che decide se continuare.

---

## Phase 1: Preparazione

**Scopo**: un progetto iOS vuoto che si compila.

- [X] T001 Creare `iOS/ClaudeCollection.xcodeproj` con cartelle sincronizzate per `iOS/App/` e `Sources/Link/`: iPhone e iPad, iOS 26, identificativo `local.claudeprojects.ios`, versione 1.0.0, schema condiviso, nessun team di sviluppo salvato (R10)
- [X] T002 [P] Creare `iOS/App/Info.plist` con i testi in italiano per fotocamera, rete locale e Face ID, tutti gli orientamenti e nessuna autorizzazione speciale (R12, FR-032)
- [X] T003 [P] Creare `iOS/App/Assets.xcassets` con l'icona ricavata da `AppIcon.icns`, 1024 px e senza trasparenza
- [X] T004 [P] Aggiungere a `.gitignore` i dati personali di Xcode e le cartelle di compilazione di `iOS/`
- [X] T005 Creare `iOS/App/ClaudeCollectionApp.swift` con una schermata vuota e verificare la compilazione per il simulatore con il comando di `quickstart.md`

---

## Phase 2: Fondamenta

**Scopo**: codice comune e porta cifrata. ⚠️ Nessuna storia può iniziare prima.

- [X] T006 [P] Creare `Sources/Link/LinkCode.swift`: scrittura e lettura del codice QR, numeri di protocollo e confronto delle versioni, secondo `contracts/phone-link.md`; stesse regole per `data-model.md`, `Mac ricordato.identity` e `Mac ricordato.port`
- [X] T007 [P] Creare `Sources/Link/LocalNetwork.swift`: reti del dispositivo con ampiezza, indirizzi da provare (`data-model.md`, `Rete ricordata.address` e `Rete ricordata.prefix`), uguaglianza tra reti, indirizzi privati ammessi (R7)
- [X] T008 [P] Creare `Sources/Link/MacIdentity.swift`: impronta della chiave pubblica per entrambi i sistemi; solo su Mac chiave P-256, certificato in memoria (R1) e file dell'identità (`data-model.md`, "Identità": permessi, scrittura atomica, esclusione dai backup, file non valido) (FR-001)
- [X] T009 Creare `Sources/Link/MacConnection.swift`: `NWConnection` con TLS 1.3, verifica dell'impronta prima di inviare, nessuna ripresa di sessione (R3, FR-016); client HTTP/1.1 con risposta intera o a pezzi, annullamento, esiti `verified`, `stranger`, `silent`, `denied` di `data-model.md`
- [X] T010 Separare in `Sources/Phone/PhoneServer.swift` ciò che vale per entrambe le porte (telefoni, permessi, flussi, risposte) dall'ascolto, senza cambiare il portale; `PhoneServerTests` deve restare verde
- [X] T011 Creare `Sources/Phone/PhoneListener.swift`: ascolto cifrato sulla porta 47616 (47626 con `DEBUG`), solo IPv4 da indirizzi privati, su tutte le reti, con posti separati per gli sconosciuti e 10 secondi per la richiesta (R7, R8, FR-017, FR-018, FR-020)
- [X] T012 Aggiungere a `Sources/Phone/PhoneServer.swift` le regole della porta cifrata: ordine dei controlli di `contracts/phone-link.md`, sempre e solo 401 senza chiave, nessuna pagina, 426 per il protocollo; chiave valida solo sulla porta da cui è nata (`data-model.md`, `PhoneDevice.isApp` e `PhoneDevice.keyDigest`) (FR-019, FR-022)
- [X] T013 Rispondere a `GET /api/mac` in `Sources/Phone/PhoneServer.swift` con protocollo, versione e reti del Mac senza VPN
- [X] T014 Verificare `swift build`, `COLLECTION_ENGINE=1 swift build --scratch-path .build-engine` e la compilazione iOS

**Controllo**: con `DEBUG` il Mac ascolta sulla porta cifrata e risponde 401 a chiunque; il portale funziona come prima.

---

## Phase 3: Storia 1 - Collegare l'iPhone una volta sola (P1) 🎯 MVP

**Obiettivo**: si inquadra il codice e l'iPhone ricorda il Mac.

**Prova indipendente**: prove 1 e 2 del passo 3 di `quickstart.md`.

- [X] T015 [US1] Aggiungere a `Sources/Phone/PhoneServer.swift` il codice per l'app: 10 minuti, una volta sola, annullato dopo 5 errori, rinnovato se cambia l'indirizzo; `POST /api/pair` con nome del telefono (`data-model.md`, `PhoneDevice.name`), senza consumare il codice su 426 (FR-002, R8)
- [X] T016 [US1] Mostrare in `Sources/Phone/PhoneSheet.swift`, solo con `DEBUG`, attivazione dell'accesso per l'app (`data-model.md`, "Preferenze", `phoneAppEnabled`), codice QR e invito a inquadrarlo dall'app e non dalla Fotocamera
- [X] T017 [P] [US1] Creare `iOS/App/Keychain.swift`: salva, legge e cancella il Mac ricordato come unico elemento, solo su questo dispositivo e a iPhone sbloccato (`data-model.md`, `Mac ricordato.identity`, `Mac ricordato.key`, `Mac ricordato.port`, `Mac ricordato.address`, `Mac ricordato.networks`) (FR-003)
- [X] T018 [US1] Creare `iOS/App/MacLink.swift`: stati di `data-model.md`, collegamento con il codice, richiesta di `/api/mac`, conferma prima di sostituire un Mac già collegato (FR-004)
- [X] T019 [P] [US1] Creare `iOS/App/PairView.swift`: fotocamera, messaggi per codice scaduto, estraneo o di formato più recente, permesso negato con passaggio alle Impostazioni
- [X] T020 [US1] Mostrare in `iOS/App/ClaudeCollectionApp.swift` la schermata giusta per ogni stato; da collegato, per ora, solo "Collegato a" con l'indirizzo

**Controllo**: nel simulatore, dove manca la fotocamera, il collegamento si prova passando il testo del codice con un argomento di avvio, solo con `DEBUG`.

---

## Phase 4: Storia 3 - Parlare solo con il proprio Mac (P1)

**Obiettivo**: nessun estraneo riceve dati, nessuno legge il traffico.

**Prova indipendente**: prove 6 e 9 del passo 3 di `quickstart.md`.

- [X] T021 [US3] Rivedere in `Sources/Link/MacConnection.swift` e `iOS/App/MacLink.swift` che ogni collegamento, compresi ultimo indirizzo, codice e indirizzo a mano, passi dalla stessa verifica, senza un modo per continuare lo stesso (FR-013, FR-014, FR-015)
- [X] T022 [US3] Distinguere in `iOS/App/MacLink.swift` un 401 del Mac verificato, che porta a "revocato", dalla risposta di un estraneo, che si ignora (`data-model.md`, "Stati")
- [X] T023 [P] [US3] Scrivere in una cartella temporanea fuori dal progetto il finto Mac per la prova 6: stessa porta, altra identità, registra ogni byte ricevuto; da eliminare alla fine

---

## Phase 5: Storia 2 - Ritrovare il Mac quando cambia indirizzo (P1)

**Obiettivo**: si apre l'app e il Mac c'è, anche a un altro indirizzo.

**Prova indipendente**: prove 2, 3, 4 e 5 del passo 3 di `quickstart.md`.

- [X] T024 [US2] Creare `Sources/Link/MacFinder.swift`: ultimo indirizzo, ricerca dopo 1,5 secondi, ordine delle reti, 64 tentativi insieme, tempi per Wi-Fi e altre reti in due soli valori, annullamento (R6, FR-006, FR-007, FR-010, FR-011)
- [X] T025 [US2] Usare la ricerca in `iOS/App/MacLink.swift`: all'apertura, al ritorno nell'app, al cambio di rete e se il collegamento cade; mai in secondo piano (FR-011, FR-012)
- [X] T026 [US2] Ricordare in `iOS/App/MacLink.swift` indirizzo e rete a ogni collegamento riuscito (`data-model.md`, `Mac ricordato.address` e `Mac ricordato.networks`) (FR-008, FR-009)
- [X] T027 [US2] Creare `iOS/App/SearchView.swift` con lo stato della ricerca e "Annulla", sopra la vista aperta

---

## Phase 6: Storia 5 - Controllare i telefoni dal Mac (P1)

**Obiettivo**: vedere, limitare e revocare i telefoni dell'app, e spegnere l'accesso.

**Prova indipendente**: due telefoni collegati (uno anche nel simulatore), limitare e revocare il primo; prova 10 del passo 3 di `quickstart.md`.

- [X] T028 [US5] Applicare in `Sources/Phone/PhoneServer.swift` revoca, sola lettura (`data-model.md`, `PhoneDevice.isReadOnly`) e spegnimento anche ai flussi della porta cifrata, con effetto immediato (FR-023)
- [X] T029 [US5] Tenere sveglio il Mac in `Sources/Phone/PhoneListener.swift` solo quando è alimentato dalla presa, seguendo il cambio di alimentazione (R13, FR-024)
- [X] T030 [US5] Completare `Sources/Phone/PhoneSheet.swift`, solo con `DEBUG`: telefoni dell'app distinti da quelli del portale, spiegazione sulle altre reti, porta occupata, firewall di macOS

---

## Phase 7: Storia 6 - Capire perché il Mac non si trova (P2)

**Obiettivo**: quando la ricerca fallisce l'utente sa che cosa fare.

**Prova indipendente**: prove 7 e 8 del passo 3 di `quickstart.md`.

- [X] T031 [US6] Scrivere ed eseguire `Tests/PhoneLinkTests.swift` contro il server vero: estraneo che non riceve alcun byte, identità stabile e file rovinato, chiavi separate, solo 401 senza chiave, codice QR, sconosciuti che non tolgono posto, reti ai limiti, ricerca a un altro indirizzo, client HTTP a pezzi (elenco "Test" di `plan.md`)
- [X] T032 [US6] Riconoscere in `iOS/App/MacLink.swift` i motivi di `data-model.md` ("Stati"): senza rete, permesso negato, rete troppo grande, nessun Mac, revocato, versione non compatibile (FR-028, FR-036)
- [X] T033 [US6] Mostrare in `iOS/App/SearchView.swift` i suggerimenti per ogni motivo, entro 20 secondi anche a ricerca in corso, con "Riprova" e Impostazioni
- [X] T034 [US6] Aggiungere a `iOS/App/SearchView.swift` l'indirizzo a mano: solo IPv4 valido, verificato come gli altri, con messaggio se risponde un altro dispositivo; se riesce, la sua rete si ricorda (FR-037)

---

## Phase 8: Prova su iPhone vero ⛔ si decide se continuare

**Scopo**: scoprire se la ricerca regge, prima di costruire il resto.

- [ ] T035 Eseguire **con l'utente** le 10 prove del passo 3 di `specs/010-ios-app/quickstart.md` su un iPhone vero, in casa e fuori, e regolare se serve i due valori di `Sources/Link/MacFinder.swift` — **fatte 1, 2, 3, 4 e 6** il 2027-01-01 (R6); restano 5, 7, 8, 9 e 10, non decisive
- [X] T036 Riportare in `specs/010-ios-app/research.md` (R6) tempi misurati ed esiti; se falliscono le prove 3, 4 o 6, **fermarsi** e rivedere il progetto con l'utente

---

## Phase 9: Storia 4 - Usare chat, file e Git dall'app (P1)

**Obiettivo**: nell'app c'è tutto ciò che offriva il portale.

**Prova indipendente**: passo 4 di `quickstart.md`.

- [X] T037 [US4] Includere `Resources/web/phone/` e le librerie comuni di `Resources/web/` nell'app da `iOS/ClaudeCollection.xcodeproj`, senza copiarle (FR-026)
- [X] T038 [US4] Creare `iOS/App/PageHandler.swift` secondo `contracts/app-pages.md`: elenco fisso delle pagine, simboli, gettone scambiato con la chiave, inoltro al Mac con flusso e annullamento, politica dei contenuti con `collection:` e `connect-src 'none'` nei riquadri (R4, R5, FR-027)
- [X] T039 [US4] Creare `iOS/App/PageView.swift`: `WKWebView` su `collection://app/`, gettone solo alla pagina principale, canale `app` solo da `isMainFrame`, link nel browser dopo un tocco, nessun'altra navigazione
- [X] T040 [P] [US4] Rispondere a `GET /api/filetype` in `Sources/Phone/PhoneContent.swift` con le icone di `Sources/Phone/PhoneIcons.swift`
- [X] T041 [US4] Adattare `Resources/web/phone/phone.js` all'app senza rompere il portale: chiave dal gettone, nessun collegamento dal browser, pulsante delle impostazioni, avviso `unlinked`, copia tramite l'app
- [X] T042 [US4] Adattare `Resources/web/phone/live.js`: messaggi per l'app e `unlinked` su 401 o `bye` `revoked`; l'esito di un'azione si chiede anche dopo un cambio di indirizzo, senza ripeterla
- [X] T043 [US4] Mostrare le pagine in `iOS/App/ClaudeCollectionApp.swift` da collegato, lasciandole sotto la ricerca quando il collegamento cade (FR-012)
- [X] T044 [P] [US4] Creare `iOS/App/AppLock.swift`: blocco spento all'inizio (`data-model.md`, "Preferenze dell'app", `isLocked`), richiesta all'apertura e dopo 5 minuti, copertura nell'elenco delle app, codice dell'iPhone assente (FR-038)
- [X] T045 [US4] Creare `iOS/App/SettingsView.swift`: blocco con la stessa verifica per spegnerlo, scollega (FR-005), indirizzo attuale, versioni di app e Mac
- [ ] T046 [US4] Controllare nel simulatore iPad nei due orientamenti (FR-039), VoiceOver, testo molto grande e aspetto scuro nelle schermate native (FR-029), e correggere in `iOS/App/` e `Resources/web/phone/phone.css` — visti nel simulatore iPad in verticale, aspetto scuro e testo molto grande nelle impostazioni; restano iPad in orizzontale e VoiceOver
- [X] T047 [US4] Eseguire il passo 4 di `specs/010-ios-app/quickstart.md`, compreso il blocco HTML che prova a leggere `/api/overview` (FR-025) — nel simulatore, con un progetto finto: chat, file, Git, creazione di un file, riquadro ostile, caduta e ritorno del Mac, revoca; su iPhone vero confermato dall'utente il 2027-01-01

**Controllo**: l'app sostituisce il portale nell'uso quotidiano; il portale funziona ancora.

---

## Phase 10: Storia 7 - Installare e aggiornare l'app da una sorgente (P2)

**Obiettivo**: l'app si installa e si aggiorna da AltStore e SideStore.

**Prova indipendente**: passo 5 di `quickstart.md`, punti 1, 2 e 3.

- [X] T048 [P] [US7] Creare `scripts/make_ios_source.py`: legge l'`.ipa` e aggiorna `source.json` secondo `contracts/sideload-source.md` (FR-031, FR-033)
- [X] T049 [US7] Creare `.github/workflows/ios.yml`: compila senza firma su pull request e push; su `main` pubblica nella *pre-release* `ios` solo una versione nuova, prima l'`.ipa` e poi `source.json`; nessun legame con il DMG (R11, FR-030)
- [X] T050 [US7] Provare in locale la creazione dell'`.ipa` e di `source.json`, e controllare che non contengano dati dell'utente né il suo account Apple
- [X] T051 [US7] Scrivere i test mancanti delle fasi 3-9 in `Tests/PhoneLinkTests.swift` e `Tests/PhoneServerTests.swift` (revoca del flusso sulla porta cifrata) ed eseguire l'intera suite, anche del motore
- [X] T052 [US7] Chiedere all'utente il push che pubblica la prima versione nella sorgente; il portale resta
- [ ] T053 [US7] Eseguire **con l'utente** i punti 1, 2 e 3 del passo 5 di `specs/010-ios-app/quickstart.md` e annotare in `research.md` (R12) Portachiavi dopo il rinnovo e convivenza tra SideStore e WireGuard. ⛔ Se l'installazione o il collegamento dopo il rinnovo falliscono, la fase 11 non parte (FR-021) — installazione dalla sorgente riuscita il 2027-01-01; il collegamento dopo il rinnovo della firma e la convivenza tra SideStore e WireGuard non sono ancora confermati: l'utente ha chiesto di procedere comunque

---

## Phase 11: Storia 8 - Passare dal portale web all'app (P2)

**Obiettivo**: il portale sparisce e chi lo usava sa che cosa fare.

**Prova indipendente**: passo 5 di `quickstart.md`, punti 4 e 5.

- [X] T054 [US8] Togliere da `Sources/Phone/PhoneServer.swift` la porta 47615, le pagine, i simboli, l'indirizzo fisso e il vecchio codice QR; al primo avvio cancellare i telefoni del portale, cioè senza il campo `isApp` (`data-model.md`, `PhoneDevice.isApp`), e le preferenze del portale, lasciando spento l'accesso (FR-021, FR-022)
- [X] T055 [US8] Mostrare a tutti in `Sources/Phone/PhoneSheet.swift` l'accesso per l'app, togliere "Usa questa rete" e i testi sul collegamento non cifrato, sostituire l'avviso sulla scrittura con quello del passaggio, una volta sola e con il link alla guida (`data-model.md`, "Preferenze", `phoneReplacedNotice`) (FR-035)
- [X] T056 [US8] Aggiornare in `Sources/App.swift` avviso, testo del pulsante e stato del portale
- [X] T057 [P] [US8] Togliere da `Resources/web/phone/phone.js` e `Resources/web/phone/index.html` ciò che serviva solo al browser
- [X] T058 [P] [US8] Lasciare in `Sources/Phone/PhoneIcons.swift` le sole icone dei file
- [X] T059 [P] [US8] Escludere `Resources/web/phone` da `scripts/build.sh`, `scripts/dev.sh`, `scripts/make_dmg.sh` e `Windows/App/ClaudeCollection.csproj`, dopo aver verificato che nessuna delle due app lo usi
- [X] T060 [US8] Aggiornare in `Tests/PhoneServerTests.swift` i test del portale: tenere le regole ancora valide sulla porta cifrata, togliere quelle del browser, aggiungere quella del passaggio

---

## Phase 12: Rifiniture

- [X] T061 [P] Riscrivere in `README.md` la parte "Dal telefono": sorgente, installazione, rinnovo della firma, collegamento, WireGuard, differenze su Windows, limiti (FR-034)
- [X] T062 [P] Aggiornare `CLAUDE.md`: architettura del telefono, `Sources/Link/`, progetto Xcode, comandi, gettone delle pagine, numero di protocollo, versione dell'app iOS da alzare per pubblicare
- [X] T063 [P] Segnare in `specs/009-phone-live/spec.md` che FR-028 e il portale nel browser sono sostituiti da questa specifica
- [ ] T064 Eseguire `swift test`, i test del motore e la compilazione iOS, poi i punti 4 e 5 del passo 5 di `specs/010-ios-app/quickstart.md`
- [X] T065 Alzare la versione in `Info.plist`, creare il commit e chiedere all'utente il push che toglie il portale a chi aggiorna

---

## Dipendenze

```text
Preparazione ─▶ Fondamenta ─▶ US1 ─▶ US3 ─▶ US2 ─▶ US6 ─▶ PROVA ⛔ ─▶ US4 ─▶ US7 ⛔ ─▶ US8 ─▶ Rifiniture
                               └────▶ US5 ─────────────────▲
```

- US2, US3 e US6 usano il collegamento della storia 1. US5 riguarda quasi solo il Mac e può procedere insieme a US2.
- T031 dipende da T024: va fatto appena la ricerca esiste, prima di T035.
- US4 non inizia prima di T036, US8 non inizia prima di T053.

## Attività in parallelo

- **Preparazione**: T002, T003 e T004, dopo T001.
- **Fondamenta**: T006, T007 e T008.
- **US1**: T017 e T019, mentre la sessione principale fa T015.
- **US2 e US5**: T024 e T029.
- **US4**: T040 e T044, mentre la sessione principale fa T038.
- **US8 e rifiniture**: T057, T058 e T059; poi T061, T062 e T063.

## Strategia

1. **MVP**: fasi 1-3, l'iPhone si collega al Mac.
2. **Nucleo da provare**: fasi 4-8. È il punto in cui decidere se l'idea funziona, prima delle pagine.
3. **Uso quotidiano**: fase 9, installando l'app da Xcode.
4. **Pubblicazione**: fase 10, con il portale ancora attivo.
5. **Sostituzione**: fasi 11 e 12.

Ogni fase con codice del Mac può avere un commit proprio: fino alla fase 11 chi aggiorna non vede nulla di nuovo.
