# Implementation Plan: Parità della chat con Claude Code

**Branch**: `improvements` | **Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

La chat nell'app mostra i diff dei file, la fase in cui si trova Claude, il contesto occupato e il codice a colori; richiama i messaggi inviati con le frecce, elenca comandi e skill con "/" e si può proseguire da un altro dispositivo. In alto a sinistra un riquadro mostra i limiti dell'abbonamento con una previsione.

Quasi tutto arriva dallo stesso flusso di messaggi già usato in 001, con poche richieste in più. **La dettatura non è disponibile per app diverse da quelle di Anthropic**: è rimandata, per scelta dell'utente, finché Anthropic non la apre ad altre app ([research.md](./research.md), R9).

## Technical Context

**Language/Version**: Swift 6.4, modalità linguaggio Swift 5

**Primary Dependencies**: SwiftUI, AppKit, Core Image; Claude Code 2.1.358 o successivo, installato dall'utente. Nessuna nuova dipendenza esterna

**Storage**: letture dei limiti in un file JSON in Application Support; preferenze in UserDefaults; cronologie di Claude Code in sola lettura

**Testing**: Swift Testing con `swift test`, una volta a fine lavoro come da `CLAUDE.md`; scenari manuali in [quickstart.md](./quickstart.md)

**Target Platform**: macOS 26 o successivo, chip Apple

**Project Type**: app desktop

**Performance Goals**: indicatore entro 200 ms; elenco "/" entro 200 ms e filtro entro 100 ms con 200 voci; 500 messaggi con diff e colori entro 2 s, senza blocchi oltre 100 ms

**Constraints**: nessuna credenziale letta; nessun messaggio inviato per leggere limiti o contesto; al massimo una lettura dei limiti ogni 5 minuti; nessuna funzione nuova può bloccare la chat; l'app non si presenta come un'altra applicazione

**Scale/Scope**: un utente, almeno 3 chat in parallelo, 8 delle 9 storie (la 8 è rimandata)

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto: non ci sono principi da applicare.

- **Prima della ricerca**: nessun vincolo definito.
- **Dopo la progettazione**: nessun vincolo definito. Regole di `CLAUDE.md` su test, icone e testi in italiano rispettate.

## Project Structure

### Documentation (this feature)

```text
specs/002-chat-parity/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── claude-stream.md
│   └── ui.md
├── checklists/requirements.md
└── tasks.md                     # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Sources/
├── App.swift                    # modificato: riquadro dei limiti, sezione "Limiti" nelle Impostazioni
├── Chat/
│   ├── ClaudeProtocol.swift     # modificato: nuove richieste ed eventi
│   ├── ClaudeProcess.swift      # invariato, usato anche per la lettura breve
│   ├── LiveChat.swift           # modificato: fase, contesto, comandi, controllo remoto
│   ├── ChatManager.swift        # modificato: niente sospensione con controllo remoto
│   ├── TranscriptReader.swift   # modificato: diff salvati, comandi "/", compattazioni
│   ├── ChatView.swift           # modificato: intestazione, indicatore di attesa
│   ├── Composer.swift           # nuovo: campo di testo, estratto da ChatView
│   ├── PromptHistory.swift      # nuovo: scorrimento con le frecce
│   ├── SlashCommands.swift      # nuovo: ricerca ed elenco "/"
│   ├── FileDiff.swift           # nuovo: calcolo e modello
│   ├── DiffView.swift           # nuovo
│   ├── Highlighter.swift        # nuovo: codice a colori
│   ├── Markdown.swift           # modificato: blocchi colorati
│   ├── MessageViews.swift       # modificato: diff nelle azioni
│   ├── RequestViews.swift       # modificato: diff nei consensi
│   └── RemoteControl.swift      # nuovo: stato, popover, codice da inquadrare
└── Limits/
    ├── Forecast.swift           # nuovo: solo calcolo
    ├── LimitStore.swift         # nuovo: letture, salvataggio, tempi
    └── LimitsView.swift         # nuovo: riquadro, dettaglio, grafico
Tests/
├── Fixtures/                    # nuove: modifica con esito strutturato, limiti, comandi
└── *.swift                      # diff, previsione, letture, protocollo, frecce, ricerca "/"
README.md, CLAUDE.md             # modificati a fine lavoro
```

**Structure Decision**: i limiti riguardano l'account e non una chat, quindi stanno in `Sources/Limits/` con un proprio oggetto osservabile. Calcoli come diff, previsione e ricerca sono funzioni pure, separate dalle viste. Il formato dei messaggi resta solo in `ClaudeProtocol.swift`.

## Ordine di realizzazione

1. **Fondamenta**: registrazione dei messaggi mancanti, richieste con risposta e tempo massimo, nuovi eventi.
2. **Storia 1**, diff, e **storia 2**, indicatore di attesa.
3. **Storia 3**, limiti: prova della lettura senza chat, previsione, letture, riquadro, dettaglio.
4. **Storia 5**, colori, applicati anche ai diff; **storia 4**, contesto.
5. **Storia 6** e **storia 7**: estrazione del campo di testo, frecce, elenco "/". Insieme, perché si dividono gli stessi tasti.
6. **Storia 9**, controllo remoto: prima la prova con il telefono dell'utente, poi l'interfaccia.
7. **Chiusura**: test, documentazione, prestazioni, scenari manuali.

Le storie 1–3 formano la prima versione utile. La storia 8 è rimandata e non genera attività.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Richieste non documentate che cambiano o spariscono | Un solo file da aggiornare, tempo massimo, funzione nascosta se non disponibile, chat sempre utilizzabile |
| Lettura dei limiti senza chat rifiutata per troppe richieste (errore 429, visto nelle prime prove, poi riuscita) | Attese crescenti dopo un rifiuto; ultima lettura conservata con la sua età; restano i valori ricevuti durante le chat |
| Controllo remoto incompleto da un altro dispositivo | Prova prima dell'interfaccia; altrimenti storia rimandata |
| Modifiche contemporanee di altre sessioni ad `App.swift` | Ridurre lì il codice al minimo e ricontrollare il file prima di ogni modifica |
| Colori e diff rallentano le chat lunghe | Calcolo fuori dal thread principale, cache, limiti di dimensione, misura su 500 messaggi |
| Uso dei limiti e dell'account da un'app di terzi | Aggiungerlo al chiarimento con Anthropic già aperto in 001 (T066), prima di distribuire |

## Complexity Tracking

Nessuna violazione da giustificare.
