# Quickstart: prove del portale

Formati in [contracts/](./contracts/), stati in [data-model.md](./data-model.md).

## Preparazione

1. `./scripts/dev.sh` in background: apre la versione di prova, con impostazioni separate dall'app installata.
2. La porta 47615 è la stessa: disattiva "Consulta dal telefono" nell'app installata.
3. Nella versione di prova scegli una cartella con un repository Git di prova, attiva il portale e inquadra il codice QR.
4. Per le prove da fuori casa: Wi-Fi spento sull'iPhone e WireGuard attivo.

Le prove con Claude usano l'abbonamento: basta una chat breve.

## Controlli automatici

```sh
swift build
COLLECTION_ENGINE=1 swift build --scratch-path .build-engine
swift test --filter Phone     # durante il lavoro, solo se serve
swift test                    # una volta, alla fine
```

## Passo 0: punti incerti su Safari

Le esegue Claude all'inizio dell'implementazione, in Safari su un simulatore iOS temporaneo, con un server di prova fuori dal progetto. Alla fine simulatore e server vanno eliminati.

Il simulatore non riproduce WireGuard, la rete mobile e il blocco dello schermo di un iPhone vero: questi si controllano con le prove a mano del passo 1, anche dall'icona sulla schermata Home.

| Prova | Atteso | Se fallisce |
|-------|--------|-------------|
| Flusso con un evento al secondo per 5 minuti | arrivano uno alla volta | WebSocket con gli stessi messaggi |
| Riquadro isolato con icone e formule | si vedono | icone e caratteri inclusi nella pagina come dati |
| Mermaid nel riquadro nascosto | disegna senza errori di sicurezza | restano i diagrammi come codice, da decidere con l'utente |

## Passo 1: tempo reale

1. Apri la stessa chat su Mac e telefono e chiedi una risposta lunga: il testo cresce insieme.
2. Risali mentre Claude scrive: ciò che leggi non si sposta.
3. Blocca il telefono per 3 minuti e sbloccalo: entro 3 secondi la chat è uguale al Mac.
4. Attiva e disattiva 20 volte la modalità aereo durante una risposta: nessuna parte manca o è doppia.
5. Spegni il Wi-Fi del Mac: entro 15 secondi il telefono lo segnala, con l'ora degli ultimi dati.
6. Scrivi in una chat dal Terminale: il messaggio salvato compare.
7. Lascia aperta la pagina un'ora senza cambiamenti: meno di 1 MB e CPU ferma in Monitoraggio Attività.

## Passo 2: permesso e scrittura nelle chat

1. Apri la versione nuova con un telefono già collegato: il Mac avvisa una sola volta che ora può scrivere.
2. Chiedi a Claude di modificare un file in "Chiedi sempre": il telefono mostra tutte le differenze; approva da lì e la richiesta sparisce dal Mac.
3. Rispondi dal Mac a una richiesta aperta anche sul telefono: il pulsante del telefono non approva altro.
4. Invia un messaggio e attiva subito la modalità aereo: al ritorno c'è una volta sola, oppure è ancora nel campo di testo.
5. Scegli "Automatica" dal telefono: funziona. "Nessuna richiesta" non è tra le scelte.
6. Metti `--dangerously-skip-permissions` nelle opzioni extra e avvia una chat dal telefono: parte in automatica.
7. Togli la scrittura a pagina aperta: i pulsanti spariscono e la lettura continua. Poi revoca: la pagina si ferma e lo spiega.

## Passo 3: contenuti e file

1. Apri una chat con diagramma, formula, immagine, risultato lungo, agente e comando in background: tutto è leggibile; l'HTML resta codice.
2. `yes "riga di prova" | head -c 20000000 > grande.txt`: l'inizio appare entro 2 secondi e "Vai alla fine" mostra l'ultima riga.
3. Modifica il file mentre lo leggi: la vista si aggiorna senza mescolare le versioni.
4. Crea `visibile.txt` e `.nascosto`: compare solo il primo.

## Passo 4: azioni sui file e Git

1. Crea, rinomina, duplica, sposta ed elimina un file: controlla nel Finder e nel Cestino.
2. Cambia il file sul Mac prima di eliminarlo dal telefono: l'azione si ferma.
3. Dal Terminale fai un commit e cambia branch: entro 3 secondi grafo e intestazione cambiano.
4. Con un repository remoto di prova esegui push e pull; blocca il telefono durante il push: continua e al ritorno si vede l'esito.
5. Crea commit divergenti ed esegui pull: nulla cambia e la pagina spiega il motivo.

## Passo 5: elenchi

Con l'elenco aperto sul telefono avvia, metti in attesa e concludi una chat sul Mac: il segno accanto al progetto cambia da solo. La vista e la selezione del Mac non cambiano mai per ciò che si guarda dal telefono.
