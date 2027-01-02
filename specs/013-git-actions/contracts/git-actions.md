# Contract: azioni

Le esegue `GitCommand.act`, con l'ambiente di invio e ricezione descritto in `specs/004-git-view/contracts/git-commands.md`: valgono hook, filtri e configurazione dell'utente, come nel terminale. In più `GIT_EDITOR` e `GIT_SEQUENCE_EDITOR` sono `:`, perché nessuno potrebbe chiudere l'editor. Tempo massimo 10 minuti.

Prima di ogni azione si aspetta la fine del `fetch` automatico. Un nome che inizia con `-` viene rifiutato, oppure passa come `refs/...` o dopo `--`.

| Azione | Comando |
|--------|---------|
| tag | `tag [--force] --annotate --message=… <nome> <commit>`, oppure `--no-sign`; poi `push <remote> refs/tags/<nome>` |
| branch | `checkout -b\|-B <nome> <commit>`, oppure `branch [--force] <nome> <commit>` |
| checkout | `checkout --detach <commit>`, `checkout <branch> --`, `checkout -b <nome> --track refs/remotes/…` |
| cherry-pick, revert | `cherry-pick [-x] [--no-commit] [--mainline n]`, `revert --no-edit [--mainline n]` |
| drop | `rebase --onto <commit>^ <commit>`, solo se da lì al commit corrente non ci sono merge |
| merge | `merge [--no-ff] [--no-commit]`, oppure `merge --squash` e poi `commit` |
| rebase | `rebase [--ignore-date]`; quello interattivo si apre nel terminale |
| reset | `reset --soft\|--mixed\|--hard` |
| branch: rinomina, elimina | `branch --move`, `branch -d\|-D --`, `push <remote> --delete refs/heads/…` |
| push | `push [--set-upstream] [--force-with-lease\|--force] <remote> refs/heads/…` |
| branch remoto | `fetch [--force] <remote> refs/heads/a:refs/heads/b`, `pull --no-rebase --ff\|--no-ff\|--squash` |
| tag: elimina | `push <remote> --delete refs/tags/…`, `tag --delete --` |
| stash | `stash apply\|pop [--index]`, `stash branch`, `stash drop`, `stash push [--include-untracked]` |
| modifiche | `reset --mixed\|--hard HEAD`, `clean -f\|-fd` |
| file | `--literal-pathspecs checkout <commit> -- <file>` |
| operazione in corso | `<merge\|rebase\|cherry-pick\|revert> --continue\|--skip\|--abort`, `bisect reset` |
| remote | `remote add\|rename\|set-url\|prune\|remove`, `fetch [--prune] [--prune-tags] <remote>` |
| autore | `config --local\|--global user.name\|user.email` |
| archivio | `archive --format=zip\|tar --output=<Download>` |

Letture in più a ogni aggiornamento: `remote -v` e `stash list`. Uno stash compare sopra il commit da cui è stato fatto; i suoi file nuovi stanno nel terzo parent.

## Pagine del sito

| | GitHub | GitLab | Bitbucket |
|-|--------|--------|-----------|
| commit | `/commit/<id>` | `/-/commit/<id>` | `/commits/<id>` |
| branch e tag | `/tree/<nome>` | `/-/tree/<nome>` | `/src/<nome>` |
| fork | `/fork` | `/-/forks/new` | `/fork` |
| issue | `/issues/<n>` | `/-/issues/<n>` | `/issues/<n>` |
| pull request | `/compare/<verso>...<da>?expand=1` | `/-/merge_requests/new` | `/pull-requests/new` |

Il sito si riconosce dal nome del server; per gli altri si sceglie in "Sito e issue". Un soprannome di `~/.ssh/config` non si può tradurre in un indirizzo.

## Dal telefono

Annunciate da `gitActions` in `features`. Ogni richiesta porta `project`.

| Richiesta | Risposta |
|-----------|----------|
| `GET /api/git/menu` | le voci del menu di un commit, di un file, del repository o dell'operazione in corso, senza quelle di `PhoneContent.macOnly` e senza percorsi assoluti |
| `GET /api/git/find` | le righe trovate con `text`, e quante sono in tutto |
| `git.begin` con `action` | `{form}` se c'è qualcosa da chiedere, altrimenti `{outcome}` |
| `git.perform` con `action`, `values`, `head`, `confirmed` | `{outcome}`. Senza `confirmed`, o senza `head` quando l'azione riguarda il branch corrente: `needsConfirmation` |

Un'azione di `macOnly` è `notAllowed` anche se chiesta direttamente. Un commit che non è nel grafo è `changed`.
