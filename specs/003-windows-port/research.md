# Research: ClaudeCollection per Windows

**Date**: 2026-12-26. "Provato" indica una prova fatta qui; "documentato" una fonte ufficiale; "da provare" un'ipotesi che richiede un PC.

## R1. Come condividere la logica

**Decision**: compilare la logica Swift esistente anche per Windows e Linux, come programma separato (motore) comandato con righe JSON da un'interfaccia C#.

**Rationale**:
- Provato sul Mac, in una copia temporanea: protocollo, chat, gestione delle chat, diff, cronologie, ricerca dei progetti, limiti e previsione (circa 3.600 righe) compilano insieme senza SwiftUI, AppKit né Combine. Sono bastati piccoli spostamenti, un sostituto di 20 righe per `ObservableObject`/`@Published` e un segnaposto per il terminale. La prova usa la Foundation di Apple: **non dimostra ancora** che compilino o funzionino su Windows.
- L'app già dialoga con Claude Code a righe JSON su stdin e stdout: stesso schema, già collaudato.
- Swift per Windows è distribuito ufficialmente (6.4.4 è la versione corrente).
- Un programma separato può girare anche dentro WSL (R3); una libreria caricata dall'interfaccia no.

**Alternatives considered**:

| Alternativa | Perché no |
|-------------|-----------|
| Un "layer" che esegua l'app Mac su Windows | Non ne risulta uno utilizzabile per SwiftUI e AppKit |
| Interfaccia Windows in Swift (swift-winrt) | Progetto della comunità; nei forum risultano limiti sui simboli e nessuna roadmap dichiarata |
| Riscrivere la logica in C# | Due copie delle regole: contraddice FR-018 |
| Riscrivere la logica in Rust o TypeScript per entrambe | Costringe a cambiare l'app Mac: contraddice FR-005 |
| Electron o Tauri con motore Swift | Possibile, ma meno integrato con Windows; resta il ripiego se WinUI 3 deludesse, perché il motore non cambierebbe |

## R2. Confine nel codice

**Decision**: stesso modulo `ClaudeCollection`. `Package.swift` dichiara l'app su Mac e, fuori dal Mac o con la variabile `COLLECTION_ENGINE`, una libreria con l'elenco dei soli file comuni più il programma `collection-engine`. Le due configurazioni usano cartelle di compilazione diverse.

**Rationale**: SwiftPM non ammette gli stessi file in due target dichiarati insieme, ma qui non lo sono mai. Nessuna dichiarazione `public` da aggiungere e i test esistenti restano validi.

**Regole**:
- Le dipendenze dichiarate restano le stesse nelle due configurazioni, altrimenti `Package.resolved` cambierebbe di continuo. SwiftTerm viene quindi scaricato ma non compilato.
- CryptoKit non c'è fuori dai sistemi Apple. Qui SHA-256 serve solo a dare nomi a immagini e account: una versione interna, controllata su valori noti, evita una dipendenza.
- `ObservableObject` e `@Published` hanno un sostituto in `Engine/`, che segnala al motore quale oggetto è cambiato.
- Escono dalle viste: modelli e ricerca (`App.swift`), operazioni sui file (`Files.swift`), testo degli allegati, elenco "/", analisi del codice da colorare, descrizioni delle azioni.

**Alternatives considered**: modulo separato con livello di accesso `package`. Più rigoroso, ma con centinaia di dichiarazioni e inizializzatori da annotare. Rimandabile senza danni.

## R3. WSL

**Decision**: copiare il motore Linux nella cartella utente di ogni distribuzione in uso e avviarlo con `wsl.exe`. Il motore è compilato senza dipendenze con lo Static Linux SDK di Swift.

**Rationale**:
- Documentato: i pacchetti con Foundation funzionano con lo Static Linux SDK, che produce programmi indipendenti dalla distribuzione. La toolchain deve essere quella di swift.org, non quella di Xcode.
- Documentato: Microsoft sconsiglia di lavorare sui file attraverso i due sistemi, per le prestazioni; Claude Code e Windows hanno installazioni separate.
- Ricerca dell'ambiente dalla shell di login: è già il metodo usato sul Mac.

**Regole**:
- Elenco con `wsl.exe --list --verbose`, uscita forzata in UTF-8 con `WSL_UTF8=1`. Sono escluse le distribuzioni di servizio, come quelle di Docker, e la versione 1.
- Il motore parte solo per le distribuzioni scelte dall'utente (FR-028).
- La copia avviene da stdin verso un comando fisso, in una cartella con numero di versione; l'impronta si controlla prima dell'avvio. Nessun percorso dell'utente entra in un testo interpretato da una shell.
- Conversione dei percorsi con `wslpath` nella distribuzione, perché la cartella di montaggio (`/mnt/`) è configurabile. Da Windows i file si aprono con `\\wsl.localhost\<distribuzione>\…`.
- Un allegato che la distribuzione non può raggiungere viene copiato in `Allegati`, come già le immagini incollate.

**Alternatives considered**: solo il motore Windows, che legge `\\wsl.localhost` e avvia `wsl.exe -- claude`. Meno programmi, ma lento, con percorsi da convertire in ogni messaggio e processi difficili da chiudere. Resta il ripiego se il motore Linux non funzionasse.

## R4. Interfaccia Windows

**Decision**: C# con WinUI 3 per finestra, barra laterale, campo di testo, file, impostazioni e dialoghi. Un solo WebView2 per la conversazione, con una pagina locale.

**Rationale**:
- WinUI 3 è l'interfaccia nativa attuale di Microsoft; Windows App SDK 2.7.2 è stabile, con manutenzione della serie 2.0 fino al 29/04/2027.
- La conversazione è testo ricco lungo, selezionabile, con tabelle, codice, formule e diagrammi. In una pagina web KaTeX e Mermaid si usano direttamente, mentre con controlli nativi andrebbe costruito tutto.
- La regola del Mac contro le web view nasce per evitarne molte dentro una lista nativa. Qui ce n'è una sola, che è la lista.

**Sicurezza della pagina**: nessuna rete (CSP e richieste bloccate), navigazione bloccata, HTML ripulito con DOMPurify, comunicazione solo con messaggi di tipo previsto. L'anteprima dell'HTML scritto da Claude sta in un riquadro isolato, senza accesso alla pagina. Le immagini remote si caricano dopo un clic. I pulsanti di **consenso sono controlli nativi**, fuori dalla pagina, così il contenuto di Claude non può imitarli né premerli.

**Senza file XAML**: l'interfaccia è scritta solo in C#. Il compilatore XAML gira solo in Windows, mentre il C# si controlla anche sul Mac in pochi secondi. In cambio `App` deve fornire da sé i metadati dei controlli, e `EnableMsixTooling` è obbligatorio: senza, `dotnet publish` dimentica l'indice delle risorse (`.pri`) e l'app si chiude all'avvio.

**Prova della finestra**: `Windows/SmokeTest/run.ps1` apre l'app su GitHub con un finto Claude, preme i pulsanti e salva le schermate.

**Alternatives considered**: tutto WinUI (molto lavoro sul testo ricco); WPF (maturo, ma aspetto da rifare per Windows 11); tutto web (vedi R1).

## R5. Terminale

**Decision**: incorporato con ConPTY e xterm.js in WebView2; esterno con Terminale di Windows (`wt.exe`), o la console di sistema se manca.

**Rationale**: i controlli pronti per WinUI 3 trovati su NuGet sono versioni alfa o non ufficiali. ConPTY e xterm.js sono componenti consolidati e WebView2 c'è già.

**Regole**:
- Il motore fornisce programma, argomenti, cartella e ambiente; l'interfaccia li esegue. La chat aspetta la fine di un processo prima di avviare l'altro, come sul Mac.
- `wt.exe` interpreta `;` come separatore: va protetto negli argomenti.
- In WSL si usa `--exec` con la shell di login e gli argomenti come parametri separati, mai concatenati.

## R6. Processi

**Decision**: avviare i processi in Windows con le funzioni di sistema e un job object per chat; in Linux con un gruppo di processi per chat.

**Rationale**: documentato: chiudere un job con `KILL_ON_JOB_CLOSE` termina tutti i processi associati, anche nei job annidati. L'interfaccia mette ogni motore in un job proprio: anche se si blocca, non resta nulla. In Linux il motore termina i gruppi quando il suo stdin si chiude.

**Trovare Claude Code in Windows**: documentato: l'installazione consigliata mette `claude.exe` in `%USERPROFILE%\.local\bin`; quella via npm contiene lo stesso programma. L'app cerca lì e nel `PATH` dell'utente, letto di nuovo dal sistema perché quello ereditato può essere vecchio. Si avvia **solo un `.exe`**: i `.cmd` passano da un interprete che può leggere gli argomenti come comandi. Trovato un `.cmd`, si cerca il programma vero del pacchetto; altrimenti si propone l'installazione consigliata.

## R7. Particolarità di Windows nella logica

| Punto | Oggi | Da fare |
|-------|------|---------|
| Opzioni extra | `\` protegge il carattere successivo: `C:\cartella` perderebbe le barre | Su Windows `\` è un carattere normale, salvo prima delle virgolette |
| Allegati | Si riconoscono solo percorsi che iniziano con `/` | Accettare anche `C:\` e `\\server\` |
| Diff su file con `\r\n` | Le righe si separano bene, ma il testo da sostituire si cerca così com'è | Se non si trova, cercarlo con i ritorni a capo del file |
| Confronto di percorsi | Maiuscole distinte | Ignorarle in Windows, distinguerle in Linux |
| Cartelle escluse | `~/Library` | `AppData`, cartelle nascoste, di sistema e collegamenti; i file solo online non vengono aperti |
| Nomi delle cartelle di chat | Ogni carattere non alfanumerico diventa `-` | Stessa regola su `C:\…`; da provare, anche per la lettera dell'unità |
| Impostazioni gestite | Percorso del Mac | Percorsi di Windows e Linux dalla documentazione |
| Cestino | Quello del Mac | Funzione di Windows, eseguita dall'interfaccia; dove non c'è, conferma esplicita |

## R8. Installazione, aggiornamenti, release

**Decision**: Velopack, con i pacchetti nelle stesse release di GitHub.

**Rationale**:
- Documentato: installa per utente in `%LocalAppData%\{id}` senza amministratore.
- Verificato nel codice sorgente: `GithubSource` esamina le ultime 10 release e salta quelle senza il file `releases.<canale>.json`. Copre FR-021. Se più di 10 release di fila uscissero solo per Mac, l'app non troverebbe aggiornamenti: accettabile, da ricontrollare quando si aggiorna Velopack.
- L'app Mac cerca nell'ultima release un file che termina con `-arm64.dmg`: i file Windows non la disturbano, purché ogni ultima release contenga il DMG.

**Limiti noti**: la documentazione descrive il ritorno alla vecchia versione solo quando i file sono bloccati. Verificato nel codice di Velopack 1.2.161: la cartella `current` viene rinominata, poi sostituita da quella nuova già estratta. Uno spegnimento tra le due operazioni, o un blocco della seconda per più di 30 tentativi, lascia l'app senza `current`: si ripara eseguendo di nuovo il programma di installazione, che non tocca i dati. Un'app non firmata può essere segnalata da SmartScreen. La disinstallazione cancella l'intera cartella dell'app: le preferenze stanno altrove.

**Alternatives considered**: MSIX (richiede un certificato); programma di installazione tradizionale con aggiornamento scritto da noi (più codice delicato).

Flusso di pubblicazione in [contracts/release.md](./contracts/release.md).

## R9. Da provare nella tappa 0

| # | Ipotesi | Se è falsa |
|---|---------|------------|
| 1 | La logica comune compila e supera i test in Windows e in Linux statico | Sostituire i pezzi mancanti in `Platform/`; se sono troppi, riconsiderare R1 |
| 2 | `claude.exe` accetta lo stesso dialogo del Mac: avvio, testo, consenso, interruzione, limiti, contesto, `stop_task` | Differenze dichiarate; senza consensi il progetto si ferma |
| 3 | Le cronologie in Windows stanno in `%USERPROFILE%\.claude\projects` con la codifica attesa | Correggere la regola nella logica comune |
| 4 | Chiudendo l'interfaccia, anche con la forza, terminano Claude e i comandi in Windows e in WSL | Controllo periodico dal motore e chiusura esplicita |
| 5 | `wsl.exe` trasporta righe JSON grandi senza alterarle e l'elenco non avvia distribuzioni | Canale diverso, oppure ripiego di R3 |

La documentazione consultata non dà risposta su 3, 4 (per WSL) e 5.

### Esiti finora (26/12/2026, sul Mac e su GitHub)

- Verifica 1, in parte: 4.190 righe di logica compilano con la toolchain ufficiale 6.4.4 per Linux statico (un file da 54 MB). Mancavano solo tre nomi di Foundation: `URL.applicationSupportDirectory`, `URL.cachesDirectory`, `NSString.abbreviatingWithTildeInPath`.
- Verifica 1, conclusa: su Windows (`windows-2025`) e su Linux la stessa logica compila e riescono 126 test esistenti e 3 nuovi. Le sole modifiche ai test riguardano percorsi del Mac: `/private/tmp` e il programma `/bin/echo`, che su Windows non esiste.
- Chiusura dei processi (R6), senza Claude: 4 processi su 4 terminano, sia alla chiusura normale sia uccidendo il programma, su Windows in 0,6 s; su Linux in 0,3 s.
- Da rivedere nella fase 2: su Windows i permessi `0600` di `InstallationCache` risultano impostati, ma questo non dimostra che il file sia riservato: lì contano le ACL della cartella dell'utente.
- Con lo strato di processi, SHA-256 e il sostituto di Combine nuovi, 126 test esistenti della logica e 3 nuovi riescono sul Mac.
- Lo Static Linux SDK non contiene la libreria `Testing`: su Linux i test girano con la toolchain normale.
- Verifica 2, in Windows: riuscita sul PC dell'utente dopo l'installazione di Claude Code (riferito dall'utente, senza rapporto).
- Verifica 4, in Windows: riuscita senza Claude (4 processi, nessuno rimasto dopo 1,2 s). Con Claude vero non è confermata.
- Verifiche 3 e 5, e tutte quelle in WSL: **non eseguite**. L'utente ha deciso di proseguire; vanno fatte prima della fase 5.
- La prova ha finito il suo compito ed è stata eliminata (resta nella cronologia di Git, commit `905a893`).

## Fonti

- Claude Code: [installazione](https://code.claude.com/docs/en/setup.md), [impostazioni](https://code.claude.com/docs/en/settings.md), [problemi di installazione](https://code.claude.com/docs/en/troubleshoot-install.md)
- Swift: [Windows](https://www.swift.org/install/windows/), [Static Linux SDK](https://swift.org/documentation/articles/static-linux-getting-started.html), [SDK per Windows](https://forums.swift.org/t/upcoming-changes-to-windows-swift-sdks/81313), [stato di WinUI](https://forums.swift.org/t/the-state-of-winui-and-swift/79963)
- Microsoft: [WSL e file](https://learn.microsoft.com/en-us/windows/wsl/filesystems), [comandi WSL](https://learn.microsoft.com/en-us/windows/wsl/basic-commands), [configurazione WSL](https://learn.microsoft.com/en-us/windows/wsl/wsl-config), [job object](https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects), [versioni di Windows App SDK](https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/release-channels)
- Velopack: [Windows](https://docs.velopack.io/packaging/operating-systems/windows), [disinstallazione](https://docs.velopack.io/integrating/uninstalling), [sorgente di GithubSource](https://github.com/velopack/velopack/blob/develop/src/lib-csharp/Sources/GithubSource.cs)
