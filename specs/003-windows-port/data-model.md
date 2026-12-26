# Data Model: ClaudeCollection per Windows

I modelli di progetto, chat, richiesta, diff e limiti sono quelli esistenti (`specs/001-in-app-chat/data-model.md`, `specs/002-chat-parity/data-model.md`). Qui c'è solo ciò che si aggiunge.

## Ambiente

| Campo | Descrizione |
|-------|-------------|
| `id` | `windows` oppure `wsl:<nome della distribuzione>` |
| `nome` | testo mostrato all'utente |
| `inUso` | sempre vero per Windows; per WSL quando ha cartelle base o progetti assegnati |
| `stato` | vedi sotto |
| `claude` | percorso e versione di Claude Code, oppure assente |

```text
nonInUso → inAvvio → pronto ⇄ (motore al lavoro)
              │         │
              ▼         ▼
        nonDisponibile ← uscito
```

- Da `nonDisponibile` si torna a `inAvvio` con "Riprova" o all'aggiornamento dell'elenco.
- L'uscita inattesa del motore porta le sue chat in errore, con la possibilità di riprenderle. Un solo riavvio automatico, poi decide l'utente.
- Una distribuzione rimossa resta nelle preferenze come `nonDisponibile`.

## Luogo

Identifica una cartella o un file: `ambiente` più `percorso`, scritto nella forma di quell'ambiente.

- Due luoghi sono uguali se hanno lo stesso ambiente e lo stesso percorso, confrontato senza distinguere le maiuscole in Windows e distinguendole in WSL.
- Una cartella base `\\wsl.localhost\X\…` o `\\wsl$\X\…` diventa subito un luogo di `wsl:X`.
- Una cartella di Windows vista da WSL (`/mnt/c/…`) diventa un luogo di `windows`: il progetto compare una volta sola.
- `percorsoWindows` è derivato e serve solo per aprire file e mostrare Esplora file.

## Progetto

Come oggi, con un `Luogo` al posto del percorso, più:

- `ambienteChat`: dove partono le nuove chat. Per un luogo di WSL è la sua distribuzione e non si cambia; per Windows è `windows` o una distribuzione scelta dall'utente.

## Chat

Come oggi, più `ambiente`, quello in cui è nata, che non cambia mai.

- L'elenco di un progetto Windows unisce le chat del motore Windows e quelle dei motori WSL in uso, ordinate per data.
- L'identità è la coppia ambiente e id: al massimo un processo per coppia.

## Limiti

Una serie di letture per ambiente. Se l'impronta dell'account coincide, si mostra un solo riquadro con la lettura più recente; altrimenti uno per account, con il nome dell'ambiente.

## Preferenze dell'interfaccia

File JSON in `%AppData%\ClaudeCollection`, scritto in modo atomico, con un numero di versione.

| Chiave | Contenuto |
|--------|-----------|
| `roots`, `favorites`, `collapsed` | elenchi di luoghi |
| `chatEnvironment` | luogo → ambiente, solo se diverso da quello iniziale |
| `terminal` | vuoto finché l'utente non sceglie; `app` o `terminal` |
| `extraFlags` | testo, per ambiente |
| altre | equivalenti a quelle del Mac: vista, forma dell'elenco, notifiche |

Un file illeggibile viene messo da parte con un altro nome, mai cancellato. Fiducia nelle cartelle, modelli e letture dei limiti stanno invece nei dati del motore di ogni ambiente (FR-027).
