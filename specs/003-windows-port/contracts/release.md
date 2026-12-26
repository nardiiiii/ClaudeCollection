# Contract: compilazione e release

Attua FR-019–022. La versione è una sola, `CFBundleShortVersionString` in `Info.plist`, letta anche dalla parte Windows.

## Lavori

> **Stato attuale**: `release.yml` (`build`, `release`, `tag`, `release-windows`) richiama `windows.yml`, che contiene i lavori Windows e gira da solo sul ramo `windows`. L'aggiunta alla release non è mai stata eseguita: manca la prova in una copia del repository (T081).

| Lavoro | Macchina | Dipende da | Contenuto |
|--------|----------|------------|-----------|
| `build` | macOS | – | come oggi: test e DMG |
| `release` | Linux | **solo `build`** | come oggi: pubblica la release con il DMG |
| `engine-linux` | Linux | – | test della logica, motore statico |
| `windows` | Windows | `tag`, se richiesto | richiama `windows.yml`: test, motore Windows, interfaccia, pacchetto Velopack, prova di installazione |
| `tag` | Linux | – | solo nell'avvio manuale con un tag: controlla che la release esista e sia da completare |
| `release-windows` | Linux | `release` o `tag`, `windows` | aggiunge i file alla release già pubblicata |

Conseguenze:

- `release` non attende né controlla i lavori di Windows: un loro errore o ritardo non tocca il Mac.
- L'esecuzione risulta comunque rossa se Windows fallisce: l'errore si vede, ma il DMG è già pubblicato.
- Se fallisce il Mac, `release` non parte e quindi nemmeno `release-windows`.
- Nelle proposte di modifica girano `build`, `engine-linux` e `windows`, senza pubblicare. Un controllo Windows rosso va reso visibile, ma non obbligatorio, se si vuole poter unire una correzione urgente per Mac.

## File della release

| File | Per |
|------|-----|
| `ClaudeCollection-<versione>-arm64.dmg` | Mac; nome invariato, lo cercano le app installate |
| `ClaudeCollection-<versione>-win-Setup.exe` | prima installazione in Windows |
| `ClaudeCollectionApp-<versione>-full.nupkg` | aggiornamento Windows, sempre completo |
| `releases.win.json` | elenco letto dall'app Windows; va caricato **per ultimo** |

L'ordine evita che un'app Windows trovi l'elenco prima dei pacchetti. Il motore Linux starà dentro il pacchetto Windows, con WSL.

L'identificativo `ClaudeCollectionApp` decide la cartella di installazione, `%LocalAppData%\ClaudeCollectionApp`, che la disinstallazione svuota. Non può essere `ClaudeCollection`: lì l'app tiene allegati e altri dati. Dopo la prima pubblicazione non va più cambiato, o le app installate non troverebbero gli aggiornamenti.

## Pubblicare Windows in ritardo

- **Errore passeggero**: "Re-run failed jobs" su GitHub ripete solo la parte Windows e completa la stessa release.
- **Errore nel codice**: dopo la correzione, avvio manuale del flusso con il tag della release da completare. Si avvia da `main`, compila solo Windows, con la versione di quel tag, e aggiunge i file. Rifiuta un tag che ha già `releases.win.json`.

## Prima della prima versione completa

`release-windows` parte solo se la variabile del repository `WINDOWS_RELEASE` vale `true`. Fino ad allora i pacchetti Windows restano allegati all'esecuzione, visibili solo a chi sviluppa (FR-002).

## Costi e segreti

- Se il repository è privato, i minuti delle macchine Windows consumano la quota di GitHub più in fretta di quelli Linux.
- Un eventuale certificato di firma sta nei segreti del repository, mai nei file.
