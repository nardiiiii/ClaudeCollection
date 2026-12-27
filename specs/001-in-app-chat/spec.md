# Feature Specification: Chat con Claude dentro l'app

**Feature Branch**: `feat/improvments`

**Created**: 2026-12-24

**Status**: Draft

**Input**: User description: "custom harness per aprire una chat con claude in app invece che su iterm o terminale"

## Clarifications

### Session 2026-12-24

- Q: Interfaccia di conversazione propria o terminale incorporato nella finestra? → A: Entrambe: chat propria, più la possibilità di passare al terminale incorporato per la stessa conversazione.
- Q: Si può cambiare dalla chat quanto Claude può fare senza chiedere il permesso? → A: Sì, con un selettore per ogni chat a tre modalità: chiedi sempre, accetta le modifiche ai file, Pianificazione. In seguito è stata aggiunta la modalità automatica.
- Q: Dove si aprono le chat per chi non ha mai scelto una destinazione? → A: L'app lo chiede una sola volta, alla prima chat.
- Q: Servono notifiche di macOS quando Claude finisce o aspetta una risposta? → A: Sì, in entrambi i casi, disattivabili dalle Impostazioni.
- Q: Dove compare la chat nell'app? → A: Al posto dell'elenco delle chat, nell'area del progetto. L'elenco resta apribile con un pulsante di sola icona, senza icone inventate, che apre un popover oppure, se configurato nelle Impostazioni, una barra laterale sul lato destro dell'app.

## User Scenarios & Testing *(mandatory)*

Oggi ogni azione di chat (nuova, continua, riprendi) apre una finestra esterna di Terminale o iTerm. Con questa funzione la conversazione si svolge nella finestra di ClaudeCollection, accanto alla lista dei progetti.

### User Story 1 - Nuova chat nell'app (Priority: P1)

L'utente seleziona un progetto, preme "Nuova chat" e la conversazione si apre nell'area del progetto, al posto dell'elenco delle chat. Scrive un messaggio, vede la risposta comporsi man mano e continua a dialogare. Claude lavora nella cartella del progetto e, quando vuole eseguire un'azione che richiede il consenso, lo chiede nella chat.

**Why this priority**: è il cuore della richiesta. Senza la richiesta di consenso Claude non potrebbe lavorare davvero sul progetto, quindi fa parte del minimo utile.

**Independent Test**: con "App" come destinazione, aprire una nuova chat, chiedere di creare un file nel progetto, approvare la richiesta e verificare che il file esista e che nessun terminale si sia aperto.

**Acceptance Scenarios**:

1. **Given** un progetto selezionato e la destinazione "App", **When** l'utente avvia una nuova chat, **Then** la chat si apre nella finestra dell'app, pronta a ricevere testo, senza aprire Terminale o iTerm.
2. **Given** una chat aperta, **When** l'utente invia un messaggio, **Then** il messaggio compare subito nella conversazione e la risposta appare progressivamente.
3. **Given** Claude sta lavorando, **When** usa uno strumento (per esempio legge o modifica un file), **Then** la chat mostra quale azione è in corso e il suo esito.
4. **Given** Claude chiede il consenso per un'azione, **When** l'utente la approva o la rifiuta, **Then** Claude prosegue secondo la scelta, e un'azione rifiutata non viene eseguita.
5. **Given** una risposta in corso, **When** l'utente la interrompe, **Then** Claude si ferma, il testo già ricevuto resta visibile e l'utente può inviare un nuovo messaggio.
6. **Given** la modalità "Accetta le modifiche ai file", **When** Claude modifica un file del progetto, **Then** la modifica avviene senza richiesta, mentre le altre azioni soggette a consenso continuano a richiederlo.
7. **Given** la modalità "Pianificazione", **When** l'utente chiede una modifica, **Then** Claude propone un piano e non modifica alcun file finché l'utente non lo approva.
8. **Given** una cartella mai dichiarata fidata, **When** l'utente avvia una chat, **Then** l'app chiede conferma prima di avviare Claude e non la richiede più per quella cartella.

---

### User Story 2 - Riprendere una chat precedente (Priority: P2)

L'utente fa clic su una chat dell'elenco, oppure sceglie "Continua ultima", e la ritrova nell'app con i messaggi precedenti, pronta per proseguire.

**Why this priority**: l'elenco delle chat è una funzione centrale dell'app, ma richiede che la chat nell'app esista già.

**Independent Test**: riprendere nell'app una chat iniziata nel terminale, fare una domanda sul suo contenuto e verificare che Claude ne ricordi il contesto.

**Acceptance Scenarios**:

1. **Given** una chat presente nell'elenco, **When** l'utente la riprende, **Then** l'app mostra i messaggi precedenti e i nuovi messaggi proseguono la stessa conversazione.
2. **Given** un progetto con almeno una chat, **When** l'utente sceglie "Continua ultima", **Then** si apre nell'app la chat con l'attività più recente.
3. **Given** una chat iniziata nell'app, **When** l'utente apre l'elenco delle chat, **Then** la chat vi compare e può essere ripresa anche dal terminale.
4. **Given** una chat aperta e l'impostazione iniziale, **When** l'utente preme il pulsante dell'elenco, **Then** l'elenco delle chat del progetto si apre in un popover e la chat resta visibile.
5. **Given** l'elenco aperto nel popover, **When** l'utente sceglie una chat, **Then** quella chat prende il posto della precedente e il popover si chiude.
6. **Given** l'opzione "Barra laterale" nelle Impostazioni, **When** l'utente preme il pulsante dell'elenco, **Then** l'elenco si apre o si chiude sul lato destro dell'app e resta aperto quando si sceglie una chat.

---

### User Story 3 - Scegliere dove aprire le chat (Priority: P3)

Nelle Impostazioni l'utente sceglie se aprire le chat nell'app, in Terminale o in iTerm. Chi preferisce il terminale continua a lavorare come prima.

**Why this priority**: conserva il flusso attuale, ma non aggiunge nuove capacità.

**Independent Test**: cambiare la destinazione tra le tre opzioni e verificare che ogni azione di chat rispetti la scelta.

**Acceptance Scenarios**:

1. **Given** le Impostazioni aperte, **When** l'utente cambia la destinazione, **Then** la chat successiva si apre lì, senza riavviare l'app.
2. **Given** un utente che aveva scelto esplicitamente Terminale o iTerm, **When** aggiorna l'app, **Then** la sua scelta resta invariata.
3. **Given** la destinazione "App", **When** l'utente avvia una chat dalla barra dei menu, **Then** la finestra principale viene in primo piano con quella chat aperta.
4. **Given** un utente che non ha mai scelto una destinazione, **When** avvia la prima chat, **Then** l'app chiede dove aprirla, con "App" preselezionata, e poi apre la chat nella destinazione scelta.
5. **Given** un utente che ha risposto alla domanda, **When** avvia altre chat, **Then** la domanda non compare più.

---

### User Story 4 - Più chat in parallelo (Priority: P4)

L'utente lascia Claude al lavoro su un progetto, passa a un altro e poi ritorna, senza perdere nulla.

**Why this priority**: con il terminale è già possibile tenere aperte più finestre, ma una sola chat alla volta è già utile.

**Independent Test**: avviare un lavoro lungo in un progetto, aprire una chat in un altro, tornare alla prima e trovarla aggiornata.

**Acceptance Scenarios**:

1. **Given** una risposta in corso, **When** l'utente passa a un altro progetto o alla vista File, **Then** Claude continua a lavorare e al ritorno la chat è aggiornata.
2. **Given** più chat attive, **When** l'utente guarda la lista dei progetti, **Then** distingue quelli in cui Claude sta lavorando da quelli in attesa di una sua risposta.
3. **Given** una chat che l'utente non sta guardando, **When** Claude finisce o aspetta una risposta, **Then** arriva una notifica con il nome del progetto e il motivo, e selezionandola si apre quella chat.

---

### User Story 5 - Passare al terminale incorporato (Priority: P5)

Quando serve un comando disponibile solo nell'interfaccia testuale di Claude Code, l'utente passa al terminale incorporato senza lasciare la finestra, poi torna alla chat e prosegue la stessa conversazione.

**Why this priority**: copre i comandi che la chat propria non offre, ma presuppone che chat e ripresa funzionino già.

**Independent Test**: scambiare alcuni messaggi nella chat, passare al terminale incorporato, inviarne un altro, tornare alla chat e verificare che la conversazione sia completa.

**Acceptance Scenarios**:

1. **Given** una chat pronta, **When** l'utente passa al terminale incorporato, **Then** la stessa conversazione prosegue lì con il contesto intatto, nella finestra dell'app.
2. **Given** il terminale incorporato aperto, **When** l'utente torna alla chat, **Then** vede anche i messaggi scambiati nel terminale.
3. **Given** Claude al lavoro o in attesa di un consenso, **When** l'utente chiede di cambiare vista, **Then** l'app avverte che il lavoro in corso verrà interrotto e procede solo dopo la conferma.

### Edge Cases

- **Claude Code non trovato**: l'app spiega che non è installato e non apre una chat vuota.
- **Accesso non effettuato o scaduto**: l'app lo segnala e offre di aprire il terminale incorporato per completare l'accesso.
- **Limite di utilizzo raggiunto o rete assente**: l'errore compare nella chat, la conversazione resta leggibile e il messaggio può essere inviato di nuovo.
- **Claude si chiude in modo inatteso**: la chat segnala l'interruzione e permette di riprendere dalla stessa conversazione.
- **Chiusura dell'app con Claude al lavoro**: l'app chiede conferma. Se l'utente conferma, il lavoro in corso si ferma.
- **Chat già aperta nell'app**: riprenderla mostra quella esistente, senza crearne una seconda copia.
- **Cartella del progetto spostata o eliminata**: l'app segnala che non è più disponibile.
- **Opzioni extra non valide**: l'app mostra l'errore ricevuto e indica di controllare le Impostazioni.
- **Notifiche negate a livello di sistema**: la chat funziona normalmente, restano gli indicatori nella lista e le Impostazioni spiegano come riattivarle.
- **Finestra stretta con la barra laterale destra**: la chat resta leggibile e utilizzabile anche alla dimensione minima della finestra.
- **Chat molto lunga**: si apre dagli ultimi messaggi e i precedenti restano raggiungibili.

## Requirements *(mandatory)*

### Functional Requirements

**Conversazione**

- **FR-001**: L'app DEVE permettere di avviare una nuova chat con Claude nella propria finestra, senza aprire applicazioni esterne.
- **FR-002**: Claude DEVE lavorare nella cartella del progetto da cui la chat è stata avviata.
- **FR-003**: Gli utenti DEVONO poter scrivere messaggi su una o più righe e inviarli dalla tastiera.
- **FR-004**: L'app DEVE mostrare la risposta progressivamente, mentre viene generata.
- **FR-005**: L'app DEVE rendere leggibili titoli, elenchi, tabelle, collegamenti e blocchi di codice, e permettere di copiare il testo.
- **FR-006**: L'app DEVE mostrare le azioni svolte da Claude e il loro esito, in forma compatta con dettagli apribili.
- **FR-007**: Gli utenti DEVONO poter interrompere una risposta in corso senza chiudere la chat.
- **FR-043**: Mentre Claude lavora o attende una risposta, gli utenti DEVONO poter mettere in coda altri messaggi, vederli sopra il campo di testo e toglierli. Claude DEVE leggerli in ordine al primo passo utile, cioè appena finisce l'azione in corso, senza aspettare la fine della risposta; ognuno entra nella conversazione nel punto in cui viene letto. "Invia subito", su ogni messaggio, interrompe ciò che Claude sta facendo e glielo fa leggere all'istante. Dopo un'interruzione, o se Claude si chiude, la coda resta in pausa: riparte con il messaggio successivo o con "Invia subito". Dopo un errore Claude prosegue con i messaggi che ha già ricevuto. Un messaggio scritto subito dopo l'interruzione parte per primo.
- **FR-044**: Se la conversazione era in fondo, DEVE restarci quando arriva altro testo, anche mentre la chat non è sullo schermo; solo lo scorrimento dell'utente la ferma.
- **FR-008**: L'app DEVE rendere sempre riconoscibile lo stato della chat: pronta, al lavoro, in attesa dell'utente o in errore.

**Posizione della chat ed elenco**

- **FR-035**: La chat DEVE aprirsi nell'area del progetto, al posto dell'elenco delle chat. Se il progetto non ha chat aperte nell'app, l'area DEVE mostrare l'elenco come oggi.
- **FR-036**: Con una chat aperta, l'elenco delle chat del progetto DEVE essere raggiungibile da un pulsante di sola icona, con descrizione al passaggio del puntatore ed etichetta per le tecnologie assistive.
- **FR-037**: Il pulsante DEVE usare un'icona standard del sistema, coerente con quelle già presenti nell'app. NON DEVONO essere create icone personalizzate.
- **FR-038**: Le Impostazioni DEVONO permettere di scegliere se il pulsante apre un popover (impostazione iniziale) o una barra laterale sul lato destro dell'app. La scelta DEVE valere subito, senza riavvio.
- **FR-039**: L'elenco DEVE offrire le stesse informazioni, il filtro e le azioni dell'elenco attuale in entrambe le forme, evidenziare la chat visualizzata e indicare quelle in cui Claude lavora o attende una risposta. Nel popover e nella barra laterale un solo clic DEVE bastare per aprire una chat.
- **FR-040**: Gli utenti DEVONO poter chiudere una chat aperta e tornare all'elenco nell'area del progetto. Se Claude sta lavorando o attende una risposta, l'app DEVE chiedere, in un popover sul pulsante di chiusura, se interrompere il lavoro o chiudere solo la vista: nel secondo caso Claude continua e la chat resta tra quelle aperte.

**Consensi e domande**

- **FR-009**: Quando un'azione richiede il consenso, l'app DEVE mostrare che cosa verrà eseguito e attendere la scelta dell'utente.
- **FR-010**: Gli utenti DEVONO poter approvare una volta, rifiutare e, quando Claude Code lo propone, approvare azioni simili per il resto della chat.
- **FR-011**: L'app NON DEVE approvare azioni di propria iniziativa né allentare le regole di consenso configurate in Claude Code, salvo quanto previsto dalla modalità di quella chat: quella scelta dall'utente o quella iniziale (FR-029).
- **FR-012**: Quando Claude pone una domanda con opzioni, l'utente DEVE poter rispondere dalla chat.
- **FR-028**: Ogni chat DEVE offrire un selettore, sempre visibile, con quattro modalità di consenso: "Chiedi sempre", "Accetta le modifiche ai file", "Automatica" (Claude Code valuta da sé quali azioni sono sicure) e "Pianificazione". Il cambio vale solo per quella chat.
- **FR-029**: Una nuova chat DEVE partire dalla modalità configurata dall'utente in Claude Code o nelle opzioni extra e, in assenza di questa, da "Automatica" (fino alla versione 1.5 era "Chiedi sempre"). Se Claude Code non la offre per quel modello o account, la chat DEVE mostrare la modalità effettiva, senza avvisi.
- **FR-030**: Il selettore NON DEVE offrire una modalità priva di ogni richiesta di consenso. Se la configurazione dell'utente ne attiva una diversa dalle quattro previste, la chat DEVE mostrarla con il suo nome, indicando che viene dalla configurazione, finché l'utente non ne sceglie un'altra, con un avviso evidente se elimina ogni richiesta.
- **FR-041**: Prima di avviare Claude in una cartella che l'utente non ha ancora dichiarato fidata, in Claude Code o nell'app, l'app DEVE chiedere conferma spiegando che i file della cartella possono eseguire codice. Se l'utente rifiuta, la chat non si avvia.

**Cronologia**

- **FR-013**: Gli utenti DEVONO poter riprendere nell'app qualsiasi chat dell'elenco, compresa l'ultima, vedendone i messaggi precedenti.
- **FR-014**: Le chat iniziate nell'app DEVONO comparire nell'elenco del progetto ed essere riprendibili da terminale, e viceversa.
- **FR-015**: L'app NON DEVE aprire due volte la stessa chat al proprio interno.

**Destinazione**

- **FR-016**: Le Impostazioni DEVONO offrire tre destinazioni: App, Terminale e iTerm.
- **FR-017**: Se l'utente non ha mai scelto una destinazione, l'app DEVE chiederla alla prima chat, con "App" preselezionata, e ricordare la risposta. Una scelta esplicita precedente DEVE essere conservata senza porre la domanda. Se l'utente annulla, la chat non si apre e la domanda torna alla chat successiva. Fino alla scelta, le Impostazioni DEVONO mostrare "Chiedi alla prima chat".
- **FR-018**: Tutti i punti di avvio (pulsanti, elenco chat, menu contestuali, scorciatoie, barra dei menu, nuovo progetto) DEVONO rispettare la destinazione scelta.
- **FR-019**: Le opzioni extra configurate dall'utente DEVONO valere anche per le chat nell'app. Le opzioni che impedirebbero all'app di gestire o conservare la conversazione DEVONO essere segnalate prima dell'avvio. La modalità di consenso scelta nella chat prevale su quella indicata nelle opzioni.
- **FR-020**: Con la destinazione "App", la voce "Scegli dal selettore di Claude" DEVE essere nascosta, perché l'elenco delle chat svolge già quel compito.

**Terminale incorporato**

- **FR-025**: Gli utenti DEVONO poter passare dalla chat al terminale incorporato e viceversa, nella stessa finestra e nella stessa conversazione.
- **FR-026**: Il terminale incorporato DEVE offrire l'interfaccia testuale completa di Claude Code, compresi i comandi interattivi.
- **FR-027**: Una conversazione DEVE essere attiva in una sola delle due viste alla volta. Se il passaggio interrompe un lavoro in corso, l'app DEVE chiedere conferma.

**Continuità ed errori**

- **FR-021**: Le chat DEVONO restare attive quando l'utente cambia progetto, vista o chat, e quando chiude la finestra lasciando l'app nella barra dei menu.
- **FR-042**: Una chat pronta e non visibile da 30 minuti DEVE liberare le risorse che occupa, restando aperta e riprendendo al messaggio successivo senza perdere contesto. Una chat al lavoro o in attesa di risposta non viene mai sospesa.
- **FR-022**: La lista dei progetti DEVE indicare dove Claude sta lavorando e dove attende una risposta.
- **FR-031**: L'app DEVE inviare una notifica di sistema quando Claude finisce una risposta, si ferma per un errore o attende l'utente, ma solo se quella chat non è visibile in primo piano.
- **FR-032**: Selezionando una notifica, l'utente DEVE arrivare alla chat corrispondente.
- **FR-033**: Le Impostazioni DEVONO permettere di disattivare le notifiche, attive per impostazione iniziale.
- **FR-034**: Le notifiche NON DEVONO mostrare il contenuto della conversazione, ma solo progetto, titolo della chat e motivo.
- **FR-023**: L'app DEVE chiedere conferma prima di chiudersi mentre Claude sta lavorando o attende una risposta.
- **FR-024**: In caso di errore, l'app DEVE indicarne la causa e un'azione possibile, conservando la conversazione visibile.

### Key Entities

- **Chat**: conversazione legata a un progetto, con identificativo, titolo, messaggi e data dell'ultima attività. È la stessa conversazione, ovunque venga aperta.
- **Messaggio**: contributo dell'utente o di Claude, composto da testo e dalle eventuali azioni collegate.
- **Azione**: operazione svolta da Claude, con descrizione, dettagli, stato ed esito.
- **Richiesta di consenso**: domanda legata a un'azione, con la scelta dell'utente.
- **Modalità di consenso**: livello di autonomia di Claude in una singola chat.
- **Vista della conversazione**: modo in cui una chat è mostrata nell'app, cioè chat propria o terminale incorporato.
- **Forma dell'elenco delle chat**: preferenza che stabilisce se il pulsante apre un popover o la barra laterale destra.
- **Destinazione delle chat**: preferenza che stabilisce dove si aprono le conversazioni.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Dalla finestra dell'app, una volta scelta la destinazione e confermata la fiducia nella cartella, l'utente può iniziare a scrivere in una nuova chat con un solo clic ed entro 2 secondi.
- **SC-002**: Con la destinazione "App", il 100% dei punti di avvio apre la chat senza aprire un terminale.
- **SC-003**: Un ciclo completo (richiesta, consenso, modifica di un file, risposta finale) si conclude senza lasciare l'app.
- **SC-004**: Il 100% delle chat iniziate nell'app è riprendibile da terminale con il contesto intatto, e viceversa.
- **SC-005**: Nessuna azione che richiede il consenso secondo la modalità attiva viene eseguita prima della scelta dell'utente.
- **SC-006**: Una chat di 500 messaggi si apre entro 2 secondi e scorre senza che l'interfaccia si blocchi per più di 100 millisecondi.
- **SC-007**: Con 3 chat al lavoro in parallelo, l'interfaccia risponde a ogni comando entro 100 millisecondi e nessun messaggio va perso o finisce nella chat sbagliata.
- **SC-008**: Il passaggio tra chat e terminale incorporato si completa entro 3 secondi e conserva il 100% dei messaggi.
- **SC-009**: Con le notifiche attive, l'utente viene avvisato entro 5 secondi da quando Claude finisce o si mette in attesa.
- **SC-010**: Con una chat aperta, l'utente passa a un'altra chat dello stesso progetto con al massimo due clic, più l'eventuale scorrimento dell'elenco.

## Assumptions

- Le chat nell'app si aprono nell'interfaccia di conversazione propria. Il terminale incorporato si apre su richiesta.
- L'app si appoggia a Claude Code già installato sul Mac e ne riusa accesso, configurazione, regole di consenso e cronologia. Non gestisce credenziali proprie.
- Terminale e iTerm restano disponibili come alternative esterne.
- Una sola chat per volta è visibile nella finestra. Le altre restano attive in secondo piano; schede e finestre separate sono fuori ambito.
- L'interfaccia è in italiano, come il resto dell'app.
- L'uso contemporaneo della stessa chat nell'app e in un terminale esterno non è supportato: l'utente la usa in un posto alla volta.
- Fuori ambito per la prima versione: allegati e immagini, dettatura vocale, modifica dei file dalla chat, riproduzione nella chat propria di tutti i comandi interattivi, disponibili invece nel terminale incorporato. Gli allegati sono stati aggiunti in seguito, come riferimenti ai file nel testo del messaggio.
