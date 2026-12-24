# Quickstart: verifica della parità della chat

Formati e stati: [data-model.md](./data-model.md), [claude-stream.md](./contracts/claude-stream.md), [ui.md](./contracts/ui.md).

## Prerequisiti

- macOS 26, Command Line Tools, Claude Code 2.1.358 o successivo con accesso da abbonamento.
- Una cartella di prova con git e una senza, ciascuna con un `CLAUDE.md`.
- Per il controllo remoto: un telefono con l'app Claude e lo stesso account.

## Compilazione e test

```sh
swift build
swift test             # una volta, a fine lavoro
./scripts/dev.sh       # copia separata in .dev/, resta in ascolto
```

I test automatici non parlano con Claude. `LiveClaudeTests` usa l'abbonamento: solo su richiesta.

## Scenari

### 1. Diff (storia 1)

1. In "Chiedi sempre", chiedi di modificare due righe lontane di un file. **Atteso**: la richiesta mostra diff, numeri di riga e conteggio prima della scelta.
2. Approva. **Atteso**: il diff nell'azione corrisponde a `git diff`.
3. Chiedi un file nuovo di 60 righe. **Atteso**: 20 righe visibili, poi "Mostra tutte".
4. Rifiuta una modifica. **Atteso**: segnata come non applicata, file invariato.
5. Ripeti il punto 1 nella cartella senza git e dopo aver riaperto la chat. **Atteso**: stesso diff.

### 2. Attesa (storia 2)

Chiedi di ragionare su un problema e poi eseguire `sleep 5`. **Atteso**: indicatore subito, poi "Sta pensando", "Comando in corso", "Sta scrivendo"; scompare durante un consenso e alla fine. Ripeti interrompendo con Esc e con la riduzione del movimento attiva.

### 3. Limiti (storia 3)

1. Confronta il riquadro con `/usage` in Claude Code. **Atteso**: scarto massimo di 1 punto.
2. Nascondi la barra laterale. **Atteso**: resta la forma ridotta in alto a sinistra.
3. Lascia l'app in secondo piano 10 minuti senza chat al lavoro. **Atteso**: nessun processo `claude` avviato per i limiti; al ritorno, al massimo un tentativo di aggiornamento.
4. Disattiva la rete e premi "Aggiorna". **Atteso**: resta l'ultima lettura con la sua età.
5. Cambia le ore attive. **Atteso**: la previsione cambia subito.

### 4. Contesto (storia 4)

Confronta il valore con `/context` nella stessa chat, poi usa "Compatta la conversazione". **Atteso**: scarto massimo di 2 punti; avviso di compattazione e valore aggiornato.

### 5. Codice (storia 5)

Chiedi un esempio per ciascun linguaggio di FR-029. **Atteso**: colori leggibili nei due temi; "Copia" dà il testo originale; un linguaggio inventato resta semplice.

### 6. Frecce (storia 6)

Invia tre messaggi, scrivi una bozza di due righe e premi ↑ dalla seconda. **Atteso**: prima il cursore sale, poi appaiono i messaggi; ↓ riporta alla bozza intatta. Ripeti su una chat ripresa.

### 7. Comandi (storia 7)

Scrivi "/" e filtra una skill del progetto; sceglila con ↩, aggiungi testo e invia. Prova Esc durante una risposta, `/doctor` e un percorso come "guarda /tmp". **Atteso**: come in [ui.md](./contracts/ui.md).

### 8. Controllo remoto (storia 9)

1. Attiva, inquadra il codice, scrivi dal telefono. **Atteso**: messaggio e risposta sul Mac entro 3 secondi.
2. Rispondi a un consenso dal telefono, poi a un altro dal Mac. **Atteso**: ogni azione eseguita una volta, richiesta chiusa su entrambi.
3. Togli e ridai la rete. **Atteso**: "Collegamento interrotto", poi attivo.
4. Chiudi la chat. **Atteso**: conferma; la conversazione non è più raggiungibile.

Il punto 1 e il punto 2 vanno provati **prima** di costruire l'interfaccia: se non riescono, la storia viene rimandata, come deciso nei chiarimenti.

### Prestazioni

Apri una chat di 500 messaggi con codice e diff. **Atteso**: visibile entro 2 secondi, nessun blocco oltre 100 ms.
