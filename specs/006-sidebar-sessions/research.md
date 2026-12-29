# Research: Sessioni attive sotto i progetti

## 1. Dove sta la regola della posizione

- **Decision**: funzione pura in `Sources/Projects/SidebarRow.swift`, applicata dopo `SidebarNode.visible`; nel motore il risultato entra in `projects.rows`.
- **Rationale**: le regole condivise stanno in Swift. Dopo `visible` le sottocartelle compresse non ci sono più, quindi "prima delle sottocartelle" e "anche da compressa" valgono senza casi particolari.
- **Alternatives considered**: chat come figli in `SidebarNode`: sparirebbero comprimendo e avrebbero l'ordinamento delle cartelle. Unione in C# tra righe e `chats.changed`: regola scritta due volte.

## 2. Come arrivano gli aggiornamenti a Windows

- **Decision**: nessun evento nuovo; le righe portano titolo e stato.
- **Rationale**: `Store.Receive` richiede già le righe a ogni `chats.changed`, che il motore raggruppa. `Sidebar.Update` sostituisce solo le righe diverse.
- **Alternatives considered**: solo l'id nella riga e il resto da `OpenChats`: due fonti che possono non coincidere per un attimo.

## 3. Selezione sul Mac

- **Decision**: riga con `Button` in stile semplice, `selectionDisabled`, senza `tag`; id dell'elenco di un tipo proprio, mai `String`.
- **Rationale**: `List(selection:)` contiene percorsi di progetti, e una `String` come id verrebbe presa per una selezione, come avverte `SidebarNode.ID`. Il progetto resta selezionato e la chat ha lo sfondo già usato nel riquadro.
- **Alternatives considered**: selezione mista di progetti e chat: cambierebbe `selectedPath`, usato in tutta l'app.

## 4. Selezione e tastiera su Windows

- **Decision**: `IsItemClickEnabled` con `ItemClick` per aprire la chat, anche con Invio; in `SelectionChanged` una riga di chat riporta la selezione al progetto.
- **Rationale**: `ItemClick` insieme alla selezione singola è già usato in `Composer.cs`, e il ritorno della selezione già esiste per le righe non selezionabili. Le frecce attraversano le chat senza aprirle.
- **Alternatives considered**: `Button` nella riga: due elementi per la tastiera, e fuori dal pulsante il clic selezionerebbe la riga. Aprire la chat alla selezione: basterebbe scorrere con le frecce per cambiare chat.
- **Da provare**: che il fuoco resti sulla riga quando la selezione torna al progetto.

## 5. Linea di collegamento

- **Decision**: un tratto verticale sotto l'icona della cartella, con un gomito verso ogni chat; nell'ultima si ferma al gomito. Colore dei separatori del sistema.
- **Rationale**: ogni riga disegna il proprio pezzo sapendo solo se è l'ultima, quindi funziona con le righe create a richiesta.
- **Alternatives considered**: una linea unica sopra l'elenco: va ricalcolata a ogni scorrimento.

## 6. Contenuto della riga

- **Decision**: avatar, titolo su una riga, simbolo di stato; stessi componenti e testi del riquadro. Titolo completo e stato nel suggerimento e per i lettori di schermo. Il nome del progetto non si ripete.
- **Rationale**: la stessa chat si riconosce nei due posti; gli stati hanno simboli diversi, non solo colori.

## 7. Strumenti disponibili

- **Decision**: verificare su GitHub o dopo aver installato gli strumenti.
- **Rationale**: su questo PC non c'è Swift, il solo SDK .NET è l'8 mentre l'app chiede il 10, e l'app Mac si compila solo su macOS. `release.yml` compila entrambe le edizioni sulle proposte di modifica (quella Windows se `WINDOWS_RELEASE` è `true`).
