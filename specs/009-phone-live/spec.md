# Feature Specification: Portale del telefono completo, in tempo reale e in scrittura

**Feature Branch**: nessuno, si lavora sul branch corrente

**Created**: 2026-12-31

**Status**: Draft

**Edizioni**: solo Mac, come il portale attuale (vedi Assumptions)

**Input**: User description: "visualizzazione completa di chats, file e GIT in tempo reale tramite connessione websocket o sse", poi "vorrei che non fosse solo in lettura, ma anche in scrittura"

> **Nota**: il portale nel browser e il requisito FR-028 (accesso solo in rete locale, WireGuard per il resto) sono sostituiti da `specs/010-ios-app`, che porta l'accesso in un'app per iPhone e iPad. I requisiti su viste e azioni restano validi per l'app.

## Contesto

"Consulta dal telefono" mostra in sola lettura progetti, chat, file e stato Git del Mac. Oggi ha tre limiti:

- **Non è in tempo reale.** Solo la chat aperta si aggiorna da sola, ogni quattro secondi e con i soli messaggi già salvati. Il resto cambia premendo "Aggiorna" o riaprendo la vista.
- **Non è completo.** Mancano la risposta mentre viene scritta, le richieste di Claude, i messaggi in coda, i comandi in background, i diagrammi e le parti lunghe di testi e file.
- **Non si può intervenire.** Se Claude aspetta un consenso, il lavoro resta fermo finché qualcuno non torna al Mac.

Con questa funzione chi è lontano dal Mac vede ciò che vedrebbe lì davanti, nello stesso momento, e può compiere le stesse azioni su chat, file e Git.

Scrivere cambia il rischio: chi controlla un telefono abilitato può far eseguire comandi sul Mac tramite Claude. Per questo l'indirizzo del portale resta raggiungibile solo dalla rete locale, da fuori casa si passa da WireGuard, che cifra il collegamento, e la scrittura si può togliere a ogni telefono.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Seguire una chat mentre Claude lavora (Priority: P1)

L'utente apre dal telefono una chat in corso sul Mac e vede crescere la risposta, le azioni con il loro esito e le eventuali richieste di Claude.

**Why this priority**: è il motivo principale per usare il portale, e da sola dà già valore.

**Independent Test**: avviare una chat nell'app del Mac, aprirla dal telefono e confrontare i due schermi mentre Claude risponde.

**Acceptance Scenarios**:

1. **Given** una chat aperta nell'app del Mac e sul telefono, **When** Claude scrive, **Then** il testo cresce anche sul telefono, senza premere nulla.
2. **Given** la stessa chat, **When** un'azione, un agente o un comando in background inizia o finisce, **Then** il telefono ne mostra lo stato e l'esito.
3. **Given** la stessa chat, **When** Claude chiede un consenso o fa una domanda, **Then** il telefono mostra il testo completo della richiesta e, se il telefono non può scrivere, avvisa che si risponde sul Mac.
4. **Given** la stessa chat, **When** sul Mac si scrive un messaggio mentre Claude lavora, **Then** il telefono lo mostra in coda finché Claude non lo legge.
5. **Given** una chat condotta fuori dall'app, per esempio nel Terminale, **When** un messaggio viene salvato, **Then** compare sul telefono intero, non parola per parola.
6. **Given** l'utente che ha fatto scorrere la chat verso l'alto, **When** arrivano novità, **Then** il testo che sta leggendo non si sposta.

---

### User Story 2 - Fidarsi di ciò che si vede (Priority: P1)

L'utente sa sempre se i dati sono attuali. Quando il telefono si blocca, cambia rete o perde il segnale, al ritorno la pagina si rimette in pari da sola.

**Why this priority**: senza questa garanzia il tempo reale inganna, perché una pagina ferma sembra una situazione tranquilla. Riguarda tutte le altre storie.

**Independent Test**: bloccare il telefono durante una risposta, sbloccarlo dopo alcuni minuti e verificare che nulla manchi o sia ripetuto.

**Acceptance Scenarios**:

1. **Given** una vista aperta, **When** il collegamento si interrompe, **Then** la pagina lo dice, lascia visibili gli ultimi dati e ne indica l'ora.
2. **Given** il collegamento interrotto, **When** torna la rete, **Then** la vista si aggiorna da sola, senza ricaricare la pagina e senza perdere la posizione.
3. **Given** il telefono bloccato o su un'altra app, **When** l'utente torna alla pagina, **Then** vede lo stato attuale, senza parti mancanti o doppie.
4. **Given** ClaudeCollection chiusa sul Mac, **When** viene riaperta sulla stessa rete, **Then** il telefono si ricollega senza un nuovo codice QR.
5. **Given** un telefono collegato con la pagina aperta, **When** viene revocato sul Mac, **Then** smette subito di ricevere novità e la pagina ne spiega il motivo.

---

### User Story 3 - Controllare quali telefoni possono scrivere (Priority: P1)

Un telefono collegato può leggere e scrivere da subito. Dal Mac l'utente può lasciargli la sola lettura o revocarlo.

**Why this priority**: accompagna ogni azione dal telefono. Senza, un telefono perso o prestato manterrebbe il controllo del Mac.

**Independent Test**: collegare due telefoni, togliere la scrittura a uno solo e provare la stessa azione da entrambi.

**Acceptance Scenarios**:

1. **Given** l'utente che collega un telefono, **When** il Mac mostra il codice QR, **Then** spiega che quel telefono potrà anche scrivere e comandare Claude.
2. **Given** un telefono appena collegato, **When** apre il portale, **Then** può leggere e scrivere senza altri passaggi.
3. **Given** telefoni collegati prima di questa funzione, **When** l'app viene aggiornata, **Then** possono scrivere anche loro e il Mac lo segnala una volta, con la possibilità di toglierlo.
4. **Given** un telefono che può scrivere, **When** l'utente gli toglie la scrittura, **Then** ogni azione successiva viene rifiutata, anche a pagina aperta, e la lettura continua.
5. **Given** il telefono fuori casa con WireGuard attivo, **When** l'utente apre il portale, **Then** legge e scrive come in casa; con WireGuard spento il Mac non è raggiungibile.

---

### User Story 4 - Rispondere e scrivere a Claude (Priority: P1)

Dal telefono l'utente dà o nega un consenso, risponde a una domanda, scrive un messaggio, interrompe Claude o inizia una nuova chat.

**Why this priority**: sblocca il lavoro fermo in attesa di una risposta, che è il caso più utile lontano dal Mac.

**Independent Test**: avviare sul Mac un lavoro che chiede un consenso, darlo dal telefono, poi scrivere un messaggio e interrompere la risposta.

**Acceptance Scenarios**:

1. **Given** una richiesta di consenso, **When** l'utente la apre dal telefono, **Then** ne vede il contenuto intero, comprese le differenze dei file, prima di poter consentire o negare.
2. **Given** la stessa richiesta mostrata su Mac e telefono, **When** si risponde da uno dei due, **Then** sparisce dall'altro e vale solo la prima risposta.
3. **Given** una chat, **When** l'utente invia un messaggio dal telefono, **Then** compare su entrambi gli schermi una volta sola; se Claude sta lavorando resta in coda, come sul Mac.
4. **Given** Claude al lavoro, **When** l'utente preme "Interrompi", **Then** Claude si ferma e i messaggi in coda restano in attesa.
5. **Given** un progetto già considerato attendibile, **When** l'utente inizia una nuova chat o ne riprende una salvata, **Then** questa si apre anche nell'app del Mac.
6. **Given** un messaggio inviato mentre cade la rete, **When** il collegamento torna, **Then** la pagina dice se è arrivato e, se non lo è, lo lascia nel campo di testo.

---

### User Story 5 - Leggere una conversazione per intero (Priority: P2)

L'utente legge dal telefono tutto ciò che la conversazione contiene, senza dover tornare al Mac per un diagramma, un risultato lungo o l'output di un comando.

**Why this priority**: rende il portale completo, ma serve meno del seguire il lavoro in corso.

**Independent Test**: aprire sul telefono una chat salvata che contiene ogni tipo di contenuto e confrontarla con il Mac, elemento per elemento.

**Acceptance Scenarios**:

1. **Given** una risposta con un diagramma, **When** la si apre sul telefono, **Then** si vede il disegno e si può passare al codice, come sul Mac.
2. **Given** un risultato più lungo della parte mostrata, **When** l'utente chiede il resto, **Then** lo riceve fino alla fine.
3. **Given** un comando in background, **When** l'utente lo apre, **Then** ne legge l'output, che cresce finché il comando è in corso.
4. **Given** un agente, **When** l'utente lo apre, **Then** ne segue la conversazione in tempo reale.
5. **Given** una chat molto lunga, **When** l'utente risale, **Then** può arrivare al primo messaggio.
6. **Given** un contenuto che per sicurezza non si apre sul telefono, **When** l'utente lo incontra, **Then** la pagina dice che cos'è e che si apre sul Mac.

---

### User Story 6 - Seguire e leggere i file (Priority: P2)

Nella vista File l'utente vede comparire, cambiare e sparire i file mentre Claude lavora, e legge per intero quelli di testo, anche grandi.

**Why this priority**: permette di controllare il risultato, non solo il racconto che ne fa la chat.

**Independent Test**: con la vista File aperta sul telefono, creare, modificare, rinominare ed eliminare un file sul Mac; poi aprire un file di testo di 5 MB e arrivare all'ultima riga.

**Acceptance Scenarios**:

1. **Given** una cartella aperta sul telefono, **When** un suo file viene creato, rinominato o eliminato, **Then** l'elenco cambia, mantenendo cartelle aperte e posizione.
2. **Given** un file aperto, **When** viene modificato sul Mac, **Then** il contenuto si aggiorna senza tornare all'inizio.
3. **Given** un file aperto, **When** viene eliminato, **Then** la pagina lo dice, senza mostrare come attuale il vecchio contenuto.
4. **Given** un file di testo grande, **When** l'utente lo scorre, **Then** ne riceve le parti successive fino alla fine.
5. **Given** una ricerca in corso, **When** nasce un file che corrisponde, **Then** compare tra i risultati.
6. **Given** un file nascosto, **When** cambia, **Then** il telefono non ne riceve né il nome né il contenuto.

---

### User Story 7 - Gestire i file (Priority: P2)

Dal telefono l'utente crea, rinomina, duplica, sposta e mette nel Cestino file e cartelle del progetto.

**Why this priority**: completa la vista File, ma i contenuti si cambiano di solito chiedendolo a Claude.

**Independent Test**: dal telefono creare una cartella, spostarci un file, rinominarlo e metterlo nel Cestino, controllando ogni passo nel Finder.

**Acceptance Scenarios**:

1. **Given** una cartella, **When** l'utente crea, duplica o sposta un elemento con un nome già usato, **Then** nulla viene sovrascritto e il nuovo elemento riceve un nome libero.
2. **Given** un file, **When** l'utente lo elimina e conferma, **Then** finisce nel Cestino del Mac, da cui si può recuperare.
3. **Given** un file cambiato o sparito nel frattempo sul Mac, **When** l'utente prova a rinominarlo, spostarlo o eliminarlo, **Then** l'azione viene fermata e la pagina mostra la situazione attuale.
4. **Given** una destinazione nascosta o fuori dal progetto, **When** arriva una richiesta di scrittura, **Then** il Mac la rifiuta.

---

### User Story 8 - Seguire lo stato Git, inviare e ricevere commit (Priority: P2)

Nella vista Git l'utente vede aggiornarsi modifiche, commit e branch, anche se il cambiamento viene da Claude, dal Terminale o da un altro programma, e può leggere ogni differenza. Con i pulsanti già presenti sul Mac invia (push) e riceve (pull) i commit.

**Why this priority**: mostra che cosa è stato cambiato e salvato, ma cambia meno spesso di una chat.

**Independent Test**: con la vista Git aperta sul telefono, modificare un file, fare un commit e cambiare branch dal Terminale del Mac.

**Acceptance Scenarios**:

1. **Given** la vista Git aperta, **When** un file del repository cambia, **Then** si aggiornano elenco e numero delle modifiche non ancora in un commit.
2. **Given** la vista Git aperta, **When** nasce un commit o cambia il branch corrente, **Then** grafo e intestazione si aggiornano, mantenendo la posizione.
3. **Given** le differenze di un file non ancora in un commit, **When** il file cambia di nuovo, **Then** le differenze mostrate si aggiornano.
4. **Given** un commit con più branch e tag di quanti ne stiano nella riga, **When** l'utente lo apre, **Then** li vede tutti.
5. **Given** nuovi commit sul server remoto non ancora scaricati, **When** la vista è aperta, **Then** non compaiono finché l'utente non avvia push o pull, perché seguire la vista non contatta il server.
6. **Given** commit da inviare o da ricevere, **When** l'utente avvia push o pull e conferma branch e destinazione, **Then** ne vede avanzamento ed esito, come sul Mac.
7. **Given** un pull che richiederebbe di unire modifiche divergenti, **When** l'utente lo avvia, **Then** non cambia nulla e la pagina ne spiega il motivo.

---

### User Story 9 - Capire quale progetto guardare (Priority: P3)

Negli elenchi di progetti e chat l'utente vede dove Claude lavora, dove aspetta una risposta e quali chat sono nuove.

**Why this priority**: aiuta a scegliere che cosa aprire, ma ha valore solo se le viste aperte funzionano già.

**Independent Test**: tenere aperto l'elenco sul telefono, avviare e concludere una chat sul Mac.

**Acceptance Scenarios**:

1. **Given** l'elenco dei progetti, **When** una chat dell'app inizia a lavorare, finisce o aspetta una risposta, **Then** il segno accanto al progetto cambia da solo.
2. **Given** l'elenco delle chat di un progetto, **When** ne nasce una o cambia titolo, **Then** l'elenco si aggiorna mantenendo posizione e filtro.
3. **Given** i limiti dell'abbonamento in vista, **When** il Mac ne riceve una nuova lettura, **Then** compaiono i nuovi valori.

### Edge Cases

- **Molti cambiamenti insieme**, come un cambio di branch o un'installazione di dipendenze: si mostra il risultato finale, senza inviare ogni passaggio e senza rallentare il Mac.
- **Azione ripetuta**, per un doppio tocco o un nuovo tentativo dopo un'interruzione: viene eseguita una volta sola.
- **Azione avviata senza collegamento**: viene rifiutata subito, mai eseguita più tardi all'insaputa dell'utente.
- **Due dispositivi agiscono insieme**: vale l'ordine di arrivo sul Mac; chi arriva dopo vede il nuovo stato e il motivo del rifiuto.
- **Chat in uso nel Terminale**: prima di scriverci dal telefono la pagina avverte che due programmi userebbero la stessa conversazione.
- **Cartella non ancora attendibile per Claude**: la conferma si dà sul Mac; la pagina lo dice.
- **Telefono perso**: la revoca sul Mac ferma lettura e scrittura; ciò che Claude sta già facendo continua e si interrompe dal Mac.
- **Rete lenta**: se le novità arrivano più in fretta di quanto il telefono le riceva, quelle superate si saltano; il ritardo non si accumula.
- **Più telefoni o più schede**: ciascuno segue la propria vista, senza cambiare quella degli altri né quella del Mac.
- **Riassunto della conversazione** o messaggi tolti: la chat torna uguale a quella del Mac.
- **Chat appena creata**, non ancora salvata: si può aprire dal telefono appena esiste sul Mac.
- **Progetto rinominato, spostato o tolto dall'elenco**: la pagina lo dice e riporta ai progetti.
- **File modificato mentre lo si legge a parti**: non si mescolano parti della vecchia e della nuova versione.
- **File non di testo** o troppo grande: la pagina ne mostra nome, tipo e dimensione e dice che si apre sul Mac.
- **Cartella senza repository** o Git non disponibile: la vista lo spiega e si aggiorna se il repository viene creato.
- **Mac in stop o su un'altra rete**: la pagina risulta non collegata e riprova con pause crescenti.
- **Cambiamenti non sorvegliabili**, per esempio su un disco di rete: la vista resta usabile con "Aggiorna" e dice che non è in tempo reale.

## Requirements *(mandatory)*

### Functional Requirements

**Chat**

- **FR-001**: Il portale DEVE mostrare il testo delle risposte mentre viene scritto, per le chat aperte nell'app del Mac.
- **FR-002**: Il portale DEVE mostrare inizio, stato ed esito di azioni, agenti e comandi in background della chat in vista.
- **FR-003**: Il portale DEVE mostrare il testo completo di consensi e domande in attesa, con l'indicazione che si risponde sul Mac se il telefono non può scrivere, e toglierli appena hanno risposta.
- **FR-004**: Il portale DEVE mostrare i messaggi in coda, il modello in uso, la modalità di consenso e lo spazio occupato nel contesto, quando il Mac li conosce.
- **FR-005**: Il portale DEVE mostrare i messaggi delle chat condotte fuori dall'app appena vengono salvati.
- **FR-006**: Ogni tipo di contenuto che il Mac mostra in una conversazione DEVE essere visibile sul telefono, compresi diagrammi, disegni, output dei comandi e conversazioni degli agenti. Fa eccezione FR-008.
- **FR-007**: Testi, risultati e conversazioni più lunghi della parte mostrata DEVONO potersi leggere fino alla fine, chiedendo il resto. Nessun taglio DEVE avvenire senza dirlo.
- **FR-008**: Le pagine HTML scritte da Claude NON DEVONO essere eseguite sul telefono: se ne mostra il codice. Le immagini su internet si caricano solo dopo un tocco dell'utente che ne vede l'indirizzo.

**File**

- **FR-009**: La vista File DEVE seguire creazione, modifica, cambio di nome ed eliminazione dei file nelle cartelle aperte e nei risultati della ricerca.
- **FR-010**: Un file aperto DEVE aggiornarsi quando cambia sul Mac.
- **FR-011**: I file di testo fino a 20 MB DEVONO potersi leggere per intero, a parti. Le immagini restano visibili con i limiti di oggi.
- **FR-012**: File nascosti e collegamenti che portano fuori dal progetto NON DEVONO comparire, nemmeno nelle novità.

**Git**

- **FR-013**: La vista Git DEVE seguire modifiche, commit, branch, tag, distanza dal branch remoto e operazioni in corso, da qualunque programma provengano.
- **FR-014**: Il portale DEVE permettere di leggere tutta la cronologia, tutti i branch e tag di un commit e le differenze di ogni file mostrate dal Mac.
- **FR-015**: Seguire lo stato Git NON DEVE modificare il repository, interferire con altri comandi Git né contattare la rete.

**Elenchi e limiti**

- **FR-016**: Gli elenchi di progetti e chat DEVONO aggiornare da soli attività, conteggi, titoli, date e nuove voci.
- **FR-017**: I limiti DEVONO aggiornarsi a ogni nuova lettura del Mac. Mentre un iPhone ha l'app aperta il Mac li legge come quando è in primo piano, al massimo ogni 5 minuti (modificato il 2027-01-02: prima restavano fermi finché non si tornava al Mac). La lettura non consuma l'abbonamento.

**Collegamento**

- **FR-018**: Le novità DEVONO arrivare per iniziativa del Mac, su un collegamento che resta aperto, senza che la pagina le chieda a intervalli.
- **FR-019**: La pagina DEVE mostrare uno tra questi stati: in tempo reale, in riconnessione, non collegato. Fuori dal tempo reale DEVE indicare l'ora degli ultimi dati.
- **FR-020**: Dopo un'interruzione la pagina DEVE ricollegarsi da sola e tornare uguale allo stato del Mac, senza parti mancanti o doppie.
- **FR-021**: Gli aggiornamenti DEVONO conservare posizione, cartelle aperte, filtri e sezioni aperte dall'utente.
- **FR-022**: "Aggiorna" DEVE restare disponibile e funzionare anche quando il tempo reale non è attivo.
- **FR-023**: Il Mac DEVE inviare a ciascun telefono solo le novità della vista aperta e degli elenchi, e smettere quando la pagina è chiusa o nascosta.

**Sicurezza e consumi**

- **FR-024**: Le novità DEVONO arrivare solo ai telefoni collegati. Revoca e disattivazione DEVONO interromperle subito, anche a pagina aperta.
- **FR-025**: Un telefono senza permesso di scrittura DEVE restare in sola lettura. Il controllo DEVE avvenire sul Mac, non solo nascondendo i pulsanti.
- **FR-026**: Seguire una vista NON DEVE consumare l'abbonamento Claude, né cambiare ciò che è aperto o selezionato sul Mac.

**Permesso di scrittura**

- **FR-027**: La scrittura DEVE essere attiva per ogni telefono collegato, compresi quelli già collegati, che il Mac segnala una volta. DEVE potersi togliere e ridare dal Mac, telefono per telefono, con effetto immediato.
- **FR-028**: Il portale DEVE essere raggiungibile solo all'indirizzo del Mac nella rete locale in cui è stato attivato, mai direttamente da internet. Da fuori casa il collegamento DEVE passare da WireGuard, che lo cifra. L'app NON aggiunge una cifratura propria e DEVE dirlo a chi attiva il portale.
- **FR-029**: Le azioni DEVONO essere accettate solo dalla pagina del portale: un altro sito aperto sul telefono NON DEVE poterle provocare.
- **FR-030**: Ogni azione DEVE essere eseguita al massimo una volta e la pagina DEVE mostrarne l'esito: riuscita, rifiutata con il motivo, non arrivata oppure, se l'app del Mac si è chiusa mentre la eseguiva, da controllare.

**Scrittura nelle chat**

- **FR-031**: Un telefono abilitato DEVE poter inviare messaggi, togliere o inviare subito quelli in coda, interrompere Claude, iniziare una chat, riprenderne una salvata e rinominarla.
- **FR-032**: Un telefono abilitato DEVE poter rispondere a consensi e domande con le stesse scelte del Mac, dopo averne potuto leggere il contenuto intero.
- **FR-033**: Un telefono abilitato DEVE poter cambiare modello e modalità di consenso, compresa quella automatica (auto mode), e fermare un comando in background. NON DEVE poter attivare l'accesso completo, che salta tutti i consensi: il Mac DEVE rifiutarlo anche se la richiesta non parte dai pulsanti della pagina.
- **FR-034**: Le chat avviate o riprese dal telefono DEVONO essere le stesse dell'app del Mac: mai due processi sulla stessa conversazione per iniziativa dell'app.

**Scrittura su file e Git**

- **FR-035**: Un telefono abilitato DEVE poter creare, rinominare, duplicare, spostare e mettere nel Cestino file e cartelle, solo dentro il progetto e mai su elementi nascosti o sulla cartella stessa del progetto.
- **FR-036**: Le azioni sui file NON DEVONO sovrascrivere nulla né eliminare in modo definitivo. L'eliminazione DEVE chiedere conferma.
- **FR-037**: Un telefono abilitato DEVE poter avviare push e pull con le stesse regole del Mac: mai forzati, e pull solo se non serve unire modifiche. Entrambi DEVONO chiedere conferma.

### Key Entities

- **Vista seguita**: ciò che un telefono ha davanti (elenco, chat, agente, comando, cartella, file o stato Git) e di cui riceve le novità.
- **Novità**: un cambiamento della vista seguita. Applicate in ordine, le novità danno lo stesso contenuto che si avrebbe riaprendo la vista.
- **Stato del collegamento**: in tempo reale, in riconnessione o non collegato, con l'ora degli ultimi dati.
- **Telefono collegato**: il dispositivo autorizzato con il codice QR, revocabile dal Mac, con il permesso di sola lettura o anche di scrittura.
- **Azione**: una richiesta di scrittura partita da un telefono, riconoscibile se ripetuta, con un solo esito.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Sul Wi-Fi di casa il testo di una risposta compare sul telefono entro 1 secondo da quando compare sul Mac, nel 95% dei casi; da fuori casa, con una normale rete mobile, entro 2 secondi.
- **SC-002**: Sul Wi-Fi di casa una modifica ai file compare entro 2 secondi e un cambiamento Git entro 3.
- **SC-003**: Al ritorno sulla pagina, o al ritorno della rete, la vista è di nuovo attuale entro 3 secondi.
- **SC-004**: Dopo 20 interruzioni di seguito durante una risposta, la chat sul telefono è identica a quella del Mac, senza messaggi mancanti o doppi.
- **SC-005**: Un collegamento perso viene segnalato entro 15 secondi.
- **SC-006**: Dopo la revoca il telefono non riceve più nulla entro 1 secondo.
- **SC-007**: Con una vista aperta e nessun cambiamento, un'ora di collegamento usa meno di 1 MB di dati e il Mac non mostra un lavoro continuo.
- **SC-008**: In una chat di prova con tutti i tipi di contenuto, ognuno è leggibile sul telefono; solo le pagine HTML compaiono come codice.
- **SC-009**: Di un file di testo di 20 MB si vede l'inizio entro 2 secondi sul Wi-Fi di casa e si può raggiungere l'ultima riga.
- **SC-010**: Per seguire una risposta completa, una modifica ai file e un commit, l'utente non preme mai "Aggiorna".
- **SC-011**: Una risposta a un consenso o un messaggio inviato dal telefono ha effetto sul Mac entro 1 secondo sul Wi-Fi di casa ed entro 2 da rete mobile, nel 95% dei casi.
- **SC-012**: Su 50 azioni inviate con interruzioni di rete provocate, nessuna viene eseguita due volte e di ognuna si conosce l'esito.
- **SC-013**: Ogni azione tentata da un telefono in sola lettura o revocato viene rifiutata, come ogni tentativo di attivare l'accesso completo dal telefono.
- **SC-014**: Dalla pagina del progetto l'utente risponde a una richiesta di Claude in meno di 15 secondi.

## Assumptions

- **Tecnica del collegamento**: l'utente indica WebSocket o SSE. Entrambe soddisfano i requisiti, SSE affiancata da normali richieste per le azioni; la scelta si fa nel piano.
- **La scrittura riguarda le azioni che l'app del Mac già offre** su chat, file e Git. Restano fuori, perché mancano anche sul Mac, la modifica diretta del testo di un file e i comandi Git come commit e cambio di branch: si chiedono a Claude nella chat.
- Restano solo sul Mac: impostazioni, creazione, spostamento ed eliminazione di progetti, terminale, allegati e collegamento di nuovi telefoni.
- **Ordine di lavoro**: prima la lettura in tempo reale (storie 1 e 2), poi il permesso (storia 3), infine le azioni. Nessuna azione va pubblicata prima della storia 3.
- **I messaggi inviati dal telefono consumano l'abbonamento Claude**, come quelli scritti sul Mac.
- **I file nascosti restano esclusi**, in lettura e in scrittura, anche se il Mac può mostrarli, perché spesso contengono password e chiavi.
- **Solo Mac**: il portale oggi non esiste su Windows, e la differenza è già elencata nel `README.md`. Portarlo su Windows è un lavoro a sé; le regole nuove vanno comunque scritte, dove possibile, nella logica condivisa.
- Notifiche a pagina chiusa e uso senza rete sono fuori: a pagina chiusa non arriva nulla.
- **La cifratura è affidata a WireGuard**, già in uso: niente certificati da installare sul telefono. In casa, senza WireGuard, protegge il traffico solo la password del Wi-Fi: chi è già su quella rete potrebbe intercettarlo e copiare la chiave di un telefono. È un rischio accettato; chi vuole evitarlo tiene WireGuard attivo anche in casa.
- Restano validi il codice QR e la revoca.
- Il Mac è acceso, connesso e con ClaudeCollection aperta.
- La sorveglianza dei file (`specs/008-live-files`) e la vista Git (`specs/004-git-view`) sono la base da riusare. Oggi la vista Git del Mac non segue da sola i cambiamenti fatti da altri programmi: qui è richiesto solo per il portale.
