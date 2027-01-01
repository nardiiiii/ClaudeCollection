# Feature Specification: Vista Git del progetto

**Feature Branch**: `004-git-view`

**Created**: 2026-12-26

**Status**: Draft

**Input**: User description: "oltre a claude e files serve una vista git che mostra changes, commit list e un grafo di commit history"

## Clarifications

### Session 2026-12-26

- Q: Modifiche e cronologia sono due schermate separate? → A: No. C'è un solo grafo e le modifiche non ancora in un commit ne sono il primo passo.

## User Scenarios & Testing *(mandatory)*

Oggi ogni progetto ha due viste, Chat e File. Questa specifica ne aggiunge una terza, Git, di sola consultazione. In tutto il documento:

- **modifiche** indica le differenze tra i file del progetto e l'ultimo commit;
- **pronta per il commit** indica una modifica già aggiunta all'area di stage;
- **cronologia** indica l'elenco dei commit, con accanto il **grafo** che ne mostra i collegamenti;
- **riferimento** indica un nome che punta a un commit: un ramo locale, un ramo remoto o un tag.

### User Story 1 - Vedere che cosa è cambiato nel progetto (Priority: P1)

L'utente apre la vista Git di un progetto e trova, come primo passo del grafo, le modifiche in corso: i file cambiati dall'ultimo commit. Ne sceglie uno e legge le righe aggiunte e tolte.

**Why this priority**: Dopo il lavoro di Claude serve sapere che cosa è cambiato in tutto il progetto. La chat mostra solo le singole modifiche dirette, non quelle fatte da comandi, da altre chat o a mano.

**Independent Test**: In un repository modificare, creare, eliminare e rinominare un file, aggiungerne uno solo all'area di stage, poi confrontare la vista con lo stato indicato da Git.

**Acceptance Scenarios**:

1. **Given** un progetto con un repository Git, **When** l'utente sceglie la vista Git, **Then** vede il ramo attivo e i file cambiati, ciascuno con percorso, tipo di modifica e righe aggiunte e tolte.
2. **Given** modifiche pronte per il commit e altre no, **When** l'utente guarda l'elenco, **Then** le trova in due gruppi distinti; un file con entrambe compare in tutti e due, ogni volta con le sole modifiche di quel gruppo.
3. **Given** l'elenco delle modifiche, **When** l'utente seleziona un file, **Then** ne vede il diff.
4. **Given** un file nuovo mai aggiunto a Git, **When** l'utente lo seleziona, **Then** risulta nuovo e tutte le sue righe risultano aggiunte.
5. **Given** nessuna modifica, **When** l'utente apre la vista, **Then** il grafo inizia dai commit, senza il passo delle modifiche.
6. **Given** la vista aperta, **When** i file cambiano fuori dall'app e l'utente vi ritorna, oppure Claude finisce una risposta in quel progetto, **Then** l'elenco si aggiorna senza alcun gesto.

---

### User Story 2 - Scorrere i commit e il loro contenuto (Priority: P1)

L'utente scorre i commit del progetto, dal più recente, e ne apre uno per leggere il messaggio completo e le modifiche che contiene.

**Why this priority**: È il secondo contenuto richiesto e risponde alla domanda "che cosa è stato fatto finora". È utile anche senza il grafo.

**Independent Test**: In un repository con almeno 20 commit confrontare l'elenco con quello di Git, aprire un commit che cambia più file e controllarne i diff.

**Acceptance Scenarios**:

1. **Given** un repository con commit, **When** l'utente guarda la cronologia, **Then** ogni riga mostra titolo, autore, data, identificativo breve e gli eventuali riferimenti.
2. **Given** un commit nell'elenco, **When** l'utente lo seleziona, **Then** vede messaggio completo, autore, data, identificativo e file cambiati con le righe aggiunte e tolte.
3. **Given** un commit aperto, **When** l'utente seleziona un file, **Then** vede il diff di quel file in quel commit.
4. **Given** un ramo collegato a un ramo remoto, **When** l'utente guarda la vista, **Then** vede quanti commit locali non sono stati inviati e quanti di quelli remoti già noti mancano.
5. **Given** una cronologia lunga, **When** l'utente arriva in fondo alla parte caricata, **Then** compaiono i commit precedenti, fino al primo.
6. **Given** un commit, **When** l'utente sceglie di copiarne l'identificativo, **Then** negli appunti c'è quello completo.

---

### User Story 3 - Capire rami e unioni dal grafo (Priority: P2)

Accanto ai commit l'utente vede un grafo che mostra dove i rami si separano e dove si riuniscono.

**Why this priority**: È richiesto e chiarisce il lavoro in parallelo, ma aggiunge informazioni all'elenco della storia 2, da cui dipende.

**Independent Test**: In un repository con almeno tre rami, uno già unito e due aperti, confrontare i collegamenti mostrati con quelli indicati da Git.

**Acceptance Scenarios**:

1. **Given** un repository con più rami, **When** l'utente guarda la cronologia, **Then** ogni commit ha un punto sul grafo, allineato alla propria riga e collegato ai commit da cui deriva.
2. **Given** un commit di unione, **When** l'utente segue le linee, **Then** vede tutti i rami che vi confluiscono.
3. **Given** più rami aperti, **When** l'utente guarda il grafo, **Then** riconosce la punta di ogni ramo dal nome e distingue il ramo attivo dagli altri.
4. **Given** la cronologia di tutti i rami, **When** l'utente sceglie di vedere solo il ramo attivo, **Then** elenco e grafo si riducono ai commit raggiungibili da quel ramo; può tornare a vedere tutto.
5. **Given** una cronologia senza diramazioni, **When** l'utente guarda il grafo, **Then** vede una sola linea continua.

---

### Edge Cases

- **Progetto senza repository**: la vista lo spiega e non mostra elenchi vuoti. L'app non crea il repository.
- **Repository appena creato, senza commit**: i file appaiono come nuovi e la cronologia dice che non ci sono ancora commit.
- **Progetto in una sottocartella di un repository**: la vista mostra modifiche e cronologia dell'intero repository, ne indica il nome e distingue le modifiche esterne alla cartella del progetto.
- **Cartella che contiene più progetti**: se appartiene a un repository, la vista mostra quello; altrimenti invita a scegliere uno dei progetti contenuti. Non unisce più repository.
- **Repository annidati, sottomoduli e copie di lavoro aggiuntive (worktree)**: un repository contenuto in un altro compare come singola voce; una copia di lavoro aggiuntiva mostra il proprio ramo e le proprie modifiche.
- **Nessun ramo attivo**: la vista indica che si è fermi su un commit e quale.
- **Unione o altra operazione a metà**: la vista la segnala e raccoglie a parte i file in conflitto.
- **File binario, troppo grande o non leggibile come testo**: al posto del diff la vista indica che il file è cambiato.
- **File rinominato**: compare una sola volta, con il vecchio e il nuovo percorso.
- **Solo permessi cambiati**: il file compare con questa indicazione, senza diff vuoto.
- **Commit di unione**: file e diff sono calcolati rispetto al ramo che ha ricevuto l'unione, e la vista lo dice.
- **Molte modifiche**, per esempio una cartella generata e non ignorata: l'app resta utilizzabile e mostra il numero totale dei file.
- **Cronologia parziale (clone superficiale)**: l'elenco dice dove si interrompe, senza presentare l'ultimo commit disponibile come il primo del progetto.
- **File cambiato tra elenco e apertura**: il diff mostra lo stato reale oppure dice che la modifica non c'è più.
- **Git non installato, repository danneggiato o cartella non leggibile**: la vista spiega il problema e come procedere; Chat e File continuano a funzionare.
- **Cambio di progetto durante il caricamento**: i dati del progetto precedente non compaiono mai in quello nuovo.

## Requirements *(mandatory)*

### Functional Requirements

**Accesso alla vista**

- **FR-001**: Ogni progetto DEVE offrire la vista Git accanto a Chat e File, raggiungibile dallo stesso selettore, dal menu Vista e con ⌘3.
- **FR-002**: Il passaggio alla vista Git e il ritorno NON DEVONO chiudere né interrompere le chat aperte.
- **FR-003**: La vista DEVE indicare il ramo attivo o, se manca, il commit corrente, e il nome del repository quando la sua cartella non è quella del progetto.
- **FR-004**: Se il progetto non appartiene a un repository o Git non è disponibile, la vista DEVE spiegarlo al posto dei contenuti.

**Modifiche**

- **FR-005**: Le modifiche DEVONO essere il primo passo del grafo, collegato al commit corrente e distinguibile dai commit, non una schermata separata; senza modifiche il passo non compare. La vista DEVE elencare tutti i file cambiati rispetto all'ultimo commit, compresi quelli nuovi, ed escludere quelli ignorati da Git.
- **FR-006**: L'elenco DEVE separare le modifiche pronte per il commit, le altre e i file in conflitto.
- **FR-007**: Ogni file DEVE mostrare percorso, tipo di modifica (nuovo, modificato, eliminato, rinominato, in conflitto) e, se è testo, righe aggiunte e tolte.
- **FR-008**: Il numero totale dei file cambiati DEVE essere visibile.
- **FR-009**: Selezionando un file, l'utente DEVE vederne il diff con le stesse regole di lettura dei diff nella chat: numeri di riga, codice a colori, righe distinguibili anche senza il colore, parti invariate ridotte. Un diff lungo DEVE poter essere visto per intero su richiesta.
- **FR-010**: Dalle modifiche e dai file di un commit, l'utente DEVE poter aprire il file e mostrarlo nel Finder, se esiste ancora.

**Cronologia**

- **FR-011**: La vista DEVE elencare i commit dal più recente, senza mai mostrare un commit prima di quelli che ne derivano.
- **FR-012**: Ogni commit DEVE mostrare titolo, autore, data, identificativo breve e riferimenti. Rami locali, rami remoti e tag DEVONO essere distinguibili tra loro.
- **FR-013**: Selezionando un commit, l'utente DEVE vedere messaggio completo, autore, data, identificativo completo copiabile e file cambiati, e da ogni file il relativo diff.
- **FR-014**: La cronologia DEVE caricarsi a parti e permettere di raggiungere ogni commit disponibile sul Mac.
- **FR-015**: L'utente DEVE poter scegliere tra tutti i rami e il solo ramo attivo. All'inizio la vista mostra tutti i rami, locali e remoti.
- **FR-016**: Se il ramo attivo è collegato a un ramo remoto, la vista DEVE indicare i commit da inviare e quelli da ricevere, precisando che il confronto usa l'ultimo stato remoto noto sul Mac.

**Grafo**

- **FR-017**: La cronologia DEVE comprendere un grafo allineato alle righe, con un punto per commit e una linea verso ciascuno dei commit da cui deriva.
- **FR-018**: Le linee dei rami paralleli DEVONO essere distinguibili tra loro e restare continue anche quando si caricano altri commit.
- **FR-019**: Il commit corrente DEVE essere evidenziato nel grafo e nell'elenco.
- **FR-020**: Con molti rami paralleli, il grafo NON DEVE rendere illeggibili i titoli dei commit.

**Aggiornamento e sicurezza**

- **FR-021**: La vista DEVE aggiornarsi quando viene aperta, quando l'app torna in primo piano, quando Claude finisce una risposta in quel progetto e con il comando Aggiorna (⌘R). Mentre è sullo schermo DEVE anche seguire da sola i cambiamenti di file, commit e branch sul disco.
- **FR-022**: L'aggiornamento DEVE conservare selezione e posizione, se l'elemento selezionato esiste ancora.
- **FR-023**: Salvo l'invio e la ricezione chiesti con un clic (FR-028), la vista NON DEVE modificare file, commit, rami, area di stage o configurazione del repository, né ostacolare i comandi Git eseguiti nello stesso momento da Claude o dall'utente.
- **FR-024**: Salvo l'invio e la ricezione chiesti con un clic (FR-028) e il controllo del remote (FR-029), la vista NON DEVE collegarsi alla rete. Da sola NON DEVE mai chiedere credenziali.
- **FR-025**: La consultazione di un repository NON DEVE eseguire programmi indicati dal repository stesso o dalla sua configurazione.
- **FR-026**: Un errore o un caricamento lento nella vista Git NON DEVE bloccare il resto dell'app.
- **FR-027**: Le nuove icone DEVONO essere icone standard del sistema o icone esistenti create da persone.
- **FR-028**: I commit da inviare e quelli da ricevere DEVONO essere pulsanti che eseguono `git push` e `git pull`. La ricezione NON DEVE creare unioni né conflitti; un esito negativo DEVE essere spiegato.
- **FR-029**: Mentre è sullo schermo, la vista DEVE controllare con `git fetch` se il remote ha novità: all'apertura, al ritorno nell'app e ogni minuto, più di rado dopo un errore. Il controllo NON DEVE cambiare file o branch locali; se non riesce, la barra DEVE dirlo e spiegare perché.

### Key Entities

- **Repository**: cartella principale, ramo attivo o commit corrente, eventuale operazione a metà. Può contenere più progetti dell'app.
- **Modifica**: file, percorso precedente se rinominato, tipo, gruppo (pronta per il commit, non pronta, in conflitto), righe aggiunte e tolte.
- **Commit**: identificativo, titolo, messaggio, autore, data, commit da cui deriva (nessuno, uno o più), file cambiati.
- **Riferimento**: nome, tipo (ramo locale, ramo remoto, tag), commit indicato. Un ramo locale può essere collegato a uno remoto.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Da un progetto aperto, l'utente vede con un solo gesto le modifiche e il diff del primo file, e con un altro il diff di ogni altro file.
- **SC-002**: File, tipi di modifica e gruppi coincidono con quelli indicati da Git nel 100% dei casi di prova, comprese rinomine e conflitti.
- **SC-003**: Commit e collegamenti del grafo coincidono con quelli indicati da Git nel 100% dei repository di prova, compresi quelli con unioni di più rami.
- **SC-004**: In un repository con 10.000 commit e 5.000 file, modifiche e primi commit compaiono entro 1 secondo dall'apertura della vista.
- **SC-005**: Lo scorrimento di 10.000 commit con il grafo non presenta blocchi superiori a 100 millisecondi.
- **SC-006**: Dopo il ritorno all'app o la fine di una risposta di Claude, le modifiche mostrate sono aggiornate entro 2 secondi.
- **SC-007**: Dopo una sessione di sola consultazione, file, area di stage, rami, commit e configurazione del repository sono identici a prima.
- **SC-008**: In un repository con rami aperti e uniti, l'utente individua in meno di 15 secondi dove un ramo è stato unito.

## Assumptions

- "Mostra" indica una vista di sola consultazione. Fuori ambito: aggiungere all'area di stage, creare commit, annullare modifiche, cambiare o creare rami, unire. Per queste azioni restano la chat e il terminale.
- "Changes" indica le modifiche non ancora salvate in un commit, come nella vista analoga degli editor più diffusi.
- "Commit list" e "grafo di commit history" sono un'unica cronologia, che parte dalle modifiche in corso: il grafo sta accanto all'elenco, riga per riga, e non in una schermata separata.
- La vista riguarda un repository alla volta. Fuori ambito: riepilogo di più repository, pull request e altri dati di GitHub, ricerca nella cronologia, storia di un singolo file, autore di ogni riga, confronto tra due commit scelti dall'utente e modifiche accantonate (stash).
- Il numero di commit da ricevere può essere superato, perché l'app non contatta il server remoto.
- Git deve essere presente sul Mac. L'app non lo installa.
- I diff nella chat restano quelli definiti in `specs/002-chat-parity`: riguardano la singola modifica e funzionano anche senza Git. Questa specifica aggiunge la vista complessiva che quella lasciava fuori ambito.
- La specifica riguarda l'app per Mac. L'eventuale presenza della vista nell'edizione Windows va decisa in `specs/003-windows-port`.
