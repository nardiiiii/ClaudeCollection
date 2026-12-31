# Implementation Plan: Portale del telefono completo, in tempo reale e in scrittura

**Branch**: `main` (nessun branch nuovo senza richiesta dell'utente) | **Date**: 2026-12-31 | **Spec**: [spec.md](./spec.md)

## Summary

Il Mac invia le novità su un flusso SSE che resta aperto; il telefono invia le azioni con normali richieste POST. Le novità di chat e Git escono da `ChatBridge` e `GitBridge`, che oggi servono l'edizione Windows e producono già solo ciò che cambia. File e chat condotte fuori dall'app si seguono con `FolderWatcher`.

Le azioni passano da un solo punto sul Mac, che controlla permesso, contenuto e ripetizioni, poi chiama la logica già usata dall'app. La cifratura resta affidata a WireGuard.

## Technical Context

**Language/Version**: Swift 6.4, modalità linguaggio Swift 5; JavaScript senza compilazione per la pagina

**Primary Dependencies**: Network, FSEvents e le librerie web già presenti (KaTeX, Mermaid, markdown-it, DOMPurify). Nessuna dipendenza nuova

**Storage**: preferenze dell'app: `phoneDevices` riceve il campo facoltativo `isReadOnly`; `phoneWriteNoticeShown` e `phoneActions` sono nuove

**Testing**: Swift Testing, `Tests/PhoneServerTests.swift` esteso; prove a mano su iPhone in [quickstart.md](./quickstart.md)

**Target Platform**: macOS 26+ e Safari su iPhone, anche dall'icona sulla schermata Home

**Project Type**: app desktop con un piccolo server HTTP e una pagina web

**Performance Goals**: testo entro 1 s in casa e 2 s da rete mobile; file entro 2 s, Git entro 3; ritorno attuale entro 3 s

**Constraints**: HTTP senza cifratura propria, quindi niente service worker né `crypto.randomUUID`; meno di 1 MB l'ora a riposo; nessun lavoro pesante sul thread principale

**Scale/Scope**: pochi telefoni; al massimo 8 flussi insieme; file di testo fino a 20 MB; cronologie da 10.000 commit

Nessun punto resta da chiarire: vedi [research.md](./research.md).

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto. Valgono le regole di `CLAUDE.md`:

| Regola | Prima della ricerca | Dopo il progetto |
|--------|---------------------|------------------|
| Mac e Windows insieme | eccezione | il portale manca su Windows, come già scritto nel `README.md`; vedi Complexity Tracking |
| Logica condivisa in Swift | ok | ok: le azioni sulle chat si spostano da `Engine` in `ChatRequests`, usato da entrambi |
| Consensi solo su controlli dell'app, mai nella pagina dei messaggi | da curare | ok: consensi in `phone.js`, conversazione in un riquadro isolato (R6) |
| Git solo tramite `GitCommand` | ok | ok: anche push e pull |
| Mai saltare i consensi né la fiducia nella cartella | ok | ok: R7 |
| Testi in italiano, icone esistenti | ok | ok |
| Nessun branch e nessuna copia del progetto | ok | ok |
| Test solo per errori plausibili e silenziosi | ok | ok: vedi "Test" |
| Versione alzata a ogni commit | da fare | numero centrale per ogni passo che aggiunge funzioni |

## Project Structure

### Documentation (this feature)

```text
specs/009-phone-live/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── live-stream.md    # novità, dal Mac al telefono
│   └── actions.md        # azioni, dal telefono al Mac
├── checklists/requirements.md
└── tasks.md              # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Package.swift                    # l'app del Mac include anche ChatBridge
Sources/
├── App.swift                    # azioni e osservazione passate a PhoneSource
├── FolderWatcher.swift          # filtro scelto da chi lo usa, per seguire .git
├── Chat/ChatManager.swift       # apertura senza cambiare la chat mostrata, modalità iniziale scelta
├── Git/GitCommand.swift         # cartella comune dei worktree
├── Engine/
│   ├── ChatBridge.swift         # finestra sugli ultimi elementi, invio solo quando c'è posto
│   ├── ChatRequests.swift       # nuovo: azioni sulle chat, tolte da Engine
│   ├── BackgroundRequests.swift # agenti e comandi, senza dipendere da Engine
│   ├── Engine.swift             # usa ChatRequests
│   └── GitRequests.swift        # limite di righe anche nelle novità
└── Phone/
    ├── PhoneServer.swift        # collegamenti, permessi, instradamento
    ├── PhoneStream.swift        # nuovo: un flusso SSE, con battito e attesa
    ├── PhoneFeeds.swift         # nuovo: che cosa seguire per ogni vista
    ├── PhoneActions.swift       # nuovo: unico ingresso delle azioni
    ├── PhoneContent.swift       # letture, file a parti, testi interi
    └── PhoneSheet.swift         # permesso per telefono, avviso, testi nuovi
Resources/web/phone/
├── live.js                      # nuovo: flusso, stati, ripresa, invio delle azioni
├── compose.js                   # nuovo: campo del messaggio, consensi, menu
├── diagram.html, diagram.js     # nuovi: Mermaid in un riquadro isolato
└── phone.js, phone.css, conversation.*, host.js   # modificati
Tests/PhoneServerTests.swift, PhoneActionsTests.swift, PhoneStreamTests.swift
```

**Structure Decision**: il server resta in `Sources/Phone/`, solo Mac. In `Sources/Engine/` va ciò che serve anche a Windows, così un futuro portale per Windows troverà già pronte le regole.

## Ordine di lavoro

Ogni passo lascia l'app utilizzabile e può avere un commit e una versione propri.

| Passo | Storie | Contenuto | Si può pubblicare |
|-------|--------|-----------|-------------------|
| 0 | - | Prove dei tre punti incerti (flusso con `fetch`, riquadro isolato, Mermaid), eseguite da Claude nel simulatore iOS all'inizio dell'implementazione | no |
| 1 | 1, 2 | Flusso, chat dal vivo e salvate, stato del collegamento, ripresa | sì, sola lettura |
| 2 | 3, 4 | Permesso, ingresso delle azioni, scrittura nelle chat | sì, insieme |
| 3 | 5, 6 | Diagrammi, testi interi, output dei comandi, file dal vivo e a parti | sì |
| 4 | 7, 8 | Azioni sui file, Git dal vivo, push e pull | sì |
| 5 | 9 | Attività, chat nuove e limiti negli elenchi; `README.md` e `CLAUDE.md` | sì |

Dal passo 1 gli elenchi ricevono già le novità più semplici, perché viaggiano sullo stesso flusso.

## Test

Una regola per test, solo dove l'errore passerebbe inosservato:

- **Permesso**: un telefono in sola lettura o revocato non esegue nessuna azione; i telefoni salvati dalla versione precedente possono scrivere.
- **Revoca**: chiude il flusso già aperto.
- **Una volta sola**: la stessa azione inviata due volte ha un solo effetto e lo stesso esito; dopo "non arrivata" una copia in ritardo viene rifiutata.
- **Accesso completo**: rifiutato come modalità, e tolto da una chat avviata dal telefono anche se è nelle opzioni o nella configurazione.
- **Consensi**: una risposta a una richiesta già chiusa non ne approva un'altra.
- **Ripresa**: novità applicate in ordine danno lo stesso stato di una nuova fotografia, anche con un telefono lento e con la finestra sugli ultimi elementi.
- **File**: scrittura fuori dal progetto, su elementi nascosti, sulla cartella del progetto o su un file cambiato nel frattempo viene rifiutata; le parti di un file, unite, danno l'originale anche con caratteri di più byte.
- **Git**: un commit fatto da fuori arriva al flusso; `objects` e i file `.lock` non provocano letture.

`EngineTests` copre già le regole di `ChatRequests`: deve restare verde senza modifiche dopo lo spostamento.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Un messaggio di Claude contiene codice che prova ad approvare un consenso | Conversazione in un riquadro senza accesso alla pagina né alla chiave (R6), oltre a DOMPurify e CSP |
| Chi è sulla rete di casa intercetta la chiave | Rischio accettato dall'utente; detto nel foglio del Mac; WireGuard anche in casa lo evita |
| Safari trattiene le prime novità o chiude il flusso | Prova al passo 0; il ripiego è WebSocket, con gli stessi messaggi (R1) |
| Lo spostamento da `Engine` rompe Windows | Compilazione delle due varianti ed `EngineTests` prima di proseguire |
| Una chat enorme blocca il thread principale | Finestra sugli ultimi 80 elementi e invio solo quando il precedente è partito |
| Git riletto di continuo durante lavori pesanti | Una lettura alla volta e al massimo una al secondo |
| `App.swift` cambia in altre sessioni | Modifiche minime e file riletto prima di toccarlo |

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
|-----------|------------|-------------------------------------|
| Funzione solo su Mac | Il server, le icone e il foglio usano Network e AppKit, e su Windows manca l'intero portale | Portarlo ora raddoppierebbe il lavoro prima di sapere se il disegno regge; la differenza è già nel `README.md` |
