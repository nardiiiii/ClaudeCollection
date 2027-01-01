# Data Model: App per iPhone al posto del portale web

**Data**: 2027-01-01 | **Spec**: [spec.md](./spec.md) | **Ricerca**: [research.md](./research.md)

## Sul Mac, salvati

### Identità (`Application Support/<bundle id>/phone-identity`)

La chiave privata P-256, 32 byte, permessi 600, fuori dai backup. Si crea alla prima attivazione dell'accesso.

- Se il file manca o non è valido se ne crea una nuova e si cancellano i telefoni collegati con l'app: non riconoscerebbero più il Mac.
- Il file si scrive in modo atomico e non si sovrascrive mai se è valido.

### PhoneDevice (`phoneDevices`, esistente)

| Campo | Tipo | Note |
|-------|------|------|
| `id`, `name`, `added`, `keyDigest`, `isReadOnly` | come oggi | |
| `isApp` | Bool facoltativo | vero se collegato con l'app. Assente = portale web |

Una chiave vale solo sulla porta da cui è nata. Al passo 5 i telefoni senza `isApp` vengono cancellati, e il campo resta soltanto per riconoscerli.

### Preferenze

| Chiave | Contenuto |
|--------|-----------|
| `phoneAppEnabled` | accesso per l'app attivo. Nuova, all'inizio falsa: non eredita `phoneEnabled` |
| `phoneReplacedNotice` | da mostrare una volta a chi aveva telefoni del portale |
| `phoneActions` | come oggi |
| `phoneEnabled`, `phoneAddress`, `phoneWriteNoticeShown` | cancellate al passo 5 |

## Sul telefono, salvati

### Mac ricordato (Portachiavi, un solo elemento)

Accessibile solo a iPhone sbloccato e solo su questo dispositivo.

| Campo | Tipo | Regole |
|-------|------|--------|
| `identity` | 32 byte | impronta ricevuta con il QR; cambia solo con un nuovo QR |
| `key` | testo | chiave del telefono |
| `port` | intero | 1-65535 |
| `address` | IPv4 | ultimo indirizzo verificato |
| `networks` | elenco, massimo 5 | dalla più recente, senza doppioni |

### Rete ricordata

| Campo | Tipo | Regole |
|-------|------|--------|
| `address` | IPv4 | indirizzo del Mac in quella rete |
| `prefix` | 8-30 | ampiezza della rete |

- Due reti sono uguali se hanno lo stesso indirizzo di rete e la stessa ampiezza.
- Indirizzi da provare: tutti quelli della rete, tranne primo e ultimo, se `prefix` è almeno 22; altrimenti i 256 attorno a `address`.
- Per il Wi-Fi dell'iPhone, se non è tra le reti ricordate, `address` è quello dell'iPhone.

### Preferenze dell'app

`isLocked`: blocco con Face ID, all'inizio falso. Filtri, schede e cartelle chiuse restano nella memoria della pagina, come oggi. Scollegando il Mac si cancella tutto.

## Stati

### Collegamento (sul telefono)

```text
 senza Mac ──QR valido──▶ collegamento ──▶ collegato ◀──────────┐
     ▲                                       │ nessuna risposta  │ trovato e verificato
     │ scollega                              ▼                   │
     └──────────── revocato ◀──401── ricerca ───────────────────┘
                                             │ fine del giro
                                             ▼
                                        non trovato (motivo) ──Riprova, rete cambiata, ritorno nell'app──▶ ricerca
```

- Motivi di "non trovato": senza rete, permesso di rete locale negato, rete troppo grande, nessun Mac.
- "Revocato" vale solo se lo dice il Mac verificato. Un estraneo che risponde 401 non arriva a questo punto.
- "Versione non compatibile" è uno stato a parte, con il programma da aggiornare.
- Durante la ricerca la vista aperta resta sotto, ferma.

### Esito di un tentativo

`verified` (è il Mac), `stranger` (risponde, ma non è lui), `silent` (nessuna risposta), `denied` (permesso mancante).

### Blocco

Sbloccato → bloccato all'apertura e dopo 5 minuti in secondo piano → sbloccato con Face ID, Touch ID o codice. Finché è bloccato il contenuto non si vede, ma il collegamento può già partire.
