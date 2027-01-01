#!/usr/bin/env python3
"""Crea una chat salvata finta, lunga e con ogni tipo di contenuto, per provare scorrimento e aspetto.

    python3 scripts/make_long_chat.py CARTELLA_DEL_PROGETTO [--messaggi 2000]
    python3 scripts/make_long_chat.py CARTELLA_DEL_PROGETTO --togli

Non usa Claude. Scrive un solo file, con un nome riconoscibile, tra le chat di Claude Code di quel progetto.
"""
import argparse
import base64
import json
import re
import struct
import zlib
from datetime import datetime, timedelta, timezone
from pathlib import Path

SESSION = "00000000-0000-4000-8000-0000000c4a70"

TEXTS = [
    "Ho letto il codice: il saluto viene composto in `saluta.js`. Lo cambio e poi **provo** il risultato.",
    """## Che cosa cambia

1. Il nome arriva da fuori, con un valore di riserva.
2. Gli errori si vedono subito:
   - nome vuoto
   - nome troppo lungo

> Il resto del progetto non cambia.

```swift
struct Saluto: Identifiable {
    let id = UUID()
    /// Chi viene salutato.
    var nome: String
    func testo() -> String { "Ciao, \\(nome)! Questa riga è lunga apposta, per vedere come si comporta su uno schermo stretto." }
}
```

Dettagli nella [documentazione](https://example.com/guida?a=1&b=2).""",
    """Confronto delle due strade:

| Strada | Tempo | Memoria | Note |
|---|---:|---:|---|
| Elenco intero | 2,4 s | 310 MB | semplice, ma blocca |
| A pagine | 0,2 s | 42 MB | **consigliata** |
| Su richiesta | 0,1 s | 40 MB | più codice da mantenere |

La complessità è $O(n \\log n)$, e in totale:

$$\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}$$""",
    """```mermaid
flowchart LR
  A[iPhone] -->|chiede| B(Mac)
  B --> C{Chat aperta?}
  C -->|sì| D[Novità in diretta]
  C -->|no| E[File salvato]
```

Il telefono chiede, il Mac risponde. 👩‍💻 Così non resta nulla sul telefono.""",
    "Un paragrafo senza altro. " * 24,
]


def picture(side=240):
    """Un PNG sfumato, senza librerie."""
    rows = b"".join(b"\0" + b"".join(bytes((x * 255 // side, y * 255 // side, 160)) for x in range(side)) for y in range(side))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
    return {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": base64.b64encode(png).decode()}}


def actions(folder):
    """Nome, richiesta, risposta per Claude, dettagli per l'app, errore."""
    code = "\n".join(f"  const riga{n} = calcola({n}); // commento {n}" for n in range(1, 61))
    patch = [{"oldStart": 10, "oldLines": 5, "newStart": 10, "newLines": 6,
              "lines": [" export function saluta(nome) {", "-  return \"Ciao \" + nome;", "+  const chi = nome || \"mondo\";",
                        "+  return `Ciao, ${chi}! Una riga lunga che su un telefono deve andare a capo senza nascondere nulla.`;", " }", " ", " export default saluta;"]},
             {"oldStart": 80, "oldLines": 2, "newStart": 81, "newLines": 32, "lines": [" // fine", *[f"+// riga aggiunta {n}" for n in range(1, 31)], " "]}]
    path = f"{folder}/src/saluta.js"
    question = "Quale formato preferisci?"
    return [
        ("Read", {"file_path": path}, code, {"type": "text", "file": {"filePath": path, "content": code, "startLine": 1, "numLines": 60, "totalLines": 60}}, False),
        ("Bash", {"command": "swift build 2>&1 | tail -5", "description": "Compila il progetto"},
         "\x1b[32mCompiling\x1b[0m Saluto.swift\n\x1b[1;33mwarning:\x1b[0m variabile mai usata\nBuild complete! (4.21s)", None, False),
        ("Bash", {"command": "npm test", "description": "Esegue le prove"}, "Error: 1 prova non riuscita\n" + "riga di uscita molto lunga " * 20, None, True),
        ("Bash", {"command": "cat registro.txt", "description": "Legge il registro"}, "voce del registro con data e dettagli\n" * 1200, None, False),
        ("Edit", {"file_path": path, "old_string": "\"Ciao \"", "new_string": "`Ciao`"}, "The file has been updated successfully.",
         {"filePath": path, "structuredPatch": patch}, False),
        ("Write", {"file_path": f"{folder}/NOTE.md", "content": "# Note\n\nPrima riga\n"}, "File created successfully.",
         {"type": "create", "filePath": f"{folder}/NOTE.md", "content": "# Note\n\nPrima riga\n", "structuredPatch": []}, False),
        ("Grep", {"pattern": "saluta", "path": "src"}, "src/saluta.js\nsrc/index.js", None, False),
        ("TodoWrite", {"todos": [{"content": "Leggere il codice", "status": "completed", "activeForm": "Leggo"},
                                 {"content": "Cambiare il saluto", "status": "in_progress", "activeForm": "Cambio il saluto"},
                                 {"content": "Provare", "status": "pending", "activeForm": "Provo"}]}, "Todos have been modified.", None, False),
        ("WebSearch", {"query": "formato dei saluti"}, "Risultati trovati.",
         {"results": [{"content": [{"title": "Guida ai saluti", "url": "https://example.com/saluti"}, {"title": "Esempi", "url": "https://example.org/esempi"}]}]}, False),
        ("AskUserQuestion", {"questions": [{"question": question, "header": "Formato", "multiSelect": False,
                                            "options": [{"label": "Breve", "description": "Solo il nome"}, {"label": "Esteso", "description": "Con la data"}]}]},
         "User has answered.", {"questions": [{"question": question}], "answers": {question: "Esteso"}}, False),
        ("Read", {"file_path": f"{folder}/schermata.png"}, [picture()], None, False),
        ("mcp__esempio__azione", {"valore": 3, "testo": "di uno strumento esterno"}, "{\"esito\": \"ok\"}", None, False),
    ]


def lines(folder, count):
    clock = datetime.now(timezone.utc) - timedelta(seconds=20 * count)
    made, parent, serial = 0, None, 0
    kinds = actions(folder)

    def line(role, content, **more):
        nonlocal clock, parent, serial
        clock += timedelta(seconds=15)
        serial += 1
        uid = f"00000000-0000-4000-8000-{serial:012x}"
        record = {"parentUuid": parent, "isSidechain": False, "type": role, "uuid": uid, "sessionId": SESSION, "cwd": folder,
                  "timestamp": clock.strftime("%Y-%m-%dT%H:%M:%S.000Z"), "message": {"role": role, "content": content}, **more}
        parent = uid
        return json.dumps(record, ensure_ascii=False)

    turn = 0
    while made < count:
        turn += 1
        request = f"Richiesta {turn}: cambia il saluto e spiegami che cosa hai fatto."
        yield line("user", [{"type": "text", "text": request + " Ecco la schermata."}, picture()] if turn % 9 == 0 else request)
        yield line("assistant", [{"type": "thinking", "thinking": "Prima leggo il file, poi decido.\nNon serve toccare altro.", "signature": ""}])
        made += 2
        for step in range(3):
            name, asked, answer, extra, failed = kinds[(turn * 3 + step) % len(kinds)]
            call = f"toolu_prova_{turn}_{step}"
            yield line("assistant", [{"type": "text", "text": TEXTS[(turn + step) % len(TEXTS)]}])
            yield line("assistant", [{"type": "tool_use", "id": call, "name": name, "input": asked}])
            yield line("user", [{"type": "tool_result", "tool_use_id": call, "content": answer, "is_error": failed}], **({"toolUseResult": extra} if extra else {}))
            made += 2
        yield line("assistant", [{"type": "text", "text": f"Fatto, richiesta {turn} conclusa.\n\n" + TEXTS[turn % len(TEXTS)]}])
        made += 1
    yield json.dumps({"type": "custom-title", "customTitle": f"Chat di prova da {made} messaggi", "sessionId": SESSION}, ensure_ascii=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("cartella", type=Path)
    parser.add_argument("--messaggi", type=int, default=2000)
    parser.add_argument("--togli", action="store_true", help="cancella la chat di prova")
    options = parser.parse_args()
    folder = str(options.cartella.resolve())
    if not Path(folder).is_dir():
        parser.error(f"la cartella non esiste: {folder}")
    file = Path.home() / ".claude/projects" / re.sub(r"[^A-Za-z0-9]", "-", folder) / f"{SESSION}.jsonl"
    if options.togli:
        file.unlink(missing_ok=True)
        print(f"Tolta: {file}")
        return
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text("\n".join(lines(folder, options.messaggi)) + "\n", encoding="utf-8")
    print(f"Creata: {file} ({file.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    main()
