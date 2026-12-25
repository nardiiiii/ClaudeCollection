# Research: Chat con Claude dentro l'app

**Data**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

Le prove sono state eseguite con Claude Code 2.1.358, macOS 27.0.1 e Swift 6.4.4, in cartelle temporanee. "Verificato" indica un comportamento osservato, "documentato" un'affermazione della documentazione ufficiale.

## R1. Come l'app dialoga con Claude Code

**Decision**: un processo `claude -p` per ogni chat attiva, con messaggi JSON riga per riga su stdin e stdout. Il formato è in [contracts/claude-stream.md](./contracts/claude-stream.md).

**Rationale**: riusa accesso, configurazione e cronologia di Claude Code senza altri runtime. Verificati nello stesso processo: più turni, testo progressivo, consensi, domande, cambio di modalità, interruzione seguita da un nuovo messaggio. L'avvio ha richiesto 2,7 s, quindi l'interfaccia si apre subito e accoda il primo messaggio (SC-001).

**Rischio**: `--permission-prompt-tool stdio` e i messaggi `control_request` non sono descritti nelle pagine ufficiali consultate, che rimandano all'Agent SDK. Possono cambiare. Il protocollo resta quindi isolato in un solo file, ignora i tipi sconosciuti ed è coperto da test su messaggi registrati.

**Alternatives considered**:
- *Agent SDK (TypeScript o Python)*: interfaccia documentata, ma obbliga a distribuire Node o Python con un'app Swift. È il ripiego se il protocollo si rompe.
- *API di Claude*: richiede una chiave propria e perde strumenti, configurazione e cronologia di Claude Code.
- *Leggere l'output del terminale*: fragile e senza consensi strutturati.

## R2. Consensi e modalità

**Decision**: non passare `--permission-mode` alla nuova chat, così vale la configurazione dell'utente (FR-029). Il selettore usa `default`, `acceptEdits`, `auto` e `plan`. Una modalità diversa ereditata dalla configurazione appare nel selettore come voce in più, con il suo nome e "(dalla tua configurazione)", finché l'utente non ne sceglie un'altra.

**Rationale**: verificato che con `auto` nella configurazione Claude ha scritto un file senza chiedere. `auto` è quindi una modalità reale a sé, selezionabile come le altre: nasconderla farebbe credere all'utente di essere in "Chiedi sempre".

**Altri esiti verificati**:
- Il rifiuto blocca l'azione e Claude riceve il motivo.
- "Approva simili" rimanda i suggerimenti ricevuti. Per le modifiche ai file il suggerimento cambia l'intera modalità in `acceptEdits`: il pulsante deve dirlo.
- Uscire dalla pianificazione passa da una richiesta `ExitPlanMode` con il testo del piano.

**Comandi di shell**: verificato che i suggerimenti contengono la regola per il comando esatto (`addRules`, destinazione `localSettings`), la cartella (`addDirectories`) e il cambio di modalità (`setMode`). L'app forza la destinazione `session` e scarta `setMode` quando c'è una regola. Con questi soli due il comando non viene più chiesto nella chat e non viene scritto alcun file di impostazioni (FR-010).

## R3. Fiducia nella cartella

**Decision**: prima di avviare Claude in una cartella che non risulta fidata, l'app mostra una propria conferma. Legge `hasTrustDialogAccepted` in `~/.claude.json` senza modificarlo e conserva le proprie conferme nelle preferenze.

**Rationale**: documentato che `-p` salta la richiesta di fiducia. Verificato che il terminale invece la mostra per la stessa cartella, avvertendo che i file possono eseguire codice senza chiedere. Senza questo passo la chat nell'app sarebbe meno sicura del terminale (FR-011).

**Alternatives considered**: ignorare il problema (riduce la sicurezza); scrivere in `~/.claude.json` (file di proprietà di Claude Code).

## R4. Identità, ripresa e cronologia

**Decision**: assegnare l'id alle nuove chat con `--session-id` e riprendere con `--resume <id>`. "Continua ultima" usa sempre l'id della chat più recente, anche verso Terminale e iTerm.

**Rationale**: verificato che l'id viene rispettato, che la ripresa conserva id e contesto e che il file della conversazione resta lo stesso. Documentato che `--continue` ignora le sessioni create con `-p`: continuando a usarlo, dal terminale si riprenderebbe la chat sbagliata (FR-014).

**Vincolo**: verificato che Claude Code accetta due processi sulla stessa conversazione senza segnalarlo. L'unicità (FR-015, FR-027) spetta all'app.

**Sospensione**: la stessa ripresa permette di chiudere il processo di una chat inattiva e riavviarlo al messaggio successivo (FR-042). La modalità di consenso scelta va ripassata all'avvio.

## R5. Caricamento dei messaggi precedenti

**Decision**: leggere il file `.jsonl` a blocchi partendo dalla fine e caricare i messaggi più vecchi su richiesta. Una riga con JSON non valido o di tipo sconosciuto viene ignorata.

**Rationale**: la conversazione più grande presente sul Mac di prova supera i 260 MB, quindi la lettura completa non rispetterebbe SC-006. Il file contiene anche molte righe di servizio da scartare.

## R6. Terminale incorporato

**Decision**: SwiftTerm 1.99.6 (licenza MIT), con `LocalProcessTerminalView`. La versione è bloccata.

**Rationale**: è una vista AppKit che gestisce lo pseudo-terminale e accetta eseguibile, argomenti, ambiente e cartella. Verificato che compila insieme al codice attuale e che, sulle piattaforme Apple, non collega le proprie dipendenze. Verificato anche il passaggio completo: chat via `-p`, ripresa nell'interfaccia testuale con i messaggi visibili, nuovo messaggio salvato nello stesso file.

**Passaggio**: chiudere stdin della chat, attendere l'uscita del processo e avviare `claude --resume <id>`. Se la chat non ha ancora messaggi si usa `--session-id <id>`, perché non esiste nulla da riprendere. Al ritorno si procede al contrario e si rilegge il file.

**Esiti in sviluppo**: la resa è corretta e il passaggio nei due sensi conserva la conversazione. Claude Code comunica il proprio stato con la sequenza OSC 7501, che SwiftTerm interpreta: verificato dal vivo lo stato di attesa. In mancanza della sequenza si usa il titolo, che mostra un semicerchio (◐ ◓ ◑ ◒) durante il lavoro. L'app chiede quindi conferma solo se Claude lavora o attende. SwiftTerm disegna solo se la finestra è visibile. Nel terminale Claude Code ripete la propria domanda di fiducia se la cartella è stata approvata solo nell'app.

**Alternatives considered**: scrivere un emulatore (sproporzionato); xterm.js in una vista web (altro linguaggio e un ponte da mantenere).

## R7. Compilazione e test

**Decision**: aggiungere `Package.swift` e compilare con `swift build`. I file restano in `Sources/`. `build.sh`, `make_dmg.sh` e `dev.sh` conservano nome e uso e continuano a comporre l'app. `dev.sh` usa la compilazione di debug, che definisce già `DEBUG`.

**Rationale**: SwiftTerm genera codice durante la compilazione tramite un plugin, che `swiftc` da solo non esegue. Verificato: prima compilazione in 97 s con altri processi attivi, e `swift test` esegue test sul codice dell'app. Non serve ancora un progetto Xcode. Il linguaggio resta in modalità Swift 5, per non mescolare la migrazione alla concorrenza rigorosa con questa funzione.

## R8. Trovare l'eseguibile

**Decision**: controllare prima i percorsi noti, poi chiedere alla shell di login dell'utente. Risultato e ambiente vengono conservati fino alla chiusura dell'app.

**Rationale**: sul Mac di prova `claude` è installato tramite nvm, in un percorso che l'app attuale non controlla. Nel terminale funziona comunque grazie alla shell, ma un processo avviato dall'app non lo troverebbe. Verificato che la shell di login lo trova in circa 1,2 s; la ricerca parte quindi all'avvio dell'app, in secondo piano.

## R9. Opzioni extra

**Decision**: suddividere il testo rispettando le virgolette, senza passare da una shell. L'app segnala prima dell'avvio le opzioni che entrano in conflitto con le proprie: `-p`, `--resume`, `--continue`, `--session-id`, `--input-format`, `--output-format`, `--permission-prompt-tool`, `--permission-prompts`, `--no-session-persistence`, `--fork-session`, `--from-pr`, `--teleport`, `--cloud`, `--bg`, `--worktree`, `--tmux`, comprese le forme brevi. `--permission-mode` è ammessa: vale all'avvio e viene tolta dagli argomenti quando l'utente sceglie una modalità nella chat.

**Rationale**: queste opzioni toglierebbero all'app il controllo del dialogo, dell'id, della cartella o del salvataggio della conversazione (FR-002, FR-014). Oggi le opzioni sono interpretate dalla shell del terminale. Verificato che un'opzione sconosciuta termina il processo con un messaggio leggibile, da mostrare nella chat.

## R10. Interfaccia

- **Testo formattato**: `AttributedString(markdown:)` di Foundation, separando i blocchi in viste SwiftUI. Nessuna dipendenza. Durante lo streaming si riformatta solo l'ultimo messaggio, a intervalli.
- **Elenco**: `.popover` oppure una colonna a destra. Entrambi mostrano la stessa vista (FR-039). `.inspector` è stato scartato: dentro la vista divisa rendeva il contenuto più largo della finestra e ne tagliava i bordi.
- **Icona**: SF Symbol `list.bullet`, già usato nell'app (FR-037).
- **Notifiche**: `UNUserNotificationCenter`. Prova con un'app a parte e firma ad hoc: fuori da una cartella Applicazioni macOS nega il permesso senza chiederlo; da `~/Applications` mostra la richiesta. La consegna di una notifica dopo il consenso resta da verificare.
- **Chiusura dell'app**: un delegato dell'applicazione chiede conferma se una chat è al lavoro.

## R11. Versione minima di Claude Code

**Decision**: 2.1.358, l'unica versione provata. Con una versione precedente l'app avvisa e propone l'aggiornamento o il terminale, senza bloccare.

**Rationale**: dichiarare compatibilità più ampie richiederebbe prove non eseguite.

## R12. Condizioni d'uso

**Decision**: l'app avvia la copia di Claude Code installata dall'utente, non modificata. Non legge, conserva o trasmette credenziali, e l'accesso avviene solo nell'interfaccia di Claude Code.

**Punto aperto**: la documentazione legale vieta agli sviluppatori terzi di offrire l'accesso claude.ai nelle proprie applicazioni o di instradare richieste con credenziali di abbonamento per conto degli utenti. Non chiarisce il caso di un'app locale che avvia il Claude Code dell'utente. Contiene anche limiti sull'uso dei nomi. Per l'uso personale il piano procede; prima di distribuire il DMG ad altri conviene chiedere conferma ad Anthropic, anche sul nome "ClaudeCollection".

**Fonti**: [headless](https://code.claude.com/docs/en/headless), [cli-reference](https://code.claude.com/docs/en/cli-reference), [user-input](https://code.claude.com/docs/en/agent-sdk/user-input), [permissions](https://code.claude.com/docs/en/agent-sdk/permissions), [legal-and-compliance](https://code.claude.com/docs/en/legal-and-compliance), [agent-sdk/overview](https://code.claude.com/docs/en/agent-sdk/overview), [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).
