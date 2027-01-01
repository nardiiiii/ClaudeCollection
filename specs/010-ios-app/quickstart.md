# Guida alle prove: App per iPhone al posto del portale web

## Che cosa serve

- Xcode 27 e i simulatori: già presenti su questo Mac.
- Un iPhone vero con iOS 26 o successivo, il cavo e un account Apple gratuito aggiunto in Xcode.
- WireGuard che dia accesso a tutta la rete di casa.
- L'accesso al router, per cambiare l'indirizzo del Mac.
- Un secondo computer, o un programma di prova sul Mac, per la parte dell'estraneo.

## Controlli automatici

```sh
swift build
swift test --filter PhoneLinkTests     # codice QR, reti, ricerca, verifica
swift test                             # tutto, una volta alla fine
COLLECTION_ENGINE=1 swift test --scratch-path .build-engine   # il motore va provato a parte
xcodebuild -project iOS/ClaudeCollection.xcodeproj -scheme ClaudeCollection \
  -destination 'generic/platform=iOS Simulator' build
```

## Installare sull'iPhone durante lo sviluppo

1. Avvia `./scripts/dev.sh`: l'accesso per l'app c'è solo nella versione di sviluppo fino al passo 5.
2. Apri `iOS/ClaudeCollection.xcodeproj` in Xcode e scegli il tuo account in "Signing & Capabilities".
3. Collega l'iPhone, sceglilo in alto e premi ▶.
4. Sull'iPhone, se richiesto, attiva la Modalità sviluppatore e autorizza l'account in Impostazioni › Generali › VPN e gestione dispositivi.

## Prove del passo 3: qui si decide se continuare

| # | Prova | Atteso |
|---|-------|--------|
| 1 | Inquadra il QR sul Mac | collegato in meno di 1 minuto; compare nel pannello del Mac |
| 2 | Chiudi e riapri l'app, in casa | collegata entro 2 secondi |
| 3 | Cambia l'indirizzo del Mac nel router, riapri l'app; 5 volte | trovato entro 10 secondi, senza QR né indirizzo |
| 4 | Come 3, da rete mobile con WireGuard; 5 volte | trovato entro 20 secondi |
| 5 | Mac e iPhone sull'hotspot di un altro telefono, poi di nuovo a casa | trovato in entrambi i luoghi |
| 6 | Un altro computer al vecchio indirizzo, sulla stessa porta, con un altro certificato | non riceve nulla; l'app trova il Mac |
| 7 | Nega l'accesso alla rete locale, poi riapri | l'app lo dice e porta alle Impostazioni |
| 8 | Mac spento; WireGuard spento da fuori; modalità aereo | istruzioni entro 30 secondi; in modalità aereo subito |
| 9 | Registra il traffico sul Mac con `sudo tcpdump -i en0 -A port 47626` | nessun testo leggibile |
| 10 | Revoca l'iPhone ad app aperta | nessun dato entro 1 secondo; l'app propone un nuovo codice |

Per la prova 6 il finto Mac deve accettare TLS 1.3, altrimenti viene rifiutato per la versione e non per l'identità: il Python di macOS non basta, Node sì.

**Se 3, 4 o 6 falliscono ci si ferma** e si rivede il progetto.

## Passo 4: pagine nell'app

- Ripeti nell'app le prove di [009-phone-live/quickstart.md](../009-phone-live/quickstart.md).
- Chiedi a Claude un messaggio con un blocco HTML che prova a leggere `/api/overview`: non deve ottenere nulla.
- Cambia l'indirizzo del Mac mentre una chat è aperta: la vista torna da sola dov'era.
- Attiva il blocco: lo chiede all'apertura e dopo 5 minuti; nell'elenco delle app aperte non si legge nulla.
- iPad nel simulatore, in verticale e orizzontale: nessuna parte tagliata.
- VoiceOver e testo molto grande nelle schermate native.

## Passo 5: sorgente e passaggio

1. Aggiungi la sorgente in AltStore e installa l'app: l'installazione riesce e i permessi sono accettati.
2. Collega il Mac, rinnova la firma, pubblica una versione nuova e aggiorna: l'app resta collegata.
3. Con SideStore: rinnova con WireGuard acceso e poi spento, e annota il risultato nella guida.
4. Aggiorna un Mac che aveva telefoni del portale: un solo avviso, accesso spento, nessuna risposta sulla 47615.
5. Mac a batteria con l'accesso attivo: va in stop da solo.
