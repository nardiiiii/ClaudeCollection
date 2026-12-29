# Piano: Scorciatoie da tastiera configurabili

**Spec**: [spec.md](./spec.md)

| Parte | Mac | Windows |
|---|---|---|
| Azioni, tasti standard, regole | `Sources/Shortcuts.swift` (`AppShortcut`, `ShortcutKeys`) | `Model/Keys.cs` |
| Esecuzione | menu in `App.swift` e `ChatCommands.swift` | `Shell/Shortcuts.cs` |
| Registrazione | `ShortcutSettings`, con un monitor degli eventi | `Views/ShortcutSettings.cs`, con `PreviewKeyDown` |
| Salvataggio | defaults, chiave `shortcuts`, una riga per azione: `newChat=⇧⌘N` | `preferenze.json`, `shortcuts`: `"newChat": "ctrl+shift+78"` |

**Scelte**

- Le regole non stanno nel motore condiviso: tasti, modificatori e combinazioni riservate sono diversi nei due sistemi, e le scorciatoie devono valere prima che il motore risponda. Nomi delle azioni e comportamento sono gli stessi.
- La pagina dei messaggi di Windows riceve l'elenco dei tasti da cedere all'app: prima era scritto anche lì.
- La punteggiatura su Windows si salva per codice, perché il segno dipende dalla tastiera.

**Test**: `ShortcutsTests` (solo Mac) per salvataggio, conflitti e valori non validi; `Windows/SmokeTest/run.ps1` cambia una scorciatoia e la usa.
