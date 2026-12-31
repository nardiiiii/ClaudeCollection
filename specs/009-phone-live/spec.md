# Feature Specification: Portale del telefono in tempo reale

**Feature Branch**: nessuno, si lavora nella copia di prova

**Created**: 2026-12-31

**Status**: Draft

**Input**: User description: "implementa la lettura della chat, dei file e stato GIT in tempo reale nel portale web pwa, idealmente con una connessione web socket, ma proponimo opzioni migliori"

## Contesto

Il portale mostra sul telefono i progetti, le chat, i file e lo stato Git del Mac, in sola lettura. Oggi solo la chat aperta si aggiorna da sola, ogni quattro secondi e a blocchi; il resto cambia quando si preme "Aggiorna" o si riapre la pagina. Chi segue Claude da fuori casa non sa quindi se ciò che vede è attuale.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Seguire una chat mentre Claude lavora (Priority: P1)

L'utente apre dal telefono una chat in corso sul Mac e vede comparire la risposta mentre viene scritta, le azioni con il loro esito e l'eventuale attesa di una sua risposta.

**Why this priority**: è il motivo principale per usare il portale fuori casa, e da sola dà già valore.

**Independent Test**: avviare una chat sul Mac, aprirla dal telefono e confrontare i due schermi mentre Claude risponde.

**Acceptance Scenarios**:

1. **Given** una chat aperta nell'app del Mac e mostrata sul telefono, **When** Claude scrive, **Then** il testo cresce anche sul telefono, senza premere nulla.
2. **Given** la stessa chat, **When** un'azione inizia o finisce, **Then** il telefono ne mostra lo stato e l'esito.
3. **Given** la stessa chat, **When** Claude chiede un consenso o fa una domanda, **Then** il telefono segnala che aspetta una risposta e che va data sul Mac.
4. **Given** una chat condotta fuori dall'app, per esempio nel Terminale, **When** un nuovo messaggio viene salvato, **Then** compare sul telefono intero, non parola per parola.
5. **Given** l'utente che ha fatto scorrere la chat verso l'alto, **When** arrivano novità, **Then** il testo che sta leggendo non si sposta.

---

### User Story 2 - Fidarsi di ciò che si vede (Priority: P1)

L'utente capisce sempre se i dati sono attuali. Quando il telefono si blocca, cambia rete o perde il segnale, al ritorno la pagina si rimette in pari da sola.

**Why this priority**: senza questa garanzia il tempo reale inganna, perché una pagina ferma sembra una situazione tranquilla. Riguarda tutte le altre storie.

**Independent Test**: bloccare il telefono durante una risposta, sbloccarlo dopo alcuni minuti e verificare che nulla manchi o sia ripetuto.

**Acceptance Scenarios**:

1. **Given** una vista aperta, **When** il collegamento si interrompe, **Then** la pagina lo dice, lascia visibili gli ultimi dati e indica di quando sono.
2. **Given** il collegamento interrotto, **When** torna la rete, **Then** la vista si aggiorna da sola, senza ricaricare la pagina e senza perdere la posizione.
3. **Given** il telefono bloccato o su un'altra app, **When** l'utente torna alla pagina, **Then** vede lo stato attuale, senza messaggi mancanti o doppi.
4. **Given** ClaudeCollection chiusa sul Mac, **When** viene riaperta sulla stessa rete, **Then** il telefono si ricollega senza un nuovo codice QR.
5. **Given** un telefono collegato, **When** viene revocato sul Mac, **Then** smette subito di ricevere novità e la pagina spiega il motivo.

---

### User Story 3 - Vedere i progetti attivi (Priority: P2)

Nell'elenco dei progetti e delle chat l'utente vede dove Claude lavora, dove aspetta una risposta e quali chat sono nuove.

**Why this priority**: indica quale chat aprire, ma richiede che seguire una chat funzioni già.

**Independent Test**: tenere aperto l'elenco sul telefono, avviare e concludere una chat sul Mac.

**Acceptance Scenarios**:

1. **Given** l'elenco dei progetti sul telefono, **When** una chat dell'app inizia a lavorare, finisce o aspetta una risposta, **Then** il segno accanto al progetto cambia da solo.
2. **Given** l'elenco delle chat di un progetto, **When** ne nasce una nuova o cambia titolo, **Then** l'elenco si aggiorna mantenendo posizione e filtro.
3. **Given** i limiti dell'abbonamento in vista, **When** il Mac ne riceve una nuova lettura, **Then** compaiono i nuovi valori.

---

### User Story 4 - Vedere i file che cambiano (Priority: P2)

Nella vista File l'utente vede comparire, sparire e cambiare i file mentre Claude lavora. Se ha un file aperto, ne vede il contenuto aggiornato.

**Why this priority**: permette di controllare il risultato, non solo il racconto che ne fa la chat.

**Independent Test**: con la vista File aperta sul telefono, creare, modificare ed eliminare un file sul Mac.

**Acceptance Scenarios**:

1. **Given** una cartella aperta sul telefono, **When** un suo file viene creato, rinominato o eliminato, **Then** l'elenco cambia, mantenendo cartelle aperte e posizione.
2. **Given** un file di testo aperto, **When** viene modificato sul Mac, **Then** il contenuto si aggiorna senza tornare all'inizio.
3. **Given** un file aperto, **When** viene eliminato, **Then** la pagina lo dice, senza mostrare come attuale il vecchio contenuto.
4. **Given** un file nascosto, **When** cambia, **Then** il telefono non ne riceve né il nome né il contenuto.

---

### User Story 5 - Vedere lo stato Git attuale (Priority: P3)

Nella vista Git l'utente vede aggiornarsi modifiche non salvate, commit e branch, anche se il cambiamento viene da Claude, dal Terminale o da un altro programma.

**Why this priority**: completa il controllo del lavoro, ma cambia meno spesso di chat e file.

**Independent Test**: con la vista Git aperta sul telefono, modificare un file, fare un commit e cambiare branch sul Mac.

**Acceptance Scenarios**:

1. **Given** la vista Git aperta, **When** un file del repository cambia, **Then** si aggiornano l'elenco e il numero delle modifiche non salvate.
2. **Given** la vista Git aperta, **When** viene creato un commit o cambia il branch corrente, **Then** grafo e intestazione si aggiornano, mantenendo la posizione.
3. **Given** le differenze di un file non ancora salvato, **When** il file cambia di nuovo, **Then** le differenze mostrate si aggiornano.
4. **Given** nuovi commit sul server remoto non ancora scaricati, **When** la vista è aperta, **Then** non compaiono: il portale non contatta il server.

### Edge Cases

- **Molti cambiamenti insieme**, come un cambio di branch o un'installazione di dipendenze: si mostra il risultato finale, senza inviare ogni passaggio e senza rallentare il Mac.
- **Rete lenta**: se le novità arrivano più in fretta di quanto il telefono le riceva, quelle superate si saltano; non si accumula ritardo.
- **Chat molto lunga**: si riceve solo ciò che cambia, non l'intera conversazione.
- **Più telefoni o più schede**: ciascuno segue la propria vista, senza cambiare quella degli altri né quella del Mac.
- **Riassunto della conversazione** o messaggi tolti: la chat torna uguale a quella del Mac.
- **Progetto rinominato, spostato o tolto dall'elenco**: la pagina lo dice e riporta ai progetti.
- **Mac in stop o su un'altra rete**: la pagina risulta non collegata e continua a riprovare con pause crescenti.
- **Il controllo dei cambiamenti non è possibile**, per esempio su un disco di rete: la vista resta usabile con "Aggiorna" e dice che non è in tempo reale.

## Requirements *(mandatory)*

### Functional Requirements

**Chat**

- **FR-001**: Il portale DEVE mostrare il testo delle risposte mentre viene scritto, per le chat aperte nell'app del Mac.
- **FR-002**: Il portale DEVE mostrare inizio, stato ed esito delle azioni, degli agenti e dei comandi in background della chat in vista.
- **FR-003**: Il portale DEVE mostrare quando Claude aspetta una risposta, con il testo della richiesta e l'indicazione che si risponde sul Mac.
- **FR-004**: Il portale DEVE mostrare i messaggi delle chat condotte fuori dall'app appena vengono salvati.

**Elenchi e limiti**

- **FR-005**: Gli elenchi di progetti e chat DEVONO aggiornare da soli attività, conteggi, titoli, date e nuove voci.
- **FR-006**: I limiti DEVONO aggiornarsi a ogni nuova lettura del Mac. Il portale NON DEVE provocare letture in più.

**File**

- **FR-007**: La vista File DEVE seguire creazione, modifica, cambio di nome ed eliminazione dei file nelle cartelle aperte.
- **FR-008**: Un file aperto DEVE aggiornarsi quando cambia sul Mac, con gli stessi limiti di tipo e dimensione di oggi.
- **FR-009**: File nascosti e collegamenti che portano fuori dal progetto NON DEVONO comparire nemmeno nelle novità.

**Git**

- **FR-010**: La vista Git DEVE seguire modifiche non salvate, commit, branch e operazioni in corso, da qualunque programma provengano.
- **FR-011**: Seguire lo stato Git NON DEVE modificare il repository, interferire con altri comandi Git né contattare la rete.

**Collegamento**

- **FR-012**: La pagina DEVE mostrare uno tra questi stati: in tempo reale, in riconnessione, non collegato. Fuori dal tempo reale DEVE indicare l'ora degli ultimi dati.
- **FR-013**: Dopo un'interruzione la pagina DEVE ricollegarsi da sola e tornare uguale allo stato del Mac, senza parti mancanti o doppie.
- **FR-014**: Gli aggiornamenti DEVONO conservare posizione, cartelle aperte, filtri e sezioni aperte dall'utente.
- **FR-015**: "Aggiorna" DEVE restare disponibile e funzionare anche quando il tempo reale non è attivo.
- **FR-016**: Il Mac DEVE inviare a ciascun telefono solo le novità della vista aperta e degli elenchi, e smettere quando la pagina è chiusa o nascosta.

**Sicurezza e consumi**

- **FR-017**: Le novità DEVONO arrivare solo ai telefoni collegati. Revoca e disattivazione DEVONO interromperle subito, anche a pagina aperta.
- **FR-018**: Il portale DEVE restare in sola lettura: il tempo reale non aggiunge alcun modo di scrivere, consentire azioni o comandare Claude.
- **FR-019**: Seguire una vista NON DEVE consumare l'abbonamento Claude, né cambiare ciò che è aperto o selezionato sul Mac.

### Key Entities

- **Vista seguita**: ciò che un telefono ha davanti (elenco, chat, cartella, file o stato Git) e di cui riceve le novità.
- **Novità**: un cambiamento della vista seguita. Applicate in ordine, le novità danno lo stesso contenuto che si avrebbe riaprendo la vista.
- **Stato del collegamento**: in tempo reale, in riconnessione o non collegato, con l'ora degli ultimi dati.
- **Telefono collegato**: il dispositivo già autorizzato con il codice QR, revocabile dal Mac.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Sul Wi-Fi di casa il testo di una risposta compare sul telefono entro 1 secondo da quando compare sul Mac, nel 95% dei casi; da fuori casa, con una rete mobile normale, entro 2 secondi.
- **SC-002**: Una modifica ai file compare entro 2 secondi e un cambiamento Git entro 3 secondi, sul Wi-Fi di casa.
- **SC-003**: Al ritorno sulla pagina, o al ritorno della rete, la vista è di nuovo attuale entro 3 secondi.
- **SC-004**: In 20 interruzioni di seguito durante una risposta, la chat sul telefono è alla fine identica a quella del Mac, senza messaggi mancanti o doppi.
- **SC-005**: Un collegamento perso viene segnalato entro 15 secondi.
- **SC-006**: Dopo la revoca il telefono non riceve più nulla entro 1 secondo.
- **SC-007**: Con una vista aperta e nessun cambiamento, un'ora di collegamento usa meno di 1 MB di dati e il Mac non mostra un lavoro continuo.
- **SC-008**: Per seguire una risposta completa, una modifica ai file e un commit, l'utente non preme mai "Aggiorna".

## Assumptions

- L'input indica WebSocket come preferenza, non come vincolo, e chiede alternative: il mezzo di trasmissione si sceglie nel piano, in base a questi requisiti.
- "PWA" indica la pagina aperta dall'icona sulla schermata Home. L'uso senza rete e le notifiche ad app chiusa sono fuori da questa funzione: a pagina chiusa non arriva nulla.
- La scrittura dal telefono (messaggi, consensi, push) è fuori e avrà una specifica propria.
- Il collegamento cifrato fino al Mac è un lavoro separato, da completare prima della scrittura. Questa funzione deve continuare a funzionare quando arriverà.
- Restano validi il collegamento con codice QR, la rete di casa o WireGuard e le esclusioni dei file già presenti.
- Il Mac è acceso, connesso e con ClaudeCollection aperta.
- Durante la prova il portale esiste solo sul Mac. Prima di entrare nel progetto principale va definito anche per Windows, oppure la differenza va decisa ed elencata nel `README.md`.
- Il seguito dei file e dello stato Git già presente nell'app è la base da riusare. L'aggiornamento di Git provocato da programmi esterni oggi manca anche sul Mac: qui è richiesto solo per il portale.
