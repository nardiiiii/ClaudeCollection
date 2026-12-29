# Feature Specification: Sessioni attive sotto i progetti

**Feature Branch**: nessuno: si lavora sul ramo attivo (`main`)

**Created**: 2026-12-29

**Status**: Draft

**Edizioni**: Mac e Windows

**Input**: User description: "al di sotto di ogni cartella progetto, se ci sono sessioni attive, dovrebbero essere mostrate in una lista verticale clickabile con una piccola linea di collegamento e indentazione. se la cartella corrente presenta sottocartelle questi indicatori di sessioni dovrebbero apparire prima delle cartelle e apparire anche quando la cartella è complessa"

**Termini**: una *sessione attiva* è una chat aperta nell'app, anche se in quel momento Claude non sta lavorando: le stesse mostrate dal riquadro delle chat aperte in fondo alla barra laterale. "Complessa" nella richiesta è letto come "compressa", cioè con le sottocartelle nascoste.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Vedere e aprire le sessioni dal loro progetto (Priority: P1)

Chi tiene aperte più chat le trova nella barra laterale sotto il progetto a cui appartengono, una per riga, rientrate e unite al progetto da una linea sottile. Un clic porta a quella chat, anche da un altro progetto.

**Why this priority**: È il cuore della richiesta: collega ogni sessione al suo progetto e la rende raggiungibile con un clic.

**Independent Test**: Aprire due chat in un progetto e una in un altro, controllare che ogni riga stia sotto il progetto giusto, poi passare dall'una all'altra con un clic.

**Acceptance Scenarios**:

1. **Given** un progetto con due chat aperte, **When** si guarda la barra laterale, **Then** sotto il progetto ci sono due righe rientrate, unite al progetto da una linea, ciascuna con il titolo e lo stato della chat.
2. **Given** un progetto senza chat aperte, **When** si guarda la barra laterale, **Then** sotto non compare nulla, neanche uno spazio vuoto, anche se ha chat salvate.
3. **Given** un altro progetto selezionato o la vista dei file o di Git, **When** si fa clic su una sessione, **Then** si apre quella chat, il suo progetto diventa quello selezionato e la sua riga è evidenziata.
4. **Given** una sessione nell'elenco, **When** Claude inizia a lavorare, aspetta una risposta, finisce o si ferma per un errore, **Then** lo stato della riga cambia senza interventi dell'utente.
5. **Given** un progetto, **When** si apre o si chiude una sua chat, **Then** la riga compare o sparisce subito; con l'ultima sparisce anche la linea.

---

### User Story 2 - Trovare le sessioni anche nelle cartelle con sottocartelle (Priority: P1)

In una cartella che contiene altri progetti, le sessioni aperte sulla cartella stessa vengono prima delle sottocartelle e restano visibili quando la cartella è compressa.

**Why this priority**: È richiesto in modo esplicito. Senza questa regola le sessioni finirebbero in fondo a un elenco lungo o sparirebbero comprimendo la cartella.

**Independent Test**: Aprire una chat su una cartella che contiene progetti, controllare l'ordine delle righe, poi comprimere ed espandere la cartella.

**Acceptance Scenarios**:

1. **Given** una cartella espansa con sottocartelle e una chat aperta sulla cartella, **When** si guarda la barra laterale, **Then** la sessione sta subito sotto la cartella e prima della prima sottocartella.
2. **Given** la stessa cartella, **When** la si comprime, **Then** le sottocartelle spariscono e la sessione resta visibile.
3. **Given** una cartella compressa, **When** si apre una chat sulla cartella, **Then** la sessione compare e la cartella resta compressa.
4. **Given** una cartella con una sessione propria e un sottoprogetto con un'altra, **When** la cartella è espansa, **Then** ogni sessione sta sotto la propria cartella e il rientro permette di distinguerle.

---

### User Story 3 - Chiudere una sessione dall'elenco (Priority: P3)

Dal menu contestuale di una sessione si chiude la chat, come nel riquadro delle chat aperte.

**Why this priority**: È comodo e coerente con il riquadro, che però permette già di farlo.

**Independent Test**: Chiudere dal menu una chat ferma e una al lavoro.

**Acceptance Scenarios**:

1. **Given** una sessione ferma, **When** si sceglie "Chiudi chat" dal suo menu contestuale, **Then** la chat si chiude, la riga sparisce e la conversazione resta tra le chat salvate.
2. **Given** una sessione al lavoro o in attesa di una risposta, **When** si sceglie "Chiudi chat", **Then** l'app chiede conferma prima di interrompere Claude.

---

### Edge Cases

- **Preferiti ed elenco unico**: le sessioni compaiono sotto il progetto anche tra i preferiti e nell'elenco unico. Una cartella preferita che nell'albero resta solo come livello mostra le sessioni soltanto tra i preferiti, così nessuna compare due volte.
- **Sottoprogetto dentro una cartella compressa**: è nascosto insieme alle sue sessioni, che restano raggiungibili dal riquadro in basso. La cartella mostra solo le proprie.
- **Ricerca**: le sessioni seguono il loro progetto; se la ricerca lo nasconde, sono nascoste anche loro. La ricerca non guarda i titoli delle chat.
- **Titolo lungo o mancante**: un titolo lungo è troncato su una riga e si legge per intero passando il mouse. Una chat nuova senza messaggi mostra il titolo provvisorio già usato dall'app.
- **Progetto non più nell'elenco**: se la cartella è stata tolta o eliminata, la sessione resta solo nel riquadro in basso.
- **Molte sessioni nello stesso progetto**: sono mostrate tutte e scorrono con l'elenco dei progetti.
- **Chat a riposo**: una chat che l'app ha solo messo a riposo per inattività è ancora aperta e resta nell'elenco.

## Requirements *(mandatory)*

### Functional Requirements

**Contenuto**

- **FR-001**: Sotto ogni progetto o cartella selezionabile della barra laterale l'app MUST mostrare le chat aperte nell'app su quel percorso, una per riga; MUST NOT mostrare nulla se non ce ne sono.
- **FR-002**: Ogni riga MUST mostrare il titolo della chat e il suo stato, con gli stessi stati del riquadro delle chat aperte: nessun messaggio, pronta, al lavoro, in attesa di una risposta, ferma per un errore.
- **FR-003**: Le sessioni di un progetto MUST avere lo stesso ordine che hanno nel riquadro delle chat aperte, e MUST NOT cambiarlo quando cambia il loro stato.
- **FR-004**: Righe, titoli e stati MUST aggiornarsi da soli quando una chat si apre, si chiude o cambia.
- **FR-005**: Ogni sessione MUST comparire al massimo una volta nell'elenco dei progetti.

**Posizione e aspetto**

- **FR-006**: Le sessioni MUST essere rientrate rispetto al loro progetto e unite a esso da una linea sottile, a ogni livello di profondità.
- **FR-007**: Le sessioni di una cartella MUST stare subito sotto la cartella, prima delle sue sottocartelle.
- **FR-008**: Le sessioni di una cartella MUST restare visibili quando la cartella è compressa; aprirne una MUST NOT cambiare quali cartelle sono compresse.
- **FR-009**: Le sessioni MUST comparire con le stesse regole nell'albero, tra i preferiti e nell'elenco unico.
- **FR-010**: Le righe delle sessioni MUST distinguersi a colpo d'occhio da quelle dei progetti e non avere né freccia di espansione né numero di chat.

**Interazione**

- **FR-011**: Un clic in qualsiasi punto della riga MUST mostrare quella chat e selezionarne il progetto, qualunque fosse la vista aperta.
- **FR-012**: La riga della chat visibile sullo schermo MUST essere evidenziata.
- **FR-013**: Il menu contestuale della riga MUST permettere di chiudere la chat, con conferma se Claude è al lavoro o aspetta una risposta.
- **FR-014**: Titolo e stato di ogni riga MUST essere leggibili dai lettori di schermo; lo stato MUST NOT essere affidato al solo colore.

**Convivenza con ciò che esiste**

- **FR-015**: Il riquadro delle chat aperte, l'indicatore di attività e il numero di chat accanto a ogni progetto MUST restare come sono.
- **FR-016**: Mac e Windows MUST seguire le stesse regole, ciascuno con lo stile del proprio sistema.

### Key Entities

- **Sessione attiva**: una chat aperta nell'app; ha un titolo, uno stato e appartiene a una sola cartella.
- **Riga dell'elenco**: un progetto, una cartella che fa solo da livello, oppure una sessione, con la sua profondità.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Da qualsiasi vista, una sessione visibile nell'elenco si raggiunge con un solo clic.
- **SC-002**: Con 10 chat aperte in 5 progetti, tra cui una cartella compressa, un preferito e un sottoprogetto visibile, ogni sessione compare una sola volta e sotto la cartella giusta.
- **SC-003**: L'apertura, la chiusura o il cambio di stato di una chat si vede nell'elenco entro un secondo.
- **SC-004**: Con 200 progetti e 20 chat aperte, di cui 5 al lavoro, l'elenco scorre senza scatti visibili.
- **SC-005**: Gli scenari di accettazione danno lo stesso risultato su Mac e su Windows.

## Assumptions

- Le chat avviate in Terminale o iTerm non sono incluse: l'app non sa se sono ancora aperte.
- Le sessioni compaiono sempre, senza un'impostazione per nasconderle.
- Una cartella compressa mostra solo le proprie sessioni, non quelle dei progetti che contiene.
- Il riquadro delle chat aperte resta, perché mostra anche le sessioni di progetti nascosti o fuori dall'elenco.
- Titoli, stati, apertura e chiusura delle chat sono quelli che l'app ha già; questa funzione non salva dati nuovi.
- Riordinare, rinominare o trascinare le sessioni è fuori ambito.
