# Azioni nella vista Git

**Stato**: realizzata su Mac, Windows e iPhone, da provare a mano
**Richiesta**: menu contestuale sulle righe della vista Git per andare al remote del repository, fare rebase, merge, fork e il resto, con le stesse funzioni dell'estensione [Git Graph](https://marketplace.visualstudio.com/items?itemName=mhutchie.git-graph) di VS Code.

La vista Git della `specs/004-git-view` leggeva soltanto. Ora ogni riga del grafo, ogni file e la barra hanno un menu.

## Scenari

1. **Lavorare su un commit**: clic destro su una riga → checkout, cherry-pick, revert, eliminazione (drop), merge, rebase, reset, nuovo branch, nuovo tag, copia di hash e titolo.
2. **Lavorare su un branch, un tag o uno stash**: la riga che li porta ha un sottomenu per ciascuno.
3. **Andare al remote**: dal commit, dal branch, dal tag o dalla barra si apre la pagina su GitHub, GitLab o Bitbucket; da lì si fanno fork e pull request.
4. **Uscire da un'operazione a metà**: con conflitti la barra offre Continua, Salta e Interrompi.
5. **Cercare e confrontare**: ricerca nel grafo, filtro dei branch, confronto tra due commit o con i file attuali, code review.

## Requisiti

- **FR-001** Un'azione parte solo da un clic. Quelle che perdono lavoro o riscrivono la storia chiedono prima conferma e dicono che cosa si perde.
- **FR-002** Un'azione sul branch corrente non parte se, mentre il modulo era aperto, il branch si è spostato: Claude può fare commit nel frattempo.
- **FR-003** Una sola operazione alla volta per repository, insieme a push e pull; prosegue se si cambia vista.
- **FR-004** Gli errori noti sono spiegati in italiano con il passo successivo; gli altri mostrano la risposta di Git.
- **FR-005** I nomi che arrivano dal repository non possono passare per opzioni di Git.
- **FR-006** Gli indirizzi aperti nel browser sono solo `http` e `https`, senza nome utente né password.
- **FR-007** Uno stash si riconosce dal suo commit, non dal numero, che cambia.
- **FR-008** Mac, Windows e iPhone mostrano gli stessi menu e moduli, descritti una volta sola.

## Parità con Git Graph

Presenti: tutte le azioni dei suoi menu su commit, branch, branch remoti, tag, stash, modifiche non committate e file, salvo quelle qui sotto; ricerca, confronto, code review, filtro dei branch, branch remoti nascosti, gestione dei remote, autore, issue, pull request, fetch con prune.

In più: fork, rebase su un branch remoto, Continua/Salta/Interrompi.

Diverse, per scelta:

| Git Graph | Qui | Motivo |
|-----------|-----|--------|
| avatar degli autori | assenti | manderebbero le email degli autori a servizi esterni |
| rebase con data di adesso attivo di norma | spento | cambierebbe le date senza dirlo |
| firma dei commit nelle sue impostazioni | segue la configurazione di Git | la stessa del terminale |
| esporta la sua configurazione in un file | assente | riguarda solo l'estensione |
| sorgenti di pull request personalizzate | GitHub, GitLab, Bitbucket, anche su un server proprio | |
| archivio dove si vuole | nella cartella Download | |
| Ctrl+clic per confrontare | voce del menu | |
| scorciatoie da tastiera sue | assenti | quelle dell'app sono in `specs/007-shortcuts` |
| doppio clic su un branch per il checkout | voce del menu | un doppio clic per sbaglio cambierebbe i file |
| issue come link nel messaggio del commit | voce del menu | |

## iPhone

Ha gli stessi menu, aperti tenendo premuta una riga o scorrendola, e gli stessi moduli, ricerca, filtro e confronto. Restano solo sul Mac:

| Azione | Motivo |
|--------|--------|
| eliminare i file nuovi non tracciati | non passano dal Cestino; dal telefono si elimina solo nel Cestino |
| cambiare l'autore per tutti i repository | cambia una configurazione fuori dal progetto |
| rebase interattivo | si fa nel terminale |
| mostrare un file nel Finder | riguarda lo schermo del Mac |
