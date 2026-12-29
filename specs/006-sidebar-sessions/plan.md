# Implementation Plan: Sessioni attive sotto i progetti

**Branch**: `main` (nessun ramo nuovo senza richiesta dell'utente) | **Date**: 2026-12-29 | **Spec**: [spec.md](./spec.md)

## Summary

Sotto ogni progetto della barra laterale compaiono le chat aperte nell'app su quella cartella: prima delle sottocartelle, anche a cartella compressa, unite da una linea.

Una funzione pura in `Sources/Projects/` inserisce le chat nell'elenco già ordinato e appiattito dei progetti. La usano la barra laterale del Mac e il motore, che le manda a Windows dentro `projects.rows`. Ogni app disegna la riga a modo suo e riusa avatar, stato e chiusura del riquadro delle chat aperte.

## Technical Context

**Language/Version**: Swift 6.x in modalità Swift 5; C# su .NET 10

**Primary Dependencies**: SwiftUI (Mac), WinUI 3 (Windows). Nessuna dipendenza nuova

**Storage**: N/A, nessun dato nuovo salvato

**Testing**: Swift Testing; prova dell'app Windows con `Windows/SmokeTest/run.ps1` su GitHub

**Target Platform**: macOS 26+ su Apple Silicon; Windows 11

**Project Type**: due app desktop con logica condivisa in Swift

**Performance Goals**: aggiornamento entro 1 s; scorrimento senza scatti con 200 progetti e 20 chat, di cui 5 al lavoro

**Constraints**: un solo elenco appiattito, senza gruppi annidati, che in `List` spostano le righe; ogni riga è una sola vista

**Scale/Scope**: 1 file Swift condiviso nuovo, 1 vista Mac nuova, circa 6 file modificati

Nessun punto resta da chiarire: vedi [research.md](./research.md).

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto e non definisce regole. Valgono quelle di `CLAUDE.md`:

| Regola | Prima della ricerca | Dopo il progetto |
|--------|---------------------|------------------|
| Mac e Windows insieme, regole in Swift | ok | ok: posizione e ordine in `SidebarRow`, usato da entrambi |
| File del motore senza SwiftUI, AppKit o Combine | ok | ok: `SidebarRow.swift` usa solo Foundation; la vista del Mac è in un altro file |
| Testi in italiano, nessuna icona disegnata | ok | ok: stati e avatar esistenti; la linea è un tratto di collegamento, non un'icona |
| Nessun ramo creato senza richiesta | ok | ok |
| Test solo per errori plausibili e silenziosi | ok | ok: uno, vedi "Test" |
| Versione alzata prima del push | ok | ok: `Info.plist` è già a 1.9.0, l'ultima release è 1.8.4 |

Nessuna violazione.

## Project Structure

### Documentation (this feature)

```text
specs/006-sidebar-sessions/
├── spec.md
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── projects-rows.md
├── checklists/requirements.md
└── tasks.md              # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Sources/
├── Projects/SidebarRow.swift       # nuovo: inserisce le chat sotto le cartelle
├── App.swift                       # elenco con le chat; la chat sullo schermo si ricava da Store
├── Chat/SidebarChatRow.swift       # nuovo, solo Mac: riga con linea, avatar, titolo e stato
├── Chat/OpenChatsPanel.swift       # condivide sfondo, stato e conferma di chiusura
└── Engine/Engine.swift             # `projects.rows` contiene anche le chat
Windows/App/Views/
├── Sidebar.cs                      # riga della chat, clic, evidenza, menu
└── OpenChatsPanel.cs               # condivide avatar, stato, titolo e chiusura
Tests/EngineTests.swift             # un test
Windows/SmokeTest/run.ps1           # una schermata della barra laterale con una chat aperta
specs/003-windows-port/contracts/engine.md   # descrizione di `projects.rows`
README.md, CLAUDE.md                # funzione e regola della barra laterale
```

**Structure Decision**: si estendono i file esistenti. `Projects/` è già compresa per intero nel motore, quindi `Package.swift` non cambia; `SidebarChatRow.swift` non va aggiunto al suo elenco, perché è una vista.

## Progetto

1. **Regola condivisa**: `SidebarRow.rows` riceve le cartelle già visibili e le chat aperte. Dopo ogni cartella con un progetto mette le sue chat, nell'ordine ricevuto. Lavora *dopo* che le cartelle compresse hanno perso i figli, quindi le chat proprie restano.
2. **Mac**: albero, preferiti ed elenco unico passano dalla stessa funzione. La riga osserva la sua `LiveChat`, così titolo e stato cambiano senza ricostruire l'elenco. Non è selezionabile dalla `List`: il clic chiama `Store.showChat`, che seleziona il progetto e passa alla vista delle chat.
3. **Windows**: `chats.changed` provoca già una nuova richiesta di `projects.rows`, quindi righe, titoli e stati arrivano senza eventi nuovi. Il clic usa `ItemClick`; la selezione resta sul progetto e la chat sullo schermo ha un proprio sfondo.
4. **Chiusura**: la conferma oggi è dentro il riquadro di ciascuna edizione. Si estrae e si usa in entrambi i punti, con gli stessi testi.

## Test

Un solo test nuovo, in `EngineTests`: con una chat aperta su una cartella compressa e una su un preferito, `projects.rows` mette ciascuna subito sotto la sua cartella, una volta sola, e la prima resta visibile da compressa; espandendo, precede le sottocartelle. Protegge posizione, compressione e assenza di doppioni, che si romperebbero senza errori.

Aspetto, clic, evidenza e tastiera si provano a mano: [quickstart.md](./quickstart.md).

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Su questo PC mancano Swift, .NET 10 e un Mac: qui non si compila nessuna delle due app | installare Swift 6.4.4 e .NET 10 per motore e app Windows; il Mac si compila solo su un Mac o su GitHub, con una proposta di modifica. Fino ad allora il lavoro non è verificato |
| Su Mac la linea si interrompe tra una riga e l'altra, per i margini di `List` | la linea sborda di pochi punti sopra e sotto la riga; controllare a mano |
| Su Mac un pulsante in una riga non selezionabile perde clic | tutta la riga è l'etichetta del pulsante, come nel riquadro |
| Su Windows frecce bloccate sulle righe delle chat | la selezione torna al progetto senza spostare il fuoco; controllare a mano |
| Su Windows una riga inserita fa ridisegnare quelle sotto, e gli anelli ripartono | accettato: succede solo quando una chat si apre o si chiude |

## Complexity Tracking

Nessuna violazione da giustificare.
