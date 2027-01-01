# Contratto: pagine e parte nativa dell'app

Le pagine sono in `Resources/web/phone/` e vengono incluse nell'app. Indirizzo: `collection://app/`.

## Risposte del gestore nativo

| Percorso | Da dove |
|----------|---------|
| `/` e i file dell'elenco fisso | dall'app. Ogni altro nome: 404 |
| `/symbol/<nome>.png` | dall'app, disegnato con SF Symbols |
| `/filetype/<nome>.png` | dal Mac con `/api/filetype`, poi dalla memoria. Accetta solo lettere e cifre |
| `/api/…` | dal Mac, solo con il gettone della pagina; altrimenti 401 senza contattarlo |

- **Gettone**: 32 byte casuali, nuovi a ogni avvio, dati solo alla pagina principale prima dei suoi script. Il gestore lo toglie e mette la chiave vera, che nessuna pagina riceve mai.
- **Intestazioni dalla pagina**: passano al Mac solo `Content-Type` e `Accept`. `/api/pair` e `/api/mac` non si possono chiedere dalla pagina.
- **Flusso**: ogni pezzo arriva alla pagina appena ricevuto. Se la pagina annulla, il collegamento si chiude.
- **Mac non raggiungibile**: la richiesta fallisce come senza rete. La pagina riprova come oggi, e intanto la parte nativa cerca il Mac.

## Politica dei contenuti

Come quella attuale, con `collection:` al posto di `'self'`, che nei riquadri isolati non varrebbe. I riquadri restano `sandbox="allow-scripts"`, mai `allow-same-origin`, e per loro `connect-src` è `'none'`.

## Messaggi dalla pagina

Un solo canale, `app`. Si accettano solo dalla pagina principale (`frameInfo.isMainFrame`); gli altri si ignorano.

| Messaggio | Effetto |
|-----------|---------|
| `{type:"settings"}` | apre le impostazioni native |
| `{type:"unlinked"}` | l'app chiede `/api/mac`; solo se il Mac risponde 401 passa a "revocato" |
| `{type:"copy",text}` | copia negli appunti |

Nessun messaggio può compiere azioni sul Mac, cambiare il blocco o leggere dati salvati.

## Navigazione

Il `WKWebView` non lascia mai `collection://app/`. Un indirizzo `http` o `https` aperto con un tocco dalla pagina principale va al browser; ogni altro si rifiuta.
