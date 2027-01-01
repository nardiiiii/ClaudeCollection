# Ricerca: App per iPhone al posto del portale web

**Data**: 2027-01-01 | **Spec**: [spec.md](./spec.md)

I punti segnati **provato** sono stati verificati il 2027-01-01 con piccoli programmi di prova, poi cancellati, su macOS 27.3 e nel simulatore di iPhone 18 Pro con iOS 27.3. Gli altri si verificano al passo indicato.

## R1. Certificato del Mac

**Decisione**: chiave P-256 creata con CryptoKit. Il certificato autofirmato si compone in memoria a ogni avvio (circa 30 righe di DER) e diventa un'identità con `SecIdentityCreate`. Nel QR va lo SHA-256 della chiave pubblica (`SubjectPublicKeyInfo`), non del certificato.

**Perché** (**provato**): non servono dipendenze, file PKCS#12 né il Portachiavi del Mac. `NWListener` accetta l'identità e TLS 1.3 si apre; TLS 1.2 viene rifiutato. L'impronta della sola chiave permette di rifare il certificato senza ricollegare i telefoni.

**Alternative**: `swift-certificates` (una dipendenza nuova per un solo certificato fisso); `/usr/bin/openssl` (programma esterno che Apple può togliere).

## R2. Dove sta il segreto del Mac

**Decisione**: file con permessi 600 in `Application Support/<bundle id>/phone-identity`, escluso dai backup, come già `shell-environment.json`.

**Perché**: l'app del Mac ha una firma ad hoc, diversa a ogni versione. Un elemento nel Portachiavi farebbe chiedere la password dopo ogni aggiornamento.

**Conseguenza**: un programma che gira con l'utente del Mac può leggere il file. Potrebbe già leggere chat e progetti, quindi non ottiene di più.

## R3. Verifica sul telefono

**Decisione**: `NWConnection` con TLS 1.3 e un controllo proprio, che confronta l'impronta della chiave ricevuta con quella del QR. Nessun altro criterio, nessuna ripresa di sessioni precedenti. Lo stesso codice serve per ricerca, collegamento e uso.

**Perché** (**provato**): con un server che ha un'altra chiave il collegamento fallisce prima che l'app possa inviare qualcosa, e quel server non riceve nulla. `NWConnection` distingue inoltre il permesso di rete locale negato e non richiede eccezioni alle regole di iOS sui certificati, che servirebbero con `URLSession`.

**Conseguenza**: serve un piccolo client HTTP/1.1, semplice perché il server chiude il collegamento dopo ogni risposta.

## R4. Pagine dentro l'app

**Decisione**: un `WKWebView` apre `collection://app/`. Un gestore nativo (`WKURLSchemeHandler`) fornisce le pagine incluse nell'app e inoltra `/api/…` al Mac sul collegamento verificato.

**Perché** (**provato**): il flusso delle novità arriva a pezzi, nel momento in cui partono; un POST da 200 KB arriva intero; l'annullamento chiude la richiesta; `localStorage` e cronologia funzionano. `phone.js` e `live.js` cambiano poco.

**Alternative**: pagina che si collega da sola al Mac (l'indirizzo cambia, quindi si perderebbero memoria e vista aperta, e la chiave starebbe nella pagina); schermate native (rifare circa 5.000 righe già provate).

## R5. La chiave non entra nelle pagine

**Decisione**: a ogni avvio l'app crea un gettone casuale e lo dà solo alla pagina principale. Il gestore nativo inoltra `/api/…` solo con quel gettone, e al suo posto mette la chiave vera.

**Perché** (**provato**): anche le richieste dei riquadri isolati arrivano al gestore nativo. Se questo aggiungesse sempre la chiave, il testo scritto da Claude potrebbe compiere azioni. Il riquadro non vede il gettone e riceve 401.

Altri due risultati della prova, da rispettare:

- **Politica dei contenuti**: nei riquadri con `sandbox="allow-scripts"`, `'self'` non vale per uno schema proprio e non si carica nulla. Va scritto `collection:`. Il riquadro resta senza rete, memoria e accesso alla pagina.
- **Canali nativi**: `webkit.messageHandlers` è visibile anche dai riquadri. Ogni messaggio va accettato solo se `frameInfo.isMainFrame`.

## R6. Ricerca

**Decisione**:

1. Si prova l'ultimo indirizzo. Se dopo 1,5 secondi non risponde, parte anche la ricerca.
2. Ordine: Wi-Fi dell'iPhone, poi reti ricordate dalla più recente, senza ripetere indirizzi.
3. 64 tentativi insieme. Ognuno dura al massimo 1,5 secondi nel Wi-Fi dell'iPhone e 3 nelle altre reti.
4. Dopo 20 secondi compaiono i suggerimenti, anche se la ricerca continua.

**Perché**: 254 indirizzi sono 4 giri, cioè circa 6 secondi in casa e 12 da fuori, entro SC-003. L'iPhone conosce rete e maschera del proprio Wi-Fi senza permessi particolari; le altre gliele ha dette il Mac.

**Da provare al passo 3**, su un iPhone vero: quanti tentativi insieme regge iOS, i tempi attraverso WireGuard e il primo avviso sul permesso di rete locale. Il simulatore usa la rete del Mac e non dice nulla su questo.

**Esiti su iPhone vero, 2027-01-01** (rete `/24`, 64 tentativi insieme, tempi invariati):

| Prova | Esito |
|---|---|
| 1, 2, 3: collegare, riaprire, cambio di indirizzo in casa | riuscite; tempi non annotati |
| 4 e 6 insieme: 5G con WireGuard, Mac a un altro indirizzo, un estraneo a quello vecchio | trovato in circa 8 secondi; l'estraneo è stato contattato una volta, rifiutato, e non ha ricevuto alcun byte |

Ogni prova è stata fatta una volta, non cinque. In WireGuard gli IP consentiti sull'iPhone devono comprendere tutta la rete di casa (`192.168.1.0/24`): con il solo indirizzo del Mac (`/32`) la ricerca non può riuscire. Va scritto nella guida.

**Alternativa**: Bonjour. Non passa da WireGuard e non mostra più del necessario solo in casa.

## R7. Porta sul Mac

**Decisione**: porta 47616, solo IPv4, su tutte le reti del Mac. Si accettano solo indirizzi privati, compresi quelli delle VPN (`10/8`, `172.16/12`, `192.168/16`, `100.64/10`, `169.254/16`). La versione di sviluppo usa la 47626, per non scontrarsi con l'app installata.

**Perché**: in molte case gli indirizzi IPv6 sono raggiungibili da internet; escluderli evita di dipendere dal router. La 47615 resta al portale finché esiste.

## R8. Sconosciuti e chiavi indovinate

**Decisione**:

- al massimo 16 collegamenti senza una chiave valida; oltre, si chiude il più vecchio. I telefoni collegati hanno 32 posti propri;
- 10 secondi per presentare una richiesta completa;
- dopo 5 codici sbagliati il codice QR in corso viene annullato.

**Perché**: chiavi e codici sono di 256 bit, quindi non si indovinano e non serve bloccare indirizzi. Bloccarli danneggerebbe chi passa da WireGuard, perché più telefoni possono avere lo stesso.

## R9. Versioni diverse di app e Mac

**Decisione**: un numero di protocollo, diverso dalla versione mostrata. Ciascuno dichiara il proprio e il minimo che accetta. Cambia solo quando una modifica non è compatibile. Il controllo avviene prima di consumare il codice QR.

**Perché**: finora le pagine arrivavano dal Mac ed erano sempre della stessa versione. Ora l'app può restare indietro di settimane.

**Regola per il futuro**: aggiungere campi, eventi e azioni non alza il numero; toglierli o cambiarne il significato sì.

## R10. Progetto iOS

**Decisione**: un progetto Xcode in `iOS/`, con cartelle sincronizzate, così aggiungere un file non lo modifica. Il codice comune sta in `Sources/Link/`, compilato dall'app del Mac e da quella iOS e provato con `swift test`. Versione minima: **iOS 26**.

**Perché**: SwiftPM non produce app per iOS. iOS 26 corrisponde a macOS 26 richiesto dal Mac e vale per iPhone 11 e successivi. Qui ci sono solo simulatori con iOS 27: una versione più vecchia non si potrebbe provare.

**Alternative**: XcodeGen o Tuist (uno strumento in più per un solo progetto).

## R11. Sorgente e pubblicazione

**Decisione**: una release GitHub dal nome fisso `ios`, segnata come *pre-release*, contiene `source.json` e i file `.ipa`. Indirizzo della sorgente:

`https://github.com/nardiiiii/ClaudeCollection/releases/download/ios/source.json`

Il file `.ipa` si compila su GitHub senza firma: la mette il programma di sideload. L'app ha un proprio numero di versione e si pubblica solo quando quel numero non è ancora nella sorgente.

**Perché**: l'indirizzo non cambia e non dipende dall'ultima release del Mac. Le *pre-release* sono escluse da "latest", che l'app del Mac usa per aggiornarsi, e dalla ricerca di Velopack su Windows. Un numero proprio evita di proporre un aggiornamento dell'iPhone a ogni modifica del Mac.

**Da rispettare**: AltStore rifiuta l'app se permessi e testi dichiarati nella sorgente non corrispondono al file. `source.json` va quindi generato leggendo l'`.ipa`, mai scritto a mano.

**Alternative**: file nel repository (un commit automatico a ogni pubblicazione); allegato all'ultima release del Mac (sparirebbe se la compilazione iOS fallisse).

## R12. Account Apple gratuito

**Decisione**: nessuna funzione che richieda autorizzazioni speciali. Portachiavi, fotocamera, Face ID e rete locale bastano con i soli testi in `Info.plist`.

**Da provare al passo 5**: il Portachiavi dopo il rinnovo e l'aggiornamento con AltStore. Nella prova nel simulatore, con firma ad hoc, ha risposto "manca l'autorizzazione" (-34018): è atteso senza un profilo, ma conferma che va provato con l'app firmata davvero.

**SideStore e WireGuard**: SideStore usa una VPN locale per rinnovare la firma. Se non può convivere con WireGuard si dice nella guida; l'app non può farci nulla.

## R13. Stop del Mac

**Decisione**: l'app tiene sveglio il Mac solo quando è alimentato dalla presa, e segue il cambio di alimentazione con IOKit.

**Perché**: il portale oggi lo fa sempre, ma restava attivo solo in casa. Il nuovo accesso vale ovunque e scaricherebbe la batteria.

## Fonti

- [AltStore: creare una sorgente](https://faq.altstore.io/developers/make-a-source)
- [SideStore](https://github.com/SideStore/SideStore)
- `Security/SecIdentity.h` dell'SDK di macOS 27.3, per `SecIdentityCreate`
