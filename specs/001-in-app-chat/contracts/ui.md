# Contract: comportamento dell'interfaccia

## Avvio di una chat

Tutti i punti di avvio passano da un'unica funzione di `Store`, che applica nell'ordine:

1. nessuna destinazione scelta → domanda con "App" preselezionata; annullando, la chat non si apre;
2. `Terminal` o `iTerm` → comportamento attuale;
3. `App` → chat già aperta? la mostra. Altrimenti controlla cartella, eseguibile e fiducia, poi la apre.

Punti di avvio: pulsanti del progetto, elenco chat, menu contestuali, ⌘N, ⌘↩ (solo senza una chat sullo schermo), barra dei menu, nuovo progetto.

## Area del progetto

| Situazione | Contenuto della vista Chat |
|------------|----------------------------|
| Nessuna chat aperta | elenco attuale |
| Chat aperta | conversazione, campo di testo, selettore della modalità, pulsante elenco, passaggio al terminale, chiusura |
| Passaggio al terminale | terminale incorporato con il pulsante per tornare |

Tornando su un progetto si ritrova l'ultima chat visualizzata.

## Pulsante dell'elenco

- Solo icona: SF Symbol `list.bullet`. Suggerimento ed etichetta accessibile: "Elenco chat".
- `popover`: si apre dal pulsante e si chiude quando si sceglie una chat.
- `sidebar`: pannello a destra che il pulsante apre e chiude; resta aperto dopo la scelta.
- In entrambi i casi: stessi gruppi, filtro e azioni dell'elenco attuale, chat corrente evidenziata, un clic per aprire.

## Tastiera

| Tasti | Effetto |
|-------|---------|
| ↩, ⌘↩ | invia |
| ⇧↩ | va a capo |
| Esc | interrompe la risposta in corso, non mentre Claude aspetta una risposta |

I consensi non hanno un pulsante predefinito: ↩ non deve approvare un'azione per errore.

## Consensi

| Tipo | Contenuto | Scelte |
|------|-----------|--------|
| Azione | strumento e contenuto completo di ciò che verrà eseguito | Approva, Approva simili in questa chat, Rifiuta |
| Domanda | domanda, opzioni con descrizione, risposta libera | Invia |
| Piano | testo formattato | Approva, Continua a pianificare |

Se "Approva simili" cambia modalità, il pulsante diventa "Approva e accetta le modifiche ai file in questa chat".

## Indicatori e notifiche

- Lista dei progetti: indicatore di lavoro in corso oppure di attesa. L'attesa prevale.
- Notifica solo se la chat non è visibile in primo piano. Titolo: progetto. Testo: titolo della chat e "Ha finito", "Aspetta una tua risposta" oppure "Si è fermata per un errore".
- Il clic porta in primo piano la finestra con quella chat.
- Il permesso di sistema viene chiesto alla prima chat nell'app, non all'avvio.
