# Contratto: collegamento tra app e Mac

Viste, novità e azioni restano quelle di [live-stream.md](../../009-phone-live/contracts/live-stream.md) e [actions.md](../../009-phone-live/contracts/actions.md). Qui c'è solo ciò che cambia.

## Codice QR

```text
claudecollection://link?v=1&i=<identità>&a=<IPv4>&n=<ampiezza>&p=<porta>&c=<codice>
```

| Campo | Contenuto |
|-------|-----------|
| `v` | versione del formato. Se è più alta di quella conosciuta: "Aggiorna l'app" |
| `i` | SHA-256 della chiave pubblica del Mac (`SubjectPublicKeyInfo`), base64url senza `=` |
| `a`, `n`, `p` | indirizzo attuale del Mac, ampiezza della sua rete, porta |
| `c` | codice che vale una volta, per 10 minuti e finché il pannello è aperto |

Campi sconosciuti si ignorano; uno mancante o non valido rende il codice non valido. Lo schema non è registrato in iOS: la Fotocamera non può aprirlo. Se l'indirizzo del Mac cambia, il pannello mostra un codice nuovo.

## Trasporto

- TCP, porta 47616 (47626 nella versione di sviluppo), solo IPv4 e solo da indirizzi privati.
- TLS 1.3, non meno, senza ripresa di sessioni precedenti.
- L'app confronta l'impronta della chiave del certificato con `i`. Se è diversa chiude: non invia nulla, nemmeno la prima riga della richiesta. Nome, scadenza e firma del certificato non contano.
- HTTP/1.1, una richiesta per collegamento.

Ogni richiesta porta:

```http
Host: mac
Authorization: Bearer <chiave, o codice per /api/pair>
Collection-Protocol: 1
```

## Controlli sul Mac, in quest'ordine

| Controllo | Risposta se fallisce |
|-----------|----------------------|
| indirizzo privato e posto libero | chiusura |
| richiesta completa entro 10 secondi | chiusura |
| `Host: mac` | 421 |
| chiave di un telefono collegato con l'app, o codice valido | 401, senza altro |
| `Collection-Protocol` accettato | 426 con `{"protocol":…,"minimum":…}` |
| il resto, come nel portale | come nel portale |

Chi non ha una chiave valida riceve sempre e solo 401, qualunque percorso chieda. Il Mac non offre pagine su questa porta.

## Richieste nuove

### `POST /api/pair`

`Authorization` porta il codice. Corpo: `{"name":"iPhone"}`, al massimo 40 caratteri, da mostrare nel pannello. Risposta 200: `{"key":"…"}` più i campi di `/api/mac`.

Il 426 non consuma il codice. Dopo 5 codici sbagliati quello in corso viene annullato.

### `GET /api/mac`

L'app la chiede a ogni nuovo collegamento riuscito.

```json
{"protocol":1,"minimum":1,"version":"1.15.0","networks":[{"address":"192.168.1.20","prefix":24}]}
```

`networks` elenca le reti del Mac, Wi-Fi e cavo, senza VPN. L'app ricorda quella che contiene l'indirizzo a cui si è collegata; se nessuna lo contiene, ricorda la prima.

### `GET /api/filetype?name=<estensione o "folder">`

L'icona del Finder, in PNG. Sostituisce `/filetype/…`, che non chiedeva la chiave. I simboli li disegna l'app.

## Compatibilità

- L'app è troppo vecchia se il suo protocollo è minore di `minimum`: "Aggiorna l'app sull'iPhone".
- Il Mac è troppo vecchio se il suo `protocol` è minore del minimo dell'app: "Aggiorna ClaudeCollection sul Mac".
- Campi, eventi e azioni sconosciuti si ignorano o danno `unknownMethod`, come oggi.
