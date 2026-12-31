# Piano: Vista File sempre aggiornata e ricerca immediata

**Spec**: [spec.md](./spec.md)

| Parte | Condivisa | Mac | Windows |
|---|---|---|---|
| Elenco in memoria e filtro | `Sources/Projects/FileSearch.swift` | usato da `FileBrowser` | `files.search` con `reread` |
| Cartelle generate | `FileIndex.generated` | uso diretto | `generatedFolders` in `hello` |
| Sorveglianza | – | `Sources/FolderWatcher.swift` (FSEvents) | `Model/FolderWatcher.cs` (`FileSystemWatcher`) |
| Aggiornamento della vista | – | `Sources/Files.swift` | `Views/FilesPage.cs` |

**Scelte**

- La sorveglianza sta nelle interfacce, non nel motore: sono API di sistema diverse, e l'interfaccia sa quando la vista è mostrata. Entrambe riducono gli avvisi a: cartelle toccate, "è cambiato un nome", "rileggi tutto".
- `reread` è deciso dall'interfaccia, quindi il motore non deve sapere se la cartella è sorvegliata: senza sorveglianza è sempre vero.
- Una modifica al solo contenuto non fa rileggere l'elenco dei nomi; data e dimensione si leggono al momento, solo per i risultati.
- La visita del disco è una sola, per livelli e con `Paths.entries`: su Windows è molto più veloce dell'enumeratore di Foundation. I nomi sono preparati in minuscolo una volta sola.
- Si rilegge tutto l'elenco invece di correggerlo cartella per cartella: più semplice, e avviene solo con una ricerca in corso.
- Windows non permette di rinominare una cartella se dentro ce n'è una sorvegliata: la sorveglianza si sospende durante la rinomina e l'eliminazione dall'app.

**Test** (condivisi, in `SessionScannerTests`): che cosa trova la ricerca, rilettura solo a richiesta, limite superato, cartelle ignorate. La sorveglianza si prova con l'app.
