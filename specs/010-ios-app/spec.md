# Feature Specification: App per iPhone al posto del portale web

**Feature Branch**: nessuno, si lavora sul branch corrente

**Created**: 2027-01-01

**Status**: Draft

**Edizioni**: iPhone, iPad e Mac. Windows escluso, come il portale attuale (vedi Assumptions)

**Input**: User description: "Ecco il piano. L'idea di base è che l'app riconosca il Mac da una **chiave**, non dall'indirizzo." Seguono, nel piano dell'utente: che cosa fa l'app iOS, che cosa cambia sul Mac, che cosa deve fare l'utente, l'ordine dei lavori e i limiti. Poi, lo stesso giorno: "il portale web si trasformerà in app ios non devono rimanere entrambe. l'app prenderà il suo posto. L'app non verrà pubblicata su testflight verrà installata tramite sideloader tramite sorgente." Dove le due richieste si contraddicono vale la seconda.

## Contesto

Oggi il telefono apre il portale del Mac nel browser, a un indirizzo fisso (`specs/009-phone-live`). Questo ha due limiti:

- **L'indirizzo può cambiare.** Se il router assegna al Mac un altro indirizzo, il portale si ferma e i telefoni vanno collegati di nuovo.
- **In casa il collegamento non è cifrato.** Chi è già sulla rete potrebbe leggerlo o copiare la chiave di un telefono.

L'app per iPhone riconosce il Mac dalla sua identità, ricevuta una volta con il codice QR. Se l'indirizzo cambia, cerca il Mac nel Wi-Fi in cui si trova e nelle reti in cui lo ha già trovato, controlla che sia proprio lui e solo allora si fa riconoscere. Tutto il collegamento è cifrato, in casa e fuori.

**L'app prende il posto del portale web.** Le pagine di chat, file e Git passano dal browser all'app, e il Mac smette di offrirle a un indirizzo web. Il portale resta in uso solo finché l'app non è pronta a sostituirlo.

## Clarifications

### Session 2027-01-01

- Q: Se il Mac è su un'altra rete, l'app deve trovarlo da sola quando l'iPhone è sullo stesso Wi-Fi? → A: Sì: cerca nel Wi-Fi in cui si trova l'iPhone e nelle ultime reti in cui ha trovato il Mac, fino a 5.
- Q: L'app deve chiedere Face ID, o il codice dell'iPhone, prima di mostrare i contenuti e permettere azioni? → A: Solo se l'utente lo attiva dalle impostazioni dell'app; all'inizio è spento.
- Q: L'app deve funzionare anche su iPad? → A: Sì, a schermo intero ma con la stessa disposizione dell'iPhone.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Collegare l'iPhone una volta sola (Priority: P1)

L'utente attiva l'accesso per l'app sul Mac, apre l'app sull'iPhone e inquadra il codice QR. Da quel momento l'iPhone conosce il Mac.

**Why this priority**: senza il primo collegamento nessun'altra funzione esiste.

**Independent Test**: collegare un iPhone mai usato, chiudere e riaprire l'app e verificare che mostri il Mac collegato senza un nuovo codice.

**Acceptance Scenarios**:

1. **Given** l'accesso per l'app attivo sul Mac, **When** l'utente inquadra il codice dall'app, **Then** l'iPhone risulta collegato e compare sul Mac tra i telefoni collegati.
2. **Given** un iPhone collegato, **When** l'app o l'iPhone vengono riavviati, **Then** il collegamento resta valido.
3. **Given** un codice già usato o scaduto, **When** viene inquadrato, **Then** l'app lo dice e spiega come mostrarne uno nuovo.
4. **Given** un codice QR qualsiasi, o uno del vecchio portale web, **When** viene inquadrato, **Then** l'app spiega che non è quello giusto e non contatta nessuno.
5. **Given** l'accesso alla fotocamera negato, **When** l'utente vuole collegarsi, **Then** l'app spiega come consentirlo nelle Impostazioni.

---

### User Story 2 - Ritrovare il Mac quando cambia indirizzo (Priority: P1)

L'utente apre l'app e arriva al suo Mac, anche se dall'ultima volta il Mac ha un altro indirizzo. Funziona in casa e, con WireGuard acceso, anche fuori.

**Why this priority**: è la ragione per cui l'app esiste. È anche la parte più incerta, da provare su un iPhone vero prima di costruire il resto.

**Independent Test**: collegare l'iPhone, cambiare l'indirizzo del Mac nel router, riaprire l'app in casa; ripetere da rete mobile con WireGuard acceso.

**Acceptance Scenarios**:

1. **Given** il Mac allo stesso indirizzo, **When** l'utente apre l'app, **Then** si collega subito, senza cercare.
2. **Given** il Mac con un nuovo indirizzo nella stessa rete, **When** l'utente apre l'app in casa, **Then** l'app lo trova da sola e ricorda il nuovo indirizzo.
3. **Given** lo stesso cambio, **When** l'utente apre l'app fuori casa con WireGuard acceso, **Then** l'app lo trova allo stesso modo.
4. **Given** l'app aperta e collegata, **When** l'indirizzo del Mac cambia, **Then** l'app lo cerca e si ricollega, tornando alla vista che era aperta.
5. **Given** Mac e iPhone sullo stesso Wi-Fi, in un luogo dove non sono mai stati insieme, **When** l'utente apre l'app, **Then** l'app trova il Mac senza chiedere l'indirizzo; al ritorno a casa lo ritrova anche lì, pure da fuori con WireGuard.
6. **Given** una ricerca in corso, **When** l'utente guarda lo schermo, **Then** vede che l'app sta cercando e può annullare.

---

### User Story 3 - Parlare solo con il proprio Mac (Priority: P1)

Se all'indirizzo cercato risponde un altro dispositivo, l'app lo scarta senza rivelargli nulla. Chi è sulla stessa rete non può leggere il collegamento né entrare nel Mac.

**Why this priority**: chi ha la chiave di un telefono può comandare Claude sul Mac. La ricerca contatta dispositivi sconosciuti e l'accesso resta attivo su ogni rete: senza questa garanzia non si può pubblicare nulla.

**Independent Test**: mettere al vecchio indirizzo del Mac un altro computer che risponde sulla stessa porta, aprire l'app e verificare che quel computer non riceva la chiave. Registrare il traffico e verificare che non si legga.

**Acceptance Scenarios**:

1. **Given** un altro dispositivo al vecchio indirizzo, **When** l'app lo contatta, **Then** lo scarta prima di inviare la chiave e continua a cercare.
2. **Given** un dispositivo che finge di essere il Mac senza averne l'identità, **When** l'app lo contatta, **Then** lo tratta come un estraneo.
3. **Given** il Mac su una rete non sua, **When** uno sconosciuto contatta la porta dell'app, **Then** non ottiene progetti, nomi, file o azioni.
4. **Given** qualcuno che registra il traffico in casa, **When** l'utente usa l'app, **Then** non può leggerne il contenuto né ricavarne la chiave.

---

### User Story 4 - Usare chat, file e Git dall'app (Priority: P1)

Una volta collegata, l'app offre tutto ciò che offriva il portale nel browser: segue il lavoro in tempo reale, scrive a Claude, risponde ai consensi, gestisce file e Git.

**Why this priority**: dà valore al collegamento. Viene dopo le prime tre storie perché dipende dal loro esito.

**Independent Test**: eseguire nell'app le prove delle storie di `specs/009-phone-live`.

**Acceptance Scenarios**:

1. **Given** l'app collegata, **When** Claude lavora in una chat, **Then** l'utente segue la risposta in tempo reale, come sul Mac.
2. **Given** una richiesta di consenso, **When** l'utente risponde dall'app, **Then** la risposta vale sul Mac una volta sola.
3. **Given** un'azione in corso, **When** il collegamento cade e l'app ritrova il Mac a un altro indirizzo, **Then** l'azione non viene ripetuta e l'utente ne conosce l'esito.
4. **Given** l'app rimasta in secondo piano, **When** l'utente ci torna, **Then** la vista si rimette in pari da sola.
5. **Given** il blocco con Face ID attivato nell'app, **When** l'utente la apre o ci torna dopo più di 5 minuti, **Then** non vede contenuti e non può agire finché non si fa riconoscere.
6. **Given** un link verso un sito in una risposta, **When** l'utente lo tocca, **Then** si apre nel browser e non dentro l'app.

---

### User Story 5 - Controllare i telefoni dal Mac (Priority: P1)

Dal pannello del Mac l'utente vede gli iPhone collegati. Può togliere loro la scrittura o revocarli, e può spegnere l'accesso per tutti.

**Why this priority**: è ciò che rende accettabile un accesso attivo su ogni rete e protegge da un telefono perso.

**Independent Test**: collegare due iPhone, limitare e revocare il primo, e verificare che per il secondo non cambi nulla.

**Acceptance Scenarios**:

1. **Given** più iPhone collegati, **When** l'utente apre il pannello, **Then** li vede tutti, con la data del collegamento e il permesso di ciascuno.
2. **Given** un iPhone collegato, **When** l'utente gli toglie la scrittura o lo revoca, **Then** l'effetto è immediato, anche ad app aperta.
3. **Given** un iPhone revocato, **When** l'utente apre l'app, **Then** l'app spiega che il collegamento è stato tolto dal Mac e propone di inquadrare un nuovo codice.
4. **Given** l'accesso per l'app spento, **When** qualcuno contatta quella porta, **Then** il Mac non risponde.
5. **Given** l'utente che attiva l'accesso per l'app, **When** legge il pannello, **Then** capisce che il Mac sarà raggiungibile anche su altre reti, ma solo dai telefoni collegati.

---

### User Story 6 - Capire perché il Mac non si trova (Priority: P2)

Se la ricerca non trova il Mac, l'app spiega che cosa controllare e offre di riprovare o di inserire l'indirizzo a mano.

**Why this priority**: serve quando qualcosa non va, per esempio dopo un cambio di router; il resto funziona anche senza.

**Independent Test**: aprire l'app con il Mac spento, con ClaudeCollection chiusa, da fuori senza WireGuard e con l'accesso alla rete locale negato.

**Acceptance Scenarios**:

1. **Given** nessun Mac trovato, **When** la ricerca finisce, **Then** l'app elenca che cosa controllare (Mac acceso e sveglio, ClaudeCollection aperta con l'accesso attivo, WireGuard acceso se si è fuori casa) e offre "Riprova" e "Inserisci indirizzo".
2. **Given** la rete di casa cambiata e l'iPhone fuori casa, **When** l'utente inserisce il nuovo indirizzo, **Then** l'app verifica che sia il suo Mac, lo ricorda e da lì in poi cerca anche nella nuova rete.
3. **Given** un indirizzo a cui risponde un altro dispositivo, **When** l'utente lo inserisce, **Then** l'app dice che non è il suo Mac e non invia la chiave.
4. **Given** l'accesso alla rete locale negato all'app, **When** la ricerca fallisce, **Then** tra le cose da controllare c'è quel permesso, con il passaggio alle Impostazioni.
5. **Given** il telefono senza alcuna rete, **When** l'utente apre l'app, **Then** l'app lo dice subito, senza cercare.

---

### User Story 7 - Installare e aggiornare l'app da una sorgente (Priority: P2)

L'utente aggiunge una volta la sorgente di ClaudeCollection al programma di sideload (per esempio AltStore o SideStore), cioè l'indirizzo da cui quel programma legge le versioni disponibili. Da lì installa l'app e riceve quelle nuove.

**Why this priority**: serve per l'uso quotidiano, ma le prime prove si fanno installando l'app direttamente da Xcode.

**Independent Test**: aggiungere la sorgente su un iPhone, installare l'app e collegarla al Mac; pubblicare una nuova versione, aggiornare e verificare che il collegamento sia rimasto.

**Acceptance Scenarios**:

1. **Given** il programma di sideload già sull'iPhone, **When** l'utente aggiunge l'indirizzo della sorgente, **Then** vede ClaudeCollection con nome, icona, descrizione e versione, e può installarla.
2. **Given** una nuova versione pubblicata, **When** l'utente apre il programma di sideload, **Then** la trova come aggiornamento.
3. **Given** l'app collegata, **When** viene aggiornata o la sua firma viene rinnovata con lo stesso account Apple, **Then** il collegamento al Mac resta valido.
4. **Given** la firma scaduta, **When** l'utente la rinnova dal programma di sideload, **Then** l'app si riapre ancora collegata.
5. **Given** versioni dell'app e del Mac non compatibili, **When** l'app si collega, **Then** dice quale delle due aggiornare, invece di mostrare pagine che non funzionano.

---

### User Story 8 - Passare dal portale web all'app (Priority: P2)

Chi usava il portale nel browser aggiorna ClaudeCollection sul Mac, scopre che ora c'è l'app e collega l'iPhone con un nuovo codice.

**Why this priority**: riguarda un solo momento, ma senza avviso chi usava il portale troverebbe solo una pagina che non si apre.

**Independent Test**: con il portale attivo e un telefono collegato, aggiornare il Mac alla versione che lo sostituisce e seguire le indicazioni fino ad avere l'app collegata.

**Acceptance Scenarios**:

1. **Given** un Mac con telefoni collegati al portale, **When** viene aggiornato, **Then** dice una volta che il portale è stato sostituito, come installare l'app e che serve un nuovo codice.
2. **Given** lo stesso Mac, **When** qualcuno apre il vecchio indirizzo nel browser, **Then** non risponde più nulla.
3. **Given** il portale attivo prima dell'aggiornamento, **When** il Mac si riavvia nella nuova versione, **Then** l'accesso per l'app è spento finché l'utente non lo attiva.

### Edge Cases

- **Wi-Fi di altri**, per esempio in un bar: la ricerca può contattare dispositivi estranei, ma nessuno riceve la chiave.
- **Rete molto grande**: la ricerca non prova migliaia di indirizzi (FR-010); se non basta, resta l'inserimento a mano.
- **WireGuard che raggiunge solo il vecchio indirizzo** e non tutta la rete di casa: la ricerca da fuori non può riuscire; i suggerimenti lo dicono.
- **Mac con più reti**, per esempio cavo e Wi-Fi: è lo stesso Mac a entrambi gli indirizzi e vale il primo che risponde.
- **Mac che cambia indirizzo durante il primo collegamento**: se il codice non funziona più, l'app lo dice e il Mac ne mostra uno aggiornato.
- **App chiusa durante una ricerca**: la ricerca si ferma e non continua in secondo piano.
- **Mac sostituito o identità persa**: l'app non riconosce il nuovo Mac e va collegata di nuovo.
- **App tolta e reinstallata**: il vecchio collegamento può essere rimasto sul telefono; se il Mac lo accetta vale ancora, altrimenti serve un nuovo codice.
- **Firma scaduta**: iOS non apre l'app e questa non può spiegarlo; la guida all'installazione dice come rinnovarla.
- **App firmata con un altro account Apple**: iOS può trattarla come un'app diversa; in quel caso va collegata di nuovo.
- **Sorgente non raggiungibile**: l'app già installata continua a funzionare.
- **iPhone ripristinato da un backup su un altro telefono**: la chiave non viene trasferita, quindi il nuovo telefono va collegato.
- **Codice dell'app inquadrato con la Fotocamera** invece che con l'app: non collega nulla; il pannello del Mac dice di usare l'app.
- **iPhone prestato o lasciato sbloccato**: senza il blocco dell'app, chi lo ha in mano può usarla; le impostazioni lo dicono accanto all'interruttore.
- **Blocco attivo e codice dell'iPhone tolto**: il riconoscimento non è più possibile; l'app lo spiega e resta bloccata finché il codice non viene rimesso.
- **Porta già occupata sul Mac**: il pannello lo dice e riprova.
- **Molti tentativi da sconosciuti** su una rete pubblica: non bloccano i telefoni collegati né rallentano l'app del Mac.

## Requirements *(mandatory)*

### Functional Requirements

**Primo collegamento**

- **FR-001**: Il Mac DEVE avere un'identità propria, creata una volta, che resta uguale quando cambiano indirizzo, rete o versione dell'app. La parte segreta NON DEVE lasciare il Mac.
- **FR-002**: Il codice QR per l'app DEVE contenere ciò che serve a riconoscere il Mac, a trovarlo la prima volta e a collegarsi una volta sola. DEVE valere al massimo 10 minuti e finché il pannello è aperto, come oggi.
- **FR-003**: L'app DEVE conservare nel Portachiavi dell'iPhone l'identità del Mac, la chiave del telefono, la porta, l'ultimo indirizzo valido e le reti ricordate (FR-008). Questi dati NON DEVONO passare ad altri dispositivi con backup o sincronizzazione.
- **FR-004**: L'app DEVE gestire un Mac alla volta. Collegarne un altro DEVE chiedere conferma e sostituisce il precedente.
- **FR-005**: L'utente DEVE poter scollegare il Mac dall'app, cancellando dal telefono i dati di FR-003.

**Ricerca**

- **FR-006**: A ogni apertura l'app DEVE provare per primo l'ultimo indirizzo che ha funzionato.
- **FR-007**: Se quell'indirizzo non risponde, o risponde un altro dispositivo, l'app DEVE provare gli altri indirizzi del Wi-Fi in cui si trova l'iPhone, se ce n'è uno, e delle reti ricordate, dalla più recente, sulla sola porta del collegamento, senza che l'utente faccia nulla.
- **FR-008**: L'app DEVE ricordare le ultime 5 reti in cui ha trovato il Mac, come le comunica il Mac a ogni collegamento riuscito. Servono da fuori casa, perché con WireGuard la rete del telefono non è quella del Mac. Una rete nuova NON DEVE far dimenticare quella di casa, finché le reti non sono più di 5.
- **FR-009**: Trovato e verificato il Mac, l'app DEVE ricordarne il nuovo indirizzo e aggiungere la rete a quelle ricordate, o segnarla come la più recente.
- **FR-010**: La ricerca DEVE coprire per intero ogni rete fino a 1.024 indirizzi. In una più grande DEVE limitarsi ai 256 attorno all'ultimo indirizzo noto in quella rete, o a quello dell'iPhone se non ce n'è uno, e dirlo, se non trova il Mac.
- **FR-011**: La ricerca DEVE avvenire solo ad app aperta, potersi annullare e fermarsi alla fine del giro. Un nuovo giro parte con "Riprova", al ritorno nell'app o quando cambia la rete del telefono.
- **FR-012**: Se il collegamento cade ad app aperta, l'app DEVE riprovare e poi cercare, con le stesse regole, conservando la vista aperta.

**Verifica e cifratura**

- **FR-013**: L'app DEVE verificare che chi risponde possieda l'identità del Mac ricevuta con il QR, a ogni collegamento e prima di inviare chiave, codice o altri dati. Vale anche per l'ultimo indirizzo noto e per quello inserito a mano.
- **FR-014**: Se la verifica fallisce, l'app NON DEVE offrire di continuare lo stesso.
- **FR-015**: Tutto lo scambio tra app e Mac DEVE essere cifrato, in casa e fuori, con o senza WireGuard. NON DEVE esistere un ripiego non cifrato.
- **FR-016**: La cifratura DEVE usare un protocollo standard e le librerie del sistema, mai uno inventato per l'app. La scelta è in "Decisioni".

**Accesso sul Mac**

- **FR-017**: Il Mac DEVE offrire ai telefoni una sola porta, sempre la stessa e sempre cifrata, riservata all'app. DEVE essere spenta finché l'utente non la attiva.
- **FR-018**: Una volta attivo, l'accesso per l'app DEVE restare disponibile quando cambiano indirizzo o rete, e dopo il riavvio di ClaudeCollection, senza interventi.
- **FR-019**: A chi non presenta una chiave valida il Mac NON DEVE dare informazioni sull'utente, sui progetti o sul nome del Mac. Può risultare visibile solo che il servizio esiste.
- **FR-020**: I tentativi falliti e i collegamenti di sconosciuti DEVONO essere limitati, e NON DEVONO togliere posto ai telefoni collegati.
- **FR-021**: La versione del Mac che introduce l'app per tutti DEVE togliere il portale web: nessuna pagina offerta ai browser, nessuna porta non cifrata, nessun codice QR per il browser. Le due cose NON DEVONO restare insieme in una versione pubblicata dopo quel momento, e il portale NON DEVE sparire prima che la sorgente offra un'app utilizzabile.
- **FR-022**: Le chiavi dei telefoni collegati al portale web NON DEVONO valere per l'app, perché hanno viaggiato senza cifratura: al passaggio DEVONO essere cancellate. L'accesso per l'app NON DEVE attivarsi da solo, perché raggiunge più reti del portale.
- **FR-023**: Telefoni collegati, permesso di scrittura, revoca, controlli e limiti delle azioni DEVONO restare quelli di oggi, applicati sul Mac. Restano vietati dal telefono l'accesso completo e i file nascosti.
- **FR-024**: L'accesso per l'app, da solo, NON DEVE impedire al Mac alimentato a batteria di andare in stop.

**Uso**

- **FR-025**: L'app DEVE offrire le stesse viste e azioni del portale web che sostituisce, su chat, file, Git ed elenchi, con i requisiti di `specs/009-phone-live`, tranne FR-028 di quella specifica, che qui è sostituito da FR-015 e FR-018.
- **FR-026**: Le pagine del portale DEVONO passare nell'app ed essere incluse in essa, non scaricate dal Mac. DEVE restarne una sola copia nel progetto.
- **FR-027**: I contenuti scritti da Claude o presenti nei file NON DEVONO poter leggere la chiave, compiere azioni o contattare internet. I link si aprono nel browser solo dopo un tocco.
- **FR-028**: App e Mac DEVONO riconoscere se le loro versioni sono compatibili e, se non lo sono, dire quale aggiornare. Un aggiornamento del Mac NON DEVE rompere senza motivo l'app già installata, perché i due si aggiornano in momenti diversi.
- **FR-029**: L'app DEVE rispettare aspetto chiaro e scuro, dimensione del testo e VoiceOver nelle proprie schermate (collegamento, ricerca, aiuto, impostazioni).
- **FR-038**: L'app DEVE offrire nelle sue impostazioni un blocco con Face ID, Touch ID o codice dell'iPhone, spento all'inizio. Se attivo, DEVE chiedere il riconoscimento all'apertura e dopo 5 minuti fuori dall'app, e nascondere i contenuti nell'elenco delle app aperte. Spegnerlo DEVE richiedere lo stesso riconoscimento.
- **FR-039**: L'app DEVE installarsi e funzionare anche su iPad, a schermo intero, in verticale e in orizzontale, con le stesse funzioni e la stessa disposizione dell'iPhone, senza schermate apposta. Resta l'elenco dei progetti di lato che le pagine attuali mostrano già quando lo schermo è largo, anche su iPhone in orizzontale. Dove questa specifica dice iPhone, vale anche per l'iPad.

**Installazione e passaggio**

- **FR-030**: L'app DEVE potersi installare e aggiornare da una sorgente pubblica a un indirizzo che non cambia, leggibile dai programmi di sideload AltStore e SideStore.
- **FR-031**: Ogni nuova versione dell'app DEVE comparire nella sorgente insieme alla sua pubblicazione, con numero di versione, novità e versione minima di iOS corrispondenti al file scaricato.
- **FR-032**: L'app DEVE funzionare per intero anche se firmata con un account Apple gratuito. NON DEVE richiedere funzioni riservate agli account a pagamento.
- **FR-033**: Il file dell'app e la sorgente sono pubblici: NON DEVONO contenere chiavi, indirizzi o dati dell'utente.
- **FR-034**: Il `README.md` DEVE spiegare, per chi non programma, come aggiungere la sorgente, installare l'app, rinnovarne la firma e collegarla.
- **FR-035**: Dopo l'aggiornamento il Mac DEVE avvisare una volta chi aveva telefoni collegati al portale, con il collegamento alla guida.

**Quando il Mac non si trova**

- **FR-036**: L'app DEVE distinguere, quando può, tra telefono senza rete, permesso di rete locale mancante, collegamento revocato, versioni non compatibili e Mac non trovato, e per ciascuno dire che cosa fare.
- **FR-037**: L'app DEVE offrire "Riprova" e l'inserimento a mano dell'indirizzo. Un indirizzo inserito e verificato DEVE aggiungere anche la sua rete a quelle ricordate.

### Key Entities

- **Identità del Mac**: ciò che distingue il Mac da ogni altro dispositivo. La parte pubblica è nel QR e sul telefono, quella segreta resta sul Mac.
- **Chiave del telefono**: la prova che quel telefono è stato collegato. Il Mac ne conserva solo un'impronta, come oggi.
- **Telefono collegato**: quello di `specs/009-phone-live`, collegato solo con l'app.
- **Sorgente**: l'elenco pubblico delle versioni dell'app, da cui il programma di sideload installa e aggiorna.
- **Mac ricordato**: sul telefono, identità, chiave, porta, ultimo indirizzo e reti ricordate.
- **Codice di collegamento**: il contenuto del QR, che vale una volta e per poco tempo.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Un utente collega l'iPhone in meno di 1 minuto da quando il Mac mostra il codice.
- **SC-002**: Se l'indirizzo non è cambiato, l'app è collegata entro 2 secondi dall'apertura in casa ed entro 4 da fuori, nel 95% dei casi.
- **SC-003**: Se l'indirizzo è cambiato, in una rete di 254 indirizzi l'app ritrova il Mac entro 10 secondi in casa ed entro 20 da fuori con WireGuard, nel 95% dei casi.
- **SC-004**: Dopo 10 cambi di indirizzo, 5 in casa e 5 fuori, l'utente non ha mai dovuto inquadrare un nuovo codice né scrivere un indirizzo.
- **SC-005**: In nessuna prova con un dispositivo estraneo, al vecchio indirizzo o durante la ricerca, questo riceve la chiave o altri dati dell'utente.
- **SC-006**: Nel traffico registrato durante un uso completo non si leggono testi, nomi di progetti, chiavi o codici.
- **SC-007**: Dopo la revoca l'app non riceve più nulla entro 1 secondo.
- **SC-008**: Tutte le prove delle storie di `specs/009-phone-live` riescono nell'app.
- **SC-009**: Quando il Mac non si trova, l'utente ha davanti le istruzioni entro 30 secondi dall'apertura.
- **SC-010**: Dopo 3 aggiornamenti dalla sorgente e 3 rinnovi della firma, l'app è ancora collegata senza un nuovo codice.
- **SC-011**: Con la sola guida, chi ha già un programma di sideload installa l'app e la collega in meno di 5 minuti.
- **SC-012**: Dopo il passaggio, il Mac non ha alcuna porta che risponda a un browser senza cifratura.
- **SC-013**: Su iPad ogni vista si legge e si usa per intero nei due orientamenti, senza parti tagliate o sovrapposte.

## Decisioni

Il piano chiede di scegliere qui il tipo di cifratura. È l'unico dettaglio tecnico di questa specifica.

**Scelta: TLS 1.3 del sistema, con un certificato creato dal Mac e riconosciuto dall'impronta della sua chiave, contenuta nel QR.**

- L'app accetta solo quell'impronta. Non servono un dominio, un'autorità esterna o certificati da installare sull'iPhone.
- Il Mac dimostra la propria identità mentre si apre il collegamento, quindi prima che l'app invii la chiave del telefono (FR-013).

| Alternativa | Perché no |
|---|---|
| Solo WireGuard, come nel portale | In casa il collegamento resta leggibile e l'app non può sapere se chi risponde è il suo Mac |
| TLS con un segreto condiviso al posto del certificato | Evita il certificato, ma il Mac dovrebbe conservare un segreto per ogni telefono e non solo un'impronta |
| Certificato di un'autorità pubblica | Richiede un dominio e rinnovi, e lega l'identità a un nome invece che al Mac |
| Cifratura scritta per l'app | Troppo facile sbagliarla (FR-016) |

Il piano tecnico deve ancora verificare come creare il certificato sul Mac senza nuove dipendenze e come far passare il collegamento verificato alle pagine incluse nell'app.

**La regola del progetto cambia così**: il portale web resta senza cifratura propria finché esiste; l'app che lo sostituisce è sempre cifrata. `CLAUDE.md` è aggiornato insieme a questa specifica.

## Assumptions

**Ordine dei lavori**

1. Questa specifica, poi piano e attività.
2. Mac: identità, porta cifrata e nuovo QR (storie 1, 3 e 5). Il portale web resta attivo durante lo sviluppo, per non restare senza accesso dal telefono.
3. App minima: QR, ricerca e verifica (storie 1, 2, 3 e 6). **Qui ci si ferma a provare** il cambio di indirizzo su un iPhone vero, in casa e fuori. Se SC-003, SC-004 e SC-005 non sono rispettati, si rivede il progetto prima di continuare.
4. Pagine attuali dentro l'app (storia 4).
5. Sorgente, guida e rimozione del portale web, nella stessa versione (storie 7 e 8).

**Che cosa serve dall'utente**

- **Xcode** sul Mac per le prove: i soli Command Line Tools non bastano per un'app iOS. Se il file da pubblicare si prepara su GitHub o sul Mac si decide nel piano.
- **Un account Apple gratuito**. L'Apple Developer Program non serve.
- **Un programma di sideload** sull'iPhone. Installarlo e tenerlo aggiornato spetta all'utente.
- **WireGuard** che dia accesso a tutta la rete di casa, per esempio `192.168.1.0/24`, e non al solo indirizzo del Mac.
- **Un iPhone vero** per le prove, con l'accesso alla rete locale consentito all'app.

**Limiti accettati**

- Il Mac deve essere acceso e sveglio, con ClaudeCollection aperta.
- Se cambia la rete di casa, per esempio con un nuovo router, va aggiornato WireGuard. L'app impara la nuova rete aprendola una volta in casa; solo se si è fuori va scritto l'indirizzo.
- Su altre reti si può notare che il Mac offre questo servizio, e riconoscerlo come lo stesso Mac da una rete all'altra. Senza una chiave non si entra.
- Con un account Apple gratuito la firma dura 7 giorni e le app installate così possono essere al massimo 3, compreso il programma di sideload se firmato allo stesso modo. Se la firma non viene rinnovata in tempo, l'app non si apre finché non lo si fa.
- Il rinnovo dipende dal programma scelto: AltStore lo fa quando l'iPhone è sulla stessa rete Wi-Fi di un computer con AltServer; SideStore lo fa dall'iPhone, con una VPN locale. iOS tiene attiva una sola VPN di questo tipo alla volta, quindi con SideStore WireGuard va probabilmente spento durante il rinnovo: da provare al passo 3.
- Chi usava il portale da Android o da un computer perde l'accesso: l'app è solo per iPhone e iPad.

**Scelte fatte dove il piano non diceva nulla**

- "Sorgente" è intesa come l'elenco di app che i programmi di sideload leggono da un indirizzo, non come il codice da compilare. È pubblicata su GitHub, dove il progetto è già pubblico.
- Chi usava il portale inquadra un nuovo codice (FR-022).
- La ricerca va oltre il piano iniziale, che si limitava alla rete di casa (vedi Clarifications).
- L'app è in italiano, con un solo Mac collegato. La versione minima di iOS si decide nel piano.

**Fuori da questa specifica**

- **Notifiche**: ad app chiusa devono passare dai server di Apple, che le riservano agli account a pagamento. Con il sideload e un account gratuito non si possono fare.
- TestFlight, App Store, AltStore PAL, schermate pensate apposta per iPad, Apple Watch, Android e più Mac nella stessa app.
- Accesso da internet senza WireGuard.
- **Windows**: il portale non esiste in quella edizione. La differenza, già nel `README.md`, andrà riscritta per l'app quando sostituirà il portale.
