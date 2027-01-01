# Contratto: codice condiviso e solo client

## Che cosa compila l'app iOS

| Cartella o file | Contenuto | Anche in |
|-----------------|-----------|----------|
| `Sources/Link/` | identità, QR, rete, collegamento verificato, ricerca, cifratura degli avvisi | Mac |
| `Sources/Remote/` | client: modelli ricevuti, novità, azioni, invii, elenco con più Mac | Mac, per i test |
| file elencati uno per uno nel progetto Xcode | regole e disegno comuni, vedi [research.md](../research.md) R1 e R2 | Mac, e Windows per le regole |
| `iOS/Native/` | schermate e funzioni del telefono | nessuno |

## Regole

1. In `Sources/Remote/` niente SwiftUI, AppKit, UIKit o accesso ai progetti. Ogni richiesta passa da `MacConnection`.
2. Una regola che decide *che cosa* mostrare non si scrive in `iOS/Native/`. Se manca, si aggiunge alla logica condivisa o arriva pronta dal Mac.
3. Un file condiviso non contiene `#if os(iOS)` per cambiare una regola, solo per nomi e componenti di sistema.
4. Nell'app iOS non entrano mai i file della terza riga di R1. Lo controlla `scripts/make_ipa.sh`, che ferma la preparazione se nell'elenco dei file compilati ne trova uno.
5. Il motore per Windows non include `Sources/Link/`, `Sources/Remote/` e `Sources/Phone/`.

## Controlli

- `swift build` e `swift test`: Mac, e client dell'iPhone contro il server vero.
- `COLLECTION_ENGINE=1 swift build --scratch-path .build-engine`: motore.
- `xcodebuild` su ogni pull request (`ios.yml`): app iOS.

Insieme soddisfano FR-011.
