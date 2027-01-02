# Feature Specification: Parità della chat con Claude Code

**Feature Branch**: `002-chat-parity`

**Created**: 2026-12-24

**Status**: Draft

**Input**: User description: "la chat deve avere le seguenti funzionalità, per aumentare la parità con l'app nativa di claude code: git diff dei files alla scrittura, informazioni su finestra di contesto e allowance. l'allowance deve essere in alto a sinistra con predittore come herdr power tools (https://github.com/stefanoginella/herdr-powertools), voice mode, remote control disponibile, code highlighting"

Aggiunte dell'utente nella stessa sessione: "anche freccia su/giu per scorrere le richieste in chat", "e un indicatore di attesa/thinking" e "serve anche una lista di skills/strumenti disponibili quando si fa "/[[testo]]"".

## Clarifications

### Session 2026-12-24

- Q: Quando detti un messaggio, dove deve essere trasformata in testo la tua voce? → A: Tramite Anthropic, come fa Claude Code; servono rete e account Claude.
- Q: Se il controllo remoto non si potesse attivare direttamente nella chat dell'app, che cosa dovrebbe fare l'app? → A: La funzione viene rimandata finché non funziona direttamente nella chat.
- Q: Quando nessuna chat dell'app è al lavoro, l'app deve comunque aggiornare da sola i limiti dell'abbonamento? → A: Sì, all'avvio, quando si torna all'app e ogni 5 minuti mentre è in primo piano.
- Q: Dopo che Claude ha modificato un file, il diff deve apparire già aperto nella conversazione? → A: Sì, ridotto alle prime 20 righe, con un comando per vedere il resto.
- Q: Claude Code non concede la dettatura alle app di terzi: che cosa fare? → A: Rimandarla finché Anthropic non la apre ad altre app.

## User Scenarios & Testing *(mandatory)*

Questa specifica estende la chat nell'app descritta in `specs/001-in-app-chat`. In tutto il documento:

- **limiti** (allowance) indica la quota d'uso dell'abbonamento, con una finestra di cinque ore e una settimanale;
- **contesto** indica quanta parte della conversazione Claude può tenere presente in una chat;
- **diff** indica il confronto tra il contenuto di un file prima e dopo una modifica.

### User Story 1 - Vedere che cosa cambia nei file (Priority: P1)

Quando Claude vuole scrivere o modificare un file, l'utente vede nella chat le righe aggiunte e tolte, prima di dare il consenso e dopo che la modifica è avvenuta.

**Why this priority**: Approvare una modifica senza capirla è il rischio maggiore della chat. Oggi le modifiche appaiono come testo semplice.

**Independent Test**: Chiedere a Claude di modificare un file esistente e di crearne uno nuovo, poi confrontare i diff mostrati con le modifiche reali sul disco.

**Acceptance Scenarios**:

1. **Given** una chat che chiede il consenso, **When** Claude propone di modificare un file, **Then** la richiesta mostra percorso, numero di righe aggiunte e tolte e diff, prima della scelta dell'utente.
2. **Given** una modifica eseguita, **When** l'utente guarda l'azione nella conversazione, **Then** vede percorso, conteggio delle righe e le prime 20 righe del diff senza fare clic, e può vedere il resto o chiuderlo.
3. **Given** la modalità "Accetta le modifiche ai file", **When** Claude modifica un file senza chiedere, **Then** il diff è comunque disponibile nella conversazione.
4. **Given** un file nuovo, **When** Claude lo crea, **Then** il diff lo indica come nuovo e tutte le righe risultano aggiunte.
5. **Given** una modifica rifiutata o non riuscita, **When** l'utente apre l'azione, **Then** è chiaro che il file non è stato cambiato.

---

### User Story 2 - Capire che Claude sta lavorando (Priority: P1)

Dopo l'invio di un messaggio, l'utente vede subito che Claude è al lavoro, che cosa sta facendo e da quanto tempo.

**Why this priority**: Senza un segnale, un'attesa lunga sembra un blocco e porta a interrompere o a inviare di nuovo.

**Independent Test**: Inviare una richiesta che richiede ragionamento e l'esecuzione di un comando, e osservare l'indicatore dall'invio alla fine della risposta.

**Acceptance Scenarios**:

1. **Given** una chat pronta, **When** l'utente invia un messaggio, **Then** in fondo alla conversazione appare subito un indicatore di attesa, prima di qualsiasi testo di Claude.
2. **Given** Claude che ragiona, **When** non arriva ancora testo, **Then** l'indicatore dice che Claude sta pensando e mostra il tempo trascorso.
3. **Given** Claude che esegue un'azione, **When** l'azione dura, **Then** l'indicatore dice quale azione è in corso.
4. **Given** Claude che attende un consenso o una risposta, **When** l'utente guarda la chat, **Then** l'indicatore di lavoro non c'è e la chat dice che tocca all'utente.
5. **Given** una risposta finita, interrotta o fallita, **When** il lavoro termina, **Then** l'indicatore scompare.

---

### User Story 3 - Sapere se i limiti basteranno (Priority: P1)

In alto a sinistra l'utente vede quanto ha usato dei propri limiti, quando si azzerano e se, al ritmo attuale, basteranno.

**Why this priority**: Scoprire il limite quando è già raggiunto ferma il lavoro. La previsione permette di regolarsi prima.

**Independent Test**: Con un abbonamento attivo, usare la chat e confrontare percentuali e orari con quelli mostrati da Claude Code. Verificare la previsione con una serie di letture note.

**Acceptance Scenarios**:

1. **Given** una lettura recente, **When** l'utente guarda in alto a sinistra, **Then** vede la percentuale usata del limite più critico tra quello di cinque ore e quello settimanale, con il suo nome.
2. **Given** un consumo più veloce del ritmo uniforme che porterebbe a esaurire un limite prima dell'azzeramento, **When** la previsione si aggiorna, **Then** il riquadro indica quale limite finirà per primo e quando.
3. **Given** un consumo sostenibile, **When** la previsione si aggiorna, **Then** il riquadro mostra l'uso previsto all'azzeramento del limite più vicino a esaurirsi, senza avvisi.
4. **Given** il riquadro, **When** l'utente lo apre, **Then** vede per ogni finestra la percentuale usata, il ritmo uniforme, l'uso previsto all'azzeramento, l'orario di azzeramento e l'età della lettura.
5. **Given** un limite esaurito, **When** l'utente guarda il riquadro, **Then** vede quando tornerà disponibile.
6. **Given** limiti consumati fuori dall'app, **When** l'utente torna all'app, **Then** percentuali e previsione si aggiornano senza alcun gesto.
7. **Given** un accesso senza limiti di abbonamento, **When** l'app è aperta, **Then** il riquadro non mostra percentuali né previsioni inventate.

---

### User Story 4 - Tenere d'occhio il contesto (Priority: P2)

In ogni chat l'utente vede quanta parte del contesto è occupata, per decidere quando compattare o iniziare una nuova chat.

**Why this priority**: Un contesto quasi pieno riduce ciò che Claude ricorda, ma la chat resta utilizzabile anche senza questa informazione.

**Independent Test**: Confrontare il valore mostrato in una chat con quello indicato da Claude Code sulla stessa conversazione.

**Acceptance Scenarios**:

1. **Given** una chat con almeno una risposta, **When** l'utente la guarda, **Then** vede la percentuale di contesto occupata.
2. **Given** l'indicatore, **When** l'utente lo apre, **Then** vede quantità usata, capienza totale e modello.
3. **Given** un contesto occupato almeno all'80%, **When** arriva una risposta, **Then** l'indicatore lo segnala e propone di compattare la conversazione o iniziare una nuova chat.
4. **Given** una conversazione compattata, **When** la compattazione finisce, **Then** la chat lo indica e il valore si aggiorna.

---

### User Story 5 - Leggere il codice a colori (Priority: P2)

Il codice nelle risposte, nei diff e nei dettagli delle azioni è colorato secondo il linguaggio.

**Why this priority**: Rende più rapida la lettura di risposte e modifiche, ma non aggiunge nuove possibilità.

**Independent Test**: Chiedere esempi in più linguaggi e controllarne la resa nel tema chiaro e in quello scuro.

**Acceptance Scenarios**:

1. **Given** una risposta con un blocco di codice di cui è indicato il linguaggio, **When** il blocco è completo, **Then** parole chiave, stringhe, commenti e numeri sono distinguibili.
2. **Given** un diff di un file di un linguaggio riconosciuto, **When** l'utente lo apre, **Then** il codice è colorato e le righe aggiunte e tolte restano riconoscibili.
3. **Given** un linguaggio non riconosciuto, **When** il blocco appare, **Then** il testo resta leggibile e senza colori.
4. **Given** un blocco colorato, **When** l'utente lo copia, **Then** ottiene il solo testo originale.

---

### User Story 6 - Richiamare i messaggi già inviati (Priority: P2)

Con freccia su e freccia giù nella casella di testo, l'utente scorre i messaggi già inviati nella chat, per ripeterli o correggerli.

**Why this priority**: È un gesto abituale per chi usa Claude Code nel terminale e fa risparmiare tempo, ma si può riscrivere o copiare a mano.

**Independent Test**: Inviare tre messaggi, iniziare a scriverne un quarto, scorrere fino al primo e tornare indietro.

**Acceptance Scenarios**:

1. **Given** una casella vuota e messaggi già inviati, **When** l'utente preme freccia su, **Then** appare l'ultimo messaggio inviato; premendo ancora, i precedenti.
2. **Given** un messaggio richiamato, **When** l'utente preme freccia giù, **Then** torna ai più recenti e infine al testo che stava scrivendo.
3. **Given** un testo su più righe, **When** il cursore non è sulla prima riga, **Then** freccia su sposta il cursore come di consueto. Lo stesso vale per freccia giù se non è sull'ultima.
4. **Given** un messaggio richiamato e modificato, **When** l'utente lo invia, **Then** parte un nuovo messaggio e quello originale resta invariato.

---

### User Story 7 - Trovare comandi e skill con "/" (Priority: P2)

Scrivendo "/" nella casella di testo, l'utente vede i comandi, le skill e gli altri strumenti richiamabili in quella chat. Continuando a scrivere, l'elenco si restringe.

**Why this priority**: Senza elenco bisogna ricordare i nomi a memoria. Chi li conosce può comunque scriverli per intero.

**Independent Test**: In un progetto con una skill propria, scrivere "/" e parte del suo nome, sceglierla da tastiera, aggiungere un testo e inviare.

**Acceptance Scenarios**:

1. **Given** una casella vuota, **When** l'utente scrive "/", **Then** appare l'elenco delle voci disponibili in quella chat, ciascuna con nome e, se esiste, descrizione.
2. **Given** l'elenco aperto, **When** l'utente continua a scrivere, **Then** restano solo le voci pertinenti, con quelle il cui nome inizia con il testo in cima.
3. **Given** l'elenco aperto, **When** l'utente sceglie una voce con frecce e Invio, con Tab o con un clic, **Then** il nome completo entra nella casella, pronto per aggiungere altro testo, e nulla viene inviato.
4. **Given** l'elenco aperto, **When** l'utente preme Esc, **Then** l'elenco si chiude, il testo resta e una risposta in corso non viene interrotta.
5. **Given** un comando che funziona solo nel terminale, **When** l'utente lo sceglie, **Then** l'app lo spiega e propone di aprire il terminale incorporato sulla stessa conversazione.

---

### User Story 8 - Dettare un messaggio (Priority: P3, rimandata)

**Rimandata**: non fa parte di questa versione. Resta descritta per quando Claude Code permetterà la dettatura ad altre app.

L'utente detta un messaggio con la voce, lo rilegge nella casella di testo e lo invia.

**Why this priority**: È comoda per richieste lunghe, ma la tastiera copre già lo stesso bisogno.

**Independent Test**: Dettare una frase in italiano, correggerla e inviarla.

**Acceptance Scenarios**:

1. **Given** il microfono autorizzato, **When** l'utente avvia la dettatura dal pulsante o da tastiera e parla, **Then** il testo riconosciuto appare nella posizione del cursore senza cancellare quello già scritto.
2. **Given** una dettatura in corso, **When** l'utente guarda la chat, **Then** è evidente che il microfono è attivo e come fermarlo.
3. **Given** una dettatura finita, **When** il testo è pronto, **Then** non viene inviato finché l'utente non lo invia.
4. **Given** il microfono negato, **When** l'utente avvia la dettatura, **Then** l'app spiega come autorizzarlo e la chat resta utilizzabile.
5. **Given** il primo uso, **When** l'utente avvia la dettatura, **Then** l'app dice che l'audio viene inviato ad Anthropic per la trascrizione e registra solo dopo la conferma dell'utente.
6. **Given** la rete assente o un accesso senza account Claude, **When** l'utente avvia la dettatura, **Then** l'app spiega perché non è disponibile e non registra.

---

### User Story 9 - Continuare la chat da un altro dispositivo (Priority: P3)

L'utente attiva il controllo remoto di una chat e la prosegue da telefono o browser, mentre Claude continua a lavorare sul Mac.

**Why this priority**: Utile lontano dal computer, ma riguarda meno sessioni e dipende dal tipo di account.

**Independent Test**: Attivare il controllo remoto, inviare un messaggio dal telefono, dare un consenso da lì e ritrovare tutto nella chat sul Mac.

**Acceptance Scenarios**:

1. **Given** una chat dell'app e un account abilitato, **When** l'utente attiva il controllo remoto, **Then** ottiene un collegamento e un codice da inquadrare per aprire quella conversazione altrove.
2. **Given** il controllo remoto attivo, **When** l'utente scrive da un altro dispositivo, **Then** messaggi e risposte compaiono anche nella chat sul Mac.
3. **Given** il controllo remoto attivo, **When** l'utente guarda la chat o l'elenco dei progetti, **Then** vede che è raggiungibile da fuori e può disattivarlo.
4. **Given** una richiesta di consenso, **When** l'utente risponde da un dispositivo, **Then** la richiesta risulta risolta anche sull'altro e l'azione viene eseguita una sola volta.
5. **Given** un account non abilitato, **When** l'utente prova ad attivarlo, **Then** l'app ne spiega il motivo e la chat continua a funzionare.

---

### Edge Cases

- **File binario o non leggibile come testo**: al posto del diff l'app indica che il file è cambiato, senza mostrarne il contenuto.
- **Diff molto lungo**: ne appare una parte, con il totale delle righe e la possibilità di vedere il resto.
- **Progetto senza git**: il diff funziona allo stesso modo, perché confronta prima e dopo la singola modifica.
- **Più modifiche allo stesso file**: ogni azione mostra solo la propria.
- **File cambiato da un comando, non da una modifica diretta**: il diff non è disponibile; restano visibili il comando e il suo esito.
- **File modificato da altri tra proposta e consenso**: l'app mostra l'esito reale, compreso l'eventuale rifiuto della modifica.
- **Chat riprese**: i diff appaiono quando la cronologia contiene i dati necessari, altrimenti l'azione resta visibile senza diff.
- **Attesa molto lunga o connessione assente**: l'indicatore continua a mostrare il tempo trascorso; in caso di errore lascia il posto al messaggio di errore.
- **Nessuna lettura dei limiti**: il riquadro dice che attende la prima lettura, senza mostrare 0%.
- **Aggiornamento dei limiti non riuscito**: resta l'ultima lettura con la sua età e l'app riprova al momento successivo previsto, senza avvisi ripetuti.
- **Lettura vecchia**: oltre 6 ore appare attenuata, con la sua età.
- **Finestra azzerata dopo l'ultima lettura**: la vecchia percentuale non viene più mostrata come attuale, finché non arriva una nuova lettura.
- **Uso da altri dispositivi o programmi**: può far salire i limiti senza attività nell'app; la previsione riparte dalla nuova lettura.
- **Cambio di account**: letture e previsioni dell'account precedente non vengono mescolate con quelle nuove.
- **Barra laterale nascosta o finestra stretta**: i limiti restano visibili in alto a sinistra in forma ridotta.
- **Cambio di modello nella chat**: capienza e percentuale di contesto si riferiscono al modello in uso.
- **Freccia su con testo selezionato, menu aperto o composizione di caratteri in corso**: i messaggi precedenti non vengono richiamati. Con l'elenco dei comandi aperto, le frecce scorrono l'elenco.
- **Nessuna voce corrisponde al testo dopo "/"**: l'elenco lo dice e il messaggio si può inviare comunque.
- **"/" all'interno di una frase o di un percorso**: l'elenco non si apre.
- **Elenco non ancora disponibile**: l'app mostra che lo sta caricando, senza bloccare la scrittura.
- **Voci con lo stesso nome**: restano distinguibili grazie alla provenienza.
- **Skill aggiunte o tolte durante la chat**: l'elenco si aggiorna appena Claude Code le comunica.
- **Cambio di chat durante la dettatura** (rimandato): la registrazione si ferma e il testo resta nella chat in cui è iniziata.
- **Microfono scollegato o rete assente durante la dettatura** (rimandato): il testo già riconosciuto resta e l'app segnala l'interruzione.
- **Chat inattiva con controllo remoto attivo**: non viene sospesa.
- **Uscita dall'app con controllo remoto attivo**: l'app chiede conferma, perché la chat non sarà più raggiungibile.
- **Rete assente con controllo remoto attivo**: la chat mostra che il collegamento è interrotto e quando torna attivo.

## Requirements *(mandatory)*

### Functional Requirements

**Diff dei file**

- **FR-001**: Per ogni scrittura o modifica diretta di un file, la chat DEVE mostrare percorso, righe aggiunte, righe tolte e diff.
- **FR-002**: Quando serve il consenso, il diff DEVE essere visibile nella richiesta prima che l'utente scelga.
- **FR-003**: Il diff DEVE distinguere righe aggiunte, tolte e invariate anche senza affidarsi al solo colore, e DEVE evidenziare le parti cambiate all'interno di una riga.
- **FR-004**: Il diff DEVE mostrare i numeri di riga quando sono noti e ridurre le parti invariate lontane dalle modifiche.
- **FR-005**: Il diff DEVE riferirsi alla singola modifica e funzionare anche nei progetti senza git.
- **FR-006**: Nella conversazione il diff DEVE apparire già aperto e limitato alle prime 20 righe; nella richiesta di consenso, alle prime 400. Oltre il limite DEVONO esserci il totale delle righe e un comando per vedere il resto. L'utente DEVE poter chiudere e riaprire ogni diff.
- **FR-007**: Una modifica rifiutata o fallita DEVE essere riconoscibile come non applicata.

**Indicatore di attesa**

- **FR-008**: Dall'invio di un messaggio alla fine della risposta, la chat DEVE mostrare un indicatore di attività, tranne quando attende l'utente.
- **FR-009**: L'indicatore DEVE distinguere almeno tre fasi: Claude sta pensando, sta scrivendo, sta eseguendo un'azione, di cui indica il nome.
- **FR-010**: L'indicatore DEVE mostrare il tempo trascorso dall'invio e ricordare come interrompere.
- **FR-011**: L'indicatore DEVE rispettare la preferenza di sistema per la riduzione del movimento ed essere descritto alle tecnologie assistive senza annunci continui.

**Limiti e previsione**

- **FR-012**: L'app DEVE mostrare i limiti in alto a sinistra nella finestra, sopra la ricerca e l'elenco dei progetti, qualunque progetto o chat sia aperto. Con la barra laterale nascosta DEVE restare visibile una forma ridotta nella stessa zona.
- **FR-013**: Il riquadro DEVE mostrare un solo limite alla volta, quello di cinque ore o quello settimanale, scegliendo da solo il più critico: prima un limite esaurito, poi quello che si esaurirà per primo, poi quello con l'uso previsto più alto. Di quel limite DEVE mostrare nome, percentuale usata e previsione sintetica; l'altro resta nel dettaglio.
- **FR-014**: Aprendo il riquadro, l'utente DEVE vedere per ogni finestra: percentuale usata, ritmo uniforme, uso previsto all'azzeramento oppure orario stimato di esaurimento, orario di azzeramento ed età della lettura.
- **FR-015**: Per la finestra settimanale, il dettaglio DEVE mostrare un grafico con uso registrato, ritmo uniforme e proiezione fino all'azzeramento.
- **FR-016**: La previsione DEVE proiettare fino all'azzeramento il consumo medio della finestra in corso. Per la settimana DEVE contare solo le ore attive e usare almeno una giornata attiva media, così che le prime ore non producano falsi allarmi.
- **FR-017**: Le ore e i giorni attivi DEVONO essere modificabili nelle Impostazioni e partire da 08:00–24:00 tutti i giorni.
- **FR-018**: L'app DEVE segnalare a parte un'impennata: almeno 2 punti percentuali in almeno 20 minuti, a un ritmo che esaurirebbe il limite settimanale entro 8 ore e prima dell'azzeramento.
- **FR-019**: Gli orari stimati DEVONO essere presentati come stime e arrotondati alla mezz'ora.
- **FR-020**: L'app DEVE aggiornare i limiti durante l'attività delle chat, all'avvio, quando torna in primo piano e ogni 5 minuti finché vi resta, e permettere un aggiornamento manuale. In secondo piano, senza chat al lavoro e senza un iPhone con l'app aperta, NON DEVE richiederli. L'aggiornamento NON DEVE inviare messaggi a Claude né consumare i limiti.
- **FR-021**: L'app NON DEVE mai presentare come attuale un dato assente, più vecchio di 6 ore o relativo a una finestra già azzerata.
- **FR-022**: Le letture usate per la previsione DEVONO restare sul Mac, separate per account, e sopravvivere al riavvio dell'app.
- **FR-023**: Se l'accesso non prevede limiti di abbonamento, il riquadro DEVE dirlo nel dettaglio e non mostrare percentuali.

**Contesto**

- **FR-024**: Ogni chat DEVE mostrare la percentuale di contesto occupata, con quantità usata, capienza e modello nel dettaglio.
- **FR-025**: Dall'80% di occupazione, l'indicatore DEVE segnalarlo e offrire di compattare la conversazione o iniziare una nuova chat. L'app NON DEVE farlo di propria iniziativa.
- **FR-026**: La chat DEVE indicare quando la conversazione è stata compattata, anche se lo ha deciso Claude Code.
- **FR-027**: Finché il valore non è noto, la chat NON DEVE mostrare una percentuale.

**Codice a colori**

- **FR-028**: L'app DEVE colorare il codice nelle risposte, nei diff e nei dettagli delle azioni, in base al linguaggio indicato o al tipo di file.
- **FR-029**: DEVONO essere riconosciuti almeno: Swift, Python, JavaScript, TypeScript, HTML, CSS, JSON, YAML, Markdown, shell, SQL, Go, Rust, Java, Kotlin, C, C++, C#, PHP e Ruby.
- **FR-030**: I colori DEVONO essere leggibili nel tema chiaro e in quello scuro. Un linguaggio non riconosciuto DEVE apparire come testo semplice.
- **FR-031**: La copia DEVE restituire il testo originale, senza formattazione.

**Messaggi precedenti**

- **FR-032**: Freccia su e freccia giù nella casella di testo DEVONO scorrere i messaggi inviati dall'utente in quella chat, compresi quelli precedenti alla ripresa.
- **FR-033**: Lo scorrimento DEVE iniziare solo con il cursore sulla prima riga, per freccia su, o sull'ultima, per freccia giù. Negli altri casi le frecce muovono il cursore.
- **FR-034**: Il testo non ancora inviato DEVE essere conservato durante lo scorrimento e ricomparire alla fine.
- **FR-035**: Lo scorrimento NON DEVE inviare né modificare messaggi già inviati, e DEVE escludere i testi non scritti dall'utente.

**Dettatura** (rimandata: FR-036–FR-040 non si applicano a questa versione)

- **FR-036**: Gli utenti DEVONO poter dettare nella casella di testo, avviando e fermando la dettatura con un pulsante e da tastiera.
- **FR-037**: La dettatura DEVE supportare almeno italiano e inglese. La lingua iniziale è quella dell'utente e si può cambiare nelle Impostazioni.
- **FR-038**: Il testo dettato DEVE essere inserito al cursore ed essere modificabile. NON DEVE essere inviato automaticamente.
- **FR-039**: Mentre il microfono è attivo, la chat DEVE mostrarlo in modo evidente. L'app NON DEVE ascoltare in nessun altro momento.
- **FR-040**: La trascrizione DEVE avvenire tramite il servizio di Anthropic usato da Claude Code. Prima del primo uso, l'app DEVE dire che l'audio viene inviato ad Anthropic e chiedere conferma. L'app NON DEVE conservare le registrazioni né inviarle ad altri.

**Controllo remoto**

- **FR-041**: Gli utenti DEVONO poter attivare e disattivare il controllo remoto per una singola chat. È spento per impostazione iniziale. La chat DEVE restare quella dell'app, senza passare al terminale incorporato.
- **FR-042**: All'attivazione, l'app DEVE spiegare che la conversazione sarà raggiungibile dall'account Claude dell'utente e che i messaggi vengono conservati sui server di Anthropic, poi mostrare collegamento e codice da inquadrare.
- **FR-043**: Messaggi, risposte e richieste di consenso DEVONO restare allineati tra l'app e l'altro dispositivo. Ogni richiesta DEVE poter essere risolta una sola volta.
- **FR-044**: Una chat con controllo remoto attivo DEVE essere riconoscibile nella chat e nell'elenco dei progetti, e NON DEVE essere sospesa per inattività.
- **FR-045**: Il controllo remoto NON DEVE cambiare la modalità di consenso della chat.
- **FR-046**: Prima di chiudere la chat o l'app con il controllo remoto attivo, l'app DEVE chiedere conferma.
- **FR-047**: Se il controllo remoto non è disponibile per account, organizzazione o rete, l'app DEVE spiegarne il motivo senza interrompere la chat.

**Regole comuni**

- **FR-048**: Le nuove icone DEVONO essere icone standard del sistema o icone esistenti create da persone. NON DEVONO essere create icone personalizzate.
- **FR-049**: Tutte le nuove funzioni DEVONO essere utilizzabili da tastiera e descritte alle tecnologie assistive.
- **FR-050**: Il mancato funzionamento di una di queste funzioni NON DEVE impedire di leggere, scrivere e ricevere messaggi.

**Comandi e skill**

- **FR-051**: Quando il messaggio inizia con "/", la chat DEVE mostrare l'elenco di comandi, skill e altri strumenti richiamabili per nome in quella chat, compresi quelli personali, del progetto e dei plugin.
- **FR-052**: L'elenco DEVE rispecchiare ciò che Claude Code rende disponibile in quella chat e non un elenco fisso dell'app.
- **FR-053**: Ogni voce DEVE mostrare nome, descrizione e argomenti previsti, se noti, e la provenienza quando serve a distinguerla.
- **FR-054**: Il testo dopo "/" DEVE filtrare l'elenco per nome e descrizione, senza distinguere maiuscole e minuscole, dando precedenza ai nomi che iniziano con quel testo.
- **FR-055**: L'elenco DEVE essere utilizzabile con tastiera e puntatore. La scelta DEVE completare il testo senza inviarlo.
- **FR-056**: I comandi utilizzabili solo nel terminale DEVONO essere riconoscibili e offrire il passaggio al terminale incorporato.

### Key Entities

- **Modifica di un file**: percorso, tipo (nuovo o modificato), righe aggiunte e tolte, esito. Appartiene a un'azione della chat.
- **Attività della chat**: fase in corso, eventuale azione, momento di inizio.
- **Lettura dei limiti**: account, finestra (cinque ore o settimanale), percentuale usata, orario di azzeramento, momento della lettura.
- **Previsione**: finestra, uso previsto all'azzeramento o orario stimato di esaurimento, eventuale impennata. Deriva dalle letture e dalle ore attive.
- **Ore attive**: giorni e fascia oraria in cui l'utente lavora di solito con Claude.
- **Stato del contesto**: quantità usata, capienza, modello, ultima compattazione. Uno per chat.
- **Messaggi inviati**: elenco ordinato dei testi scritti dall'utente in una chat, più la bozza corrente.
- **Voce richiamabile**: nome, tipo (comando, skill o altro), descrizione, argomenti, provenienza, eventuale limitazione al terminale. L'elenco è proprio di ogni chat.
- **Collegamento remoto**: chat, stato (spento, in attivazione, attivo, interrotto), indirizzo.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Il 100% delle scritture e modifiche dirette di file di testo mostra un diff che corrisponde al cambiamento reale.
- **SC-002**: Nel 100% delle richieste di consenso per una modifica di testo, l'utente può vedere che cosa cambierà senza lasciare la chat.
- **SC-003**: L'indicatore di attesa appare entro 200 millisecondi dall'invio e scompare entro 500 millisecondi dalla fine della risposta.
- **SC-004**: Le percentuali dei limiti coincidono con quelle di Claude Code nello stesso momento, con uno scarto massimo di 1 punto.
- **SC-005**: L'utente capisce se i limiti basteranno guardando il riquadro, senza alcun clic, e raggiunge il dettaglio con un solo clic.
- **SC-006**: Con un consumo costante nelle ore attive e almeno due giornate attive di letture, l'esaurimento settimanale stimato si discosta da quello reale al massimo di 4 ore.
- **SC-007**: La percentuale di contesto coincide con quella di Claude Code sulla stessa conversazione, con uno scarto massimo di 2 punti.
- **SC-008**: Una chat di 500 messaggi con codice a colori e diff si apre entro 2 secondi e scorre senza blocchi superiori a 100 millisecondi.
- **SC-009**: L'utente richiama e invia di nuovo l'ultimo messaggio con due tasti.
- **SC-010** (rimandato con la storia 8): Il testo dettato è disponibile entro 2 secondi dalla fine della dettatura, e nessuna dettatura viene inviata senza un gesto dell'utente.
- **SC-011**: L'utente attiva il controllo remoto e apre la conversazione su un telefono già collegato al proprio account in meno di 30 secondi.
- **SC-012**: Un messaggio inviato da un altro dispositivo appare nella chat sul Mac entro 3 secondi, con una connessione normale.
- **SC-013**: L'elenco dei comandi appare entro 200 millisecondi da "/" e si aggiorna entro 100 millisecondi a ogni carattere, anche con 200 voci.
- **SC-014**: Il 100% delle voci che Claude Code comunica per una chat è raggiungibile dall'elenco.

## Assumptions

- Le regole della chat definite in `specs/001-in-app-chat` restano valide. Questa specifica ne modifica solo due punti: il controllo remoto impedisce la sospensione per inattività e aggiunge una conferma alla chiusura. La dettatura vocale resta fuori ambito.
- "Git diff alla scrittura" indica il diff di ogni modifica fatta da Claude nella chat. Fuori ambito: vista complessiva delle modifiche del progetto, storia dei file, confronto tra rami, commit e modifica dei file dal diff.
- "Voice mode" indica la dettatura dei messaggi, come in Claude Code. Le risposte lette ad alta voce sono fuori ambito.
- La dettatura richiede rete, microfono e accesso con un account Claude, come in Claude Code. La trascrizione non consuma i limiti. Senza questi requisiti la dettatura non è disponibile e non c'è un'alternativa sul Mac.
- Le prove con Claude Code 2.1.358 mostrano che la dettatura è riservata all'estensione ufficiale per VS Code. In questa versione l'app non mostra pulsanti per la dettatura e non chiede l'uso del microfono. Chi vuole può provare `/voice` nel terminale.
- "Come herdr power tools" riguarda il riquadro sempre visibile, la previsione, il ritmo uniforme e il grafico settimanale. Fuori ambito: altri agenti, altri computer, costi e ripartizione per progetto, modello o sessione.
- "In alto a sinistra" indica la parte alta della barra laterale dei progetti.
- I limiti riguardano l'account e non la singola chat. Comprendono quindi anche l'uso fatto fuori dall'app.
- "Scorrere le richieste in chat" con le frecce indica il richiamo dei messaggi già inviati nella casella di testo, come nel terminale, non lo spostamento della conversazione.
- Nell'elenco aperto da "/", "strumenti" indica tutto ciò che l'utente può richiamare per nome. Gli strumenti interni che Claude usa da solo, come lettura dei file o esecuzione di comandi, non compaiono.
- L'indicatore di attesa dice che Claude sta pensando, ma non mostra il contenuto del ragionamento.
- Il controllo remoto usa il servizio già offerto da Claude Code e i suoi requisiti: accesso con un account Claude con abbonamento, eventuale abilitazione dell'organizzazione, Mac acceso e app aperta. L'app non crea un servizio proprio.
- La documentazione di Claude Code non dice se il controllo remoto sia disponibile per le chat gestite da altre app. Va verificato all'inizio del piano. Se non lo fosse, la storia 9, i requisiti da FR-041 a FR-047 e i criteri SC-011 e SC-012 vengono rimandati a una versione successiva, senza pulsanti né soluzioni di riserva nell'app. Il resto della specifica non ne dipende.
- Queste funzioni riguardano la chat nell'app. Terminale, iTerm e terminale incorporato conservano l'interfaccia di Claude Code; il riquadro dei limiti resta visibile in ogni caso.
