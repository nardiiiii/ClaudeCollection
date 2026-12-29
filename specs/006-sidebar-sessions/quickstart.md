# Quickstart: verifica delle sessioni sotto i progetti

## Prerequisiti

- Mac: Xcode o Command Line Tools. Windows: Swift 6.4.4 e .NET SDK 10.
- Una cartella principale con un progetto `beta` e una cartella `gruppo` che contiene il progetto `alfa`.
- Le prove a mano aprono chat vere: basta aprirle senza inviare messaggi, tranne dove è indicato. I messaggi usano l'abbonamento a Claude.

## Controlli automatici

```sh
swift build                                                      # Mac
COLLECTION_ENGINE=1 swift build --scratch-path .build-engine     # motore, su Mac
swift test                                                       # una volta, alla fine
```

Su Windows: `scripts/build-windows.ps1`, poi `dist\windows\ClaudeCollection.exe`. `EngineTests` gira solo con il motore: su Windows con `swift test`, su Mac con `COLLECTION_ENGINE=1 swift test --scratch-path .build-engine`.

## Prove a mano, su entrambe le edizioni

| # | Passi | Risultato atteso |
|---|-------|------------------|
| 1 | Aprire due chat in `beta` | Due righe rientrate sotto `beta`, con linea continua che finisce sull'ultima |
| 2 | Aprire una chat su `gruppo` e una su `alfa` | Quella di `gruppo` sta prima di `alfa`; l'altra sotto `alfa` |
| 3 | Comprimere `gruppo` | `alfa` e la sua chat spariscono, la chat di `gruppo` resta |
| 4 | Dalla vista Git di `beta`, clic sulla chat di `gruppo` | Si apre la chat; `gruppo` è selezionata e la riga della chat evidenziata |
| 5 | Mettere `beta` tra i preferiti, poi attivare l'elenco unico | Le chat seguono il progetto e compaiono una volta sola |
| 6 | Mettere `gruppo` tra i preferiti | La sua chat sta solo tra i preferiti, non sotto il livello nell'albero |
| 7 | Cercare `alfa` | Restano `gruppo` e `alfa` con le loro chat |
| 8 | Inviare un messaggio che chiede un permesso | Lo stato passa da "al lavoro" ad "aspetta una risposta", poi a "pronta" |
| 9 | Tasto destro → "Chiudi chat" su una chat ferma e su una al lavoro | La prima si chiude, la seconda chiede conferma |
| 10 | Scorrere l'elenco con le frecce | Si attraversano le chat senza restare bloccati e senza aprirle |
| 11 | Tema chiaro e scuro, barra laterale stretta | Linea visibile, titolo troncato e intero nel suggerimento |

Con 200 progetti e 20 chat, di cui 5 al lavoro, l'elenco scorre senza scatti (SC-004).
