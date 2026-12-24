# Data Model: Parità della chat con Claude Code

Estende [data-model.md di 001](../001-in-app-chat/data-model.md). Salvo dove indicato, i dati vivono solo in memoria.

## FileDiff

Modifica di un file, mostrata nella richiesta di consenso e nell'azione.

| Campo | Tipo | Regole |
|-------|------|--------|
| path | testo | come arriva da Claude; mostrato relativo al progetto |
| kind | `created` \| `updated` | `created` se il file non esisteva |
| hunks | elenco di `DiffHunk` | in ordine di posizione |
| added, removed | intero ≥ 0 | conteggio delle righe `+` e `-` |
| source | `proposed` \| `applied` | `proposed` prima dell'esecuzione, `applied` dai dati di Claude Code |
| unavailable | `binary` \| `tooLarge` \| nessuno | se presente, `hunks` è vuoto e l'app mostra una spiegazione |

**DiffHunk**: `oldStart`, `newStart` (assenti se la posizione è ignota), `lines`.

**DiffLine**: `kind` (`context`, `added`, `removed`), `text`, `oldNumber`, `newNumber`, `changed` (intervalli cambiati dentro la riga).

Regole:

- 3 righe invariate prima e dopo ogni modifica; il resto è ridotto.
- Righe visibili all'inizio: 20 nell'azione, 400 nella richiesta.
- Il confronto si calcola fuori dal thread principale. Oltre 1 MB o 5.000 righe il confronto si appoggia alle righe che compaiono una sola volta in entrambi i testi, senza evidenziare le parole.
- L'esito resta in `ToolCall.outcome`: con `failed` o `denied` il diff è indicato come non applicato.

## ChatActivity

Fase mostrata in fondo alla conversazione. Esiste solo con la chat `working`.

| Campo | Tipo | Regole |
|-------|------|--------|
| phase | `thinking` \| `writing` \| `running(nome, altre)` \| `compacting` | vedi transizioni |
| startedAt | data | invio del messaggio; non cambia tra una fase e l'altra |

| Da | Evento | A |
|----|--------|---|
| nessuna | messaggio inviato, anche se Claude si sta ancora avviando | `thinking` |
| qualsiasi | inizio di un blocco di ragionamento o richiesta al modello | `thinking` |
| qualsiasi | inizio di un blocco di testo | `writing` |
| qualsiasi | azione avviata e non conclusa | `running` |
| `running` | ultimo esito ricevuto | `thinking` |
| qualsiasi | compattazione avviata | `compacting` |
| qualsiasi | consenso o domanda in attesa | nessuna; torna `thinking` dopo la risposta |
| qualsiasi | turno finito, interrotto o fallito, processo chiuso | nessuna |

## LimitReading (salvata)

| Campo | Tipo | Regole |
|-------|------|--------|
| account | testo | impronta di email e organizzazione, mai i valori in chiaro |
| window | `fiveHour` \| `week` | |
| used | 0–100 | valori fuori intervallo scartati |
| resetsAt | data | successiva a `readAt` |
| readAt | data | |

Regole:

- Due letture appartengono alla stessa finestra se `resetsAt` differisce di meno di 5 minuti.
- Una lettura più bassa di almeno 3 punti nella stessa finestra conta solo se confermata da una seconda, almeno 10 minuti dopo. Differenze minori sono rumore: resta la più alta.
- Si scrive un nuovo punto solo se il valore cambia o se sono passati 10 minuti.
- Si conservano al massimo 8 giorni di letture, per account.
- File: `~/Library/Application Support/<bundle ID>/limits.json`, leggibile solo dall'utente, scritto in modo atomico. Un file illeggibile viene ignorato e sostituito.

**Stato mostrato**: `waiting` (nessuna lettura o finestra già azzerata), `fresh`, `stale` (oltre 6 ore), `unavailable` (accesso senza limiti di abbonamento).

## Forecast (derivata)

Calcolata da lettura, ore attive e ora corrente.

| Campo | Regola |
|-------|--------|
| evenPace | `100 × trascorso / totale` |
| elapsed | settimana: solo ore attive, almeno una giornata attiva media. Cinque ore: tempo reale, almeno 30 minuti |
| projected | `usato × totale / elapsed` |
| runsOutAt | solo se `projected > 100` e prima dell'azzeramento; arrotondato alla mezz'ora |
| burst | dalle letture degli ultimi 90 minuti: almeno 2 punti in almeno 20 minuti, esaurimento entro 8 ore e prima dell'azzeramento |
| state | `ok`, `tight` (previsto ≥ 85%), `over` (finisce prima), `out` (usato ≥ 100%) |

Senza ore attive nella finestra, `projected` è uguale all'uso attuale. Il riquadro mette in evidenza il limite che finisce per primo; a parità, quello di cinque ore.

## ActiveHours (preferenza)

| Campo | Tipo | Iniziale |
|-------|------|----------|
| days | insieme di giorni, almeno uno | tutti |
| start, end | minuti dalla mezzanotte, `start < end` | 480, 1440 |

I calcoli usano il calendario locale, compresi i giorni di 23 o 25 ore.

## ContextUsage

| Campo | Tipo | Regole |
|-------|------|--------|
| used | intero ≥ 0 | |
| capacity | intero > 0 | quella effettiva: il minore tra `maxTokens` e `autoWindowAhead` |
| percentage | 0–100 | `used / capacity`; assente finché i valori non sono noti |
| model | testo | |

Si aggiorna a chat pronta, a fine turno, al cambio di modello e dopo una compattazione. Da 80 in su l'indicatore avvisa.

La compattazione aggiunge alla conversazione un avviso (`ChatNotice` di tipo `compaction`), anche quando si rilegge la cronologia.

## PromptHistory

| Campo | Tipo | Regole |
|-------|------|--------|
| prompts | elenco di testi | derivato dai messaggi dell'utente nella chat, dal più vecchio; i duplicati consecutivi contano una volta |
| position | indice o nessuno | nessuno = bozza |
| savedDraft | testo | bozza presente all'inizio dello scorrimento |

Arrivati al più vecchio dei messaggi caricati, si carica la pagina precedente della cronologia. Modificare il testo richiamato o inviarlo azzera `position`. I comandi "/" salvati da Claude Code dentro etichette tornano al testo scritto dall'utente.

## SlashCommand

| Campo | Tipo | Regole |
|-------|------|--------|
| name | testo | senza "/" iniziale |
| description | testo | può essere vuota |
| argumentHint | testo | può essere vuoto |
| aliases | elenco | partecipano alla ricerca |
| origin | testo | personale, progetto, plugin, MCP, integrato |
| terminalOnly | sì/no | dall'elenco che Claude Code comunica al primo turno; l'ultimo elenco noto è conservato nelle preferenze |

Ordine dei risultati: nome uguale, nome che inizia con il testo, parte del nome dopo `:` o `-` che inizia con il testo, nome che lo contiene, descrizione che lo contiene. A parità, ordine di Claude Code.

## RemoteLink

| Campo | Tipo | Regole |
|-------|------|--------|
| state | `off` \| `connecting` \| `on` \| `interrupted` \| `failed(motivo)` | |
| url | indirizzo | presente con `on` e `interrupted` |
| epoch | intero | gli eventi di un collegamento precedente vengono ignorati |

| Da | Evento | A |
|----|--------|---|
| `off`, `failed` | attivazione confermata | `connecting` |
| `connecting` | indirizzo ricevuto / errore | `on` / `failed` |
| `on` | collegamento perso / ristabilito | `interrupted` / `on` |
| qualsiasi | disattivato, terminato altrove, processo chiuso, passaggio al terminale | `off` |

Non viene salvato: a ogni avvio è `off`. Con stato diverso da `off` e `failed` la chat non si sospende e la chiusura chiede conferma.

## Preferenze nuove

| Chiave | Valore |
|--------|--------|
| `limitsActiveHours` | `ActiveHours` |
| `terminalOnlyCommands` | elenco di nomi |
| `remoteExplained` | l'utente ha già confermato la spiegazione del controllo remoto |
