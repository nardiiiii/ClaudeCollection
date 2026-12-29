# Feature Specification: Scorciatoie da tastiera configurabili

**Created**: 2026-12-30 | **Edizioni**: Mac e Windows

**Input**: "rendile configurabili da impostazioni", riferito alle scorciatoie da tastiera dell'app.

## Storie

1. **Cambiare una scorciatoia (P1)**: nella pagina "Scorciatoie" delle Impostazioni si fa clic sui tasti di un'azione e si premono quelli nuovi. Valgono subito, senza riavviare, e menu e suggerimenti mostrano quelli nuovi.
2. **Toglierla (P2)**: Canc (⌫ sul Mac) durante la registrazione lascia l'azione senza tasti. Esc annulla.
3. **Tornare indietro (P2)**: si ripristina una sola azione o tutte.

## Requisiti

- **FR-001**: si configurano: nuova chat, continua ultima chat, nuovo progetto, viste Chat, File e Git, aggiorna, cerca un progetto, mostra nel Finder o in Esplora file, copia percorso, preferiti. Su Windows anche le Impostazioni; sul Mac ⌘, è di macOS.
- **FR-002**: gli stessi tasti non possono avviare due azioni. Quelli già usati vengono rifiutati, dicendo da quale azione.
- **FR-003**: sono rifiutati, con il motivo, i tasti che servono a scrivere, a modificare il testo o al sistema. Sul Mac serve ⌘; su Windows serve Ctrl oppure un tasto funzione, e Alt è escluso perché con Ctrl equivale ad AltGr.
- **FR-004**: Invio è riservato ai messaggi. ⌘↩ o Ctrl+Invio valgono solo per "Continua ultima chat", e con una chat aperta inviano il messaggio.
- **FR-005**: si salvano solo le scelte dell'utente. Se un aggiornamento dà a un'azione nuova tasti che l'utente ha già scelto, vince la sua scelta. Un valore salvato non valido equivale ai tasti standard.
- **FR-006**: su Windows F5 aggiorna sempre, e le scorciatoie valgono anche con il fuoco nella pagina dei messaggi.
- **FR-007**: il Mac riceve "Cerca un progetto" (⌘F), che c'era solo su Windows.

## Fuori

I tasti della casella dei messaggi, della vista File, dei dialoghi e del terminale incorporato restano fissi.
