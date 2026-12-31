# Feature Specification: Vista File sempre aggiornata e ricerca immediata

**Created**: 2026-12-31 | **Edizioni**: Mac e Windows

**Input**: "possiamo usare anche noi ripgrep e watch sulla directory?", poi "implementa con speckit", riferito al primo passo proposto: elenco dei file in memoria e sorveglianza della cartella.

## Storie

1. **Vedere subito i file che cambiano (P1)**: con la vista File aperta, un file creato, rinominato, modificato o eliminato da Claude o da un'altra app compare, cambia o sparisce da solo.
   - *Prova*: con la vista File aperta, creare un file nel progetto da un'altra app.
   - **Dato** un progetto con cartelle espanse e file selezionati, **quando** cambia un altro file, **allora** cartelle espanse e selezione restano com'erano.
   - **Data** una ricerca in corso, **quando** nasce un file il cui nome corrisponde, **allora** compare tra i risultati.
2. **Cercare senza attese (P1)**: dopo la prima lettura del progetto, ogni lettera filtra un elenco già pronto invece di rileggere il disco.
   - *Prova*: in un progetto grande scrivere un nome lettera per lettera.
   - **Data** una ricerca già fatta, **quando** si cambia il testo e nulla è cambiato sul disco, **allora** il disco non viene ripercorso.
3. **Non rallentare durante i lavori pesanti (P2)**: installare dipendenze o compilare non fa ricaricare la vista di continuo e non blocca l'interfaccia.
   - *Prova*: `npm install` con la vista File aperta.

### Casi limite

- Il sistema perde degli avvisi: si rilegge tutto.
- La cartella non si può sorvegliare (rete, permessi) o viene eliminata: nessun errore; ogni ricerca rilegge il disco e l'elenco si aggiorna come prima, tornando sull'app.
- Il progetto è enorme, per esempio un intero disco: l'elenco in memoria ha un limite, oltre il quale si cerca sul disco.
- Si cambia progetto durante una lettura: la vecchia si interrompe e non mostra nulla.
- Il progetto, o una cartella che lo contiene, viene rinominato dall'app mentre è sorvegliato: deve riuscire.

## Requisiti

- **FR-001**: si sorveglia solo il progetto selezionato, sottocartelle comprese, e solo mentre la vista File è mostrata. Vale anche se la finestra è dietro un'altra, perché Claude lavora mentre si guarda altrove.
- **FR-002**: gli avvisi ravvicinati producono un solo aggiornamento, e un aggiornamento non parte finché il precedente non è finito.
- **FR-003**: ciò che accade dentro le cartelle di file generati o scaricati non aggiorna la vista. La loro comparsa o scomparsa sì.
- **FR-004**: l'aggiornamento conserva cartelle espanse, selezione, ricerca e ordine.
- **FR-005**: la ricerca filtra un elenco dei nomi in memoria. L'elenco si rilegge solo se un nome è comparso, sparito o cambiato, se la vista viene riaperta o se si torna sull'app.
- **FR-006**: la ricerca trova ciò che trovava prima: nome che contiene il testo, senza distinguere le maiuscole, stesse cartelle escluse, al massimo 500 risultati. Se sono di più, si mostrano quelli più vicini alla cartella del progetto.
- **FR-007**: elenco in memoria al massimo di 200.000 nomi.
- **FR-008**: su Mac aggiornamento e ricerca non leggono il disco dal thread dell'interfaccia. Resta diretta solo la prima apertura di una singola cartella.
- **FR-009**: le regole su che cosa cercare ed escludere sono una sola volta, nella logica condivisa.

## Criteri di successo

- **SC-001**: una modifica compare entro 1 secondo in un progetto normale.
- **SC-002**: con 50.000 file, dalla seconda lettera in poi i risultati arrivano entro 200 ms.
- **SC-003**: migliaia di file scritti in una cartella esclusa non causano aggiornamenti.

## Fuori

ripgrep, ricerca nel contenuto, ricerca approssimativa, `.gitignore`. I file aperti dentro una cartella esclusa ed espansa si aggiornano tornando sull'app, come prima.
