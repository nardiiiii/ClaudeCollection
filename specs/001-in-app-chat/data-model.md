# Data Model: Chat con Claude dentro l'app

**Spec**: [spec.md](./spec.md) | **Research**: [research.md](./research.md)

La conversazione appartiene a Claude Code e risiede nel suo file `.jsonl`. L'app lo legge soltanto. In memoria tiene lo stato delle chat aperte, nelle preferenze le scelte dell'utente.

`ChatSession`, già presente in `App.swift`, resta la voce dell'elenco. La chat aperta è un tipo distinto, `LiveChat`.

## LiveChat (in memoria)

| Campo | Significato | Regole |
|-------|-------------|--------|
| `id` | id della conversazione | UUID, uguale all'id di Claude Code; una sola `LiveChat` per id |
| `projectPath` | cartella di lavoro | deve esistere all'avvio |
| `title` | titolo mostrato | dalla cronologia o dal primo messaggio |
| `items` | messaggi e azioni in ordine | si aggiungono in fondo; i precedenti si caricano in testa |
| `state` | stato attuale | vedi sotto |
| `mode` | modalità di consenso | aggiornata solo da quanto conferma Claude Code |
| `surface` | `chat` o `embeddedTerminal` | una sola attiva |
| `pending` | richieste in attesa | in ordine di arrivo |
| `queued` | messaggi scritti prima che Claude sia pronto | inviati in ordine |
| `queue` | messaggi scritti mentre Claude lavora | solo in memoria; consegnati subito a Claude Code, escono quando li legge; in pausa dopo un'interruzione (FR-043) |
| `hasTranscript` | esiste già una conversazione salvata | decide tra `--resume` e `--session-id` |

### Stati

```text
starting ──pronto──▶ ready ──invio──▶ working ──risultato──▶ ready
                                        │  ▲
                                richiesta  risposta
                                        ▼  │
                                      waiting
qualsiasi stato ──uscita inattesa o errore──▶ failed ──riprova──▶ starting
ready ──cambio vista──▶ switching ──▶ ready
ready ──inattiva──▶ suspended ──invio──▶ starting
qualsiasi stato ──chiusura──▶ closed
```

- Da `working` e `waiting` servono conferme per chiudere, cambiare vista o uscire dall'app (FR-023, FR-027, FR-040).
- `suspended` si applica secondo FR-042: nessun processo attivo, conversazione e modalità conservate. Per l'utente la chat risulta pronta.
- L'interruzione riporta a `ready` e conserva il testo parziale (FR-007).
- Un errore di turno resta nella conversazione e lascia la chat utilizzabile. `failed` indica che il processo è terminato.

## ChatItem

| Variante | Campi |
|----------|-------|
| `user` | id, testo, data |
| `assistant` | id, testo, in corso sì/no |
| `tool` | id, nome, riepilogo, dettagli, esito |
| `notice` | id, tipo (interruzione, errore, limite raggiunto), testo, azione proposta |

- L'esito di `tool` è `running`, `succeeded`, `failed` o `denied`, e si collega all'azione tramite il suo id.
- Il testo progressivo viene sostituito dal messaggio completo quando arriva, senza duplicati.
- Le righe di servizio e quelle di ragionamento vuote non generano elementi.

## PendingRequest

| Campo | Significato |
|-------|-------------|
| `requestId` | id da riportare nella risposta |
| `kind` | `permission`, `question` o `plan` |
| `toolName`, `input` | azione richiesta; l'input va restituito senza modifiche, salvo le risposte alle domande |
| `suggestions` | regole proposte per "Approva simili"; se assenti il pulsante non compare |

Ogni richiesta riceve una sola risposta. Se il processo termina o il turno viene interrotto, le richieste pendenti decadono.

## PermissionMode

| Valore | Etichetta | Selezionabile |
|--------|-----------|---------------|
| `default` | Chiedi sempre | sì |
| `acceptEdits` | Accetta le modifiche ai file | sì |
| `auto` | Automatica | sì; se Claude la rifiuta (dipende dal modello) la chat torna alla modalità effettiva e lo segnala |
| `plan` | Pianificazione | sì |
| `dontAsk`, `bypassPermissions`, altro | Solo azioni già permesse, Nessuna richiesta, il valore stesso; con "(dalla tua configurazione)" | no, solo mostrato; con `bypassPermissions` compare un avviso |

## Preferenze (UserDefaults)

| Chiave | Valori | Iniziale |
|--------|--------|----------|
| `terminal` (esistente) | `App`, `Terminal`, `iTerm` | assente: l'app chiede e le Impostazioni mostrano "Chiedi alla prima chat" (FR-017) |
| `chatListStyle` | `popover`, `sidebar` | `popover` |
| `notificationsEnabled` | sì/no | sì |
| `trustedPaths` | percorsi confermati nell'app | vuoto |
| `extraFlags` (esistente) | testo | vuoto |

La presenza della chiave `terminal` equivale a una scelta esplicita, perché oggi viene scritta solo quando l'utente cambia il selettore.
