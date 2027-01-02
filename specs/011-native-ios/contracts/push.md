# Contratto: notifiche ad app chiusa

Dal Mac ad Apple, poi al telefono. Non esiste alcun server del progetto.

## Quando parte

Un avviso riguarda una chat aperta che aspetta una risposta, ha finito o si è fermata.

| Situazione del telefono | Che cosa succede |
|-------------------------|------------------|
| flusso aperto | nessun invio: l'app vede `attention` e crea la notifica |
| nessun flusso aperto | invio subito |
| flusso chiuso senza conferma, dopo l'avviso | invio se l'avviso vale ancora |
| avvisi spenti, telefono revocato, chiave mancante | nessun invio |

Andando in secondo piano l'app chiude i flussi, così il Mac lo sa subito.

## Richiesta

```http
POST /3/device/<token>
authorization: bearer <JWT ES256: kid, iss = team, iat>
apns-topic: <topic>
apns-push-type: alert
apns-priority: 10
apns-expiration: <adesso + 1 ora>
apns-collapse-id: <HMAC della chat con la chiave degli avvisi, 32 cifre>
```

Host `api.push.apple.com` o `api.sandbox.push.apple.com`, secondo `environment`. Il JWT si rinnova ogni 50 minuti.

```json
{"aps":{"alert":{"title":"ClaudeCollection","body":"C'è una novità in una chat"},"sound":"default","mutable-content":1},
 "l":"<link>","e":"<AES-GCM, base64>"}
```

`e` contiene `mac`, `project`, `title`, `kind`, `projectID`, `chat` e `attention`, legati a `l`: con un altro `l` non si apre (`NoticeBox`). Mai testo di Claude, comandi o nomi di file.

## Sul telefono

- L'estensione cerca la chiave con `link`, decifra e scrive i testi. Se non riesce, lascia quello generico.
- Un tocco apre quella chat dopo l'eventuale blocco. Nessun pulsante di consenso nella notifica.
- L'identificativo della notifica è quello di `apns-collapse-id`: un avviso nuovo sostituisce il precedente, e l'app non ne mostra uno già visto.
- Ricollegandosi, l'app toglie le notifiche delle chat che non hanno più un avviso.

## Risposte di Apple

| Risposta | Effetto |
|----------|---------|
| 200 | fatto |
| 410, `BadDeviceToken`, `DeviceTokenNotForTopic` | si cancella il gettone; il telefono si registra di nuovo alla prossima apertura |
| 403 (`InvalidProviderToken`, `ExpiredProviderToken`) | un solo nuovo tentativo con un JWT nuovo; poi la chiave risulta non valida nelle impostazioni del Mac e nell'app |
| 429, 5xx, nessuna rete | fino a 3 tentativi in un minuto, se l'avviso vale ancora |

## Impostazioni del Mac

Nel riquadro del telefono: file `.p8`, Key ID, Team ID, "Invia una prova", "Togli". Il file scelto si copia e non si modifica. Gli errori si mostrano in parole, senza chiavi né gettoni.
