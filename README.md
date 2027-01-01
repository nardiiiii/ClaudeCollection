# ClaudeCollection

App per macOS e Windows che raccoglie tutti i tuoi progetti di [Claude Code](https://claude.com/claude-code) in un'unica finestra.

- Cerca i progetti in una o più cartelle che scegli, a qualsiasi livello di profondità ([cosa è un progetto](#cosa-è-un-progetto)), e li mostra ad albero o in un elenco unico
- Permette di aprire chat anche sulle cartelle che contengono più progetti, per lavorare su tutti insieme
- Apre con un clic una **nuova chat** con Claude dentro l'app o nel terminale (Terminale o iTerm sul Mac, Terminale di Windows sul PC), a scelta nelle Impostazioni
- Nelle chat dentro l'app mostra le azioni di Claude, chiede i consensi con pulsanti e può passare al **terminale incorporato** sulla stessa conversazione
- Mostra sopra il campo di testo i **subagenti** al lavoro: con un clic si apre la conversazione di ognuno, che si aggiorna mentre lavora
- Mostra lì anche i **comandi aperti in background**, come un server di sviluppo: con un clic si legge l'output dal vivo e si possono interrompere
- Sopra il campo di testo **Clawd** recita quello che Claude sta facendo, con un aiutante per ogni subagente e un guardaroba (clic destro); si nasconde dalle Impostazioni
- Mostra il **diff** di ogni modifica ai file, prima del consenso e dopo, e il codice a colori
- Mostra nella conversazione **immagini**, file condivisi da Claude, formule, diagrammi Mermaid, SVG, anteprime HTML, elenchi di attività, fonti web e il ragionamento, quando Claude lo rende disponibile
- Mostra in alto a sinistra i **limiti dell'abbonamento**, con una previsione di quando finiranno, e per ogni chat quanto **contesto** è occupato
- Scrivendo `/` elenca comandi e skill disponibili; con ↑ e ↓ richiama i messaggi già inviati
- **Suggerisce il messaggio successivo** nel campo di testo vuoto, come Claude Code nel terminale: con Tab o → lo si inserisce. Si disattiva con `promptSuggestionEnabled: false` in `~/.claude/settings.json`
- Permette di scegliere il **modello** di Claude per ogni chat, anche a conversazione iniziata
- Permette di mettere **messaggi in coda** mentre Claude lavora: li legge al primo passo utile, senza aspettare la fine della risposta. Con **Invia subito** si ferma e legge il messaggio all'istante
- Le chat dentro l'app partono con i permessi in modalità **Automatica**: Claude valuta da sé quali azioni sono sicure. Si cambia in ogni chat, o per tutte con `permissions.defaultMode` in `~/.claude/settings.json` (`"default"` per chiedere sempre)
- **Allega file** ai messaggi con la graffetta, trascinandoli o incollandoli, screenshot compresi, con anteprima per le immagini
- Tiene al lavoro **più chat insieme**, con indicatori nell'elenco dei progetti, notifiche e un riquadro in basso nella barra laterale con tutte le chat aperte e il loro stato; le chat aperte compaiono anche sotto il loro progetto nella barra laterale, anche se la cartella è compressa, e un clic le apre
- Elenca le **chat precedenti** di ogni progetto e le riprende, anche se iniziate nel terminale
- **Rinomina le chat** dalla matita in alto nella chat, con un doppio clic sul titolo o dal menu del tasto destro nella barra laterale e negli elenchi; il nome vale anche in Claude Code nel terminale
- Vista **File** stile Finder o Esplora file: apri, rinomina, copia/incolla, trascina, anteprima con spazio, cestino; si aggiorna da sola quando i file cambiano sul disco e la ricerca per nome risponde a ogni lettera; i file nascosti si mostrano dalle Impostazioni. Le stesse azioni sono nel menu del tasto destro dei progetti nella barra laterale; le cartelle scelte nelle Impostazioni, e quelle che le contengono, non si possono rinominare né cestinare da lì
- Apre la cartella del progetto nel Finder (o in Esplora file) e nel terminale (iTerm se installato, altrimenti Terminale; sul PC Terminale di Windows, altrimenti PowerShell)
- Vista **Git**: grafo dei branch e dei commit, che parte dalle modifiche non committate, con i file e il diff di ogni commit; due pulsanti fanno push e pull (il pull solo se è fast-forward). Mentre è aperta segue i cambiamenti sul disco e ogni minuto controlla con `git fetch` se sul remote ci sono novità
- **Consulta dal telefono** (solo Mac): collegando un telefono con un codice QR, si seguono da lì chat, file e stato Git in tempo reale, e si può anche scrivere a Claude e rispondere ai suoi consensi. Vedi [Dal telefono](#dal-telefono)
- **Raggiungibile da iPhone** (solo Mac): permette di aprire dall'app Claude dell'iPhone chat che lavorano in un progetto di questo Mac
- Preferiti, ricerca, icona nella barra dei menu o vicino all'orologio e scorciatoie da tastiera, che si cambiano nelle Impostazioni

## Dal telefono

Con **Consulta dal telefono** il Mac mostra un codice QR da inquadrare con la fotocamera dell'iPhone. Il codice vale una volta sola, per 10 minuti. Il portale è spento finché non lo attivi.

Dal telefono si vede, in tempo reale:

- la risposta di Claude mentre viene scritta, per le chat aperte nell'app del Mac; per quelle condotte nel Terminale, ogni messaggio appena viene salvato
- agenti e comandi in background, con l'output che cresce
- consensi e domande di Claude, per intero, comprese le differenze dei file
- messaggi in coda, modalità, modello e spazio occupato nel contesto
- progetti, chat, file (anche quelli di testo molto grandi, letti a parti), cronologia Git, modifiche non ancora in un commit e differenze
- i limiti dell'abbonamento

Dal telefono si può:

- scrivere a Claude, mettere in coda o inviare subito, interrompere, dare o negare un consenso, rispondere a una domanda
- iniziare una chat o riprenderne una salvata, rinominarla, cambiare modello e modalità di consenso (quella automatica sì, l'accesso completo no)
- creare, rinominare, duplicare, spostare e mettere nel Cestino file e cartelle del progetto
- fare push e pull, dopo una conferma

Ogni telefono collegato può scrivere da subito, anche quelli collegati prima di questa versione: il Mac lo segnala una volta. Dal Mac si toglie la scrittura a un singolo telefono, o lo si revoca, dallo stesso pannello dove lo si collega; l'effetto è immediato, anche a pagina aperta.

L'indirizzo del portale risponde solo sulla rete di casa, mai da internet. Da fuori casa si passa da [WireGuard](https://www.wireguard.com), che cifra il collegamento: l'app non ne aggiunge una propria. Dentro casa il collegamento non è cifrato, quindi chi è già su quella rete potrebbe intercettarlo; per evitarlo si tiene WireGuard acceso anche lì.

Restano solo sul Mac: l'accesso completo, la fiducia verso una cartella (una chat in una cartella non ancora approvata si apre dal Mac), il terminale incorporato, gli allegati, le anteprime HTML e i file nascosti. Eliminare un file va sempre nel Cestino, anche dal telefono.

## Requisiti

Su tutti i sistemi servono Claude Code 2.1.358 o successivo (il comando `claude` deve funzionare nel terminale) e, solo per la vista Git, Git 2.31 o successivo.

**Mac**

- Mac con chip Apple (M1 o successivo)
- macOS 26 (Tahoe) o successivo
- Xcode o i Command Line Tools (`xcode-select --install`) solo per compilare

**Windows**

- PC a 64 bit (x64) con Windows 11
- Claude Code installato in Windows: quello dentro WSL non è ancora supportato

## Installare

Dalla [pagina delle release](https://github.com/nardiiiii/ClaudeCollection/releases/latest) scarica:

- **Mac**: `ClaudeCollection-<versione>-arm64.dmg`. Aprilo e trascina l'app in Applicazioni.
- **Windows**: `ClaudeCollection-<versione>-win-Setup.exe`. Aprilo: installa l'app per il tuo utente, senza permessi di amministratore, e la aggiunge al menu Start.

L'app per Windows non è firmata, quindi alla prima apertura può comparire l'avviso "PC protetto da Windows". Se il file viene dalla pagina qui sopra, scegli **Ulteriori informazioni → Esegui comunque**.

Una release può contenere solo la versione per Mac: in quel caso l'ultima per Windows è in una release precedente.

### Differenze su Windows

Le funzioni sono le stesse, con l'aspetto e le abitudini di ciascun sistema. Su Windows:

- chiudendo la finestra l'app resta attiva vicino all'orologio, così le chat continuano; si cambia nelle Impostazioni
- le Impostazioni si aprono dalla barra laterale, perché non c'è la barra dei menu; per lo stesso motivo "Nuova cartella" e "Nuovo file" stanno solo nel menu del tasto destro
- le scorciatoie usano Ctrl o un tasto funzione invece di ⌘, e si può cambiare anche quella delle Impostazioni, che sul Mac è sempre ⌘,; F5 aggiorna sempre
- le immagini su internet nelle risposte si caricano dopo una conferma che mostra l'indirizzo completo
- i file nominati nelle chat e nella vista Git si mostrano in Esplora file, senza aprirli
- mentre la vista File o Git è aperta, Windows non lascia rinominare da Esplora file le cartelle che contengono il progetto; dall'app si può
- tornando a una chat da File o Git si ritrova il punto che si stava leggendo; sul Mac la chat riparte dal fondo
- aprendo o chiudendo una cartella nella barra laterale le righe compaiono e spariscono subito, senza l'animazione del Mac
- nella casella della chat i pulsanti non hanno un riquadro finché non ci si passa sopra, e il bordo si evidenzia mentre si scrive
- le richieste di Claude (permessi e domande) restano fisse sopra il campo di testo invece di scorrere con i messaggi, perché la pagina dei messaggi non può approvare nulla; finché ce n'è una, Clawd poggia lì
- i progetti e le chat dentro WSL non compaiono
- "Consulta dal telefono", sia per leggere sia per scrivere, e "Raggiungibile da iPhone" restano solo sul Mac: è una differenza voluta

## Compilare ed eseguire

```sh
./scripts/dev.sh          # sviluppo: ricompila e riavvia l'app a ogni salvataggio
./scripts/build.sh        # compila e installa in /Applications/ClaudeCollection.app
./scripts/make_dmg.sh     # crea dist/ClaudeCollection-<versione>-arm64.dmg da condividere
```

```sh
swift test                                                        # test automatici, senza usare Claude
CLAUDE_LIVE_TESTS=1 swift test --filter LiveClaudeTests           # prove con il vero Claude: consumano l'abbonamento
```

L'app per Windows si compila su un PC con Swift 6.4 e .NET 10: `scripts/build-windows.ps1` la compila, `scripts/pack-windows.ps1` crea l'installazione. Il workflow [Windows](.github/workflows/windows.yml) fa entrambe le cose e prova l'app con un finto Claude.

Non serve un progetto Xcode: l'app è un pacchetto Swift. L'unica dipendenza è [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (licenza MIT), usata per il terminale incorporato e scaricata alla prima compilazione. Formule e diagrammi usano [KaTeX](https://katex.org) 0.19.2 e [Mermaid](https://mermaid.js.org) 13.0.0 (licenza MIT), già inclusi in `Resources/web/`. Clawd è disegnato da [busy-clawd](https://github.com/samyin999/busy-clawd) di samyin999 (licenza MIT), anch'esso incluso: `scripts/make_clawd.sh` lo ricrea. Il personaggio Clawd appartiene ad Anthropic, che non ha realizzato né approvato quest'app.

## Struttura

| File | Contenuto |
|------|-----------|
| `Sources/App.swift` | modello, elenco delle chat di Claude, avvio delle chat, interfaccia principale |
| `Sources/Chat/` | chat dentro l'app: dialogo con Claude Code, conversazione, consensi, terminale incorporato, notifiche |
| `Sources/Limits/` | limiti dell'abbonamento: letture, previsione, riquadro e grafico |
| `Sources/Files.swift` | vista File (navigazione e operazioni sui file) |
| `Sources/FolderWatcher.swift` | avvisi del sistema quando i file di un progetto cambiano |
| `Sources/ProjectFiles.swift` | le stesse operazioni sui progetti della barra laterale |
| `Sources/Git/` | vista Git: lettura del repository, modifiche, cronologia e grafo |
| `Sources/Phone/` | portale per il telefono: collegamento, novità in tempo reale, azioni |
| `Sources/Updates.swift` | controllo e installazione degli aggiornamenti |
| `Resources/web/` | pagina e librerie che disegnano formule e diagrammi, copiate nell'app dagli script |
| `Sources/Engine/` | la stessa logica senza interfaccia, usata dall'app per Windows |
| `Windows/App/` | interfaccia per Windows (C# e WinUI 3) |
| `Windows/SmokeTest/` | prove automatiche della finestra e dell'installazione su Windows |
| `Tests/` | test automatici, con messaggi di Claude Code registrati in `Tests/Fixtures/` |
| `Info.plist` | metadati dell'app |
| `scripts/make_icon.swift` | genera le immagini di `AppIcon.icns` |
| `scripts/dev.sh` | build di sviluppo con riavvio automatico (copia separata in `.dev/`) |
| `scripts/build.sh` / `scripts/make_dmg.sh` | script di build e pacchetto |
| `scripts/update-mac.sh` | incluso nell'app: la sostituisce con la nuova versione e la riapre |
| `scripts/build-windows.ps1` / `scripts/pack-windows.ps1` | build e installazione per Windows |
| `.github/workflows/` | compilano e provano le due app e pubblicano le release |

### Cosa è un progetto

L'app parte da ogni cartella base (Impostazioni → Progetti) e scende finché trova un progetto, cioè una cartella che contiene almeno uno di questi elementi:

- `CLAUDE.md`, `AGENTS.md` o `README.md`
- `.git` o `.claude`
- un manifest: `package.json`, `Cargo.toml`, `pyproject.toml`, `requirements.txt`, `go.mod`, `Package.swift`, `pom.xml`, `build.gradle`, `build.gradle.kts`, `composer.json`, `Gemfile`, `*.xcodeproj` o `*.sln`

Trovato un progetto, non cerca al suo interno. Compare anche una cartella che ha solo chat di Claude, ma in quel caso la ricerca continua nelle sue sottocartelle. Anche le cartelle che contengono progetti, comprese quelle base, si possono aprire con Claude. Le cartelle senza progetti non vengono mostrate; sono sempre escluse quelle nascoste, `node_modules`, `~/Library` e i link simbolici.

### Da dove arrivano le chat

Claude Code salva le conversazioni in `~/.claude/projects/<percorso-codificato>/<id>.jsonl`,
dove il percorso del progetto ha ogni carattere non alfanumerico sostituito da `-`.
All'apertura l'app elenca i file senza leggerli; li legge solo quando si seleziona il progetto.
Di ogni file legge solo l'inizio e la fine, per ricavare titolo e ultimo messaggio.

## Aggiornamenti

All'avvio e poi ogni 15 minuti l'app cerca una nuova versione tra le release di GitHub. Se c'è, mostra un avviso: con un clic la scarica, si chiude, si sostituisce e si riapre da sola. Per controllare subito: menu **ClaudeCollection → Cerca aggiornamenti…** sul Mac, oppure Impostazioni; in questo caso l'app dice anche se il controllo non riesce e perché. Il controllo funziona solo se il repository è pubblico.

## Pubblicare una versione

Il workflow [Build e release](.github/workflows/release.yml) compila il DMG a ogni pull request e a ogni push su `main`. Dopo ogni push riuscito su `main` pubblica una release con tag `v<versione>-build.<numero>`. La versione per Windows si aggiunge alla stessa release quando è pronta: un suo errore non blocca quella per Mac. La build si può avviare anche a mano dalla scheda Actions, senza pubblicare.

L'app propone l'aggiornamento solo se la versione è più alta di quella installata: prima di unire a `main` aumenta `CFBundleShortVersionString` in `Info.plist`, sempre con tre numeri (`1.0.1`).

## Contribuire

1. Crea un branch: `git switch -c nome-della-modifica`
2. Fai le modifiche e verifica con `./scripts/build.sh`
3. Apri una pull request
