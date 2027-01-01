# Data Model: App nativa per iPhone e iPad

**Data**: 2027-01-01 | **Spec**: [spec.md](./spec.md) | **Ricerca**: [research.md](./research.md)

## Sul telefono, salvati

### Mac ricordato (Portachiavi, un elemento per Mac)

Leggibile solo a iPhone sbloccato e solo su questo dispositivo. L'account dell'elemento è l'identità in esadecimale.

| Campo | Tipo | Regole |
|-------|------|--------|
| `identity`, `key`, `port`, `address`, `networks` | come in `specs/010-ios-app` | un nuovo QR con la stessa `identity` rinnova `key`, senza una seconda riga |
| `name` | testo | quello comunicato dal Mac |
| `ownName` | testo facoltativo | scelto dall'utente; vince su `name` |
| `order` | intero | posizione nell'elenco |
| `added` | data | a parità di `order`, prima il più vecchio |

**Passaggio dall'app 1.0.1**: l'elemento `mac`/`linked` diventa il primo Mac; si toglie solo dopo avere riletto il nuovo. Se il Portachiavi non risponde non si tocca nulla.

### Chiave degli avvisi (Portachiavi, una per Mac)

32 byte casuali, leggibili dopo il primo sblocco perché servono a telefono bloccato. Apre solo il testo degli avvisi. Si cancella con il Mac.

### Stato locale (file)

`Application Support/state.json`, con protezione completa del sistema e fuori dai backup.

| Campo | Contenuto |
|-------|-----------|
| `view` | vista aperta: Mac, progetto, chat o percorso |
| `expanded` | righe aperte, per Mac. Un Mac appena collegato è aperto |
| `drafts` | bozze per Mac e chat, con i nomi dei file allegati |
| `mutedMacs` | Mac di cui non si vogliono avvisi |

Gli allegati delle bozze stanno in `Application Support/Bozze/`, con la stessa protezione. Scollegando un Mac si cancella tutto ciò che lo riguarda.

### Preferenze

`isLocked` (esistente), `showsClawd`, `clawdOutfit`, `notificationsEnabled`.

## Sul telefono, solo in memoria

### MacSession (uno per Mac)

| Campo | Contenuto |
|-------|-----------|
| `state` | vedi sotto |
| `overview` | progetti, righe, preferiti, chat aperte, limiti |
| `canWrite`, `boot`, `features`, `version` | dal Mac |
| `lastData` | ora degli ultimi dati |

```text
 opening ──verificato──▶ linked ──flusso caduto──▶ reconnecting ──▶ linked
    │                      │                            │
    └──silenzio──▶ searching ◀──────────────────────────┘
                       │ finiti gli indirizzi
                       ▼
                   notFound(motivo) ──Riprova / rete cambiata / ritorno nell'app──▶ searching

 da qualunque stato con risposta del Mac:  401 ──▶ revoked    versione ──▶ incompatible(app | mac)
```

Lo stato di un Mac non influisce mai sugli altri. `revoked` vale solo se lo dice il Mac verificato.

### RemoteChat, RemoteGit, RemoteOverview

Lo stato ottenuto applicando le novità del [flusso](../009-phone-live/contracts/live-stream.md). Regola: applicarle in ordine dà lo stesso stato di una nuova istantanea.

Ogni elemento ha un `kind`. Uno sconosciuto diventa `unknown`, mostrato con il suo `title`, se c'è, e "Aggiorna l'app per vederlo": mai scartato.

### Riga dell'elenco

`mac` (livello 0) · `folder` · `project` · `chat` (aperta). Identificata da Mac e chiave, perché lo stesso percorso può esistere su due Mac.

### Azione

`id` (32 cifre esadecimali), Mac, nome, stato: `sending` → `done` · `refused(codice, messaggio)` · `notArrived` · `toCheck`. L'esito si chiede, l'azione non si ripete mai da sola, come oggi.

### Allegato in invio

`id`, file, nome, dimensione, inviato fino a, stato: `waiting` → `uploading` → `ready` · `failed(motivo)`. Il messaggio parte solo con tutti gli allegati `ready`.

Limiti: 10 per messaggio, 50 MB ciascuno.

## Sul Mac

### Dati per gli avvisi (uno per telefono collegato)

| Campo | Contenuto |
|-------|-----------|
| `push` | `token`, `topic`, `environment` (`development`/`production`), `key` (chiave degli avvisi), `link` (identificativo casuale del collegamento), `isOn` |

Si cancella con la revoca, o quando Apple risponde che il gettone non vale più. Non sta nelle preferenze con `PhoneDevice`, che resta com'è, ma nel file qui sotto.

### Chiave per le notifiche (`Application Support/<bundle id>/phone-push`)

Permessi 600, fuori dai backup. `keyID` e `teamID` (10 caratteri ciascuno), `p8`, e i dati `push` dei telefoni. Mai nei registri, mai al telefono.

### Avviso (`attention`, solo in memoria)

Per ogni chat aperta, l'ultimo: `id` casuale, `kind` (`needsAnswer`, `finished`, `failed`), `date`. Si toglie quando la chat riprende a lavorare, riceve risposta o si chiude.

### Allegati ricevuti

`Caches/<bundle id>/Ricevuti/<telefono>/<id>` finché il messaggio non parte; poi nella cartella `Allegati`, con un nome libero. Ciò che resta più di 24 ore si cancella, e così alla revoca. Al massimo 500 MB in attesa per telefono.
