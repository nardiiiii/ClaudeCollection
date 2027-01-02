# Contract: comandi Git

Unico punto di contatto con Git. `GitCommand.swift` li esegue, `GitParser.swift` ne legge l'uscita. Nessun altro file lancia `git`.

## Ambiente comune

Opzioni prima del comando:

```text
git --no-optional-locks --no-pager -C <cartella>
    -c core.fsmonitor=false -c log.showSignature=false -c protocol.allow=never
```

Variabili:

| Variabile | Valore | Motivo |
|-----------|--------|--------|
| `GIT_*` ereditate | tolte | potrebbero indicare un altro repository |
| `LC_ALL` | `C` | errori sempre in inglese, riconoscibili |
| `PATH` | cartella di `git`, `/opt/homebrew/bin`, `/usr/local/bin`, percorsi di sistema | un'app aperta dal Finder non troverebbe `git-lfs` |
| `GIT_LITERAL_PATHSPECS` | `1` | `*` e `[` nei nomi non sono caratteri jolly |
| `GIT_TERMINAL_PROMPT` | `0` | nessuna richiesta di credenziali |
| `GIT_NO_LAZY_FETCH` | `1` | nessuno scaricamento nelle versioni che lo riconoscono |
| `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_n`, `GIT_CONFIG_VALUE_n` | filtri del repository svuotati | vedi sotto |

Ingresso vuoto, salvo `--stdin`. Uscita ed errori si leggono insieme, altrimenti un'uscita lunga bloccherebbe il processo. L'annullamento termina il solo processo lanciato. Tempo massimo 30 secondi.

Opzioni comuni a `diff` e `show`:

```text
--no-ext-diff --no-textconv --no-color --no-relative --submodule=short --ignore-submodules=dirty -M
```

## Ordine a ogni aggiornamento

1. `rev-parse --show-toplevel --absolute-git-dir --is-shallow-repository`. Da qui in poi `-C` usa la cartella principale.
2. `config --null --show-scope --name-only --get-regexp '^filter\.'`. Uscita: coppie ambito e chiave. Il codice 1 indica nessun filtro. Per ogni filtro `local` o `worktree` si svuotano `clean`, `smudge` e `process` e si pone `required=false`.
3. Insieme: stato, conteggi, riferimenti.
4. Cronologia, se le punte o l'ambito sono cambiati.

**Il passo 2 precede sempre `status` e `diff`.** Se fallisce per un motivo diverso dal codice 1, l'aggiornamento si ferma.

## Letture

| Scopo | Comando |
|-------|---------|
| Stato | `status --porcelain=v2 -z --branch --untracked-files=all --ignore-submodules=dirty` |
| Conteggi | `diff --numstat -z` e `diff --cached --numstat -z`, con le opzioni comuni |
| Riferimenti | `for-each-ref --format='%(refname)%1f%(objectname)%1f%(*objectname)%1f%(symref)' refs/heads refs/remotes refs/tags` |
| Cronologia | `log --stdin --date-order --skip=<n> -n <righe> -z --format='%H%x1f%P%x1f%an%x1f%ct%x1f%s'` |
| Dettaglio del commit | `show -s -z --format='%H%x1f%P%x1f%an%x1f%ae%x1f%ct%x1f%B' <commit>` |
| File del commit | `show --first-parent --format= --raw --numstat -z <commit>`, con le opzioni comuni |
| Diff di una modifica | `diff [--cached] --unified=3 -- [<vecchio percorso>] <percorso>`, con le opzioni comuni |
| Diff in un commit | `show --first-parent --format= --unified=3 <commit> -- [<vecchio percorso>] <percorso>`, con le opzioni comuni |

L'elenco `--stdin` contiene le punte già risolte, una per riga: tutti i riferimenti più il commit corrente, oppure solo quest'ultimo. Senza commit il comando non parte. Una pagina è di 10.000 righe.

## Invio e ricezione

Partono solo da un clic sui pulsanti "da inviare" e "da ricevere", mai da soli.

| Scopo | Comando |
|-------|---------|
| Invio | `push` |
| Ricezione | `pull --no-rebase --ff-only` |

- Con il controllo del remote sono gli unici comandi che scrivono e usano la rete, quindi senza `protocol.allow=never`, `GIT_NO_LAZY_FETCH`, `GIT_LITERAL_PATHSPECS` e filtri svuotati. Come nel terminale, eseguono hook, filtri e programmi di accesso indicati dal repository: è l'utente a chiederlo.
- `push` senza argomenti segue la configurazione dell'utente e si rifiuta se il ramo remoto collegato ha un altro nome. Mai `--force`.
- `--ff-only`: la ricezione non crea unioni né conflitti. Se i due lati sono diversi non cambia nulla e l'app lo spiega.
- `core.fsmonitor=false`, `maintenance.auto=false` e `gc.auto=0`: nessun programma resta attivo dopo Git.
- Si conservano `GIT_SSH`, `GIT_SSH_COMMAND`, `GIT_SSH_VARIANT` e `GIT_ASKPASS` dell'utente. Senza un comando ssh proprio si usa `ssh -o BatchMode=yes`, che fallisce invece di aspettare una risposta.
- Tempo massimo 10 minuti, perché l'accesso può aprire una finestra. Cambiare progetto non interrompe il comando.

Le azioni dei menu seguono le stesse regole: `specs/013-git-actions/contracts/git-actions.md`.

## Controllo del remote

Parte da solo mentre la vista è sullo schermo: all'apertura, al ritorno nell'app e ogni minuto. Dopo un errore l'intervallo raddoppia, fino a 15 minuti.

```text
fetch --quiet --no-recurse-submodules --no-write-fetch-head
```

Scrive solo i branch remoti e i tag, secondo la configurazione dell'utente. Nessuno lo ha chiesto con un clic, quindi:

- prima si legge `config --null --show-scope --name-only --list`. Se il repository stesso imposta un programma (`core.sshCommand`, `credential.*.helper`, `remote.*.uploadpack`, `hook.*`…) o un modo di collegarsi che potrebbe mandare altrove l'accesso dell'utente (`http.proxy`, `http.sslVerify`…), il comando non parte e la barra lo spiega. L'elenco è in `GitCommand.isUnsafeForFetch`. Senza remote non parte;
- `core.hooksPath=/dev/null`: nessun hook;
- `GIT_ALLOW_PROTOCOL=https:ssh`: un percorso potrebbe essere un server di rete;
- `GIT_ASKPASS` vuoto, `GCM_INTERACTIVE=never`, `credential.interactive=false`, `ssh -o BatchMode=yes`: nessuna finestra di accesso;
- non si annulla, perché a metà potrebbe lasciare file `.lock`. Invio e ricezione aspettano che finisca. Tempo massimo 2 minuti.

## Formati

- **Stato**: righe `# branch.*`, poi `1` (modifica), `2` (rinomina, seguita dal vecchio percorso come campo a parte), `u` (conflitto), `?` (nuovo). Le due lettere indicano area di stage e copia di lavoro. Il percorso è tutto ciò che resta dopo i campi fissi e può contenere spazi.
- **Conteggi**: `aggiunte TAB tolte TAB percorso`. Per una rinomina il percorso è vuoto e seguono vecchio e nuovo. `-` in entrambi i conteggi indica un file binario.
- **`--raw` con `--numstat`**: prima tutte le voci che iniziano con `:`, poi i conteggi.
- **Patch**: contano solo le righe da `@@` in poi. `Binary files` indica un file binario; `old mode` e `new mode` senza `@@`, solo permessi.
- Una patch di un conflitto usa `@@@`: la vista mostra il file attuale con i segni di conflitto, non un diff.
- Un percorso non valido in UTF-8 compare nell'elenco con caratteri sostitutivi e senza diff.

## Errori

| Uscita | Messaggio |
|--------|-----------|
| `not a git repository` | il progetto non appartiene a un repository |
| `must be run in a work tree` | repository senza copia di lavoro: non supportato |
| `detected dubious ownership` | la cartella appartiene a un altro utente; l'app spiega come autorizzarla da terminale, senza farlo da sola |
| `could not fetch … from promisor remote` | il contenuto non è sul Mac |
| altro | testo di Git, senza bloccare Chat e File |
