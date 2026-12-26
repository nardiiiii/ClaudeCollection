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
