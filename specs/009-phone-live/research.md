# Research: Portale del telefono completo, in tempo reale e in scrittura

**Data**: 2026-12-31 | **Spec**: [spec.md](./spec.md)

Le conclusioni vengono dalla lettura del codice attuale. **Da provare** indica un comportamento di Safari non ancora verificato: si controlla al passo 0 del piano, nel simulatore iOS; ciò che il simulatore non riproduce si controlla su un iPhone al passo 1.

## R1. SSE o WebSocket

**Decision**: flusso in formato SSE, letto con `fetch` e non con `EventSource`. Le azioni sono POST separate.

**Rationale**:
- Le novità vanno in un solo verso e il server parla già HTTP: basta non chiudere la risposta.
- `EventSource` non può inviare l'intestazione `Authorization`; la chiave finirebbe nell'indirizzo. Con `fetch` resta nell'intestazione, che un altro sito non può aggiungere: protegge anche dalle azioni provocate da fuori (FR-029).
- Ogni azione ha una risposta propria, quindi un esito certo.

**Alternatives considered**:
- *WebSocket*: un solo collegamento nei due versi, ma nel browser non accetta intestazioni, va protetto a parte dagli altri siti e richiede sulla stessa porta un secondo protocollo. Su iPhone si chiude comunque quando la pagina va in secondo piano. Resta il ripiego.
- *Richieste a intervalli*: escluse da FR-018.

**Provato** (Safari di iOS 27.3 nel simulatore, portale vero): i pezzi piccoli arrivano subito e il flusso resta aperto oltre cinque minuti senza riconnessioni. **Resta da provare su un iPhone**: icona sulla schermata Home, WireGuard, rete mobile e blocco dello schermo.

## R2. Un flusso per vista

**Decision**: un flusso segue gli elenchi e una sola vista. Cambiare vista chiude il flusso e ne apre un altro, che comincia con una fotografia. Gli elenchi non si rimandano se il telefono ha già la stessa versione.

**Rationale**: niente stato da ricostruire. Riprendere dopo un'interruzione e aprire una vista sono lo stesso percorso, quindi non possono mancare o ripetersi parti (FR-020). La fotografia di una chat contiene gli ultimi 80 elementi; la pagina la confronta con ciò che mostra e cambia solo le differenze, conservando la posizione.

**Alternatives considered**: conservare le ultime novità e riprendere dal numero raggiunto: risparmia pochi KB, ma aggiunge un secondo percorso da provare.

## R3. Rete lenta e collegamenti persi

**Decision**: per ogni flusso c'è al massimo un invio in corso. Le modifiche che arrivano nel frattempo segnano solo "da aggiornare"; a invio finito si calcola la differenza con lo stato attuale. Ogni 5 secondi parte un battito. Il telefono si dice non collegato dopo 12 secondi di silenzio; il Mac chiude un flusso fermo da 15.

**Rationale**: `ChatBridge` ricorda già che cosa ha inviato, quindi saltare i passaggi superati non costa nulla. I battiti valgono circa 150 KB l'ora, sotto il limite di SC-007. I nuovi tentativi partono dopo 0,5, 1, 2, 4 e poi 8 secondi, e subito quando la pagina torna visibile o torna la rete.

Il limite di 60 secondi che oggi chiude ogni collegamento resta per le richieste normali e non vale per i flussi.

## R4. Che cosa seguire

| Vista | Origine | Invio |
|-------|---------|-------|
| Chat aperta nell'app | `LiveChat` tramite `ChatBridge` | testo aggiunto, elementi e campi cambiati |
| Chat condotta fuori | `FolderWatcher` sulla sua cartella, rilettura della coda | elementi cambiati, nello stesso formato |
| Agente, comando | file della conversazione o dell'output | elementi o testo aggiunto |
| File, file aperto | `FolderWatcher` sul progetto o sulla cartella del file | solo che cosa rileggere; il contenuto lo chiede la pagina |
| Git | `FolderWatcher` su cartella di lavoro e cartella Git, poi `GitStore` e `GitBridge` | campi e righe cambiati |
| Elenchi e limiti | `Store`, `ChatManager`, `LimitStore` e un controllo sulla cartella delle chat | riepilogo, se diverso |

**File nascosti**: i nomi delle cartelle cambiate passano dalla stessa funzione `resolve` usata per leggerle; quelli nascosti non partono (FR-012).

**Git**: la cartella `.git` oggi è ignorata da `FolderWatcher`, quindi serve un filtro proprio che guardi `HEAD`, `index`, `refs`, `packed-refs`, `logs/HEAD` e i segni delle operazioni in corso, saltando `objects` e i `.lock`. In un worktree i branch stanno nella cartella comune, da chiedere a Git. Le letture usano `--no-optional-locks`, quindi non modificano `index` e non si richiamano da sole. `GitStore.refresh` annulla la lettura precedente: sotto cambiamenti continui non finirebbe mai, perciò il flusso ne avvia una nuova solo a lettura conclusa.

**Mac**: ogni flusso Git ha un `GitStore` suo, come le richieste di oggi, così la vista del Mac non cambia (FR-026).

## R5. Riuso della logica di Windows

**Decision**: `ChatBridge` entra anche nell'app del Mac. Invio, coda, interruzione, risposte, modello e modalità passano da `Engine` a `ChatRequests`, usato da entrambi. Lo stesso per il dettaglio di agenti e comandi.

**Rationale**: quelle funzioni contengono già le regole delicate, per esempio non approvare una richiesta scaduta o una modifica di cui le differenze non sono pronte. Una seconda copia finirebbe per divergere.

**Nota**: sul Mac l'avviso di cambiamento arriva un attimo prima del cambiamento. `ChatBridge` attende 33 ms, quindi legge il valore nuovo.

## R6. La pagina dei messaggi non può approvare nulla

**Decision**: la conversazione resta in un riquadro, reso isolato con `sandbox="allow-scripts"` e collegato solo tramite messaggi. Consensi, campo di testo e chiave stanno nella pagina esterna. È la stessa separazione dell'edizione Windows.

**Rationale**: oggi il riquadro può raggiungere la pagina che lo contiene. In sola lettura il danno era limitato; ora un testo ostile che superasse DOMPurify potrebbe usare la chiave per dare consensi o scrivere a Claude.

**Conseguenze**: caratteri e icone del riquadro vanno serviti con il permesso di lettura da altre origini, che non rivela nulla perché non contengono dati dell'utente. Le immagini si passano come dati, non come indirizzi `blob:` della pagina esterna.

**Diagrammi**: Mermaid gira in un secondo riquadro isolato e nascosto, caricato al primo diagramma; il disegno si mostra come immagine. Le pagine HTML di Claude restano codice (FR-008).

**Immagini su internet**: la CSP non le lascia caricare. Dopo il tocco e la vista dell'indirizzo si aprono in una nuova scheda, senza passare dal Mac.

**Provato** (come in R1): dal riquadro la pagina esterna e la memoria con la chiave danno `SecurityError`; i caratteri KaTeX e le icone usate come maschera si vedono solo con `Access-Control-Allow-Origin`; Mermaid disegna nel riquadro nascosto e con un testo sbagliato restituisce un disegno nullo.

## R7. Accesso completo escluso, auto mode ammesso

**Decision**: dal telefono si accettano solo i valori di `PermissionMode.selectable`: chiedi sempre, accetta le modifiche ai file, automatica, pianificazione. Una chat avviata o ripresa dal telefono parte senza le opzioni che danno accesso completo e, se la configurazione lo prevede, parte in automatica.

**Rationale**: controllare solo il menu non basta. L'accesso completo può arrivare anche dalle opzioni extra dell'app o dalle impostazioni di Claude Code, e una nuova chat lo erediterebbe. "Approva simili" è già limitato alla chat e scarta i cambi di modalità più ampi.

**Caso che resta**: in una chat già avviata sul Mac con accesso completo si può scrivere dal telefono, perché a sceglierlo è stato chi era al Mac. La pagina mostra la modalità in evidenza.

**Fiducia e versione**: una cartella non attendibile o una versione vecchia di Claude Code si confermano solo sul Mac; il telefono riceve la spiegazione.

## R8. Permesso di scrittura

**Decision**: `PhoneDevice` riceve `isReadOnly` facoltativo; assente vale "può scrivere". Il controllo è in `PhoneActions`, prima di leggere il contenuto e di nuovo subito prima di eseguire.

**Rationale**: scelta dell'utente: scrittura attiva da subito, anche per i telefoni già collegati. Questi erano stati collegati leggendo che avrebbero solo letto, quindi al primo avvio il Mac lo segnala una volta e porta al foglio dove toglierla.

## R9. Una volta sola

**Decision**: ogni azione porta un identificativo casuale creato dalla pagina. Il Mac lo salva prima di eseguire e ricorda l'esito di 200 azioni per telefono. Se la risposta non arriva, la pagina chiede l'esito:

- *conosciuta*: riceve lo stesso esito;
- *mai vista*: il Mac la segna come annullata, così una copia in ritardo viene rifiutata, e la pagina dice "non arrivata";
- *iniziata prima che l'app si chiudesse*: la pagina dice di controllare.

**Rationale**: ripetere alla cieca potrebbe inviare due volte un messaggio; non ripetere lascerebbe l'utente nel dubbio. La pagina non conserva azioni da inviare più tardi. Gli identificativi salvati non contengono il testo delle azioni.

**Vincolo**: su HTTP il browser non offre `crypto.randomUUID`; si usa `crypto.getRandomValues`.

## R10. Cifratura

**Decision**: nessuna cifratura nell'app. Il server continua ad ascoltare solo sull'indirizzo locale con cui è stato attivato; fuori casa si passa da WireGuard. In più rifiuta le richieste il cui `Host` non è il proprio indirizzo.

**Rationale**: scelta dell'utente, che usa già WireGuard. Un certificato proprio andrebbe installato a mano su ogni iPhone.

**Limite**: in casa senza WireGuard il traffico è leggibile da chi è già sulla rete. Il foglio del Mac lo dice.

## R11. File grandi e testi interi

**Decision**: i file di testo si leggono a parti di 256 KB, tagliate a fine riga, con una versione data da data, dimensione e identità del file. Se la versione cambia, il Mac rifiuta la parte e la pagina ricomincia mantenendo la riga. Si può saltare alla fine. La pagina tiene al massimo 20 parti alla volta.

I testi delle conversazioni restano tagliati a 20.000 caratteri, con "Mostra tutto" che chiede il testo intero di quell'elemento. L'output di un comando si legge dalla fine, risalendo a parti.

**Rationale**: 20 MB in un solo invio bloccherebbero Safari; senza versione si mescolerebbero due stati del file.

## R12. Azioni sui file

**Decision**: si usano le funzioni di `FileOps`, che scelgono un nome libero e usano il Cestino, mai quelle di Windows che eliminano. I percorsi passano da `resolve`. Per rinominare, spostare ed eliminare la pagina manda la data che ha visto: se è cambiata, l'azione si ferma. Per le cartelle si controlla solo che esistano ancora, perché la loro data cambia con ciò che contengono.

**Chat in uso altrove**: Claude Code non dice se un altro programma usa una conversazione. Se il file è cambiato negli ultimi due minuti e la chat non è aperta nell'app, la pagina chiede conferma. È un indizio, non una certezza.

## R13. Push e pull

**Decision**: li esegue `GitCommand.transfer`, avviato da un registro del server per repository, non dal flusso. L'azione risponde "avviato"; avanzamento ed esito arrivano con la vista Git.

**Rationale**: possono durare minuti e devono continuare se il telefono si blocca. Il registro impedisce due trasferimenti insieme dai telefoni; se ne parte uno anche dal Mac, il blocco di Git ferma il secondo con un errore, senza danni.
