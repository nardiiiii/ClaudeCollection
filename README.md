# ClaudeCollection

App per macOS che raccoglie tutti i tuoi progetti di [Claude Code](https://claude.com/claude-code) in un'unica finestra.

- Cerca i progetti in una o più cartelle che scegli, a qualsiasi livello di profondità ([cosa è un progetto](#cosa-è-un-progetto)), e li mostra ad albero o in un elenco unico
- Permette di aprire chat anche sulle cartelle che contengono più progetti, per lavorare su tutti insieme
- Apre con un clic una **nuova chat** con Claude dentro l'app, nel Terminale o in iTerm, a scelta nelle Impostazioni
- Nelle chat dentro l'app mostra le azioni di Claude, chiede i consensi con pulsanti e può passare al **terminale incorporato** sulla stessa conversazione
- Mostra sopra il campo di testo i **subagenti** al lavoro: con un clic si apre la conversazione di ognuno, che si aggiorna mentre lavora
- Mostra lì anche i **comandi aperti in background**, come un server di sviluppo: con un clic si legge l'output dal vivo e si possono interrompere
- Mostra il **diff** di ogni modifica ai file, prima del consenso e dopo, e il codice a colori
- Mostra nella conversazione **immagini**, file condivisi da Claude, formule, diagrammi Mermaid, SVG, anteprime HTML, elenchi di attività, fonti web e il ragionamento, quando Claude lo rende disponibile
- Mostra in alto a sinistra i **limiti dell'abbonamento**, con una previsione di quando finiranno, e per ogni chat quanto **contesto** è occupato
- Scrivendo `/` elenca comandi e skill disponibili; con ↑ e ↓ richiama i messaggi già inviati
- Permette di scegliere il **modello** di Claude per ogni chat, anche a conversazione iniziata
- **Allega file** ai messaggi con la graffetta, trascinandoli o incollandoli, screenshot compresi, con anteprima per le immagini
- Tiene al lavoro **più chat insieme**, con indicatori nell'elenco dei progetti, notifiche e un riquadro in basso nella barra laterale con tutte le chat aperte e il loro stato
- Elenca le **chat precedenti** di ogni progetto e le riprende, anche se iniziate nel terminale
- Vista **File** stile Finder: apri, rinomina, copia/incolla, trascina, anteprima con spazio, cestino
- Vista **Git** di sola lettura: grafo dei rami e dei commit, che parte dalle modifiche in corso, con i file e il diff di ogni passo
- Preferiti, ricerca, icona nella barra dei menu e scorciatoie da tastiera

## Requisiti

- Mac con chip Apple (M1 o successivo)
- macOS 26 (Tahoe) o successivo
- Xcode o i Command Line Tools (`xcode-select --install`) per compilare
- Claude Code 2.1.358 o successivo (il comando `claude` deve funzionare nel Terminale)
- Git 2.31 o successivo, solo per la vista Git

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

Non serve un progetto Xcode: l'app è un pacchetto Swift. L'unica dipendenza è [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (licenza MIT), usata per il terminale incorporato e scaricata alla prima compilazione. Formule e diagrammi usano [KaTeX](https://katex.org) 0.19.2 e [Mermaid](https://mermaid.js.org) 13.0.0 (licenza MIT), già inclusi in `Resources/web/`.

## Struttura

| File | Contenuto |
|------|-----------|
| `Sources/App.swift` | modello, elenco delle chat di Claude, avvio delle chat, interfaccia principale |
| `Sources/Chat/` | chat dentro l'app: dialogo con Claude Code, conversazione, consensi, terminale incorporato, notifiche |
| `Sources/Limits/` | limiti dell'abbonamento: letture, previsione, riquadro e grafico |
| `Sources/Files.swift` | vista File (navigazione e operazioni sui file) |
| `Sources/Git/` | vista Git: lettura del repository, modifiche, cronologia e grafo |
| `Sources/Updates.swift` | controllo e installazione degli aggiornamenti |
| `Resources/web/` | pagina e librerie che disegnano formule e diagrammi, copiate nell'app dagli script |
| `Tests/` | test automatici, con messaggi di Claude Code registrati in `Tests/Fixtures/` |
| `Info.plist` | metadati dell'app |
| `scripts/make_icon.swift` | genera le immagini di `AppIcon.icns` |
| `scripts/dev.sh` | build di sviluppo con riavvio automatico (copia separata in `.dev/`) |
| `scripts/build.sh` / `scripts/make_dmg.sh` | script di build e pacchetto |
| `scripts/update-mac.sh` | incluso nell'app: la sostituisce con la nuova versione e la riapre |
| `.github/workflows/release.yml` | compila l'app e pubblica le release |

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

All'avvio e poi ogni 15 minuti l'app cerca una nuova versione tra le release di GitHub. Se c'è, mostra un avviso: con un clic la scarica, si chiude, si sostituisce e si riapre da sola. Per controllare subito: menu **ClaudeCollection → Cerca aggiornamenti…**, oppure Impostazioni; in questo caso l'app dice anche se il controllo non riesce e perché. Il controllo funziona solo se il repository è pubblico.

## Pubblicare una versione

Il workflow [Build e release](.github/workflows/release.yml) compila il DMG a ogni pull request e a ogni push su `main`. Dopo ogni push riuscito su `main` pubblica una release con tag `v<versione>-build.<numero>`. La build si può avviare anche a mano dalla scheda Actions, senza pubblicare.

L'app propone l'aggiornamento solo se la versione è più alta di quella installata: prima di unire a `main` aumenta `CFBundleShortVersionString` in `Info.plist`, sempre con tre numeri (`1.0.1`).

## Contribuire

1. Crea un branch: `git switch -c nome-della-modifica`
2. Fai le modifiche e verifica con `./scripts/build.sh`
3. Apri una pull request
