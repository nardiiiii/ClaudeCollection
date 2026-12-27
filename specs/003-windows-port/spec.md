# Feature Specification: ClaudeCollection per Windows

**Feature Branch**: `003-windows-port`

**Created**: 2026-12-26

**Status**: Draft

**Input**: User description: "porting per windows in parallelo a macos (con layer di traduzione(?))"

## Clarifications

### Session 2026-12-26

- Q: Che cosa deve contenere la prima versione per Windows? → A: Tutte le funzioni dell'edizione Mac.
- Q: Che cosa succede all'app Mac attuale? → A: Resta com'è e condivide con l'edizione Windows solo le regole.
- Q: Quali installazioni di Claude Code vanno supportate? → A: Quelle in Windows e quelle dentro WSL, dalla prima versione. *Aggiornamento di dicembre 2026: WSL è rimandato, vedi sotto.*
- Q: Un errore nella preparazione dell'edizione Windows deve fermare la release per Mac? → A: No, il rilascio per Mac prosegue.

## User Scenarios & Testing *(mandatory)*

Questa specifica porta su Windows l'app descritta nel `README.md`, in `specs/001-in-app-chat` e in `specs/002-chat-parity`. Le regole di quelle specifiche valgono anche su Windows, salvo quanto indicato qui. In tutto il documento:

- **edizione** indica l'app per uno dei due sistemi: edizione Mac ed edizione Windows;
- **parità** indica che la stessa funzione dà lo stesso risultato nelle due edizioni, anche se l'aspetto segue le convenzioni di ciascun sistema;
- **WSL** indica il Linux integrato in Windows, che può contenere una o più **distribuzioni**, ognuna con i propri file e programmi;
- **ambiente** indica dove lavora Claude Code: Windows oppure una distribuzione WSL.

Le priorità indicano l'ordine di realizzazione. La prima versione pubblicata per Windows le comprende tutte.

### User Story 1 - Trovare progetti e chat su Windows (Priority: P1)

Chi usa Claude Code su un PC installa l'app, sceglie una o più cartelle base e vede i propri progetti con le chat precedenti di ognuno.

**Why this priority**: È il cuore dell'app e la base di tutto il resto. Da sola sostituisce già la ricerca a mano di cartelle e conversazioni.

**Independent Test**: Su un PC con progetti e chat di Claude Code già esistenti, installare l'app, scegliere una cartella base e confrontare progetti e chat mostrati con quelli presenti sul disco.

**Acceptance Scenarios**:

1. **Given** un PC senza l'app, **When** l'utente apre il programma di installazione, **Then** l'app si installa per il solo utente corrente, senza permessi di amministratore, e compare nel menu Start.
2. **Given** il primo avvio, **When** l'utente sceglie una cartella base, **Then** vede ad albero i progetti a ogni livello, con la stessa definizione di progetto usata su Mac.
3. **Given** un progetto con chat iniziate nel terminale di Windows, **When** l'utente lo seleziona, **Then** vede le chat con titolo, ultimo messaggio e data.
4. **Given** cartelle base su unità diverse, **When** l'elenco si aggiorna, **Then** i progetti di tutte le unità sono presenti.
5. **Given** l'app in secondo piano, **When** l'utente crea un progetto fuori dall'app e poi vi ritorna, **Then** il nuovo progetto compare senza riavvio.

---

### User Story 2 - Chattare con Claude nell'app (Priority: P1)

L'utente avvia o riprende una chat dentro l'app su Windows, vede risposte e azioni di Claude, dà i consensi con i pulsanti e controlla i diff.

**Why this priority**: È la funzione più usata e il motivo principale per preferire l'app al terminale.

**Independent Test**: Avviare una chat, chiedere la modifica di un file, approvarla dopo avere visto il diff, chiudere la chat e riprenderla dal terminale di Windows.

**Acceptance Scenarios**:

1. **Given** Claude Code installato e funzionante nel terminale, **When** l'utente avvia una nuova chat, **Then** Claude lavora nella cartella del progetto senza che si aprano altre finestre.
2. **Given** Claude che propone di modificare un file o eseguire un comando, **When** serve il consenso, **Then** la chat mostra il diff o il comando completo e attende la scelta dell'utente.
3. **Given** un file con i ritorni a capo di Windows, **When** Claude ne modifica una riga, **Then** il diff mostra solo quella riga come cambiata.
4. **Given** una chat iniziata nell'app, **When** l'utente la riprende dal terminale di Windows, **Then** la conversazione prosegue con il contesto intatto, e viceversa.
5. **Given** Claude Code non installato o non trovato, **When** l'utente avvia una chat, **Then** l'app lo spiega e indica come installarlo, mentre elenco e file restano utilizzabili.
6. **Given** una chat al lavoro, **When** l'utente la interrompe o chiude l'app confermando, **Then** nessun processo avviato da quella chat resta attivo.

---

### User Story 3 - Lavorare con Claude Code dentro WSL (Priority: P2, rimandata)

**Rimandata per scelta dell'utente (dicembre 2026)**: la prima versione per Windows esce senza WSL e lo dichiara nel README. Questa storia, FR-023–FR-028, SC-011, SC-012 e le parti su WSL di FR-007, FR-008, FR-010, FR-012, FR-017 e SC-003 valgono da quando verrà ripresa.

Chi tiene progetti e Claude Code in WSL li usa dall'app come quelli di Windows, sapendo sempre in quale ambiente lavora Claude.

**Why this priority**: Molti sviluppatori su Windows lavorano in WSL. Senza, non vedrebbero le proprie chat. Viene dopo le storie 1 e 2 perché ne riusa ogni parte.

**Independent Test**: Su un PC con una distribuzione WSL che contiene Claude Code, un progetto e una chat, aggiungere la cartella base, riprendere la chat, approvare una modifica e proseguire dal terminale della distribuzione.

**Acceptance Scenarios**:

1. **Given** una distribuzione WSL installata, **When** l'utente aggiunge una cartella base, **Then** può scegliere una cartella al suo interno e ne vede progetti e chat.
2. **Given** un progetto dentro WSL, **When** l'utente avvia una chat, **Then** Claude lavora in quella distribuzione, con i programmi e la configurazione che ha lì.
3. **Given** una cartella di Windows con chat iniziate sia da Windows sia da una distribuzione già in uso nell'app, **When** l'utente la seleziona, **Then** le vede tutte, con l'ambiente indicato, e ognuna riprende in quello in cui è nata.
4. **Given** una chat in WSL, **When** Claude propone una modifica, **Then** consenso, diff, allegati e collegamenti ai file funzionano come per un progetto di Windows.
5. **Given** la destinazione "terminale", **When** l'utente apre una chat di WSL, **Then** il terminale si apre nella distribuzione e nella cartella giuste.
6. **Given** un PC senza WSL, **When** l'utente usa l'app, **Then** non vede voci né errori che lo riguardano.

---

### User Story 4 - Avere tutte le funzioni del Mac (Priority: P2)

L'utente trova su Windows anche terminale incorporato, limiti e contesto, subagenti, comandi in background, contenuti ricchi, allegati, elenco "/", scelta del modello, preferiti e vista File.

**Why this priority**: La prima versione deve offrire tutto ciò che offre il Mac. Queste funzioni però si appoggiano alla chat e all'elenco dei progetti, che vengono prima.

**Independent Test**: Percorrere su un PC l'elenco delle funzioni del `README.md` e confrontare ogni risultato con l'edizione Mac.

**Acceptance Scenarios**:

1. **Given** una chat aperta, **When** l'utente passa al terminale incorporato e torna indietro, **Then** la conversazione prosegue senza perdere messaggi.
2. **Given** un abbonamento attivo, **When** l'utente apre l'app, **Then** vede limiti, previsione e contesto con gli stessi valori dell'edizione Mac per lo stesso account.
3. **Given** una risposta con formule, diagrammi, immagini o un'anteprima HTML, **When** compare nella chat, **Then** è disegnata come su Mac, con le stesse protezioni su rete e file.
4. **Given** subagenti o comandi in background, **When** sono al lavoro, **Then** l'utente li vede sopra il campo di testo, ne apre i dettagli e può interrompere i comandi.
5. **Given** uno screenshot negli appunti o un file trascinato, **When** l'utente lo aggiunge al messaggio, **Then** Claude lo riceve come su Mac.

---

### User Story 5 - Le due edizioni avanzano insieme (Priority: P2)

Chi sviluppa ClaudeCollection aggiunge o corregge una funzione e la pubblica per Mac e Windows nella stessa versione, senza riscriverne da capo le regole per ciascun sistema.

**Why this priority**: È il senso di "in parallelo". Senza, l'edizione Windows resterebbe indietro dopo poche versioni.

**Independent Test**: Cambiare una regola comune, per esempio aggiungere un elemento che identifica un progetto, e verificare che valga in entrambe le edizioni con una sola modifica e che la release contenga i due programmi di installazione.

**Acceptance Scenarios**:

1. **Given** una modifica a una regola comune, **When** viene completata, **Then** la regola è cambiata in un solo punto e vale per entrambe le edizioni.
2. **Given** una proposta di modifica, **When** partono i controlli automatici, **Then** entrambe le edizioni vengono compilate e verificate e un errore in una delle due è visibile prima dell'unione.
3. **Given** una nuova versione successiva al debutto su Windows e controlli superati da entrambe le edizioni, **When** viene pubblicata, **Then** contiene i due programmi di installazione con lo stesso numero di versione.
4. **Given** l'edizione Windows che non supera compilazione o controlli, **When** parte la pubblicazione, **Then** l'edizione Mac esce comunque e l'errore di Windows resta visibile a chi sviluppa.
5. **Given** una release uscita solo per Mac, **When** il problema di Windows viene risolto, **Then** l'edizione Windows si può pubblicare senza ripubblicare quella Mac.

---

### User Story 6 - Sentirsi a casa su Windows (Priority: P2)

L'utente ritrova le convenzioni di Windows: scorciatoie, Esplora file, Cestino, notifiche, area di notifica, tema chiaro e scuro.

**Why this priority**: Un'app che si comporta come su Mac confonde chi usa Windows, ma non impedisce di lavorare.

**Independent Test**: Percorrere l'elenco delle corrispondenze in FR-014 e verificarle una per una su un PC.

**Acceptance Scenarios**:

1. **Given** la vista File, **When** l'utente elimina un file, **Then** il file finisce nel Cestino di Windows ed è ripristinabile.
2. **Given** una copia o uno spostamento verso una cartella che ha già un file con quel nome, **When** l'operazione termina, **Then** nessun file è stato sovrascritto.
3. **Given** una chat non visibile, **When** Claude finisce o attende l'utente, **Then** arriva una notifica di Windows che porta a quella chat.
4. **Given** la finestra chiusa con l'app nell'area di notifica, **When** Claude sta lavorando, **Then** il lavoro continua e l'icona permette di tornare alla chat.
5. **Given** la destinazione "terminale", **When** l'utente apre una chat, **Then** si apre il terminale di Windows nella cartella giusta, anche se il percorso contiene spazi, accenti o simboli.

---

### User Story 7 - Aggiornare l'app su Windows (Priority: P3)

L'utente viene avvisato di una nuova versione e la installa con un clic, come su Mac.

**Why this priority**: Fa parte della prima versione, ma si può realizzare per ultimo: fino alla pubblicazione non ci sono versioni da aggiornare.

**Independent Test**: Installare una versione precedente, pubblicarne una più alta, accettare l'aggiornamento e verificare versione, preferenze e chat.

**Acceptance Scenarios**:

1. **Given** una versione più alta pubblicata, **When** l'app la rileva, **Then** propone l'aggiornamento e, dopo il clic, si chiude, si aggiorna e si riapre.
2. **Given** un aggiornamento che non riesce, **When** l'utente riapre l'app, **Then** la versione precedente funziona ancora con le stesse preferenze.
3. **Given** Claude che sta lavorando, **When** l'utente avvia l'aggiornamento, **Then** l'app chiede conferma prima di chiudersi.

### Edge Cases

- **Cartelle nel cloud** (OneDrive e simili): la ricerca dei progetti non scarica i file disponibili solo online.
- **Unità scollegata o di rete non raggiungibile**: l'app resta utilizzabile, segnala la cartella base non disponibile e la conserva nelle preferenze.
- **Collegamenti tra cartelle che formano un ciclo**: la ricerca non li segue e termina.
- **Percorsi molto lunghi**: un progetto con un percorso oltre 260 caratteri viene elencato; se Claude Code non può lavorarci, l'app ne mostra l'errore.
- **Stesso percorso scritto con maiuscole diverse**: in Windows è un solo progetto, con un solo gruppo di chat; dentro WSL sono due cartelle distinte.
- **File in uso da un altro programma**: rinomina, spostamento ed eliminazione falliscono con un messaggio chiaro, senza lasciare copie a metà.
- **Nomi non ammessi da Windows**: nuovo progetto e rinomina li rifiutano spiegando perché.
- **Più installazioni di Claude Code nello stesso ambiente**: l'app usa quella che risponde nel terminale di quell'ambiente.
- **Claude Code presente in un solo ambiente**: per un progetto dell'altro, l'app dice dove manca e non cambia ambiente da sola.
- **Distribuzione WSL spenta, lenta o rimossa**: il resto dell'app risponde comunque; i suoi progetti risultano in attesa o non disponibili e la cartella base resta nelle preferenze.
- **WSL si arresta con una chat al lavoro**: la chat passa in errore con la causa e si può riprendere.
- **Account diversi in Windows e in WSL**: i limiti mostrati indicano a quale ambiente si riferiscono e le letture dei due account non si mescolano.
- **Sospensione o spegnimento con chat al lavoro**: alla riapertura la conversazione salvata è riprendibile.
- **Avviso di sicurezza di Windows al primo avvio**: le istruzioni di installazione spiegano che cosa compare e come procedere.

## Requirements *(mandatory)*

### Functional Requirements

**Ambito e parità**

- **FR-001**: L'app DEVE essere installabile e utilizzabile su Windows 11 a 64 bit, senza permessi di amministratore.
- **FR-002**: La prima versione pubblicata dell'edizione Windows DEVE comprendere tutte le funzioni che l'edizione Mac offre in quel momento, salvo le differenze dichiarate secondo FR-004. Versioni di prova incomplete NON DEVONO essere proposte agli utenti come aggiornamento.
- **FR-003**: Le funzioni presenti in entrambe le edizioni DEVONO dare lo stesso risultato a parità di progetti, chat e configurazione di Claude Code.
- **FR-004**: Le differenze tra le edizioni sono ammesse solo se il sistema o Claude Code non permettono la funzione, e DEVONO essere elencate nel `README.md` con il motivo. Una funzione assente su Windows NON DEVE comparire come pulsante o voce che non funziona.
- **FR-005**: L'edizione Mac DEVE conservare funzioni, preferenze e dati attuali. Resta l'app attuale, con la propria interfaccia, e condivide con l'edizione Windows solo le regole comuni (FR-018).

**Progetti e chat**

- **FR-006**: L'edizione Windows DEVE usare la stessa definizione di progetto dell'edizione Mac ed escludere dalla ricerca le cartelle nascoste, quelle di sistema e quelle dei dati delle applicazioni.
- **FR-007**: L'app DEVE elencare e riprendere le chat salvate da Claude Code in Windows e in WSL, senza spostarle né modificarne il formato.
- **FR-008**: L'app DEVE trattare come uguali due percorsi che indicano la stessa cartella secondo le regole dell'ambiente in cui si trova, anche quando una cartella di Windows è raggiunta da WSL.
- **FR-009**: L'app DEVE trovare Claude Code e l'ambiente dell'utente come farebbe il terminale di ciascun ambiente e, se non lo trova, DEVE spiegare come rimediare.
- **FR-010**: L'app DEVE supportare Claude Code in Windows e dentro WSL, anche con più distribuzioni e con entrambi gli ambienti in uso contemporaneamente.
- **FR-011**: Consensi, modalità e conferma di fiducia nella cartella DEVONO seguire le stesse regole dell'edizione Mac. Nessuna azione DEVE richiedere meno conferme su Windows.
- **FR-012**: Alla fine di una chat, o alla chiusura confermata dell'app, DEVONO terminare anche tutti i processi avviati da quella chat, in Windows e in WSL.
- **FR-013**: Percorsi, nomi e testi passati ad altri programmi NON DEVONO poter essere interpretati come comandi.

**WSL**

- **FR-023**: Gli utenti DEVONO poter scegliere cartelle base dentro le distribuzioni WSL installate.
- **FR-024**: Una nuova chat DEVE usare l'ambiente in cui si trova la cartella: la distribuzione per le cartelle di WSL, Windows per le altre. Per le cartelle di Windows l'utente DEVE poter scegliere, progetto per progetto, una distribuzione WSL.
- **FR-025**: Una chat esistente DEVE riprendere nell'ambiente in cui è nata.
- **FR-026**: Se WSL è installato, l'app DEVE rendere riconoscibile l'ambiente di progetti e chat che lavorano in WSL. Se non è installato, NON DEVE mostrare nulla che lo riguardi.
- **FR-027**: Configurazione, account e fiducia nelle cartelle DEVONO essere quelli dell'ambiente in uso. La fiducia concessa in un ambiente NON DEVE valere nell'altro.
- **FR-028**: L'app NON DEVE avviare una distribuzione WSL se l'utente non vi ha scelto cartelle base, né progetti che la usano. Le chat di una distribuzione non in uso nell'app non vengono cercate.
- **FR-029**: I percorsi scambiati con Claude (allegati, collegamenti, diff) DEVONO indicare lo stesso file nei due ambienti.

**Convenzioni di Windows**

- **FR-014**: L'edizione Windows DEVE applicare queste corrispondenze:

| Su Mac | Su Windows |
|--------|------------|
| Finder | Esplora file |
| Cestino del Mac | Cestino di Windows |
| Barra dei menu | Area di notifica |
| Terminale o iTerm | Terminale di Windows |
| Scorciatoie con ⌘ | Scorciatoie con Ctrl, secondo l'uso di Windows |
| Notifiche di macOS | Notifiche di Windows |
| Anteprima con spazio | Anteprima con spazio dentro l'app, almeno per immagini e testo; per gli altri file, apertura nel programma predefinito |

- **FR-015**: L'app DEVE seguire il tema chiaro o scuro di Windows e restare nitida con ogni ingrandimento dello schermo, anche passando tra schermi diversi.
- **FR-016**: Le icone DEVONO provenire dal sistema o da raccolte esistenti con licenza che ne permetta l'uso. NON DEVONO essere create icone personalizzate né usate su Windows icone che la licenza riserva ai sistemi Apple.
- **FR-017**: Eliminazione, copia e spostamento DEVONO conservare le garanzie attuali: eliminazione nel Cestino e nessuna sovrascrittura. Se il Cestino non è disponibile per quella posizione, come può accadere per le unità di rete e i file di WSL, l'app DEVE dirlo e NON DEVE eliminare senza conferma.

**Sviluppo e pubblicazione**

- **FR-018**: Le regole che non dipendono dal sistema (definizione di progetto, lettura delle chat, dialogo con Claude Code, diff, previsione dei limiti) DEVONO essere definite una sola volta per entrambe le edizioni.
- **FR-019**: Ogni proposta di modifica DEVE essere verificata automaticamente su entrambi i sistemi.
- **FR-020**: Un errore o un ritardo dell'edizione Windows, in qualsiasi fase, NON DEVE impedire né ritardare la pubblicazione di quella Mac. Quando entrambe superano i controlli, la release DEVE contenerle con lo stesso numero di versione. Un'edizione che non supera i propri controlli NON DEVE essere pubblicata. Un errore dell'edizione Mac ferma la release, come oggi.
- **FR-021**: Ogni edizione DEVE proporre solo aggiornamenti destinati al proprio sistema: se l'ultima release non contiene la propria edizione, DEVE proporre la più recente che la contiene, se è più alta di quella installata, senza mostrare errori. Le app Mac già installate DEVONO continuare ad aggiornarsi senza interventi dell'utente.
- **FR-022**: Un aggiornamento non riuscito DEVE lasciare utilizzabile la versione precedente. Aggiornamento e disinstallazione NON DEVONO toccare progetti e chat di Claude Code.

### Key Entities

- **Edizione**: l'app per un sistema, con il proprio programma di installazione e le proprie convenzioni.
- **Regola comune**: comportamento uguale nelle due edizioni, definito una volta sola.
- **Differenza dichiarata**: funzione assente o diversa in un'edizione, con il motivo, elencata nel `README.md`.
- **Release**: versione pubblicata, con un numero unico. Contiene sempre l'edizione Mac e, se ha superato i controlli, quella Windows.
- **Preferenze**: cartelle base, preferiti e impostazioni, salvate separatamente su ogni computer.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Su un PC con Claude Code già funzionante, un nuovo utente passa dall'apertura del programma di installazione al primo messaggio inviato in meno di 5 minuti, senza permessi di amministratore.
- **SC-002**: A parità di cartelle e chat, le due edizioni mostrano gli stessi progetti e le stesse chat nel 100% dei casi di prova.
- **SC-003**: Il 100% delle chat iniziate nell'app su Windows è riprendibile dal terminale con il contesto intatto, e viceversa, sia in Windows sia in WSL.
- **SC-004**: Nessuna azione che richiede il consenso viene eseguita prima della scelta dell'utente.
- **SC-005**: Con 200 progetti su disco locale, l'elenco compare entro 3 secondi dall'avvio e l'interfaccia non si blocca mai per più di 100 millisecondi.
- **SC-006**: Dopo la chiusura dell'app, nessun processo avviato dalle sue chat resta attivo per più di 5 secondi.
- **SC-007**: Il 100% delle release in cui l'edizione Mac supera i controlli viene pubblicato per Mac, qualunque sia l'esito dell'edizione Windows.
- **SC-008**: Le funzioni dell'edizione Mac disponibili prima del lavoro funzionano tutte anche dopo, e chi aggiorna conserva il 100% delle preferenze.
- **SC-009**: Una modifica a una regola comune richiede un solo intervento e produce lo stesso risultato nelle due edizioni.
- **SC-010**: Il 100% delle funzioni elencate nel `README.md` per l'edizione Mac è presente nella prima versione per Windows o compare tra le differenze dichiarate con il motivo.
- **SC-011**: Nelle prove con cartelle di Windows e di WSL, il 100% delle chat si avvia o riprende nell'ambiente corretto.
- **SC-012**: Una distribuzione WSL spenta o non raggiungibile non ritarda la comparsa dei progetti di Windows oltre i 3 secondi di SC-005.

## Assumptions

- "In parallelo a macOS" indica che le due edizioni convivono, crescono insieme e, quando entrambe sono pronte, escono nella stessa release. Non indica la sincronizzazione di chat o preferenze tra un Mac e un PC, che è fuori ambito.
- "Layer di traduzione(?)" è inteso come ipotesi tecnica per condividere il lavoro tra due sistemi, non come traduzione della lingua. Le risposte del 2026-12-26 escludono una sola app per entrambi: ogni edizione ha la propria interfaccia e sono comuni le regole (FR-018). Il modo di condividerle si decide nel piano, dopo avere confrontato le alternative con una prova su un PC.
- L'interfaccia resta in italiano in entrambe le edizioni.
- L'edizione Windows conserva la disposizione dell'edizione Mac (barra laterale, area del progetto, chat) con controlli e convenzioni di Windows. Non è richiesta un'identità visiva al pixel.
- Fuori ambito: Windows 10, Linux, versioni native per PC con processore ARM, pubblicazione nel Microsoft Store.
- Il programma di installazione può non essere firmato nella prima versione, perché la firma richiede un certificato a pagamento. In tal caso Windows mostra un avviso al primo avvio.
- WSL è supportato nella versione 2, quella installata da Windows 11 per impostazione iniziale. L'app non installa WSL né le distribuzioni.
- L'utente ha già Claude Code e un account; l'app non li installa e non li fornisce.
- Per sviluppo e prove serve un PC o una macchina virtuale con Windows 11 e WSL funzionante. I controlli automatici non bastano per notifiche, area di notifica, Cestino e aggiornamento.
- Da verificare all'inizio del piano: che su Windows Claude Code offra alle altre app lo stesso dialogo usato su Mac, in Windows e in WSL, comprese le parti non documentate (limiti, contesto, interruzione dei comandi in background), e dove salvi le chat. Una parte non disponibile diventa una differenza dichiarata.
