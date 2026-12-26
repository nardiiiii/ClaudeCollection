# Implementation Plan: Vista Git del progetto

**Branch**: `main` (nessun ramo nuovo senza richiesta dell'utente) | **Date**: 2026-12-26 | **Spec**: [spec.md](./spec.md)

## Summary

Ogni progetto ottiene una terza vista, Git, di sola consultazione: modifiche non ancora in un commit, cronologia dei commit e grafo dei rami.

L'app legge i dati lanciando il `git` installato, con opzioni che impediscono scritture, rete ed esecuzione di programmi indicati dal repository. Lettura dei risultati e disposizione del grafo sono funzioni pure, separate dalle viste. I diff riusano modello e resa di quelli della chat.

## Technical Context

**Language/Version**: Swift 6.x, modalità linguaggio Swift 5

**Primary Dependencies**: SwiftUI, AppKit; `git` 2.31 o successivo, installato dall'utente. Nessuna nuova dipendenza nel pacchetto

**Storage**: nessun dato nuovo salvato, tranne la vista scelta (`detailTab`, già esistente) e l'ambito della cronologia (`gitAllBranches`)

**Testing**: Swift Testing (`swift test`), con repository temporanei creati dai test

**Target Platform**: macOS 26+, Apple Silicon

**Project Type**: app desktop, pacchetto Swift

**Performance Goals**: modifiche e primi commit entro 1 s con 10.000 commit e 5.000 file; scorrimento senza blocchi oltre 100 ms; aggiornamento entro 2 s

**Constraints**: nessuna scrittura nel repository, nessuna rete, nessun programma scelto dal repository; il lavoro resta fuori dal thread principale

**Scale/Scope**: un repository alla volta; 5 file nuovi in `Sources/Git/`, modifiche contenute a 3 file esistenti

Nessun punto resta da chiarire: vedi [research.md](./research.md).

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto e non definisce regole. Valgono quelle di `CLAUDE.md`:

| Regola | Prima della ricerca | Dopo il progetto |
|--------|---------------------|------------------|
| Testi dell'interfaccia in italiano | ok | ok |
| Solo SF Symbols o icone esistenti | ok | ok: simboli di sistema; il grafo è un dato disegnato, non un'icona |
| Nessun ramo creato senza richiesta | ok | ok |
| `ToolDetails`, `ClaudeProtocol` e diff della chat senza Git | ok | ok: `FileDiff` non lancia mai Git; riceve solo una patch già letta |
| Test solo per errori plausibili e silenziosi | ok | ok: vedi "Test" |
| Versione alzata prima del push | da fare alla chiusura | numero centrale, perché è una funzione nuova |

## Project Structure

### Documentation (this feature)

```text
specs/004-git-view/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── git-commands.md
├── checklists/requirements.md
└── tasks.md              # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Sources/
├── App.swift             # modificato: DetailTab.git, selettore, menu Vista (⌘3), avviso di fine risposta
├── Git/
│   ├── GitCommand.swift  # nuovo: ricerca di git, ambiente protetto, esecuzione, annullamento
│   ├── GitParser.swift   # nuovo: stato, conteggi, commit, riferimenti, patch; solo funzioni pure
│   ├── GitGraph.swift    # nuovo: disposizione del grafo; solo calcolo
│   ├── GitStore.swift    # nuovo: stato della vista, aggiornamenti, pagine della cronologia
│   └── GitView.swift     # nuovo: barra, elenchi, dettaglio, disegno del grafo
└── Chat/
    ├── FileDiff.swift    # modificato: tipi "eliminato" e "rinominato"
    └── DiffView.swift    # modificato: uso senza intestazione e a tutta altezza
Tests/
├── GitParserTests.swift
├── GitGraphTests.swift
├── GitCommandTests.swift # repository temporanei veri
└── GitStoreTests.swift
README.md, CLAUDE.md, Info.plist  # a fine lavoro
```

**Structure Decision**: la funzione sta in `Sources/Git/`, come `Limits/`. Solo `GitCommand.swift` lancia processi e solo `GitParser.swift` conosce i formati di Git ([contracts/git-commands.md](./contracts/git-commands.md)).

## Interfaccia

- Barra: ramo attivo o commit corrente, commit da inviare e da ricevere, eventuale operazione a metà, nome del repository se diverso dal progetto.
- Nella barra anche la scelta tra tutti i rami e il solo ramo attivo.
- Sotto, due colonne ridimensionabili. A sinistra il grafo, il cui primo passo sono le modifiche in corso; a destra i file del passo scelto, con il diff.
- La vista si apre sulle modifiche in corso, con il primo file già selezionato (SC-001).
- La cronologia ha righe di altezza fissa: grafo, riferimenti, titolo, autore, data. Oltre 8 linee parallele il grafo smette di allargarsi e le altre confluiscono nell'ultima colonna, attenuata (FR-020).

## Ordine di realizzazione

1. **Fondamenta**: `GitCommand` protetto con il suo test di sicurezza, poi lettura dello stato e vista vuota con i messaggi di errore.
2. **Storia 1**: elenco delle modifiche, diff, aggiornamento automatico.
3. **Storia 2**: cronologia a pagine, riferimenti, dettaglio del commit.
4. **Storia 3**: calcolo del grafo, poi disegno e scelta dei rami.
5. **Chiusura**: test restanti, documentazione, versione, scenari di [quickstart.md](./quickstart.md).

Le storie 1 e 2 formano la prima versione utile. Protezione dei comandi, aggiornamenti concorrenti e calcolo del grafo restano alla sessione principale; parser e parti delle viste si possono affidare a subagenti Haiku, mai due sullo stesso file.

## Test

Ognuno protegge da un errore che altrimenti passerebbe inosservato:

- **Sicurezza**: in un repository con filtri, `fsmonitor`, diff esterno, `textconv` e hook ostili, nessuna lettura li esegue e l'indice resta identico (FR-023, FR-025).
- **Stato**: rinomina, file in entrambi i gruppi, conflitto, nomi con spazi, accenti e a capo.
- **Patch**: eliminazione, file binario, solo permessi, assenza dell'a capo finale.
- **Cronologia**: gli stash non compaiono; le pagine non saltano e non ripetono commit se ne arriva uno nuovo nel frattempo.
- **Grafo**: ogni commit è collegato a tutti i genitori, anche con unioni di tre rami e tra due pagine.
- **Aggiornamento**: una risposta lenta del progetto precedente non sostituisce i dati di quello nuovo.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Un repository scaricato contiene comandi da eseguire | Ambiente protetto unico per tutti i comandi e test di sicurezza dedicato (R2) |
| Interferenza con Git usato da Claude | `--no-optional-locks`, solo comandi di lettura |
| Il grafo si spezza tra le righe di `List` | Prova come primo passo della storia 3; in alternativa `ScrollView` con `LazyVStack` a righe fisse |
| Repository enormi | Pagine da 10.000 commit, conteggi dei file nuovi solo per le righe visibili, processi annullati al cambio di progetto |
| File gestiti da un filtro definito nel solo repository, per esempio Git LFS installato con `--local` | Possono risultare modificati: è il prezzo di FR-025. I filtri personali dell'utente restano attivi |
| Altre sessioni modificano `App.swift` | Ridurre lì il codice al minimo e rileggere il file prima di ogni modifica |

## Complexity Tracking

Nessuna violazione da giustificare.
