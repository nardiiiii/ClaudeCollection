# Implementation Plan: App nativa per iPhone e iPad, con la logica condivisa

**Branch**: `main` (nessun branch nuovo senza richiesta dell'utente) | **Date**: 2027-01-01 | **Spec**: [spec.md](./spec.md)

## Summary

L'app per iPhone diventa per il Mac ciò che oggi è l'app per Windows per il motore: un'interfaccia nativa che mostra stato e testi già pronti e rimanda scelte. Le pagine web spariscono; il formato dei messaggi resta quello di oggi, con sole aggiunte.

Il client (modelli, novità, azioni, più Mac) sta in `Sources/Remote/`, compilato anche nell'app del Mac, così `swift test` lo prova contro il server vero. Le regole che servono sul telefono si compilano dagli stessi file di Mac e Windows.

## Technical Context

**Language/Version**: Swift 6.4, modalità linguaggio Swift 5

**Primary Dependencies**: SwiftUI, Network, Security, CryptoKit, PhotosUI, QuickLook, UserNotifications; WebKit solo nascosto, per formule e diagrammi; JavaScriptCore per Clawd. Nessuna dipendenza nuova

**Storage**: iPhone: Portachiavi e un file protetto. Mac: preferenze e un file con permessi 600. Vedi [data-model.md](./data-model.md)

**Testing**: Swift Testing con `swift test`; prove a mano in [quickstart.md](./quickstart.md)

**Target Platform**: iOS e iPadOS 26+; macOS 26+ per la parte che serve l'app

**Project Type**: app mobile client di un'app desktop con server integrato

**Performance Goals**: 2.000 messaggi aperti entro 1 s e scorsi senza blocchi oltre 0,25 s; testo sul telefono entro 1 s dal Mac; foto da 5 MB entro 5 s

**Constraints**: nessuna funzione che richieda l'account a pagamento, tranne le notifiche ad app chiusa; l'app 1.0.1 deve continuare a funzionare; nessun lavoro in secondo piano

**Scale/Scope**: almeno 5 Mac; file fino a 20 MB in lettura e 50 MB negli allegati; circa 20 schermate

Nessun punto resta da chiarire. Tre scelte dipendono da prove con un'alternativa già decisa: scorrimento e selezione del testo (prova A), notifiche con il sideload (prova P). Vedi [research.md](./research.md).

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto. Valgono le regole di `CLAUDE.md`:

| Regola | Prima della ricerca | Dopo il progetto |
|--------|---------------------|------------------|
| Mac e Windows insieme | eccezione | l'accesso per i telefoni manca su Windows; vedi Complexity Tracking |
| Logica condivisa senza SwiftUI, AppKit, Combine | da curare | ok: [shared-code.md](./contracts/shared-code.md) |
| Un solo ingresso per le azioni, `PhoneActions.perform` | ok | ok. Invio dei pezzi e registrazione degli avvisi sono richieste a parte, perché non agiscono sul lavoro dell'utente |
| Ogni collegamento passa da `MacConnection` | ok | ok, anche nella ricerca di più Mac |
| Accesso completo mai dal telefono, file nascosti esclusi | ok | ok, invariato |
| Flusso senza eventi in coda | da curare | ok: l'avviso è uno stato (R10) |
| Aggiunte compatibili, `LinkProtocol` fermo | da curare | ok: `features` |
| Niente web view nella conversazione | migliora | ok: spariscono |
| Un'app iPhone pubblicata solo alzando `MARKETING_VERSION` | ok | ok: la nuova app è un target a parte fino al passo 5 |
| Nessun branch, nessuna copia del progetto | ok | ok |
| Test solo per errori plausibili e silenziosi | ok | ok: vedi "Test" |

## Project Structure

### Documentation (this feature)

```text
specs/011-native-ios/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── mac-api.md       # aggiunte tra app e Mac
│   ├── push.md          # notifiche ad app chiusa
│   └── shared-code.md   # che cosa si condivide e che cosa no
├── checklists/requirements.md
└── tasks.md             # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Sources/
├── Platform/Json.swift, Look.swift      # JSONObject; nomi comuni di colori e immagini
├── Projects/ChatGroups.swift            # "Oggi", "Ieri"…: oggi è dentro ChatListPanel e nella pagina del telefono
├── Link/
│   ├── MacConnection.swift              # in più: risposte lunghe su file, invii
│   ├── MacFinder.swift                  # cerca più identità in un solo giro
│   └── NoticeBox.swift                  # cifra e decifra gli avvisi
├── Remote/                              # nuovo: il client, senza interfaccia
│   ├── RemoteModels.swift               # elementi, campi, differenze, Git, limiti
│   ├── RemoteChat.swift, RemoteGit.swift, RemoteOverview.swift   # applicano le novità
│   ├── MacSession.swift                 # un Mac: stato, flusso, richieste
│   ├── MacList.swift                    # tutti i Mac, ricerca comune, righe dell'elenco
│   ├── RemoteActions.swift              # azioni con esito, mai ripetute
│   └── Uploads.swift
├── Projects/ProjectActions.swift        # regole oggi mescolate alle finestre di Store
└── Phone/
    ├── PhoneContent.swift, PhoneFeeds.swift, PhoneActions.swift, PhoneServer.swift   # aggiunte del contratto
    ├── PhoneUploads.swift               # nuovo: pezzi ricevuti
    ├── PhonePush.swift                  # nuovo: chiave, JWT, invio ad Apple
    └── PhoneSheet.swift                 # chiave per le notifiche e prova
iOS/
├── Native/                              # nuovo; al passo 5 diventa iOS/App
│   ├── App, Root, AppLock, Keychain, LocalState
│   ├── List/        # Mac, cartelle, progetti, chat; ricerca; stato dei Mac
│   ├── Chat/        # ConversationList, righe, consensi, campo di testo, agenti, comandi, Clawd
│   ├── Files/, Git/, Limits/
│   ├── Link/        # QR, aiuto, indirizzo a mano
│   └── Notices.swift, SettingsView.swift
└── Notice/                              # estensione degli avvisi, solo se la prova P riesce
Tests/RemoteTests.swift, PhoneUploadsTests.swift, PhonePushTests.swift
```

**Structure Decision**: il client sta in `Sources/` e non in `iOS/` perché è l'unico modo di provarlo con `swift test`. I singoli file condivisi entrano nel progetto Xcode per nome, senza spostarli di cartella: `Package.swift` li elenca già uno per uno.

## Ordine di lavoro

| Passo | Storie | Contenuto | Si pubblica |
|-------|--------|-----------|-------------|
| 1 | 2, 3 | Tipi e disegno resi comuni; `Sources/Remote/` con i test contro il server; `features`, `openChats` e `attention` sul Mac | Mac sì, senza novità visibili |
| 2 | 1, 4 | Target nuovo: collegamento, più Mac, elenco, chat in sola lettura | no |
| **2, prova A** | 1, 4 | Scorrimento, selezione, due Mac, su un iPhone vero, **con l'utente** | si continua solo se riesce |
| 3 | 1, 3 | Scrivere, coda, consensi, modalità, modelli, agenti, comandi | no |
| 4 | 5 | File, Git, limiti | no |
| 5 | 7 | Notifiche ad app aperta, blocco, impostazioni; passaggio dalla 1.0.1; **via le pagine web**; `README.md`, `CLAUDE.md` | **sì: app iPhone 2.0.0** |
| 6 | 6 | Una alla volta: allegati, comandi "/" e suggerimenti, progetti e preferiti, condivisione dei file, controllo del remote, Clawd | sì, una versione per funzione o gruppo |
| **7, prova P** | 4 | Notifiche con il sideload, **con l'utente e il suo account a pagamento** | decide il passo 7 |
| 7 | 4 | Notifiche ad app chiusa | sì |
| 8 | 8 | iPad e schermi pieghevoli: elenco affiancato, tastiera fisica | sì |

Dal passo 2 la navigazione usa già una struttura che si affianca da sola quando c'è spazio: il passo 8 la rifinisce, non la rifà.

**Che cosa si toglie al passo 5**: `Resources/web/phone/`, `PageView`, `PageHandler`, le esclusioni negli script e le regole sulle pagine in `CLAUDE.md`. Sul Mac restano invece le richieste usate solo dall'app 1.0.1, come `/api/tokens`.

**Chi fa che cosa**: la sessione principale tiene `Sources/Remote/`, `Sources/Phone/`, `Link/` e i consensi; i subagenti Haiku fanno le schermate, ognuna in un file suo, con i modelli già pronti.

## Test

Una regola per test, solo dove l'errore passerebbe inosservato:

- **Novità**: applicate dal client vero danno lo stesso stato di una nuova istantanea, per chat, Git ed elenco (sostituisce il finto telefono di `PhoneStreamTests`).
- **Formato**: ogni elemento prodotto da `EngineMessages` viene letto; uno sconosciuto resta visibile.
- **Elenco**: le righe nascoste coincidono con `SidebarNode.visible`; le chat aperte restano sotto una cartella chiusa; stesso percorso su due Mac, due righe.
- **Più Mac**: la chiave di uno non arriva mai all'altro, anche se si scambiano l'indirizzo; un Mac muto non ritarda l'altro; una ricerca ne trova due.
- **Azioni**: una risposta persa non fa ripetere l'azione.
- **Allegati**: riprendono dal punto giusto; oltre i limiti o senza permesso il corpo non viene letto; un percorso assoluto è rifiutato; il messaggio non parte se manca un pezzo.
- **Progetti**: creare dove il nome esiste non cambia la fiducia; cartelle base e chat aperte bloccano nome e Cestino; i preferiti seguono il nuovo nome.
- **Avvisi**: uno solo per evento, con il flusso aperto, chiuso o caduto; cifrare e decifrare; nel messaggio per Apple non compaiono nomi.
- **Compatibilità**: le risposte che legge l'app 1.0.1 hanno ancora gli stessi campi.

Il passaggio dal vecchio Portachiavi e le schermate si provano a mano: `swift test` non compila la parte iOS.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| Conversazioni lunghe a scatti | Prova A prima del resto; alternativa pronta in un solo file |
| Le notifiche non sopravvivono al sideload | Prova P prima di costruirle; l'app esce senza |
| Spostare tipi comuni rompe Mac o Windows | Passo 1 senza cambi di regole; le tre compilazioni e i test esistenti restano verdi |
| Lavoro molto grande che resta a metà | La 1.0.1 resta pubblicata e correggibile; ogni passo dal 5 in poi vale da solo |
| Un consenso dato al Mac sbagliato | Mac e progetto sempre nel titolo; l'azione porta la sessione da cui è nata la richiesta |
| Allegati che riempiono il Mac | Limiti per telefono, controllo prima del corpo, pulizia dopo 24 ore |
| Collegamento perso con l'aggiornamento | Il vecchio elemento si toglie solo dopo avere riletto il nuovo; prova su iPhone vero |
| Più Mac consumano batteria | Un flusso per Mac, solo ad app aperta |

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
|-----------|------------|-------------------------------------|
| Solo Mac come destinazione, non Windows | Su Windows manca tutto l'accesso per i telefoni; la richiesta parla di Mac | Aggiungerlo ora raddoppierebbe il lavoro; la differenza è già nel `README.md` |
| Due target iOS fino al passo 5 | L'app pubblicata deve restare correggibile e confrontabile | Sostituirla subito lascerebbe l'utente senza correzioni per tutto il lavoro |
| Codice del client dentro l'app del Mac | È l'unico modo di provarlo contro il server vero | Un target di test iOS richiederebbe un simulatore per ogni prova |
