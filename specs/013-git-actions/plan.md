# Piano

- `Sources/Git/GitMenu.swift`: voci dei menu e forma dei moduli. Nessuna interfaccia.
- `Sources/Git/GitSite.swift`: dal remote alle pagine del sito, e issue.
- `Sources/Git/GitActions.swift`: `GitStore.begin` dice che cosa chiedere, `perform` esegue. `Runner` contiene i comandi.
- `Sources/Git/GitStore.swift`: stash nel grafo, filtro, ricerca, confronto.
- `GitCommand.act`: l'unico modo di eseguire un'azione, con lo stesso ambiente di `transfer`.
- Mac: `Sources/Git/GitActionsView.swift` e `GitView.swift`. Windows: `Views/GitActions.cs` e `GitPage.cs`, attraverso `Sources/Engine/GitRequests.swift`.
- iPhone: `iOS/Native/Git/GitActions.swift`, attraverso `Sources/Phone/` (`/api/git/menu`, `/api/git/find`, `git.begin`, `git.perform`) e `Sources/Remote/RemoteGit.swift`.

Le tre interfacce disegnano voci, campi ed esiti generici: un'azione nuova si aggiunge solo nel codice condiviso.
