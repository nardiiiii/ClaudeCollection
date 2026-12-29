# Data Model: Sessioni attive sotto i progetti

Nessun dato salvato: tutto si ricava dai progetti trovati e dalle chat aperte.

## Riga della barra laterale (`SidebarRow`)

| Caso | Contenuto |
|------|-----------|
| cartella | la riga di oggi: progetto o solo livello, con profondità |
| chat | la chat, la cartella sopra di essa, `isLast` |

- **Identità**: percorso per le cartelle, id della chat per le chat, in un tipo proprio e distinto.
- **Profondità di una chat**: quella della sua cartella; il rientro in più lo aggiunge la vista. Zero tra i preferiti e nell'elenco unico.

## Regole

1. Una chat appartiene alla cartella con lo stesso percorso, confrontato con `Paths.key` (su Windows maiuscole e minuscole non contano). Non risale alle cartelle superiori.
2. Le chat seguono subito la loro cartella, nell'ordine di `ChatManager.chats`.
3. Una cartella che fa solo da livello (`project` nullo) non riceve chat: le ha la sua riga tra i preferiti.
4. Se la cartella non è nell'elenco, perché compressa in un'altra, esclusa dalla ricerca o tolta, la chat non compare.
5. Senza chat, l'elenco è identico a quello di oggi.

## Stato mostrato

È `LiveChat.status`: `empty`, `ready`, `working`, `waiting`, `failed`. Nessuno stato nuovo.

## Chat sullo schermo

Evidenziata se è aperta la vista delle chat, il progetto selezionato è il suo e la chat è quella visibile in quel progetto. È la regola che il riquadro usa già.
