# Contratto: chat in `projects.rows`

Estende `projects.rows` di [engine.md](../../003-windows-port/contracts/engine.md). I parametri non cambiano.

`favorites` e `projects` contengono, oltre alle righe delle cartelle, una riga per ogni chat aperta, subito dopo la sua cartella:

| Campo | Valore |
|-------|--------|
| `chat` | id della chat; presente solo in queste righe |
| `path` | cartella della chat, come nella riga sopra |
| `name` | titolo, vuoto se manca: l'interfaccia scrive "Nuova chat" |
| `status` | `empty`, `ready`, `working`, `waiting`, `failed`, come in `chats.changed` |
| `depth` | profondità della cartella; manca tra i preferiti e con `flat` |
| `isLast` | ultima chat di quella cartella |
| `selectable` | sempre `false` |

Esempio, con `gruppo` compressa:

```json
[
  {"path": "C:\\Dev\\gruppo", "name": "gruppo", "depth": 1, "expanded": false, "isContainer": true, "selectable": true},
  {"path": "C:\\Dev\\gruppo", "chat": "3f…", "name": "Sistema i test", "status": "working", "depth": 1, "isLast": true, "selectable": false}
]
```

Regole:

- Chi cerca un progetto in queste righe ignora quelle con `chat`.
- `total` e `containers` non contano le chat.
- L'interfaccia richiede le righe dopo ogni `chats.changed`, come già fa.
