# Implementation Plan: App per iPhone al posto del portale web

**Branch**: `main` (nessun branch nuovo senza richiesta dell'utente) | **Date**: 2027-01-01 | **Spec**: [spec.md](./spec.md)

## Summary

Una piccola app SwiftUI trova il Mac, ne verifica l'identità e mostra le pagine attuali in un `WKWebView`. Le richieste delle pagine passano dalla parte nativa, che le inoltra al Mac su TLS 1.3 con la chiave verificata. Le pagine non conoscono né l'indirizzo né la chiave.

Sul Mac cambia solo l'ingresso: una porta cifrata accanto a quella attuale, che poi sparisce. Viste, novità, azioni e permessi restano quelli di `specs/009-phone-live`.

## Technical Context

**Language/Version**: Swift 6.4, modalità linguaggio Swift 5; JavaScript senza compilazione per le pagine

**Primary Dependencies**: Network, Security, CryptoKit; su iOS anche WebKit, AVFoundation e LocalAuthentication. Nessuna dipendenza nuova

**Storage**: Mac: file dell'identità e preferenze. iPhone: un elemento nel Portachiavi. Vedi [data-model.md](./data-model.md)

**Testing**: Swift Testing per il codice comune e per il server; prove a mano su iPhone in [quickstart.md](./quickstart.md)

**Target Platform**: macOS 26+; iOS e iPadOS 26+

**Project Type**: app desktop con un server integrato, più un'app mobile

**Performance Goals**: collegamento entro 2 s in casa e 4 da fuori; ricerca su 254 indirizzi entro 10 e 20 s

**Constraints**: account Apple gratuito, quindi nessuna autorizzazione speciale; IPv4; nessuna ricerca in secondo piano

**Scale/Scope**: pochi telefoni; 5 reti ricordate; fino a 1.024 indirizzi per rete; circa 5 schermate native

Nessun punto resta da chiarire: vedi [research.md](./research.md). I due più incerti, certificato e pagine nell'app, sono già stati provati.

## Constitution Check

`.specify/memory/constitution.md` è ancora il modello vuoto. Valgono le regole di `CLAUDE.md`:

| Regola | Prima della ricerca | Dopo il progetto |
|--------|---------------------|------------------|
| Mac e Windows insieme | eccezione | il portale manca già su Windows; vedi Complexity Tracking |
| Niente TLS nel portale | da cambiare | ok: il portale resta com'è finché esiste; la regola è aggiornata |
| Un solo ingresso per le azioni, `PhoneActions.perform` | ok | ok, invariato |
| Riquadri isolati, consensi fuori da essi | da curare | ok: R5, provato nel simulatore |
| Accesso completo mai dal telefono, file nascosti esclusi | ok | ok, invariato |
| Nessuna libreria o icona inventata | ok | ok: SF Symbols e icona attuale |
| Nessun progetto Xcode | violazione | necessario per iOS; vedi Complexity Tracking |
| Nessun branch, nessuna copia del progetto | ok | ok |
| Test solo per errori plausibili e silenziosi | ok | ok: vedi "Test" |
| Il DMG non dipende da altre edizioni | da curare | ok: la compilazione iOS è un lavoro separato |

## Project Structure

### Documentation (this feature)

```text
specs/010-ios-app/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── phone-link.md         # QR, cifratura, richieste nuove, versioni
│   ├── app-pages.md          # pagine e parte nativa
│   └── sideload-source.md    # sorgente per AltStore e SideStore
├── checklists/requirements.md
└── tasks.md                  # creato da /speckit-tasks
```

### Source Code (repository root)

```text
Sources/
├── Link/                          # nuovo: codice comune a Mac e iOS, senza AppKit né UIKit
│   ├── LinkCode.swift             # contenuto del QR, numeri di protocollo
│   ├── MacIdentity.swift          # impronta; su Mac anche chiave, certificato e file
│   ├── LocalNetwork.swift         # reti, indirizzi da provare, indirizzi privati
│   ├── MacConnection.swift        # TLS con verifica, client HTTP, flusso
│   └── MacFinder.swift            # ultimo indirizzo, ricerca, esiti
└── Phone/
    ├── PhoneServer.swift          # telefoni, permessi e risposte, per le due porte
    ├── PhoneListener.swift        # nuovo: ascolto, limiti agli sconosciuti, alimentazione
    ├── PhoneSheet.swift           # accesso per l'app, QR, telefoni, avviso del passaggio
    └── PhoneIcons.swift           # al passo 5 restano le sole icone dei file
iOS/
├── ClaudeCollection.xcodeproj
└── App/
    ├── ClaudeCollectionApp.swift  # avvio, schermate secondo lo stato
    ├── MacLink.swift              # Mac ricordato, stato, collegamento
    ├── Keychain.swift
    ├── PairView.swift             # fotocamera e codice
    ├── SearchView.swift           # ricerca, suggerimenti, indirizzo a mano
    ├── SettingsView.swift         # blocco, scollega, versione
    ├── AppLock.swift              # Face ID e copertura
    ├── PageView.swift             # WKWebView e navigazione
    ├── PageHandler.swift          # collection://: pagine, simboli, inoltro
    ├── Info.plist
    └── Assets.xcassets            # icona presa da AppIcon.icns
Resources/web/phone/               # unica copia delle pagine, inclusa nell'app iOS
scripts/make_ios_source.py         # sorgente generata dall'.ipa
.github/workflows/ios.yml          # compila l'.ipa e pubblica la release "ios"
Tests/PhoneLinkTests.swift, PhoneServerTests.swift
```

**Structure Decision**: `Sources/Link/` fa parte dell'app del Mac, così `swift test` prova anche la ricerca e la verifica usate dall'iPhone, contro il server vero. Il Mac porta con sé un po' di codice che non usa. Il motore per Windows non include la cartella.

## Ordine di lavoro

I numeri sono quelli della specifica; il passo 1 è la specifica stessa.

| Passo | Storie | Contenuto | Si può pubblicare |
|-------|--------|-----------|-------------------|
| 2 | 1, 3, 5 | `Sources/Link/`, identità, porta cifrata, QR e pannello, **solo nella versione di sviluppo** | sì, chi aggiorna non vede nulla di nuovo |
| 3 | 1, 2, 3, 6 | App minima: QR, ricerca, verifica, suggerimenti. Mostra solo "Collegato a" con l'indirizzo | no |
| **3, prova** | 2, 3 | Le 10 prove del [quickstart](./quickstart.md) su un iPhone vero, **con l'utente** | si continua solo se riescono |
| 4 | 4 | Pagine nell'app, blocco con Face ID, impostazioni, iPad | no |
| 5a | 7 | `ios.yml`, sorgente, prima pubblicazione; prova con AltStore e SideStore | sì: il portale c'è ancora |
| 5b | 8 | Accesso per l'app nella versione per tutti, portale tolto, avviso, `README.md` e `CLAUDE.md` | sì |

I passi 5a e 5b sono due invii separati: il portale sparisce solo quando l'app si installa davvero dalla sorgente (FR-021).

**Che cosa si toglie al passo 5b**: ascolto sulla 47615, pagine e simboli serviti dal Mac, indirizzo fisso e "Usa questa rete", collegamento dal browser in `phone.js`, `Resources/web/phone` dall'app del Mac e dal pacchetto Windows (che oggi lo riceve senza usarlo).

## Test

Una regola per test, solo dove l'errore passerebbe inosservato:

- **Estraneo**: un server con un'altra identità non riceve alcun byte della richiesta, nemmeno all'ultimo indirizzo noto.
- **Identità**: resta uguale dopo un riavvio; un file rovinato ne crea una nuova e toglie i telefoni dell'app.
- **Chiavi separate**: quella del portale non vale sulla porta cifrata e viceversa.
- **Chi non ha la chiave** riceve solo 401, su ogni percorso, pagine comprese.
- **Codice QR**: vale una volta; non si consuma con un protocollo non accettato; si annulla dopo 5 errori.
- **Sconosciuti**: 16 collegamenti muti non impediscono a un telefono collegato di entrare.
- **Reti**: indirizzi da provare ai limiti (`/30`, `/22`, `/16`), ordine e assenza di doppioni; la sesta rete toglie la più vecchia.
- **Ricerca**: trova il server a un indirizzo diverso dall'ultimo, e uno che rifiuta non la ferma.
- **Client HTTP**: risposta divisa in pezzi, flusso, chiusura a metà.
- **Revoca**: chiude il flusso aperto anche sulla porta cifrata.
- **Passaggio**: dopo l'aggiornamento i telefoni del portale non ci sono più e l'accesso è spento.

Il gettone delle pagine e i riquadri isolati si provano a mano nel simulatore: `swift test` non compila la parte iOS.

## Rischi

| Rischio | Contromisura |
|---------|--------------|
| iOS limita la ricerca o i tempi con WireGuard sono troppo lunghi | Prova su iPhone vero prima delle pagine; tentativi e tempi sono due soli valori da regolare |
| Il testo scritto da Claude arriva alla parte nativa | Gettone solo alla pagina principale, `isMainFrame`, `connect-src 'none'` nei riquadri (R5) |
| La porta aperta ovunque diventa un bersaglio | Solo IPv4 privati, TLS 1.3, chiavi da 256 bit, posti separati, spenta all'inizio |
| Il firewall di macOS blocca la nuova porta | Il pannello spiega di consentire i collegamenti in entrata, se macOS lo chiede |
| Un aggiornamento del Mac rompe l'app installata | Numero di protocollo; il contratto delle novità e delle azioni cambia solo aggiungendo |
| Il collegamento si perde al rinnovo della firma | Prova al passo 5a, prima di togliere il portale |
| AltStore rifiuta l'app | Sorgente generata dall'`.ipa` e prova di installazione vera |
| `PhoneServer` cambia e rompe il portale ancora in uso | `PhoneServerTests` resta verde per tutte e due le porte |

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
|-----------|------------|-------------------------------------|
| Solo Mac, non Windows | Su Windows manca l'intero portale: server, pannello e icone | Portarlo ora raddoppierebbe il lavoro prima di sapere se la ricerca regge; la differenza è già nel `README.md` |
| Un progetto Xcode | SwiftPM non produce app per iOS | Un generatore di progetti aggiungerebbe uno strumento senza togliere il progetto |
| Due porte insieme fino al passo 5 | L'utente non deve restare senza accesso dal telefono | Togliere subito il portale lascerebbe un vuoto di durata incerta |
