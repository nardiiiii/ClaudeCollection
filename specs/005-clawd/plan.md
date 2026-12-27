# Piano: Clawd sopra il campo dei messaggi

**Spec**: [spec.md](./spec.md)

| Parte | Dove | Note |
|---|---|---|
| Che cosa recita | `Sources/Chat/ClawdDoing.swift` | condivisa; `ClawdDirector` segue una chat, `ClawdDoing.json` ha la forma di `Doing` in busy-clawd |
| Disegno e guardaroba | `Resources/web/clawd/clawd.js` | generato da `scripts/make_clawd.sh` da un commit fissato; ingresso in `scripts/clawd/clawd.ts`, nomi italiani in `names.ts` |
| Mac | `ClawdScript`, `ClawdView`, `ClawdWardrobeView` | JavaScriptCore e `Canvas`, nessuna web view |
| Windows | `Web/clawd.js`, `ConversationView`, `ClawdWardrobe` | un canvas nella pagina dei messaggi, che già esiste; menu e guardaroba nativi |

**Scelte**

- Il codice originale non viene tradotto in Swift e C#: sono 8.000 righe di disegni, da rifare a ogni aggiornamento e in due lingue.
- Il disegno restituisce solo rettangoli colorati; tempi e clic li dà l'app.
- Abiti e preferiti sono testo JSON che solo `clawd.js` interpreta: un nome sconosciuto viene ignorato.
- Il motore Windows aggiunge il campo `clawd` a quelli della chat.

**Test**: `ClawdDoingTests` (regole condivise) e `ClawdScriptTests` (il pacchetto funziona in JavaScriptCore).
