# Claude Projects

App per macOS che raccoglie tutti i tuoi progetti di [Claude Code](https://claude.com/claude-code) in un'unica finestra.

- Mostra ogni sottocartella della tua cartella progetti come un progetto
- Apre con un clic una **nuova chat** con Claude nel Terminale (o in iTerm) dentro quella cartella
- Elenca le **chat precedenti** di ogni progetto e le riprende (`claude --resume`)
- Vista **File** stile Finder: apri, rinomina, copia/incolla, trascina, anteprima con spazio, cestino
- Preferiti, ricerca, icona nella barra dei menu e scorciatoie da tastiera

## Requisiti

- Mac con chip Apple (M1 o successivo)
- macOS 26 (Tahoe) o successivo
- Xcode o i Command Line Tools (`xcode-select --install`) per compilare
- Claude Code installato (il comando `claude` deve funzionare nel Terminale)

## Compilare ed eseguire

```sh
./build.sh        # compila e installa in /Applications/Claude Projects.app
./make_dmg.sh     # crea dist/ClaudeProjects-<versione>.dmg da condividere
```

Non serve un progetto Xcode: l'app è compilata direttamente con `swiftc`.

## Struttura

| File | Contenuto |
|------|-----------|
| `Sources/App.swift` | modello, lettura delle chat di Claude, avvio nel Terminale, interfaccia principale |
| `Sources/Files.swift` | vista File (navigazione e operazioni sui file) |
| `Info.plist` | metadati dell'app |
| `make_icon.swift` | genera `AppIcon.icns` |
| `build.sh` / `make_dmg.sh` | script di build e pacchetto |

### Da dove arrivano le chat

Claude Code salva le conversazioni in `~/.claude/projects/<percorso-codificato>/<id>.jsonl`,
dove il percorso del progetto ha ogni carattere non alfanumerico sostituito da `-`.
L'app legge solo l'inizio e la fine di ogni file per ricavare titolo e ultimo messaggio.

## Contribuire

1. Crea un branch: `git switch -c nome-della-modifica`
2. Fai le modifiche e verifica con `./build.sh`
3. Apri una pull request
