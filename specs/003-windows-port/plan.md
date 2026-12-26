# Implementation Plan: ClaudeCollection per Windows

**Branch**: `main` (nessun ramo nuovo senza richiesta dell'utente) | **Date**: 2026-12-26 | **Spec**: [spec.md](./spec.md)

## Summary

La logica dell'app, già scritta in Swift, viene compilata anche per Windows e per Linux come programma senza finestre, il **motore**. L'edizione Windows è un'interfaccia nuova, in C# con WinUI 3, che comanda uno o più motori: uno per Windows e uno dentro ogni distribuzione WSL in uso. L'edizione Mac resta com'è e usa gli stessi file sorgente, senza passare dal motore.

È questo il "layer di traduzione": non traduce l'interfaccia, ma fa parlare la stessa logica con due interfacce native. Le alternative sono in [research.md](./research.md), R1.

## Technical Context

**Language/Version**: Swift 6.4.4 (modalità linguaggio Swift 5) per logica e motore; C# 14 con .NET 10 per l'interfaccia Windows; JavaScript solo nella pagina della conversazione

**Primary Dependencies**: Windows App SDK 2.x (2.7.2 stabile a dicembre 2026), WebView2, Velopack 1.2.x, xterm.js, markdown-it, DOMPurify; KaTeX e Mermaid già in `Resources/web`. Versioni fissate, librerie web incluse nell'app. Nessuna dipendenza nuova per il Mac

**Storage**: preferenze dell'interfaccia in `%AppData%\ClaudeCollection` (fuori dalla cartella di installazione, che la disinstallazione svuota); per ogni ambiente, i dati del motore nella sua cartella utente; file di Claude Code in sola lettura

**Testing**: `swift test` su Mac, Linux e Windows per la logica; pochi test .NET per ciò che esiste solo su Windows; prove manuali in [quickstart.md](./quickstart.md)

**Target Platform**: Windows 11 x64, WSL 2 x64; macOS 26+ Apple Silicon invariato

**Project Type**: due app desktop con logica comune

**Performance Goals**: 200 progetti entro 3 s; nessun blocco oltre 100 ms; 500 messaggi entro 2 s; testo in arrivo aggiornato al massimo 30 volte al secondo

**Constraints**: installazione senza amministratore; nessuna shell tra l'app e i programmi avviati, salvo quella di login in WSL con argomenti separati; nessun accesso di rete dalla conversazione; un errore di Windows non ferma la release Mac

**Scale/Scope**: circa 5.000 righe di logica condivisa su 11.600; interfaccia Windows interamente nuova; 7 storie

Nessun `NEEDS CLARIFICATION` aperto. Cinque ipotesi si possono verificare solo su un PC e formano la tappa 0.

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto: non definisce regole. Valgono quelle di `CLAUDE.md`:

| Regola | Prima della ricerca | Dopo il progetto |
|--------|---------------------|------------------|
| Testi e documenti in italiano | ok | ok |
| Solo icone esistenti | ok | ok: Segoe Fluent Icons, incluso in Windows 11 |
| Nessun ramo creato senza richiesta | ok | ok |
| Solo `ClaudeProtocol.swift` conosce il formato di Claude Code | ok | ok: il contratto del motore usa tipi propri |
| Niente web view nella conversazione | regola nata per il Mac | resta valida sul Mac; su Windows è una scelta diversa e motivata (R4) |
| Mai scrivere `~/.claude.json`, consensi sempre dell'utente | ok | ok |
| Test solo per errori plausibili e silenziosi | ok | ok |

## Architettura

```text
   Edizione Mac                         Edizione Windows
┌──────────────────┐        ┌─────────────────────────────────────┐
│ SwiftUI + AppKit │        │ WinUI 3: finestra, barra, file,     │
│ chiamate dirette │        │ impostazioni, notifiche, terminale  │
└────────┬─────────┘        │ WebView2: conversazione             │
         │                  └────┬──────────────────────┬─────────┘
         │                       │ righe JSON           │ righe JSON
         │                       │ su stdin/stdout      │ tramite wsl.exe
┌────────▼─────────┐   ┌─────────▼─────────┐  ┌─────────▼─────────┐
│ logica comune    │ = │ motore Windows    │  │ motore Linux      │
│ (stessi file)    │   │ (stessi file)     │  │ (stessi file)     │
└────────┬─────────┘   └─────────┬─────────┘  └─────────┬─────────┘
      claude                 claude.exe           claude in WSL
```

- **Un motore per ambiente**: percorsi, fiducia, account, configurazione e processi sono sempre quelli dell'ambiente in cui il motore gira. FR-023–029 derivano da qui, senza regole speciali sparse nel codice.
- **La logica comune non sa** se è usata dall'app Mac o dal motore. Le differenze di sistema stanno in pochi file con `#if os(...)`.
- **L'interfaccia Windows non decide** regole: mostra lo stato ricevuto e invia le scelte. Contratto in [contracts/engine.md](./contracts/engine.md).

## Project Structure

### Documentation (this feature)

```text
specs/003-windows-port/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── engine.md
│   └── release.md
├── checklists/requirements.md
└── tasks.md                     # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Package.swift                    # modificato: con COLLECTION_ENGINE, o fuori dal Mac, compila solo logica e motore
Sources/
├── App.swift, Files.swift       # modificati: ne escono le parti senza interfaccia
├── Projects/                    # nuovo: modelli, SessionScanner, ProjectScanner, FileOps (da App.swift e Files.swift)
├── Chat/, Limits/, Git/         # logica separata dalle viste dove oggi sta nello stesso file
├── Platform/                    # nuovo: processi, ambiente, percorsi; una variante per sistema
└── Engine/                      # nuovo, escluso dall'app Mac: richieste, stato, sostituto di Combine
EngineMain/                      # nuovo: avvio del motore e parti in C per sistema
Windows/
├── App/                         # WinUI 3 in C#, senza file XAML: finestra, barra laterale, file, impostazioni, area di notifica
│   ├── Engines/                 # avvio dei motori, WSL, contratto
│   └── Terminal/                # ConPTY e apertura del terminale di Windows
├── App/Web/                     # pagina della conversazione e del terminale
└── SmokeTest/                   # finto Claude e prova automatica della finestra
Resources/web/                   # invariato: KaTeX e Mermaid, copiati anche nell'app Windows
Tests/                           # esistenti, eseguiti su tre sistemi; Fixtures/engine/ comune ai test C#
scripts/build-windows.ps1        # nuovo
.github/workflows/windows.yml    # nuovo, separato da release.yml: vedi contracts/release.md
```

**Structure Decision**: la logica resta nello stesso modulo dell'app Mac. Un modulo separato sarebbe più ordinato, ma obbligherebbe a riscrivere le dichiarazioni di gran parte del codice Mac, con rischio e conflitti per nulla di visibile. Il confine è controllato in CI, compilando il motore a ogni modifica. Dettagli in R2.

## Ordine di realizzazione

Ogni tappa si chiude con una prova su un PC. Nessuna viene pubblicata prima dell'ultima (FR-002).

| Tappa | Contenuto | Storie | Si va avanti se |
|-------|-----------|--------|-----------------|
| 0. Prova | Motore minimo in Windows e in WSL, un messaggio a Claude, un consenso, chiusura dei processi | – | Le cinque verifiche di R9 riescono, o la loro alternativa è decisa |
| 1. Logica comune | Estrazioni, `Platform/`, motore completo, CI su tre sistemi | 5 | Test verdi sui tre sistemi e app Mac identica |
| 2. Progetti e chat | Finestra, elenco, conversazione, consensi, diff, terminale esterno | 1, 2 | Si può lavorare un giorno intero solo in Windows |
| 3. WSL | Motore nelle distribuzioni, percorsi, chat dei due ambienti | 3 | Scenari WSL del quickstart |
| 4. Parità | Terminale incorporato, limiti, agenti, comandi, contenuti ricchi, allegati, File, Git se già sul Mac | 4 | Ogni voce del `README.md` provata |
| 5. Windows | Notifiche, area di notifica, temi, schermi, Cestino | 6 | Tabella di FR-014 |
| 6. Pubblicazione | Installazione, aggiornamento, release indipendente, documentazione | 5, 7 | Aggiornamento da una versione di prova all'altra |

La tappa 1 tocca `App.swift`, `Files.swift` e `Sources/Chat/`: deve iniziare **dopo** che la vista Git (`specs/004-git-view`) è finita e in un commit. La tappa 0 usa solo file nuovi o copie e può partire prima.

## Test

- I test Swift esistenti sulla logica girano su Mac, Linux e Windows: proteggono la parità senza copie.
- **Nuovi in Swift**: percorsi Windows negli allegati e nelle opzioni extra; codifica dei percorsi Windows; diff su file con `\r\n`; aggiornamenti di stato del motore che ricostruiscono lo stato completo; SHA-256 sostitutivo su valori noti.
- **Nuovi in C#**: lettura delle stesse fixture del motore; argomenti per il terminale di Windows con spazi, virgolette e `;`; scelta dell'ambiente per percorso.
- Nelle tappe 0 e 1 i test esistenti si eseguono sui tre sistemi, perché la portabilità è ciò che si verifica. Dopo, durante il lavoro si controlla solo che il codice compili; test nuovi e suite completa una volta alla fine, come da `CLAUDE.md`. Unica eccezione: il test mirato sullo stato del motore. `LiveClaudeTests` solo su richiesta: consumano l'abbonamento.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Foundation si comporta diversamente su Windows e Linux | Tappa 0 e test sui tre sistemi; processi e percorsi in `Platform/`, sostituibili |
| Claude Code su Windows non offre lo stesso dialogo, soprattutto nelle parti non documentate | Prima verifica della tappa 0; ciò che manca diventa una differenza dichiarata |
| Processi che sopravvivono, specialmente in WSL | Job object in Windows, gruppi di processi in Linux, prova dedicata |
| Parità che si allontana mentre il Mac cresce | Elenco delle funzioni nel `README.md` ricontrollato a ogni tappa; nuove regole solo nella logica comune |
| Aggiornamento interrotto a metà: la documentazione di Velopack non promette il ritorno alla versione precedente | Prova con interruzioni nella tappa 6; se non basta, copia della versione precedente e ripristino a cura dell'app |
| App non firmata bloccata o segnalata da Windows | Istruzioni nel `README.md`; firma come decisione di costo dell'utente |
| Conflitti con altre sessioni sugli stessi file | Tappa 1 dopo la vista Git, in un solo passaggio breve |
| Nessun PC per le prove | GitHub compila e prova la finestra con un finto Claude; Claude vero, WSL e uso quotidiano richiedono un PC |

## Complexity Tracking

Nessuna violazione della costituzione. Scelte che aggiungono complessità:

| Scelta | Perché serve | Alternativa più semplice scartata |
|--------|--------------|-----------------------------------|
| Due linguaggi per l'edizione Windows | Interfaccia nativa e regole scritte una volta (FR-018) | Tutto in C#: ogni regola andrebbe scritta e corretta due volte |
| Un motore dentro ogni distribuzione | Fiducia, percorsi e processi giusti senza eccezioni | Leggere WSL da Windows: lento tra i due file system e pieno di conversioni |
