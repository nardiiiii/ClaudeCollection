# Research: Vista Git del progetto

Prove del 2026-12-26 in repository temporanei, con `git` 2.39.2 (Homebrew) e 2.54.0 (Apple). I risultati sono uguali per entrambi, salvo dove indicato.

## R1 - Come leggere il repository

**Decision**: lanciare il `git` installato con formati pensati per i programmi (`--porcelain=v2`, `-z`, `--format`).

**Rationale**: i risultati coincidono per definizione con quelli di Git (SC-002, SC-003) e non serve una nuova dipendenza.

**Alternatives considered**: libgit2, che aggiunge una dipendenza e un secondo comportamento da tenere allineato; lettura diretta di `.git`, troppo complessa.

**Ricerca del programma**: `/opt/homebrew/bin/git`, `/usr/local/bin/git`, poi `/usr/bin/git` solo se `xcode-select -p` riesce. Senza strumenti di sviluppo, `/usr/bin/git` è un segnaposto che fa comparire la finestra di installazione. Sotto la versione 2.31 manca `GIT_CONFIG_COUNT`, quindi la vista chiede di aggiornare.

## R2 - Non eseguire programmi scelti dal repository

**Decision**: ogni comando passa da un unico ambiente protetto, descritto in [contracts/git-commands.md](./contracts/git-commands.md).

**Rationale**: la configurazione del repository può indicare programmi che Git lancia anche durante una semplice lettura. In un repository di prova ostile:

| Protezione | `status` | `diff` | `diff --cached`, `log`, `show` |
|------------|----------|--------|---------------------------------|
| Nessuna | esegue programmi | esegue programmi | `show` li esegue, `log` no; `diff --cached` non provato |
| Solo opzioni (`--no-ext-diff`, `--no-textconv`, `core.fsmonitor=false`) | li esegue ancora, tramite i filtri | li esegue ancora | nessuno |
| Opzioni e filtri locali svuotati | nessuno | nessuno | nessuno |

- I filtri si elencano con `git config --show-scope --name-only --get-regexp '^filter\.'` e si svuotano se definiti nel repository (`local`, `worktree`). Quelli `global` e `system` sono scelti dall'utente e servono, per esempio, a Git LFS.
- Si svuotano con le variabili `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_n` e `GIT_CONFIG_VALUE_n`, non con `-c`: il nome di un filtro può contenere `=`, che `-c` interpreterebbe male.
- `--no-optional-locks` evita la scrittura dell'indice e quindi anche l'hook `post-index-change`.
- `--ignore-submodules=dirty` evita di entrare nei sottomoduli, che hanno una configurazione propria. Un sottomodulo fermo su un commit diverso compare; uno con soli file modificati al suo interno no.

**Non provato**: `log.showSignature` con commit firmati. Viene comunque disattivato.

**Alternatives considered**: ignorare tutta la configurazione, che toglierebbe anche `safe.directory`, file ignorati globali e filtri dell'utente; mostrare la richiesta di fiducia, che non protegge chi vuole solo guardare.

## R3 - Nessuna rete

**Decision**: `protocol.allow=never`, più `GIT_NO_LAZY_FETCH=1` e `GIT_TERMINAL_PROMPT=0`.

**Rationale**: in un clone parziale, `show` scarica da solo i contenuti mancanti. Con `protocol.allow=never` il comando fallisce e non scarica nulla, con entrambe le versioni. In quel caso il diff dice che il contenuto non è sul Mac.

**Aggiornamento**: il confronto con il remote era fermo all'ultimo `fetch` fatto altrove, e l'utente vedeva "Up to date" con commit nuovi su GitHub. Ora un solo comando, `GitCommand.fetch`, usa la rete da solo, con le protezioni descritte in `contracts/git-commands.md`. Le letture restano senza rete.

## R4 - Modifiche

**Decision**: `status --porcelain=v2 -z --branch --untracked-files=all` per file, gruppi, ramo e confronto con il remoto; `diff --numstat -z`, con e senza `--cached`, per i conteggi.

**Rationale**: lo stesso comando distingue rinomine, conflitti (`u`), file nuovi (`?`) e repository annidati (`? nome/`). Con 10.000 commit, 5.000 file e 300 file modificati richiede circa 100 ms, e altrettanti il conteggio.

I file nuovi non compaiono in `numstat`: le righe si contano leggendo il file, solo quando la voce è visibile, con i limiti di dimensione di `FileDiff`. I collegamenti simbolici non vengono seguiti.

L'operazione a metà si riconosce dai file nella cartella Git della copia di lavoro: `MERGE_HEAD`, `rebase-merge`, `rebase-apply`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `BISECT_LOG`.

## R5 - Cronologia a pagine

**Decision**: leggere prima i riferimenti, poi `log --date-order --skip=N -n 10000 --stdin`, passando gli identificativi delle punte e non i nomi dei rami.

**Rationale**:
- `--date-order` non mette mai un commit prima di quelli che ne derivano e resta vicino all'ordine temporale (FR-011).
- Con le punte fissate, un commit nuovo tra due pagine non sposta le righe.
- Leggere tutti i 10.000 commit richiede circa 60 ms. Con pagine da 500, invece, ogni aggiunta a un elenco già lungo fermava lo scorrimento fino a 160 ms (misura in release): per questo la pagina è grande.
- `--all` è escluso: comprende gli stash, che comparirebbero come commit. Nella prova ne ha aggiunti 2.

**Alternatives considered**: `--topo-order`, con linee più ordinate ma date meno progressive; lettura completa in una volta, veloce su 10.000 commit ma non su repository molto più grandi; identificativi numerici per le righe, che non riducono l'attesa.

## R6 - Disposizione del grafo

**Decision**: calcolo proprio, una riga alla volta. Lo stato è l'elenco delle linee aperte, ciascuna in attesa di un commit. Il commit prende la prima linea che lo attende o una libera; il primo genitore continua sulla stessa linea, gli altri ne raggiungono o aprono una.

**Rationale**: ogni riga dipende solo dalle precedenti, quindi una nuova pagina prosegue da dove si era fermata la prima senza cambiare le righe già mostrate (FR-018). Il calcolo si prova senza interfaccia.

**Alternatives considered**: `git log --graph`, che produce caratteri difficili da allineare; una libreria JavaScript, che porterebbe viste web nell'elenco.

## R7 - Diff

**Decision**: chiedere a Git la patch di un solo file e passarla a `FileDiff.applied(patch:)`, che calcola già numeri di riga e parole cambiate. Per i file nuovi si usa `FileDiff.compare` con un testo iniziale vuoto.

**Rationale**: stessa resa della chat (FR-009) e nessun secondo algoritmo. Prima di `@@` la patch viene ignorata, così le preferenze dell'utente sui prefissi non contano. Colori e percorsi relativi vanno disattivati in modo esplicito.

`FileDiff.Kind` conosce solo "creato" e "aggiornato": servono "eliminato" e "rinominato". Il comportamento nella chat non cambia.

Per un commit di unione si usa `--first-parent`, cioè il confronto con il ramo che ha ricevuto l'unione.

## R8 - Aggiornamento

**Decision**: un `GitStore` per la vista. Si aggiorna all'apertura, a `didBecomeActive`, con ⌘R e all'evento `finished` di una chat il cui progetto sta nello stesso repository. Ogni aggiornamento annulla il precedente e verifica di essere ancora attuale prima di pubblicare.

**Rationale**: segue le regole già usate da `Store.reload()` e `FileBrowser`; il progetto non osserva i file. `ChatManager.onEvent` arriva già ad `App.swift`.

**Alternatives considered**: osservare i file con FSEvents, che richiederebbe filtri per le cartelle generate e per `.git` senza che la specifica lo chieda.

**Aggiornamento**: ora la specifica lo chiede (FR-021). La vista segue la cartella principale, con i filtri di `FileIndex`, e quella di Git, con `GitRepository.isState`. Ogni minuto rilegge comunque, per le cartelle generate e i dischi di rete. Durante cambiamenti continui una lettura aspetta la fine della precedente, invece di annullarla.
