# Research: Parità della chat con Claude Code

Prove del 2026-12-24 con Claude Code 2.1.358, in una cartella vuota e senza inviare richieste al modello. L'estensione ufficiale per VS Code usa lo stesso flusso di messaggi della nostra app: le sue richieste sono state il punto di partenza.

| Funzione | Disponibile nella chat dell'app | Prova |
|----------|--------------------------------|-------|
| Diff | sì | dati presenti nelle chat salvate; nel flusso da registrare (R1) |
| Fasi di attesa | sì | eventi già ricevuti |
| Limiti durante le chat | sì | percentuali e orari ricevuti con le risposte di Claude |
| Limiti senza chat | sì | percentuali e orari ricevuti; se le richieste sono troppo vicine il servizio risponde 429 |
| Contesto | sì | risposta in 0,05 s |
| Comandi "/" | sì | 81 voci con descrizione prima del primo messaggio |
| Controllo remoto | sì, attivazione e spegnimento | indirizzo ricevuto in 0,7 s; messaggi da un altro dispositivo da provare |
| Dettatura | **no** | richiesta rifiutata (R9) |

## R1. Diff

- **Decision**: prima del consenso l'app calcola il diff leggendo il file e applicando la modifica proposta. Dopo, usa il diff che Claude Code allega all'esito (`structuredPatch`).
- **Rationale**: il secondo è ciò che è successo davvero, con i numeri di riga, ed è salvato nella cronologia: vale anche per le chat riprese e senza git. Il primo è l'unico modo di mostrare i numeri di riga prima dell'esecuzione.
- **Alternatives considered**: `git diff` mescola le modifiche precedenti e richiede git. Mostrare solo testo vecchio e nuovo non dà numeri né contesto; resta il ripiego se il file non è leggibile.
- **Da registrare**: le fixture dei test non contengono `tool_use_result`. Va registrata una modifica vera prima di scrivere il decodificatore.
- **Limite**: le modifiche dei subagenti restano dentro l'azione "Agente", come in 001. Le loro richieste di consenso mostrano comunque il diff.

## R2. Confronto tra testi

- **Decision**: `CollectionDifference` della libreria standard, sulle righe e poi sulle parole delle righe accoppiate. Prima si tolgono inizio e fine comuni.
- **Rationale**: nessuna dipendenza; serve solo per le modifiche proposte.
- **Alternatives considered**: il comando `diff` richiede file temporanei; una libreria è superflua.

## R3. Codice a colori

- **Decision**: un analizzatore proprio, a tabelle: per ogni linguaggio parole chiave, stringhe, commenti e numeri; regole dedicate per HTML, CSS, Markdown e YAML. Risultati in cache, calcolo solo a blocco completo.
- **Rationale**: FR-028 chiede quattro categorie, non un'analisi completa. Il costo cresce linearmente con il testo e non si aggiungono dipendenze o motori JavaScript.
- **Alternatives considered**: librerie basate su highlight.js, che eseguono JavaScript; tree-sitter, che richiede una grammatica compilata per ciascuno dei 20 linguaggi; Splash, limitata quasi solo a Swift.

## R4. Indicatore di attesa

- **Decision**: ricavare la fase da `content_block_start`, da `status` (`requesting`, `compacting`) e dalle azioni non concluse.
- **Rationale**: eventi osservati, già presenti nel flusso con le opzioni attuali.
- **Alternatives considered**: usare solo lo stato "al lavoro", che non distingue le fasi.

## R5. Limiti

- **Decision**: due fonti. Durante le chat, `rate_limit_event`. All'avvio, al ritorno nell'app, ogni 5 minuti in primo piano e su richiesta, `get_usage`: tramite una chat con un processo pronto, altrimenti con un processo breve in `--safe-mode`.
- **Rationale**: nessuna delle due invia messaggi. Il processo breve risponde in meno di mezzo secondo dall'avvio e non carica personalizzazioni, server MCP o file di progetto. Anche herdr power tools usa questa richiesta.
- **Osservato**: nelle prime prove `rate_limits` era `null`, con un errore 429 (troppe richieste) nel registro di Claude Code. Riprovata più tardi con una sola richiesta (T017), la lettura senza chat è **riuscita**: `five_hour` e `seven_day` con `utilization` da 0 a 100 e `resets_at` in formato ISO 8601. FR-020 resta valido; il rifiuto può ripetersi se le richieste sono troppo vicine.
- **Attese crescenti**: dopo una lettura senza valori l'app aspetta 5, 10, 20, 40 e poi 60 minuti; una lettura riuscita riporta a 5. È uno scostamento da FR-020, che chiede 5 minuti fissi: insistere potrebbe prolungare il blocco.
- **Conseguenze**: mai più di una lettura ogni 5 minuti, anche premendo "Aggiorna" o tornando spesso nell'app; la richiesta manuale troppo ravvicinata lo dice. Un valore `null` non cancella l'ultima lettura.
- **Alternatives considered**: chiamare direttamente il servizio di Anthropic richiederebbe di leggere le credenziali dell'utente, escluso in 001. Leggere la cache della statusline dipende da una configurazione che molti non hanno.

## R6. Previsione

- **Decision**: riscrivere in Swift le regole di herdr power tools: consumo medio sulle ore attive, almeno una giornata attiva media, impennate dalle letture degli ultimi 90 minuti. Per le cinque ore, tempo reale con almeno 30 minuti trascorsi.
- **Rationale**: è il comportamento richiesto. La soglia di 30 minuti è nostra ed evita falsi allarmi all'inizio della finestra.
- **Licenza**: herdr power tools è Apache 2.0. Si riprendono le regole, non il codice; se una parte venisse copiata, serve l'attribuzione.
- **Semplificazione**: una sola fascia oraria per tutti i giorni attivi, senza pause.
- **Grafico**: disegnato con `Canvas`. Swift Charts, scelto all'inizio, non permette tratteggi ed etichette come nell'originale.

## R7. Contesto

- **Verificato in T032** su Opus 5.6, Sonnet 5.6 e Haiku 5.5: con la capienza `min(maxTokens, autoWindowAhead)` token e percentuale coincidono con `/context`. Nei primi secondi il valore è più basso, circa 2 punti, perché i server MCP si stanno ancora caricando; si corregge alla fine del turno.

- **Decision**: `get_context_usage` con `detail: "summary"` a chat pronta, a fine turno e dopo una compattazione. "Compatta" invia `/compact`.
- **Osservato**: risposta in 0,05 s, ma `maxTokens` vale 1.000.000 mentre `/context` calcola su 400.000, il valore di `autoWindowAhead`: 4% contro 8% nella stessa situazione. Per rispettare SC-007 la capienza è `autoWindowAhead`, se presente e minore di `maxTokens`, e la percentuale si ricalcola. Regola ricavata da un solo caso: va confrontata con `/context` su un altro modello.
- **Limite**: una chat ripresa mostra il valore solo quando il suo processo è attivo, cioè da quando l'utente inizia a scrivere. FR-027 prevede l'assenza del valore.
- **Alternatives considered**: sommare i token dei messaggi non tiene conto di ciò che Claude Code riserva e della capienza effettiva.

## R8. Controllo remoto

- **Decision**: richiesta `remote_control` nella chat, senza terminale. Codice da inquadrare generato con Core Image.
- **Osservato**: attivazione in 0,7 s con indirizzo `claude.ai/code/…`, eventi `ready` e `connected`, spegnimento riuscito.
- **Da provare prima dell'interfaccia**: messaggi e consensi da un secondo dispositivo. Serve il telefono dell'utente. Si prevede che i messaggi arrivino con `--replay-user-messages` e i consensi già risolti con `control_cancel_request`. Se non fosse così, la storia 9 viene rimandata.
- **Alternatives considered**: `claude remote-control` crea un'altra sessione; il terminale incorporato è stato escluso nei chiarimenti.

## R9. Dettatura

- **Decision**: rimandata finché Anthropic non la apre ad altre app, per scelta dell'utente. Storia 8, FR-036–FR-040 e SC-010 non generano attività.
- **Rationale**: nei chiarimenti è stata scelta la trascrizione tramite Anthropic, senza riserva sul Mac. La richiesta `dictate` viene però rifiutata con `unsupported_request`. Secondo i messaggi dell'estensione, Claude Code la concede solo se è avviato come estensione per VS Code. Dichiararsi VS Code per ottenerla aggirerebbe una restrizione voluta, quindi non è stato provato e non va fatto.
- **Alternatives considered**, scartate dall'utente:
  - riconoscimento vocale di macOS 26, sul Mac: funziona senza account, ma cambia la risposta data nei chiarimenti;
  - `/voice` nel terminale incorporato: usa Anthropic, ma non è nella chat e richiede il permesso del microfono per la nostra app; da provare;
  - un Claude Code nascosto che usa `/voice` e di cui leggere lo schermo: fragile, richiede una sessione separata e otterrebbe per via indiretta ciò che viene rifiutato.
- **Quando riaprirla**: se `dictate` non risponde più `unsupported_request` a un'app che si presenta con il proprio nome.
- **Impatto**: nessun'altra storia dipende dalla dettatura.

## R10. Comandi "/"

- **Decision**: elenco dalla risposta a `initialize`, aggiornato da `commands_changed`. I comandi solo da terminale si conoscono dal primo turno; si conserva l'ultimo elenco noto.
- **Osservato**: `/context`, `/compact` e `/color` inviati come messaggi funzionano; l'esito arriva come normale testo dell'assistente e la chat attuale lo mostra già.
- **Conseguenza**: aprire l'elenco avvia il processo della chat, come già accade scrivendo. Nella cronologia i comandi sono salvati dentro etichette e oggi vengono nascosti: vanno riconvertiti nel testo scritto dall'utente, anche per le frecce.
- **Alternatives considered**: cercare le skill sul disco duplicherebbe regole di Claude Code che cambiano.

## R11. Frecce nel campo di testo

- **Decision**: restare su `TextField` e intercettare i tasti con `onKeyPress`, leggendo dal campo di testo attivo la posizione del cursore, la selezione e la composizione in corso.
- **Rationale**: lo stesso accesso è già usato per ⇧↩. La riga si valuta come appare a schermo, anche quando il testo va a capo da solo.
- **Alternatives considered**: sostituire il campo con `NSTextView` è un cambiamento più ampio, da fare solo se questa strada non regge.

## R12. Stabilità delle richieste

- **Decision**: ogni richiesta ha un tempo massimo e un esito "non disponibile". Solo `ClaudeProtocol.swift` ne conosce il formato.
- **Rationale**: non sono documentate e nell'estensione `get_usage` è indicata come sperimentale.

## Effetti delle prove

L'attivazione del controllo remoto ha creato per pochi secondi una sessione vuota nell'account dell'utente, poi spenta. Può restarne traccia nell'elenco di claude.ai/code. Le altre prove non hanno lasciato chat.
