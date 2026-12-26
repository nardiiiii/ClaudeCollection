# Data Model: Vista Git del progetto

Tutti i tipi sono valori in memoria, `Equatable` e `Sendable`. Nulla viene scritto su disco, tranne la preferenza `gitAllBranches` (vera all'inizio).

## GitRepository

| Campo | Tipo | Note |
|-------|------|------|
| `root` | percorso | cartella principale della copia di lavoro |
| `gitDirectory` | percorso | propria di ogni copia di lavoro aggiuntiva |
| `isShallow` | booleano | la cronologia si interrompe prima del primo commit |

## GitStatus

| Campo | Tipo | Note |
|-------|------|------|
| `head` | `.branch(nome, commit)`, `.detached(commit)`, `.unborn(nome)` | `unborn`: repository senza commit |
| `upstream` | nome, da inviare, da ricevere; oppure assente | conteggi assenti se il ramo remoto non esiste più |
| `operation` | unione, rebase, cherry-pick, revert, bisect; oppure assente | |
| `changes` | elenco di `GitChange` | |

## GitChange

| Campo | Tipo | Note |
|-------|------|------|
| `group` | `staged`, `unstaged`, `conflicted` | |
| `path` | testo | relativo a `root` |
| `oldPath` | testo o assente | solo per le rinomine |
| `kind` | nuovo, modificato, eliminato, rinominato, in conflitto, solo permessi, sottomodulo, repository annidato | |
| `lines` | aggiunte e tolte; binario; sconosciuto | sconosciuto finché un file nuovo non viene letto |
| `isOutsideProject` | booleano | file esterno alla cartella del progetto |

- **Identità**: gruppo e percorso. Serve a conservare la selezione dopo un aggiornamento.
- Un file con modifiche pronte e non pronte produce due voci.
- **Numero totale** (FR-008): percorsi distinti, non voci.
- Un conflitto compare solo nel suo gruppo.

## GitCommit

| Campo | Tipo | Note |
|-------|------|------|
| `id` | identificativo completo | è anche l'identità; può avere 40 o 64 caratteri |
| `parents` | elenco di identificativi | vuoto per il primo commit o dove si interrompe un clone superficiale |
| `author`, `date`, `subject` | testo, data, testo | un messaggio vuoto diventa "Senza messaggio" |
| `references` | elenco di `GitReference` | |

**GitCommitDetail**, letto alla selezione: messaggio completo, email dell'autore, file cambiati (`GitChange` senza gruppo), indicazione di commit di unione.

## GitReference

`name`, `kind` (ramo locale, ramo remoto, tag), `target`, `isCurrent`. Un tag annotato punta al commit, non all'oggetto tag. I nomi simbolici come `origin/HEAD` sono esclusi.

## GraphRow

| Campo | Tipo | Note |
|-------|------|------|
| `lane` | intero | colonna del punto |
| `incoming` | elenco di (da colonna, a colonna, colore) | metà superiore della riga |
| `outgoing` | elenco di (da colonna, a colonna, colore) | metà inferiore |

**Regole**:
- Le colonne in uscita di una riga coincidono con quelle in entrata della successiva.
- Per ogni genitore esiste una linea in uscita dal punto, anche se il genitore è in una pagina non ancora caricata.
- Righe già calcolate non cambiano quando arriva una pagina.

**Modifiche in corso**: se esistono, sono la prima riga, con il commit corrente come genitore. Non contano nelle pagine della cronologia.

**GraphState**: linee aperte (commit atteso e colore) e prossimo colore. Passa da una pagina alla successiva.

## Stato della vista (`GitStore`)

```text
caricamento ──> pronto ──(aggiornamento)──> pronto
     │             └──(errore)──> pronto, con avviso e ultimi dati
     └──> non disponibile: git assente | git vecchio | nessun repository | repository non considerato sicuro | errore
```

- Il cambio di progetto riporta a "caricamento", svuota i dati e annulla i processi.
- Ogni lettura annulla la precedente dello stesso tipo e pubblica solo se non è stata annullata.
- Se cambiano le punte o l'ambito, la cronologia riparte e carica almeno tante righe quante erano mostrate, così selezione e posizione restano valide (FR-022).
- Se l'elemento selezionato non esiste più, la selezione si svuota.
