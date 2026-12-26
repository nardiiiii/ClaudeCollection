# Quickstart: prove dell'edizione Windows

I comandi indicati come "nuovi" esisteranno dopo la tappa in cui sono creati.

## Che cosa serve

- PC o macchina virtuale con Windows 11 x64.
- Claude Code 2.1.358 o successivo, con accesso effettuato, in Windows e in una distribuzione WSL 2.
- Per compilare: Visual Studio 2022 o i suoi strumenti con C++ e SDK di Windows 11, Swift 6.4.4, .NET 10.
- Per la parte Linux: Swift 6.4.4 di swift.org con lo Static Linux SDK della stessa versione. Dal Mac non va bene la toolchain di Xcode.

Le prove che inviano messaggi a Claude consumano l'abbonamento.

## Comandi

```sh
swift build && swift test                                               # Mac: deve restare identico
COLLECTION_ENGINE=1 swift build --scratch-path .build-engine            # nuovo: motore, anche dal Mac
COLLECTION_ENGINE=1 swift build --scratch-path .build-linux \
  --swift-sdk x86_64-swift-linux-musl -c release                        # nuovo: motore per WSL
```

```powershell
./scripts/build-windows.ps1          # nuovo: motore, interfaccia e pacchetto
```

## Tappa 0: le cinque verifiche

| # | Prova | Esito atteso |
|---|-------|--------------|
| 1 | Compilare la logica ed eseguire i test in Windows e in WSL | Tutti verdi |
| 2 | Dal motore: messaggio semplice, comando con consenso, rifiuto, interruzione, lettura di limiti e contesto | Stessi tipi di messaggio delle fixture del Mac |
| 3 | Aprire dal terminale una chat in `C:\Prova àè\uno.due` e cercarne il file | Cartella con la codifica attesa |
| 4 | Avviare un comando lungo in background, poi chiudere il programma da Gestione attività | Nessun processo rimasto dopo 5 secondi, in Windows e in WSL |
| 5 | Elencare le distribuzioni da spente; scambiare con il motore in WSL una riga da 10 MB | Restano spente; riga identica |

## Scenari per storia

**Storia 1.** Installare senza amministratore, scegliere due cartelle base su unità diverse. Progetti e chat coincidono con quelli del disco. Scollegare un'unità: l'app risponde e la segnala.

**Storia 2.** Chiedere una modifica a un file con `\r\n`: il diff mostra solo la riga cambiata. Rifiutare, poi approvare. Riprendere la chat da PowerShell e poi di nuovo dall'app.

**Storia 3.** Aggiungere una cartella di WSL. Creare chat su una cartella di Windows dai due ambienti: compaiono entrambe e ognuna riprende nel proprio. Eseguire `wsl --terminate <distribuzione>` durante un lavoro: solo quella chat va in errore. Ripetere su un PC senza WSL: nessuna voce lo nomina.

**Storia 4.** Percorrere l'elenco delle funzioni nel `README.md`, con Mac e PC affiancati. Ogni differenza va corretta o dichiarata.

**Storia 5.** Far fallire apposta un test solo di Windows su un ramo di prova: controllo rosso, parte Mac verde. La pubblicazione indipendente si verifica in una copia di prova del repository, non su quello vero.

**Storia 6.** Tabella di FR-014, più: tema chiaro e scuro, due schermi con ingrandimento 100% e 175%, notifica che apre la chat giusta, eliminazione su un'unità senza Cestino.

**Storia 7.** Aggiornare da una versione di prova alla successiva. I due pacchetti sono nel file `prova-aggiornamenti` dell'esecuzione su GitHub: vanno estratti in `%USERPROFILE%\prova-aggiornamenti`, dove la 0.0.1 cerca la 0.0.2. Ripetere interrompendo lo scaricamento e poi spegnendo durante la sostituzione: l'app deve riaprirsi, vecchia o nuova, con le stesse preferenze.

## Controllo di sicurezza

- Progetto in una cartella chiamata `a & calc ; b`: aprire chat e terminale esterno non avvia altro.
- Risposta di Claude con HTML, script, collegamenti e immagini remote: nessuna richiesta di rete prima di un clic e nessun modo di premere i pulsanti di consenso.

## Il Mac non deve cambiare

Dopo la tappa 1, con l'app compilata da `./scripts/dev.sh`: elenco dei progetti, ripresa di una chat, consenso con diff, limiti, vista File e preferenze sono come prima.
