# Data Model: Portale del telefono completo, in tempo reale e in scrittura

**Data**: 2026-12-31 | **Spec**: [spec.md](./spec.md) | **Ricerca**: [research.md](./research.md)

## Dati salvati

### PhoneDevice (`phoneDevices`, esistente)

| Campo | Tipo | Note |
|-------|------|------|
| `id`, `name`, `added`, `keyDigest` | come oggi | della chiave si salva solo l'impronta |
| `isReadOnly` | Bool facoltativo | assente = può scrivere |

### Altre preferenze

| Chiave | Contenuto |
|--------|-----------|
| `phoneWriteNoticeShown` | l'avviso sui telefoni già collegati è stato mostrato |
| `phoneActions` | ultime 200 azioni per telefono: identificativo, data, stato. Mai testo, percorsi o risposte |

Con la revoca si cancellano anche le azioni di quel telefono.

## Dati in memoria

### PhoneStream (un flusso)

| Campo | Significato |
|-------|-------------|
| `device` | telefono, per chiuderlo alla revoca |
| `view` | vista seguita, o nessuna oltre agli elenchi |
| `isSending` | un invio è in corso |
| `isDirty` | ci sono novità da calcolare a invio finito |
| `lastProgress` | ultimo invio riuscito |

Limiti: 8 flussi in tutto. Il nono chiude il più vecchio dello stesso telefono; se non ce n'è, viene rifiutato.

**Ciclo**: aperto → fotografia inviata → novità e battiti → chiuso. Si chiude per cambio di vista, pagina nascosta, revoca, disattivazione, rete diversa o 15 secondi senza progressi. Chiudendosi ferma sorveglianze e letture.

### Vista seguita

| `view` | Parametri | Regole |
|--------|-----------|--------|
| `none` | - | solo elenchi |
| `project` | `project` | elenco delle chat |
| `chat` | `project`, `chat` | la chat deve essere aperta nell'app o nell'elenco del progetto |
| `agent`, `shell` | più `item` | l'elemento deve appartenere alla chat |
| `files` | `project` | sorveglia il progetto |
| `file` | `project`, `path` | percorso accettato da `resolve` |
| `git` | `project`, `all`, `rows` | al massimo 10.000 righe |

I progetti si indicano con l'identificativo attuale, mai con il percorso.

### Stato del collegamento (nella pagina)

```text
             fotografia ricevuta
 riconnessione ───────────────▶ in tempo reale
      ▲  │                           │
      │  │ 12 s senza riuscire       │ 12 s di silenzio o errore
      │  ▼                           ▼
      │ non collegato          riconnessione
      └──── nuovo tentativo ◀────────┘
```

- Fuori da "in tempo reale" si mostra l'ora dell'ultima novità o battito.
- 401 porta a "telefono non più collegato", senza altri tentativi.
- Se una vista non si può sorvegliare, il collegamento è attivo ma la vista dice che non è in tempo reale.

### Azione

| Campo | Regole |
|-------|--------|
| `id` | 32 cifre esadecimali, create dalla pagina |
| `name` | una di quelle in [actions.md](./contracts/actions.md) |
| `params` | controllati uno per uno; un nome sconosciuto non viene eseguito |

```text
ricevuta ─▶ permesso? ─no─▶ rifiutata
              │ sì
              ▼
         già vista? ─sì─▶ stesso esito
              │ no
              ▼
      salvata "iniziata" ─▶ eseguita ─▶ riuscita | rifiutata
              │
              └─ app chiusa nel frattempo ─▶ da controllare

esito chiesto per un id mai visto ─▶ annullata (una copia in ritardo è rifiutata)
```

### Versione di un file

Data di modifica, dimensione e identità sul disco, unite in un testo opaco. Accompagna ogni parte letta e le azioni di rinomina, spostamento ed eliminazione.

### Trasferimento Git

Uno per repository: `kind` (push o pull), `isRunning`, `problem`. L'esito negativo resta finché l'utente lo chiude o ne avvia un altro.
