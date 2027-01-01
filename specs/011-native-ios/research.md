# Ricerca: App nativa per iPhone e iPad, con la logica condivisa

**Data**: 2027-01-01 | **Spec**: [spec.md](./spec.md)

**Provato** indica ciò che è stato verificato qui; **da provare** ciò che decide una prova indicata nel [piano](./plan.md).

## R1. Che cosa vuol dire condividere, per un client

**Decisione**: l'iPhone fa ciò che fa Windows. Il Mac applica le regole e manda stato e testi già pronti, nel formato di `EngineMessages`, `ChatBridge` e `GitBridge`; l'iPhone li mostra. Le regole che servono mentre l'utente tocca lo schermo si compilano anche nell'app, dagli stessi file.

| Dove | Che cosa |
|------|----------|
| Sul Mac, arriva pronto | conversazione, descrizioni ed esiti, differenze, elenco dei progetti, grafo Git, limiti e previsioni, modalità, modelli |
| Nell'app, dagli stessi file | ricerca "/", messaggi già inviati, Markdown, formule, colori del codice, colori del terminale, righe visibili dell'elenco, gruppi di chat per data |
| Mai nell'app | `LiveChat`, `ClaudeProcess`, `ClaudeProtocol`, `ClaudeLocator`, `TranscriptReader`, `GitCommand`, `GitStore`, `FileOps`, `SessionScanner`, tutto `Sources/Phone/` |

**Perché**: il Mac manda già questi messaggi alle pagine di oggi, quindi il contratto esiste ed è provato. Portare sul telefono `ChatItem` e `ToolCall` richiederebbe un secondo formato e non darebbe nulla in più.

**Alternative scartate**: un pacchetto Swift separato per la logica (sposterebbe metà dei file di tre app senza un vantaggio oggi); il motore intero dentro l'app (avvia programmi e legge il disco, contro FR-013 e FR-014).

## R2. Quali file si compilano già per iOS

**Provato** con l'SDK di iOS, senza modificare il progetto:

- si compilano così come sono: `Paths`, `LocalTime`, `Digest`, `CodeTokens`, `MathText`, `SlashSearch`, `PromptHistory`, `AnsiText`, `SidebarRow` e tutto `Sources/Link/`;
- `Highlighter` chiede solo di sostituire `NSColor`;
- altri file si fermano per tipi dichiarati altrove: `JSONObject` è in `ClaudeProtocol.swift`, i modelli della chat in `LiveChat.swift`.

**Decisione**: spostare `JSONObject` in `Sources/Platform/` e togliere da `Markdown.swift`, `WebRenderer.swift` e `ClawdScript.swift` ciò che è solo del Mac, con un piccolo file di nomi comuni (`NSColor`/`UIColor`, `NSImage`/`UIImage`). Nessuna regola cambia.

**Da provare al passo 1**: `Markdown`, `WebRenderer` e `ClawdScript` su iOS. La prova fatta si è fermata prima di controllarli. Se uno non si adatta, se ne condivide la parte senza vista (per esempio `MarkdownBlock.parse`) e si riscrive solo il disegno.

## R3. Come si prova il codice dell'iPhone

**Decisione**: la parte che riceve, applica le novità e manda le azioni sta in `Sources/Remote/`, senza UIKit né SwiftUI, compilata sia nell'app iOS sia in quella del Mac, come già `Sources/Link/`.

**Perché**: `swift test` non compila il progetto Xcode. Così invece prova il client vero contro il `PhoneServer` vero, compresa la regola "le novità danno lo stesso stato di una nuova istantanea". Il finto telefono scritto in `PhoneStreamTests` viene sostituito da quello vero.

**Costo accettato**: il Mac porta con sé un po' di codice che non usa.

## R4. Più Mac insieme

**Decisione**: un `MacSession` per Mac, indipendente, con il proprio stato, e **un solo flusso aperto per Mac**: quello della vista davanti per il Mac interessato, `view=none` per gli altri. Ogni flusso contiene già l'elenco del suo Mac.

**Perché**: il formato non cambia e si resta lontani dal limite di 8 flussi del server. I Mac compressi costano solo il battito ogni 5 secondi.

**Ricerca**: se più Mac mancano, una sola ricerca prova gli indirizzi di tutti e riconosce chi risponde confrontando l'impronta con quelle cercate. Durante la ricerca non si invia nulla, quindi nessun Mac sa degli altri (FR-030). Ogni Mac risulta "non trovato" appena finiscono i *suoi* indirizzi.

**Alternative scartate**: una ricerca per Mac (gli stessi indirizzi provati fino a 5 volte); il Mac che fa da tramite verso gli altri (contro FR-030).

## R5. L'elenco

**Decisione**: il Mac manda tutte le righe con il livello, come oggi, e in più le chat aperte. Il telefono mette il Mac al livello 0, sposta le altre di uno e nasconde ciò che sta sotto una riga chiusa. La regola "le chat aperte restano visibili sotto una cartella chiusa" è quella di `SidebarRow.rows`.

La regola delle righe nascoste lavora su righe e livelli invece che sull'albero: un test controlla che dia lo stesso risultato di `SidebarNode.visible`.

## R6. Conversazione fluida

**Decisione**: `ScrollView` con `LazyVStack`, come sul Mac, righe confrontabili per non ridisegnare quelle ferme, Markdown letto fuori dal thread principale e tenuto in memoria.

**Da provare al passo 2, su un iPhone vero**, con 2.000 messaggi (SC-004). Se non basta: `UICollectionView` con le stesse righe SwiftUI dentro. Cambia un solo file, `ConversationList.swift`.

**Selezione del testo**: `textSelection` di SwiftUI su iOS potrebbe copiare solo il blocco intero. **Da provare al passo 2**; in quel caso il menu della pressione lunga offre "Seleziona testo", che apre il messaggio in un campo di sola lettura del sistema.

## R7. Due app durante i lavori

**Decisione**: fino alla sostituzione la nuova app è un secondo target, `iOS/Native/`, con identificativo `local.claudeprojects.ios.dev`. Alla pubblicazione prende il posto di `iOS/App/`, con l'identificativo di sempre.

**Perché**: le due app stanno sullo stesso iPhone e si confrontano, e quella pubblicata si può ancora correggere. `ios.yml` continua a pubblicare solo la vecchia.

## R8. Aggiornamento senza nuovo codice

**Decisione**: il Mac salvato oggi è un unico elemento del Portachiavi (`mac`/`linked`). La nuova app lo legge, lo riscrive come primo elemento del nuovo formato (uno per Mac) e toglie il vecchio solo dopo avere riletto il nuovo. Il blocco resta nella stessa preferenza, `isLocked`.

Il formato delle richieste non cambia in modo incompatibile: `LinkProtocol` resta 1. Il Mac dichiara in `/api/mac` le funzioni che conosce (`features`); se manca l'elenco, è troppo vecchio per la nuova app.

## R9. Allegati

**Decisione**: il telefono invia ogni file a pezzi da 4 MB a una richiesta dedicata, poi `chat.send` nomina gli identificativi ricevuti. Il Mac tiene i pezzi in una cartella temporanea e sposta il file tra gli allegati solo quando il messaggio parte.

**Perché**: oggi il server accetta 400 KB per richiesta e li tiene in memoria. A pezzi, una rete che cade fa ripetere 4 MB e non 50, e il messaggio non parte mai senza i suoi allegati.

- Le foto HEIC diventano JPEG sul telefono, perché Claude non legge quel formato.
- Il server oggi chiude dopo 60 secondi ogni collegamento che non è un flusso: per invii e scaricamenti il limite diventa "60 secondi senza progressi".

## R10. Notifiche ad app aperta

**Decisione**: nell'elenco ogni chat aperta porta il suo ultimo avviso (`attention`: identificativo, tipo, ora), come **stato** e non come evento in coda. Il telefono crea una notifica locale quando vede un identificativo nuovo. Quelli già presenti quando si apre l'app danno solo il segno.

**Perché**: rispetta la regola del flusso (mai eventi in coda) e non perde avvisi durante un'interruzione.

## R11. Notifiche ad app chiusa

**Decisione**: ogni Mac parla direttamente con Apple via HTTP/2, con un gettone ES256 firmato dalla chiave `.p8` dell'utente. Bastano `URLSession` e CryptoKit.

**Che cosa fa AltStore**, letto nel suo codice sorgente:

- firma con le autorizzazioni del **profilo** creato da Apple, non con quelle dichiarate dall'app. L'`.ipa` può quindi restare senza firma e senza autorizzazioni;
- crea da solo l'identificativo dell'app, aggiungendo il codice del team in fondo (`local.claudeprojects.ios.<team>`);
- attiva da solo soltanto i gruppi di app e l'audio tra app, **non le notifiche**.

Di conseguenza l'utente, dopo la prima installazione, deve attivare "Push Notifications" su quell'identificativo nel sito Apple e poi rinnovare l'app da AltStore. Sembra sufficiente, ma è **da provare** (prova P). Di SideStore non è stato possibile leggere il codice corrispondente: **da provare** allo stesso modo.

- **Identificativo e ambiente**: li comunica il telefono, che li legge dal proprio profilo. L'app sul Mac non li indovina.
- **Account gratuito**: nel profilo manca `aps-environment`; l'app lo vede e spiega perché gli avvisi arrivano solo ad app aperta (FR-044).

**Contenuto cifrato**: il telefono crea una chiave casuale solo per gli avvisi e la dà al Mac nel collegamento cifrato. Il Mac cifra nome, progetto, titolo e motivo con AES-GCM; una piccola estensione dell'app li decifra. Ad Apple arriva solo "C'è una novità in una chat". Se l'estensione o il Portachiavi condiviso non funzionano con il sideload, resta quel testo (previsto da FR-041).

**Perché non la chiave del telefono**: il Mac ne conserva solo l'impronta, quindi non potrebbe cifrare; e aprirebbe il Mac a chi la ricavasse.

**Alternative scartate**: un server del progetto (da mantenere, e vedrebbe gli avvisi di tutti); un servizio di terzi (un'altra app e un altro soggetto che vede i dati).

## R12. Dove tenere la chiave `.p8` sul Mac

**Decisione**: un file leggibile solo dall'utente (permessi 600), fuori dai backup, accanto a `phone-identity`. **Non** il Portachiavi, come diceva la specifica: FR-043 è stato corretto.

**Perché**: l'app del Mac ha una firma ad hoc, diversa a ogni versione. macOS chiederebbe la password del Portachiavi dopo ogni aggiornamento, e le notifiche si fermerebbero finché nessuno risponde. È la stessa scelta già fatta in `specs/010-ios-app` (R1 di quella ricerca).

## R13. Azioni sui progetti

**Decisione**: le regole oggi in `Store` (rinominare seguendo preferiti e cartelle chiuse, rifiutare le cartelle base e quelle con chat aperte) si dividono dalle finestre di conferma del Mac e diventano chiamabili da `PhoneActions`. La creazione usa la regola del motore, che rifiuta un nome già usato, e registra la fiducia solo dopo avere creato lei la cartella.

## Fonti

- [Apple: inviare richieste di notifica](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns) e [collegamento con gettone](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns)
- [Apple: modificare una notifica in arrivo](https://developer.apple.com/documentation/usernotifications/modifying-content-in-newly-delivered-notifications)
- [AltStore: `FetchProvisioningProfilesOperation.swift`](https://github.com/altstoreio/AltStore/blob/develop/AltStore/Operations/FetchProvisioningProfilesOperation.swift), [AltSign: `ALTSigner.mm`](https://github.com/rileytestut/AltSign/blob/master/AltSign/Signing/ALTSigner.mm) e [`ALTCapabilities.m`](https://github.com/rileytestut/AltSign/blob/master/AltSign/Capabilities/ALTCapabilities.m)
