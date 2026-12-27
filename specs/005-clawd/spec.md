# Feature Specification: Clawd sopra il campo dei messaggi

**Created**: 2026-12-27 · **Status**: in corso · **Edizioni**: Mac e Windows

**Origine**: [busy-clawd](https://github.com/samyin999/busy-clawd) di samyin999 (codice MIT), un'estensione dell'app desktop di Claude. Lì disegna solo dentro quell'app: qui si riusa il disegno e si rifà il collegamento alle nostre chat.

## Storie

### US1 - Vedere a colpo d'occhio che cosa fa Claude (P1)

Clawd sta sul bordo del campo dei messaggi e recita l'attività della chat aperta: pensa, scrive, esegue comandi, modifica, legge, naviga, compatta, finisce. Quando non c'è niente da fare passa il tempo e poi si addormenta.

**Prova**: inviare un messaggio che legge un file, lo modifica ed esegue un comando; la scena cambia a ogni passo e termina con due saltelli.

### US2 - Vedere gli agenti al lavoro (P1)

Un mini per ogni agente, fino a cinque e finché c'è spazio; se uno fallisce o viene fermato si vede. Un terminale resta acceso finché un comando lavora in background.

### US3 - Vestire Clawd e i mini (P2)

Clic destro su Clawd → "Guardaroba…": squadre, completi, cappelli, vestiti, accessori e preferiti. La scelta vale per tutte le chat e resta dopo il riavvio.

### US4 - Farne a meno (P1)

Si nasconde dal menu del clic destro e si riaccende dalle Impostazioni.

## Requisiti

- **FR-001**: l'attività si ricava dallo stato della chat, con le stesse regole su Mac e Windows (`Sources/Chat/ClawdDoing.swift`).
- **FR-002**: il disegno non ha accesso a rete, file o testo della conversazione: riceve solo il tipo di attività e i numeri degli agenti.
- **FR-003**: i clic contano solo sui punti disegnati; il resto dell'area lascia passare i clic verso i messaggi.
- **FR-004**: l'elenco "/" si apre sopra Clawd; la riga degli agenti gli lascia posto.
- **FR-005**: con "Riduci movimento" sta fermo. Con la finestra coperta non viene disegnato.
- **FR-006**: se il file del disegno manca, la chat funziona come prima, senza Clawd.
- **FR-007**: licenza MIT e autore sono indicati nel pacchetto e in `README.md`.

## Differenze dall'originale

- Mentre Claude aspetta una risposta resta dov'è, in pausa; nell'originale sparisce.
- Le lettere in arrivo da altre sessioni non si vedono: le chat nell'app non le segnalano. I messaggi in uscita sì.
- Berretto da notte a ogni errore di limite segnalato da Claude Code, non solo a finestra piena.
- Non compare nel terminale incorporato.

## Da sapere

La licenza MIT copre il codice. Il personaggio Clawd è di Anthropic: chi distribuisce l'app ne risponde.
