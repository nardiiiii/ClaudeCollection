# Implementation Plan: Chat con Claude dentro l'app

**Branch**: `feat/improvments` | **Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

L'app ospita la conversazione con Claude nell'area del progetto. Per ogni chat avvia il Claude Code già installato e scambia messaggi JSON su stdin e stdout, mostrando risposte, azioni e consensi in viste SwiftUI. Un terminale incorporato può proseguire la stessa conversazione. Terminale e iTerm restano selezionabili.

Le parti più rischiose sono già state provate fuori dall'app: consensi, interruzione, ripresa e passaggio al terminale sulla stessa conversazione. Dettagli in [research.md](./research.md).

## Technical Context

**Language/Version**: Swift 6.4, modalità linguaggio Swift 5

**Primary Dependencies**: SwiftUI, AppKit, UserNotifications; SwiftTerm 1.99.6 (MIT) per il terminale incorporato; Claude Code 2.1.358 o successivo, installato dall'utente

**Storage**: file `.jsonl` di Claude Code in sola lettura; preferenze in UserDefaults

**Testing**: Swift Testing con `swift test`; scenari manuali in [quickstart.md](./quickstart.md)

**Target Platform**: macOS 26 o successivo, chip Apple

**Project Type**: app desktop

**Performance Goals**: campo di testo pronto entro 2 s; 500 messaggi entro 2 s; cambio vista entro 3 s; notifica entro 5 s

**Constraints**: nessuna gestione di credenziali; nessuna approvazione automatica da parte dell'app; mai due processi sulla stessa conversazione; cronologie anche oltre 260 MB

**Scale/Scope**: un utente, almeno 3 chat al lavoro in parallelo, 5 storie utente

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto: non ci sono principi da applicare e il controllo non può segnalare violazioni.

- **Prima della ricerca**: nessun vincolo definito.
- **Dopo la progettazione**: nessun vincolo definito.

Se la costituzione viene scritta prima di `/speckit-tasks`, questo controllo va ripetuto.

## Project Structure

### Documentation (this feature)

```text
specs/001-in-app-chat/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── claude-stream.md
│   └── ui.md
└── tasks.md                     # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Package.swift                    # nuovo: app, test, SwiftTerm
Package.resolved                 # nuovo: versioni bloccate
Sources/
├── App.swift                    # modificato: destinazione, avvio, area del progetto, Impostazioni
├── Files.swift                  # invariato
└── Chat/
    ├── ClaudeLocator.swift      # eseguibile, ambiente, versione, opzioni extra, fiducia
    ├── ClaudeProtocol.swift     # codifica e decodifica dei messaggi
    ├── ClaudeProcess.swift      # processo, stdin/stdout/stderr, chiusura
    ├── TranscriptReader.swift   # lettura a blocchi della cronologia
    ├── LiveChat.swift           # stato di una chat
    ├── ChatManager.swift        # chat aperte, unicità, indicatori
    ├── ChatView.swift           # conversazione, campo di testo, modalità
    ├── Markdown.swift           # testo formattato
    ├── MessageViews.swift       # messaggi, azioni
    ├── RequestViews.swift       # consensi, domande, piani
    ├── ChatListPanel.swift      # elenco per area, popover e barra laterale
    ├── EmbeddedTerminal.swift   # SwiftTerm e passaggio di vista
    └── Notifier.swift           # notifiche
Tests/
├── Fixtures/                    # messaggi registrati, senza dati personali
└── *.swift                      # protocollo, cronologia, stati, opzioni extra
scripts/{build,make_dmg,dev}.sh  # modificati: swift build al posto di swiftc
.gitignore, README.md, CLAUDE.md # modificati: .build/, nuova compilazione, test, licenza SwiftTerm
```

**Structure Decision**: un solo eseguibile, con la chat in `Sources/Chat/`. Solo `ClaudeProtocol.swift` conosce il formato dei messaggi, così un cambiamento di Claude Code resta circoscritto. I file esistenti non vengono spostati.

## Ordine di realizzazione

1. **Fondamenta**: `Package.swift`, script e test. L'app deve comportarsi come prima e `dev.sh` deve conservare ricompilazione al salvataggio e copia separata in `.dev/`. Subito dopo, prova delle notifiche con la firma ad hoc.
2. **Storia 1**: ricerca dell'eseguibile, fiducia, protocollo, chat e consensi. In questa fase la chat si raggiunge già tramite la destinazione "App".
3. **Storia 2**: cronologia, ripresa, elenco in popover e barra laterale.
4. **Storia 3**: domanda iniziale e tutti i punti di avvio, compresa la correzione di "Continua ultima" verso il terminale.
5. **Storia 4**: chat in parallelo, indicatori, notifiche, conferma all'uscita.
6. **Storia 5**: terminale incorporato.

SwiftTerm si aggiunge nella fase 6. Fino ad allora il pacchetto non ha dipendenze esterne; per un accesso scaduto l'app apre temporaneamente il Terminale.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Il protocollo dei consensi non è documentato e può cambiare | Un solo file da aggiornare, test su messaggi registrati, versione minima, terminale sempre disponibile |
| Notifiche bloccate dalla firma ad hoc | Prova nella fase 1; gli indicatori nella lista non ne dipendono |
| `dev.sh` termina l'app a ogni salvataggio, senza passare dalla conferma di uscita | Verificato: i processi `claude` si chiudono da soli alla fine di stdin, ma dopo aver finito il turno in corso |
| Lavoro in corso non rilevabile nel terminale incorporato | Risolto: Claude Code comunica il proprio stato al terminale (research R6) |
| Condizioni d'uso non chiare per la distribuzione ad altri | Chiarire con Anthropic prima di condividere il DMG (research R12) |

## Complexity Tracking

Nessuna violazione da giustificare.
