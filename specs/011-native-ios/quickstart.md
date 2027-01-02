# Guida alle prove: App nativa per iPhone e iPad

## Che cosa serve

- Xcode e i simulatori: già presenti su questo Mac.
- Un iPhone vero con iOS 26 o successivo; un iPad va bene anche nel simulatore.
- Per la storia 4, un secondo Mac con ClaudeCollection. In mancanza: l'app installata (porta 47616) e quella di sviluppo (47626) sullo stesso Mac valgono come due Mac, perché hanno identità e porte diverse.
- Solo per la prova P: un account Apple Developer a pagamento.

## Controlli automatici

```sh
swift build
COLLECTION_ENGINE=1 swift build --scratch-path .build-engine
xcodebuild -project iOS/ClaudeCollection.xcodeproj -scheme ClaudeCollection -destination 'generic/platform=iOS Simulator' build
swift test                                                      # una volta, alla fine
COLLECTION_ENGINE=1 swift test --scratch-path .build-engine
```

## Prova A: dopo il passo 2, decide se continuare

Su un iPhone vero, con `./scripts/dev.sh` attivo sul Mac.

| # | Prova | Atteso |
|---|-------|--------|
| 1 | Apri una chat salvata di 2.000 messaggi e scorrila fino al primo | aperta entro 1 secondo dai dati, nessun blocco oltre 0,25 secondi (Instruments, "Hangs") |
| 2 | Segui una risposta lunga con codice, tabella, formula e diagramma | uguale al Mac, senza scatti |
| 3 | Scorri in alto mentre Claude scrive | il testo che leggi non si sposta |
| 4 | Tieni premuto su un paragrafo | si può selezionare una parte, copiare, condividere |
| 5 | Due Mac collegati, entrambi espansi | stesse cartelle, ordine e preferiti di ciascun Mac |
| 6 | Spegni un Mac e riapri l'app | l'altro è utilizzabile entro 2 secondi; quello spento offre aiuto |

Per la prova 1: `python3 scripts/make_long_chat.py CARTELLA_DEL_PROGETTO` crea la chat, con `--togli` la cancella.

Nel simulatore (2027-01-01, non sostituisce l'iPhone vero): 2.007 messaggi scorsi fino al primo, blocco peggiore 167 ms; posizione ferma quando arrivano messaggi sopra e sotto; due Mac insieme e uno spento; iPad, aspetto scuro e testo grande. Non provati: selezione del testo, risposta in diretta di Claude, tempi di apertura.

**Esito (2027-01-02, l'utente su un iPhone vero): riuscita.** Apertura della chat lunga, scorrimento fino al primo messaggio, selezione di una parte con "Seleziona testo", testo fermo mentre Claude scrive e un Mac spento con l'altro utilizzabile: tutto ok. Restano `LazyVStack` e "Seleziona testo"; l'alternativa di R6 non serve. I tempi non sono stati misurati con Instruments.

Se 1 o 2 non riescono si passa a `UICollectionView` (research R6) **prima** di costruire il resto.

## Scrittura (passo 6)

Nel simulatore, contro un Mac finto che ripete risposte registrate (2027-01-02): nuova chat con il primo messaggio, consenso a una modifica con le differenze, comando, domanda, piano, coda, comando in background con il suo output, modello e contesto, aspetto scuro, testo massimo. Non provati: una sessione vera con Claude, agenti, arresto di un comando, menu di modalità e modello, avviso "Chat già in uso", VoiceOver.

## File, Git e limiti (storie 3 e 5)

Nel simulatore, contro un Mac finto con un progetto e un repository veri (2027-01-02): albero dei file, cartelle aperte, ricerca, scelta della cartella per spostare, conferma del Cestino, codice colorato, Markdown, immagine, registro di 40.000 righe fino in fondo e seguito mentre cresce, cronologia con grafo, modifiche, commit, differenze, limiti con il grafico, aspetto scuro. Nell'elenco dei file compilati nell'app non c'è nessuno di quelli vietati. Non provati: push e pull, iPad, VoiceOver, e con il dito scorrimento, pressione lunga e passaggio tra le schede; cronologia e file con il testo massimo dopo l'ultima correzione.

Il campo di ricerca di sistema (`searchable`) dentro una scheda, a sua volta dentro una pila di navigazione, blocca l'app: nelle schede del progetto si usa `SearchField`.

## Sostituzione dell'app (storia 7)

Nel simulatore (2027-01-02): app 1.0.1 collegata a un Mac finto, poi la 2.0.0 installata sopra: nessun codice, il Mac è la prima riga, aperta. Blocco sopra un foglio aperto, impostazioni in chiaro, in scuro e con il testo massimo, richiesta del permesso per le notifiche. Non provati: l'aggiornamento su un iPhone vero, le notifiche e il tocco che apre la chat, lo sblocco con Face ID, VoiceOver, la 1.0.1 con il Mac nuovo nell'uso di tutti i giorni.

## Clawd, iPad e tastiera (storie 6 e 8)

Nel simulatore, contro un Mac finto (2027-01-02): Clawd al lavoro con due agenti su iPhone Duo chiuso, iPhone 16 Pro Max e iPad; guardaroba in chiaro e in scuro, con un look scelto; rotazione da una a due colonne e ritorno con la chat e la bozza al loro posto; salto a File e ricerca con il cursore, chiamati dal codice. Non provati: i tasti di una tastiera vera e i menu dell'iPad, iPhone Duo aperto, finestra stretta su iPad, tocco su Clawd e pressione lunga, movimento ridotto.

## Progetti (storia 6)

Nel simulatore, contro un Mac finto (2027-01-02): foglio del nuovo progetto, domanda prima di rinominare, passaggio al progetto con il nuovo nome, richiesta per il Cestino. Le regole sono provate da `PhoneActionsTests`. Non provati: il menu con la pressione lunga, la creazione con un Mac vero e la chat che la segue, la copia di un progetto grande.

## Copia dei file, aspetto e sicurezza (T070, T082, T084)

Nel simulatore, contro un Mac finto (2027-01-02): avanzamento della copia, anteprima di un PDF, foglio di condivisione e salvataggio, aperti dal codice; una copia rimasta viene cancellata alla riapertura. `PhoneUploadsTests` prova contro il server vero che il file arriva intero e che quelli nascosti o fuori dal progetto sono rifiutati. Non provati: il tocco sui pulsanti, il salvataggio fino in fondo, la cancellazione della copia alla chiusura, un file grande sul Wi-Fi.

Aspetto: chat, elenco delle chat, file e anteprima in chiaro, in scuro e con il testo massimo; con il testo massimo le righe di chat e file ora vanno a capo. Poi, contro il server vero con questo repository: elenco dei Mac, Git, commit, modifiche, limiti, impostazioni, nuovo progetto, aiuto, collegamento e menu Git con il testo massimo, in parte anche in scuro. Corretti: la ricerca nel grafo che spariva, i nomi tagliati di progetti, file e limiti, le animazioni che ignoravano il movimento ridotto (`Animation.calm`; corrette leggendo il codice, non guardate in movimento). Non provato: VoiceOver.

Rete (SC-007, in parte): in circa un minuto di uso nel simulatore, l'unico indirizzo contattato dall'app era quello del Mac.

Sicurezza: riletti `PhoneServer`, `PhoneActions`, `PhoneUploads`, la lettura dei file in `PhoneContent`, `MacConnection` e i comandi Git raggiungibili dal telefono. Nessuna vulnerabilità sfruttabile trovata. Controlli automatici riusciti: 295 test del Mac, 195 del motore, app per iPhone compilata.

## Prova P: notifiche con il sideload, prima del passo 7

1. Crea la versione di prova con `./scripts/make_ipa.sh --prova-notifiche` e installa da AltStore, con l'account a pagamento, il file `dist/ClaudeCollection-<versione>-prova-notifiche.ipa`. Non va mai pubblicata: l'app pubblicata non contiene l'estensione.
2. Nel sito Apple, su `local.claudeprojects.ios.<team>`, attiva Push Notifications. Poi rinnova l'app da AltStore.
3. Nell'app, Impostazioni → Prova notifiche: ambiente presente, Portachiavi funzionante, registrazione riuscita. Tocca "Copia i dati per il Mac".
4. Sul Mac esegui `./scripts/prova-notifica.sh CHIAVE.p8 KEY_ID TEAM_ID` e incolla i dati: invia una prova con l'app chiusa e il telefono bloccato, poi dopo un riavvio e uno sblocco.
5. Ripeti con SideStore.

Con SideInstaller (letto nel suo codice, versione 2.7.5, non provato): i suoi "Permessi" non hanno Push Notifications, che si attiva solo nel sito di Apple; poi l'app va installata di nuovo per intero. Firma l'estensione con il profilo dell'app e con il gruppo del Portachiavi scritto `<team>.*`, che probabilmente non basta a condividere la chiave: in Personalizza → Avanzate → Modifica → Permessi scegli `scripts/prova-notifica/permessi-sideinstaller.plist`.

**Rimandata il 2027-01-02** per decisione dell'utente: la prova su un iPhone vero non è stata fatta. Si riprende da qui.

Già provato nel simulatore (2027-01-02): la chiave si salva nel Portachiavi condiviso e le notifiche arrivano con il testo generico. Il simulatore non ha avviato l'estensione, quindi la decifratura nella notifica è ancora da vedere.

| Esito | Conseguenza |
|-------|-------------|
| arriva con Mac, progetto e titolo | si procede come previsto |
| arriva solo il testo generico | si toglie l'estensione e si tiene il testo generico |
| non arriva | le notifiche ad app chiusa si fermano qui e se ne riparla con l'utente |

## Per storia

- **1, 5**: le prove di [009-phone-live/quickstart.md](../009-phone-live/quickstart.md), con l'app nativa. In più VoiceOver e testo alla dimensione massima: trova una chat, leggi l'ultima risposta, scrivi, dai un consenso.
- **2**: la stessa chat, lo stesso repository e gli stessi limiti su Mac e iPhone, affiancati. Ogni differenza è un errore o va nel `README.md`.
- **3**: un'ora di uso con `sudo tcpdump` sul Mac e il registro di rete di Xcode: solo i Mac collegati. In sola lettura ogni azione è rifiutata.
- **4**: consenso e conferme mostrano il Mac giusto; scollega un Mac e controlla che dell'altro non manchi nulla.
- **6**: crea un progetto, apri una chat, allega una foto da 5 MB (entro 5 secondi) e un file da 50 MB staccando il Wi-Fi a metà, usa "/", chiudi la chat, metti il progetto nel Cestino.
- **7**: con l'app 1.0.1 collegata e bloccata installa la nuova sopra: nessun codice, blocco ancora attivo. Poi app 1.0.1 con Mac nuovo, e app nuova con Mac 1.15.0.
- **8**: iPad nei due orientamenti e in finestra stretta; iPhone Duo nel simulatore, aperto e chiuso con una bozza scritta.
