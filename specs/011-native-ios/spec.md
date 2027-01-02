# Feature Specification: App nativa per iPhone e iPad, con la logica condivisa

**Feature Branch**: nessuno, si lavora sul branch corrente

**Created**: 2027-01-01

**Status**: Chiusa il 2027-01-02. Rimandate le notifiche ad app chiusa (storia 4); non verificate le prove su un iPhone vero (T059, T083 in [tasks.md](./tasks.md))

**Edizioni**: iPhone e iPad. Il Mac impara a ricevere le nuove richieste; Windows non cambia nell'uso (vedi Assumptions)

**Input**: User description: "l'app iOS va rifatta nativamente e deve condividere il backend con macOS e Windows come già succede tra i due ora ma deve comunque agire solo da client per le connessioni ai mac"

## Clarifications

### Session 2027-01-01

- Q: L'app deve collegarsi a un solo Mac alla volta o a più Mac? → A: A più Mac insieme. Ogni Mac compare nell'elenco come una cartella di progetto che si espande; una volta espansa mostra le proprie cartelle, e così via.
- Q: Quali funzioni deve offrire? → A: Tutto ciò che un client può chiedere al Mac, non solo le funzioni dell'app attuale. Restano i divieti di FR-021.
- Q: Un progetto creato dal telefono è subito affidabile, così da aprirvi una chat senza tornare al Mac? → A: Sì, ma solo se la cartella è nuova e creata in quel momento dal telefono; per tutte le altre la conferma resta sul Mac.
- Q: Come avvisa l'app se un'altra chat finisce o aspetta una risposta? → A: Con una notifica nativa di iOS e con il segno nell'elenco. Le notifiche arrivano anche ad app chiusa, con il servizio push di Apple, che richiede un account sviluppatore a pagamento.
- Q: Chi fornisce l'account a pagamento per le notifiche push? → A: Ognuno il proprio, inserendo una volta la chiave nelle impostazioni del Mac. Con un account gratuito tutto il resto funziona e le notifiche arrivano solo ad app aperta.

## Contesto

L'app per iPhone e iPad (`specs/010-ios-app`) ha di nativo solo il contorno: collegamento, ricerca del Mac, blocco e impostazioni. Chat, file e Git sono pagine web incluse nell'app, nate per il vecchio portale nel browser. Questo ha due conseguenze:

- **Non si comporta come un'app del telefono**: gesti, menu, tastiera, selezione del testo, dimensione dei caratteri e VoiceOver sono imitati o mancano.
- **Le regole sono scritte due volte**: Mac e Windows condividono la stessa logica, mentre le pagine del telefono ne hanno una propria. Ogni novità va riscritta e può dare un risultato diverso.

Questa specifica rifà le schermate in modo nativo e porta l'iPhone nella stessa situazione di Windows: interfaccia propria, regole in comune. Resta una differenza voluta: **l'iPhone è solo un client**. Claude Code, file, Git e chat restano sul Mac; il telefono mostra ciò che il Mac gli manda e chiede al Mac di agire.

Cambia anche la portata dell'app: si collega a **più Mac insieme**, riuniti in un solo elenco, e offre **tutto ciò che un client può chiedere a un Mac**, compreso ciò che oggi si fa solo lì, come allegare file o creare un progetto.

In tutto il documento:

- **logica condivisa** indica le regole usate da più edizioni e scritte una volta sola (quello che la richiesta chiama "backend");
- **client** indica un'app che si collega ai Mac e non svolge il lavoro da sé;
- **app attuale** indica l'app con le pagine web, versione 1.0.1.

### Rapporto con le altre specifiche

- `specs/010-ios-app` resta valida per collegamento, ricerca, verifica, cifratura, blocco e installazione, applicati a ciascun Mac. Sono **sostituiti**: FR-004 (un Mac alla volta), da FR-019; l'obbligo che tutto funzioni con un account Apple gratuito (FR-032), solo per le notifiche ad app chiusa, da FR-041; FR-026 (pagine incluse nell'app), da FR-001 e FR-002; la parte di FR-039 sulla stessa disposizione tra iPhone e iPad, da FR-006.
- `specs/009-phone-live` resta valida per ciò che si vede e si fa dal telefono. Dove dice "pagina" o "portale" si intende l'app. Sono **sostituiti**: il divieto di agire sulla cartella stessa del progetto (FR-035) e quello su allegati e creazione di progetti (Assumptions), da FR-034–FR-036; la storia 8, scenario 5, da FR-038.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Seguire e guidare una chat in un'app vera (Priority: P1)

L'utente apre una chat dall'iPhone, vede crescere la risposta, scrive a Claude e risponde ai consensi con schermate, gesti e tastiera del sistema.

**Why this priority**: è l'uso principale dell'app e la parte in cui le pagine web si sentono di più.

**Independent Test**: seguire sul telefono una chat in corso sul Mac, scrivere un messaggio, dare un consenso e interrompere; ripetere con VoiceOver e con il testo ingrandito.

**Acceptance Scenarios**:

1. **Given** una chat in corso sul Mac, **When** Claude scrive, **Then** il testo cresce sul telefono senza scatti e, se l'utente sta leggendo più in alto, ciò che legge non si sposta.
2. **Given** una risposta, **When** l'utente tiene premuto sul testo, **Then** può selezionarlo, copiarlo e condividerlo come nelle altre app.
3. **Given** una richiesta di consenso, **When** l'utente la apre, **Then** ne legge il contenuto intero, differenze comprese, e risponde con pulsanti che nessun testo scritto da Claude può imitare o coprire.
4. **Given** la tastiera aperta, **When** l'utente scrive un messaggio lungo, **Then** il campo cresce, la conversazione resta leggibile e la bozza non si perde passando a un'altra schermata.
5. **Given** una risposta con codice, tabelle, formule, diagrammi o immagini, **When** la si apre, **Then** ogni elemento si legge per intero e si può ingrandire.
6. **Given** una chat salvata molto lunga, **When** l'utente la scorre fino al primo messaggio, **Then** lo scorrimento resta fluido.

---

### User Story 2 - Vedere le stesse cose su ogni edizione (Priority: P1)

Lo stesso progetto, la stessa chat e lo stesso commit danno le stesse informazioni su Mac, Windows e iPhone, perché le regole sono le stesse.

**Why this priority**: è la seconda metà della richiesta. Se arriva dopo, le schermate nuove nascono con una terza copia delle regole.

**Independent Test**: aprire gli stessi contenuti di prova su Mac e iPhone e confrontarli; poi cambiare una regola condivisa e verificare che cambi su entrambi senza toccare il codice dell'iPhone.

**Acceptance Scenarios**:

1. **Given** la stessa chat su Mac e iPhone, **When** si confrontano, **Then** coincidono messaggi, descrizioni ed esiti delle azioni, agenti, comandi, coda e differenze.
2. **Given** gli stessi progetti, **When** si confrontano gli elenchi, **Then** coincidono ordine, livelli, preferiti, conteggi e segni di attività.
3. **Given** la stessa cronologia Git, **When** si confronta, **Then** coincidono grafo, branch, tag e modifiche.
4. **Given** le stesse letture dei limiti, **When** si confrontano, **Then** coincidono valori, previsioni e testi.
5. **Given** una regola condivisa che cambia, **When** si preparano le app, **Then** la modifica è stata scritta una volta sola.

---

### User Story 3 - Agire solo attraverso il Mac (Priority: P1)

L'utente sa che il telefono non lavora per conto proprio: tutto accade sul Mac, con i controlli del Mac.

**Why this priority**: è il vincolo esplicito della richiesta. Condividere la logica non deve portare sul telefono anche il lavoro o le decisioni di sicurezza.

**Independent Test**: usare l'app a Mac raggiungibile, poi spento; controllare che cosa contatta e che cosa resta sul telefono; provare azioni vietate con un'app modificata.

**Acceptance Scenarios**:

1. **Given** l'app collegata, **When** l'utente compie un'azione, **Then** la esegue il Mac e l'app ne mostra l'esito comunicato dal Mac.
2. **Given** il Mac non raggiungibile, **When** l'utente prova ad agire, **Then** l'app lo dice subito, non esegue nulla e non rimanda l'azione di nascosto.
3. **Given** un telefono in sola lettura o revocato, **When** arriva comunque una richiesta di scrittura, **Then** il Mac la rifiuta, qualunque cosa mostri il telefono.
4. **Given** l'app in uso, **When** se ne osserva il traffico, **Then** contatta solo i Mac collegati, tranne per le immagini su internet che l'utente ha scelto di caricare. Durante la ricerca di un Mac vale `specs/010-ios-app`.
5. **Given** un altro dispositivo sulla rete, **When** prova a collegarsi all'iPhone, **Then** non trova alcun servizio dell'app.

---

### User Story 4 - Avere tutti i Mac in un solo elenco (Priority: P1)

Chi lavora su più Mac li trova nello stesso elenco. Ogni Mac è una riga che si espande come una cartella: dentro ci sono le sue cartelle, poi i progetti e le chat aperte.

**Why this priority**: è una richiesta esplicita e decide la forma dell'elenco, da cui parte ogni altra schermata. Aggiungerla dopo vorrebbe dire rifarlo.

**Independent Test**: collegare due Mac, espanderli entrambi, far lavorare Claude su tutti e due, poi spegnerne uno.

**Acceptance Scenarios**:

1. **Given** due Mac collegati, **When** l'utente apre l'app, **Then** vede due righe con nome e stato del collegamento, da espandere e comprimere una per una.
2. **Given** un Mac espanso, **When** l'utente ne espande le cartelle, **Then** trova gli stessi livelli, ordine e preferiti che vede su quel Mac.
3. **Given** un Mac compresso, **When** una sua chat lavora o aspetta una risposta, **Then** la riga del Mac lo segnala.
4. **Given** un Mac spento, **When** l'utente apre l'app, **Then** la sua riga dice che non è raggiungibile e offre aiuto, mentre gli altri Mac funzionano senza attese.
5. **Given** un Mac già collegato, **When** l'utente ne aggiunge un altro con il codice QR, **Then** il primo resta collegato.
6. **Given** una richiesta di consenso, **When** l'utente la apre, **Then** vede da quale Mac e progetto arriva prima di rispondere.
7. **Given** una ricerca, **When** l'utente scrive un nome, **Then** trova i progetti di tutti i Mac collegati, con il Mac indicato.
8. **Given** più Mac, **When** l'utente ne scollega uno, **Then** spariscono dal telefono solo i suoi dati.
9. **Given** l'app aperta su una chat, **When** un'altra chat di un qualsiasi Mac aspetta una risposta, finisce o si ferma, **Then** arriva una notifica di iOS che, toccata, apre quella chat.
10. **Given** l'app chiusa e la chiave per le notifiche inserita sul Mac, **When** accade lo stesso, **Then** la notifica arriva comunque.
11. **Given** un account Apple gratuito, **When** l'utente apre le impostazioni dell'app, **Then** legge che gli avvisi arrivano solo ad app aperta e perché.

---

### User Story 5 - Consultare e gestire file e Git (Priority: P2)

L'utente sfoglia i file, li legge e li gestisce, e segue la cronologia Git con le differenze, con elenchi, ricerca e menu del sistema.

**Why this priority**: completa l'app, ma serve meno spesso delle chat. Senza, però, l'app attuale non si può sostituire.

**Independent Test**: eseguire sull'app le prove delle storie 6, 7 e 8 di `specs/009-phone-live`.

**Acceptance Scenarios**:

1. **Given** una cartella aperta, **When** un file cambia sul Mac, **Then** l'elenco si aggiorna mantenendo posizione e cartelle aperte.
2. **Given** un file, **When** l'utente lo tiene premuto, **Then** un menu offre le azioni consentite, e quelle senza ritorno chiedono conferma.
3. **Given** un file di testo di 20 MB, **When** l'utente lo apre, **Then** lo legge a parti fino all'ultima riga e l'app resta reattiva.
4. **Given** la vista Git, **When** l'utente apre un commit, **Then** ne vede file e differenze, leggibili anche sullo schermo stretto.
5. **Given** commit da inviare o ricevere, **When** l'utente conferma push o pull, **Then** ne segue avanzamento ed esito.

---

### User Story 6 - Fare dal telefono ciò che oggi si fa solo sul Mac (Priority: P2)

L'utente allega una foto a un messaggio, crea un progetto, usa i comandi con "/" e ritrova Clawd, senza tornare al Mac.

**Why this priority**: amplia l'app oltre quella attuale. Ogni funzione si può aggiungere da sola, dopo le schermate di base.

**Independent Test**: dal telefono creare un progetto, aprirvi una chat, inviare una foto con un messaggio, usare un comando dall'elenco "/", chiudere la chat e mettere il progetto nel Cestino.

**Acceptance Scenarios**:

1. **Given** una chat, **When** l'utente allega una foto, uno scatto o un file del telefono, **Then** ne vede l'anteprima e l'invio, e Claude lo riceve come un allegato aggiunto sul Mac.
2. **Given** un allegato in invio, **When** cade il collegamento, **Then** il messaggio non parte a metà e resta nel campo con il suo allegato.
3. **Given** un Mac espanso, **When** l'utente crea un progetto in una delle sue cartelle, **Then** questo compare su telefono e Mac, e vi si può aprire subito una chat, senza conferme sul Mac.
4. **Given** il campo di testo, **When** l'utente scrive "/", **Then** vede i comandi disponibili in quella chat; a campo vuoto può inserire il messaggio suggerito da Claude Code e richiamare quelli già inviati.
5. **Given** una chat in corso, **When** Claude lavora, **Then** Clawd recita la stessa attività che mostra sul Mac, e si può nascondere.
6. **Given** un file del progetto, **When** l'utente sceglie di condividerlo, **Then** può aprirlo o salvarlo con le altre app del telefono.
7. **Given** un progetto, **When** l'utente lo aggiunge ai preferiti, **Then** lo è anche su quel Mac.

---

### User Story 7 - Passare alla nuova app senza accorgersene (Priority: P2)

Chi usa l'app attuale la aggiorna dalla stessa sorgente e la ritrova collegata, con le stesse funzioni.

**Why this priority**: riguarda un solo momento, ma un errore costringerebbe tutti a collegare di nuovo il telefono.

**Independent Test**: partire dall'app 1.0.1 collegata e con il blocco attivo, aggiornarla e ripetere le azioni abituali; poi provare le combinazioni di app e Mac, vecchi e nuovi.

**Acceptance Scenarios**:

1. **Given** l'app attuale collegata, **When** viene aggiornata, **Then** collegamento, reti ricordate e blocco restano, senza un nuovo codice.
2. **Given** il Mac aggiornato e l'app ancora quella attuale, **When** l'utente la apre, **Then** continua a funzionare.
3. **Given** la nuova app e un Mac troppo vecchio, **When** si collega, **Then** dice di aggiornare il Mac e non mostra schermate vuote o sbagliate.

---

### User Story 8 - Usare bene l'iPad (Priority: P3)

Su iPad l'utente tiene l'elenco dei progetti accanto al contenuto e può usare una tastiera fisica.

**Why this priority**: l'app funziona anche con la disposizione dell'iPhone; su iPad però lo spazio andrebbe sprecato.

**Independent Test**: usare l'app su iPad nei due orientamenti e in una finestra stretta, con e senza tastiera fisica.

**Acceptance Scenarios**:

1. **Given** un iPad con spazio sufficiente, **When** l'utente apre un progetto, **Then** vede elenco e contenuto affiancati.
2. **Given** la finestra ristretta o lo schermo ruotato, **When** lo spazio non basta, **Then** l'app passa alla disposizione dell'iPhone senza perdere la vista aperta né la bozza.

### Edge Cases

- **App e Mac con versioni diverse della logica condivisa**: un elemento che l'app non conosce ancora compare con una descrizione semplice e l'indicazione di aggiornare, mai sparito in silenzio; il resto della vista funziona.
- **Lo stesso progetto su due Mac**: sono due voci separate, ciascuna sotto il suo Mac; l'app non le unisce e non copia nulla dall'uno all'altro.
- **Due Mac con lo stesso nome**: l'utente può dare a ciascuno un nome sul telefono; l'app li distingue comunque dall'identità.
- **Due Mac che si scambiano l'indirizzo**: l'app riconosce ciascuno dalla sua identità e non invia mai a uno la chiave dell'altro.
- **Lo stesso Mac inquadrato due volte**: il collegamento viene rinnovato, senza una seconda riga.
- **Un solo Mac collegato**: compare comunque come riga, già espansa.
- **Nessun Mac collegato**: l'app mostra come collegare il primo.
- **Mac con versioni diverse**: ognuno offre le funzioni che conosce; per le altre l'app dice di aggiornare quel Mac.
- **Chiave per le notifiche scaduta, revocata o di un account diverso da quello che ha firmato l'app**: il Mac lo segnala nelle impostazioni e l'app torna agli avvisi ad app aperta.
- **App firmata di nuovo con un altro account**: le notifiche ad app chiusa si fermano finché sul Mac non si inserisce la chiave di quell'account.
- **Mac senza internet** ma raggiungibile dal telefono: la notifica ad app chiusa non parte; all'apertura resta il segno nell'elenco.
- **Mac in stop o spento**: Claude non lavora e non arrivano avvisi.
- **Notifica per una chat che non esiste più o un Mac non raggiungibile**: toccandola, l'app lo dice e mostra l'elenco.
- **Allegato troppo grande o disco del Mac pieno**: l'app lo dice e conserva il messaggio.
- **Collegamento caduto durante un'azione**: resta la regola di `specs/009-phone-live`: eseguita al massimo una volta, con l'esito noto.
- **Mac non raggiungibile con una vista aperta**: gli ultimi dati restano visibili, con l'ora e senza azioni possibili.
- **App chiusa dal sistema in secondo piano**: alla riapertura torna alla vista aperta e alla bozza, con i dati chiesti di nuovo al Mac.
- **Contenuto costruito per ingannare**, per esempio una risposta che imita un pulsante di consenso o un link con un testo diverso dall'indirizzo: resta testo dentro la conversazione; i link si aprono nel browser dopo un tocco.
- **Diagramma o formula non disegnabile**: se ne mostra il codice.
- **Testo al massimo ingrandimento**: pulsanti di consenso e campo di testo restano raggiungibili.
- **Risposta molto veloce o telefono lento**: l'app salta gli stati intermedi, senza accumulare ritardo.
- **Memoria del telefono scarsa** con chat o file enormi: l'app libera le parti lontane e le richiede al Mac.
- **Progetto o chat spariti dal Mac** mentre sono aperti: l'app lo dice e riporta all'elenco.

## Requirements *(mandatory)*

### Functional Requirements

**Schermate native**

- **FR-001**: Tutte le schermate dell'app DEVONO essere native: elenchi, conversazione, consensi, file, Git, limiti e impostazioni. Nessuna schermata o parte di navigazione DEVE essere una pagina web.
- **FR-002**: Fanno eccezione solo formule, diagrammi e disegni, che POSSONO essere preparati come sul Mac, da un componente nascosto che ne restituisce un'immagine, senza rete e senza accesso a chiavi, dati o azioni.
- **FR-003**: Le pagine web del telefono DEVONO essere tolte dal progetto quando la nuova app le sostituisce. Le due versioni delle schermate NON DEVONO restare insieme in un'app pubblicata.
- **FR-004**: L'app DEVE usare navigazione, gesti, menu, ricerca, selezione del testo, condivisione e icone del sistema, nel linguaggio visivo dell'iPhone. Nomi, termini, significato dei colori e ordine delle informazioni DEVONO essere quelli del Mac.
- **FR-005**: Ogni schermata DEVE rispettare aspetto chiaro e scuro, dimensione del testo scelta nel sistema, riduzione del movimento e VoiceOver.
- **FR-006**: Su iPad l'app DEVE affiancare elenco e contenuto quando c'è spazio e adattarsi a rotazione e ridimensionamento. Le funzioni DEVONO essere le stesse dell'iPhone.
- **FR-007**: L'app DEVE conservare bozze, vista aperta, posizione, filtri e sezioni aperte quando arrivano novità, cade il collegamento o si cambia schermata. Vista e bozze DEVONO restare anche dopo la chiusura da parte del sistema.

**Logica condivisa**

- **FR-008**: L'app DEVE usare la stessa logica condivisa di Mac e Windows, in una sola copia nel progetto, per tutto ciò che decide che cosa mostrare: contenuto e stato delle conversazioni, descrizione ed esito delle azioni, differenze, colori del codice, elenchi e livelli dei progetti, grafo Git, limiti e previsioni, nomi e ordine di modalità e modelli.
- **FR-009**: Nel codice proprio dell'iPhone DEVONO restare solo interfaccia, collegamento al Mac e funzioni del telefono (Face ID, fotocamera, Portachiavi). Una regola valida anche per un'altra edizione NON DEVE essere riscritta lì.
- **FR-010**: Un calcolo può avvenire sul Mac o sul telefono, ma DEVE usare la stessa regola e dare lo stesso risultato. Ciò che richiede dati non inviati al telefono DEVE avvenire sul Mac.
- **FR-011**: Una modifica alla logica condivisa che impedisce di preparare una delle tre app DEVE essere segnalata dai controlli automatici prima della pubblicazione.
- **FR-012**: La condivisione NON DEVE cambiare il comportamento delle edizioni Mac e Windows.

**Solo client**

- **FR-013**: L'app NON DEVE eseguire Claude Code, comandi o Git, né leggere o modificare progetti per conto proprio. Ogni dato arriva dal Mac e ogni azione è una richiesta al Mac.
- **FR-014**: L'app NON DEVE contenere le parti della logica condivisa che avviano programmi, leggono le chat dal disco o offrono l'accesso ai telefoni.
- **FR-015**: L'app DEVE iniziare lei ogni collegamento, NON DEVE accettarne da altri e DEVE collegarsi solo a Mac verificati, con le regole di `specs/010-ios-app` (FR-013–FR-016).
- **FR-016**: Permessi, limiti e controlli su ogni azione DEVONO restare sul Mac. Quelli mostrati dall'app servono solo a guidare l'utente.
- **FR-017**: I contenuti ricevuti dai Mac NON DEVONO restare sul telefono dopo la chiusura dell'app, tranne vista aperta, righe espanse e bozze con i loro allegati, che DEVONO essere protette dal blocco del telefono, escluse dai backup e cancellate quando si scollega il Mac a cui appartengono. Fa eccezione ciò che l'utente sceglie di salvare o condividere (FR-037).
- **FR-018**: Oltre ai Mac collegati, l'app NON DEVE contattare nessuno, tranne per un'immagine su internet che l'utente sceglie di caricare dopo averne visto l'indirizzo completo. Il servizio di notifiche di Apple è gestito da iOS e non conta come contatto dell'app.

**Più Mac**

- **FR-019**: L'app DEVE poter ricordare più Mac e restare collegata a tutti quelli raggiungibili mentre è aperta. DEVE funzionare con almeno 5 Mac.
- **FR-027**: Ogni Mac DEVE comparire al primo livello dell'elenco come una cartella che si espande e si comprime, con nome, stato del collegamento e segno di attività. Dentro DEVONO comparire i suoi preferiti, le sue cartelle e i suoi progetti, a ogni livello, con le chat aperte sotto il loro progetto, secondo le regole dell'elenco di quel Mac.
- **FR-028**: Le righe espanse DEVONO essere una scelta del telefono, ricordata tra un'apertura e l'altra, senza cambiare ciò che si vede sul Mac. L'utente DEVE poter riordinare i Mac e dare loro un nome sul telefono.
- **FR-029**: Ogni Mac DEVE essere indipendente: ricerca, errori, versione, permesso di scrittura, revoca e limiti dell'abbonamento di uno NON DEVONO bloccare né cambiare gli altri.
- **FR-030**: L'app DEVE inviare a ogni Mac solo la chiave e le richieste che lo riguardano. NON DEVE comunicare a un Mac l'esistenza, il nome o i dati degli altri.
- **FR-031**: Quando i Mac sono più di uno, ogni vista aperta, consenso e conferma DEVE indicare il Mac a cui si riferisce.
- **FR-032**: La ricerca di progetti DEVE comprendere tutti i Mac collegati e indicare quelli esclusi perché non raggiungibili.
- **FR-033**: Da ogni Mac l'app DEVE ricevere le novità del suo elenco; quelle di dettaglio (chat, file, Git) solo dal Mac della vista aperta, per limitare dati e batteria.

**Funzioni**

- **FR-020**: L'app DEVE offrire tutte le funzioni dell'app attuale e, in più, quelle di FR-034–FR-039. Ogni azione nuova che cambia qualcosa DEVE seguire le regole delle altre: permesso di scrittura, controlli sul Mac, al massimo una volta.
- **FR-034**: L'utente DEVE poter allegare a un messaggio foto, scatti e file del telefono, fino a 10 per messaggio e 50 MB ciascuno, e file visibili del progetto. Il Mac DEVE salvare quelli ricevuti nella cartella degli allegati, senza sovrascrivere nulla, e NON DEVE accettare dal telefono riferimenti ad altri file del Mac.
- **FR-035**: L'utente DEVE poter creare un progetto in una cartella già nell'elenco di un Mac, con le stesse regole del Mac. Il Mac DEVE considerare attendibile la cartella solo se l'ha appena creata lui per quella richiesta; se il nome esiste già, la creazione DEVE essere rifiutata senza cambiare la fiducia verso la cartella esistente.
- **FR-036**: L'utente DEVE poter rinominare, duplicare e mettere nel Cestino la cartella di un progetto e aggiungerla o toglierla dai preferiti, con gli stessi limiti e conferme del Mac. Le cartelle base e quelle che le contengono NON DEVONO potersi rinominare né eliminare.
- **FR-037**: L'utente DEVE poter vedere in anteprima, condividere e salvare sul telefono un file visibile del progetto. Le copie temporanee DEVONO essere cancellate.
- **FR-038**: L'utente DEVE poter chiedere al Mac di controllare se sul server remoto di un repository ci sono novità. Senza questa richiesta, seguire la vista Git dal telefono NON DEVE contattare il server.
- **FR-039**: Nelle chat l'app DEVE offrire l'elenco dei comandi "/", il richiamo dei messaggi inviati, il messaggio suggerito, "Continua ultima chat", la chiusura di una chat, la ripresa dopo un errore e Clawd con il suo guardaroba, che si può nascondere.
- **FR-040**: Quando una chat di un qualsiasi Mac collegato aspetta una risposta, finisce o si ferma per un errore, l'utente DEVE ricevere una notifica nativa di iOS, oltre al segno nell'elenco, tranne per la chat che l'utente ha davanti. La notifica DEVE indicare Mac, progetto, titolo della chat e motivo, senza testi di Claude, comandi o nomi di file. Toccarla DEVE aprire quella chat, dopo il riconoscimento se il blocco è attivo; NON DEVE permettere di dare un consenso dalla notifica. Senza il permesso per le notifiche resta il segno nell'elenco.
- **FR-041**: Le notifiche DEVONO arrivare anche ad app chiusa o telefono bloccato, tramite il servizio push di Apple, inviate dal Mac su cui lavora la chat. Mac, progetto e titolo DEVONO viaggiare cifrati per quel telefono; se il telefono non riesce a leggerli, la notifica resta generica.
- **FR-042**: Ogni avviso DEVE arrivare una sola volta. Se la chat riceve risposta altrove, la notifica DEVE sparire quando l'app torna a collegarsi. Un telefono revocato NON DEVE più riceverne; l'utente DEVE poterle spegnere, per tutti i Mac o per uno solo.
- **FR-043**: L'utente DEVE poter inserire, provare e togliere nelle impostazioni di ogni Mac la chiave del proprio account sviluppatore per le notifiche. Il Mac DEVE conservarla in un file leggibile solo dall'utente, fuori dai backup, e NON DEVE inviarla al telefono. Non nel Portachiavi: l'app del Mac cambia firma a ogni versione e macOS chiederebbe la password dopo ogni aggiornamento. Chiavi e credenziali NON DEVONO trovarsi nel progetto, nell'app pubblicata, nella sorgente o nei registri.
- **FR-044**: Se l'app è firmata con un account gratuito, o sul Mac manca una chiave valida, tutto il resto DEVE funzionare e le notifiche DEVONO essere create dall'app finché resta collegata. Le impostazioni dell'app DEVONO dire, per ogni Mac, se gli avvisi arrivano anche ad app chiusa e, se no, perché.
- **FR-021**: Restano vietati dal telefono, anche se il Mac potrebbe farli: l'accesso completo, la conferma di fiducia verso una cartella già esistente, i file nascosti, il terminale (che eseguirebbe comandi senza consensi), le impostazioni del Mac e la gestione dei telefoni collegati. L'eliminazione va sempre nel Cestino; le pagine HTML scritte da Claude si vedono solo come codice. Le azioni che aprono qualcosa sullo schermo del Mac, come il Finder, non vengono offerte.
- **FR-022**: I contenuti scritti da Claude o presenti nei file NON DEVONO poter compiere azioni, imitare i controlli dell'app fuori dalla conversazione o dare un consenso.

**Passaggio**

- **FR-023**: La nuova app DEVE essere un aggiornamento di quella attuale, dalla stessa sorgente, e conservarne collegamento, reti ricordate e blocco.
- **FR-024**: Il Mac aggiornato DEVE continuare a servire l'app attuale. Se un giorno non fosse più possibile, l'app DEVE dire quale delle due aggiornare. Il Mac già collegato DEVE diventare la prima riga dell'elenco.
- **FR-025**: La nuova app NON DEVE essere pubblicata finché non offre tutte le funzioni dell'app attuale e l'elenco con più Mac. Le funzioni di FR-034–FR-039 e le notifiche ad app chiusa (FR-041–FR-043) POSSONO arrivare con gli aggiornamenti successivi, ma questa specifica è completa solo quando ci sono tutte.
- **FR-026**: `README.md` DEVE descrivere la nuova app e le differenze volute tra le edizioni.

### Key Entities

- **Logica condivisa**: le regole comuni alle tre app, senza interfaccia. Una parte serve a tutte; quella che avvia programmi o legge il disco resta fuori dall'iPhone.
- **Vista seguita**: ciò che l'utente ha davanti e di cui il Mac manda le novità, come in `specs/009-phone-live`.
- **Azione**: una richiesta al Mac, eseguita al massimo una volta, con un solo esito.
- **Mac ricordato**: uno per ogni Mac collegato: identità, chiave, porta, ultimo indirizzo e reti, come in `specs/010-ios-app`, più il nome e la posizione scelti sul telefono.
- **Elenco**: i Mac al primo livello e, dentro ciascuno, cartelle, progetti e chat aperte.
- **Allegato**: un file scelto sul telefono, copiato sul Mac della chat e legato a un messaggio.
- **Stato locale**: vista aperta, righe espanse e bozze con i loro allegati, le sole cose legate ai contenuti che restano sul telefono.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Tutte le prove delle storie di `specs/009-phone-live` e delle storie 1–6 di `specs/010-ios-app` riescono nella nuova app.
- **SC-002**: In una chat di prova con tutti i tipi di contenuto, in un repository di prova e in un elenco di progetti di prova, il confronto tra Mac e iPhone non trova differenze di contenuto, ordine o stato, tranne quelle elencate nel `README.md`.
- **SC-003**: Nessuna regola condivisa tra Mac e Windows ha una seconda versione scritta per l'iPhone.
- **SC-004**: Una chat di 2.000 messaggi si apre entro 1 secondo da quando arrivano i dati e si scorre senza blocchi percepibili (nessuno oltre 0,25 secondi), sul più vecchio iPhone supportato disponibile per le prove.
- **SC-005**: Sul Wi-Fi di casa il testo di una risposta compare sul telefono entro 1 secondo da quando compare sul Mac, nel 95% dei casi.
- **SC-006**: Con VoiceOver e con il testo alla dimensione massima si riesce a trovare una chat, leggerne l'ultima risposta, scrivere un messaggio e dare un consenso.
- **SC-007**: In un'ora di uso osservata, terminata la ricerca, l'app non contatta alcun indirizzo diverso dai Mac collegati senza una scelta dell'utente, e non accetta collegamenti.
- **SC-008**: Su 10 aggiornamenti dall'app attuale, nessuno richiede un nuovo codice QR.
- **SC-009**: Da quando l'app è collegata, l'utente risponde a una richiesta di Claude in meno di 15 secondi.
- **SC-010**: Dopo la condivisione, tutti i controlli automatici esistenti di Mac e Windows riescono senza averne indebolito nessuno.
- **SC-011**: Con 5 Mac ricordati, di cui 2 spenti, i 3 raggiungibili sono utilizzabili negli stessi tempi di un solo Mac (SC-002 di `specs/010-ios-app`).
- **SC-012**: Da app aperta, l'utente raggiunge una chat di un qualsiasi Mac collegato in meno di 15 secondi.
- **SC-013**: In nessuna prova con più Mac un'azione, una chiave o un dato arriva al Mac sbagliato.
- **SC-014**: Sul Wi-Fi di casa una foto di 5 MB allegata a un messaggio arriva a Claude entro 5 secondi dall'invio, nel 95% dei casi.
- **SC-015**: Con Mac e telefono connessi a internet e la chiave per le notifiche configurata, il 95% delle notifiche arriva entro 10 secondi dall'evento, anche ad app chiusa.

## Assumptions

- **"Condividere il backend come già succede tra i due"** significa usare la stessa logica scritta una volta sola nel progetto, non un server comune né i dati tenuti su internet.
- **"Solo da client"** significa che la logica condivisa sul telefono interpreta e presenta ciò che il Mac invia. Quale parte del calcolo stia sul telefono e quale sul Mac si decide nel piano, entro FR-010 e FR-014.
- **Solo Mac come destinazione**: la richiesta parla di connessioni ai Mac. Collegarsi a un PC con Windows è fuori; la differenza resta nel `README.md`.
- **Collegamento, ricerca e blocco** sono già nativi: si conservano e si adattano solo nell'aspetto.
- **Stessi requisiti di oggi**: iOS 26 o successivo, app in italiano, sideload, Mac acceso con ClaudeCollection aperta.
- **Ordine dei lavori**: prima la logica condivisa, l'elenco con più Mac e una chat in sola lettura, da confrontare con il Mac; poi scrittura e consensi; poi file, Git e limiti; a quel punto si tolgono le pagine e si pubblica. Seguono le funzioni della storia 6, una alla volta, le notifiche ad app chiusa e la disposizione per iPad. Fino alla pubblicazione resta disponibile l'app attuale.
- **Collegarsi a più Mac** non li collega tra loro: nessuna copia, sincronizzazione o ricerca nei contenuti da un Mac all'altro. Ogni Mac si collega con il proprio codice QR.
- **I limiti dell'abbonamento** si mostrano per ciascun Mac, perché ogni Mac può usare un account diverso. Se l'account è lo stesso, i valori si ripetono.
- **Fuori casa**, un Mac si raggiunge solo se WireGuard dà accesso alla rete in cui si trova. Mac in case o uffici diversi possono quindi non essere raggiungibili insieme.
- **Notifiche ad app chiusa**: servono l'Apple Developer Program (circa 99 $ l'anno) e un'app firmata con quell'account. Se i programmi di sideload conservano questa funzione quando firmano l'app va provato su un iPhone vero prima di costruirla. Non c'è alcun server del progetto: ogni Mac parla direttamente con Apple.
- **Allegati**: i limiti di numero e dimensione sono una scelta iniziale; come sul Mac, le copie non vengono eliminate da sole.
- **Prove su un iPhone vero** necessarie per scorrimento, tastiera, Face ID e rete locale: le fa l'utente, con Xcode.
- **Fuori da questa specifica**: uso senza rete, widget, Apple Watch, Android, App Store e TestFlight.
