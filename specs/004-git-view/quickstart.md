# Quickstart: verifica della vista Git

## Prerequisiti

- macOS 26+ su Apple Silicon, `git` 2.31 o successivo
- Un repository con più rami uniti e aperti

```sh
swift build
swift test --filter Git      # solo a fine lavoro
./scripts/dev.sh             # app di prova separata; resta attivo fino a Ctrl+C
```

## Repository di prova

In una cartella temporanea dentro una cartella base dell'app di prova:

```sh
git init -b main prova && cd prova
printf 'uno\ndue\n' > a.txt; echo x > "nome è lungo.txt"; git add .; git commit -m "Primo"
git switch -c ramo; echo tre >> a.txt; git commit -am "Sul ramo"
git switch main; echo y > b.txt; git add .; git commit -m "Su main"
git merge --no-edit ramo
echo quattro >> a.txt; git add a.txt; echo cinque >> a.txt
git mv b.txt c.txt; echo nuovo > nuovo.txt
```

## Scenari

1. **Modifiche** (storia 1): premere ⌘3. Il primo passo del grafo, "Modifiche in corso", è già scelto. `a.txt` compare in entrambi i gruppi, `b.txt → c.txt` come rinomina, `nuovo.txt` come nuovo. Il totale è 3 file. Ogni diff corrisponde a `git diff` o `git diff --cached`.
2. **Aggiornamento**: modificare un file da un altro programma e tornare all'app. L'elenco cambia entro 2 secondi e la selezione resta.
3. **Fine di una risposta**: chiedere a Claude, nella chat del progetto, di creare un file, poi passare a Git. *Usa l'abbonamento.*
4. **Cronologia** (storia 2): confrontare con `git log --date-order --branches --remotes --tags HEAD`. Aprire l'unione: la vista dice rispetto a quale ramo sono calcolate le modifiche.
5. **Grafo** (storia 3): confrontare con `git log --graph --all`. Passare al solo ramo attivo e tornare a tutti.
6. **Conflitto**: creare due modifiche opposte e unirle. Compaiono l'operazione a metà e il gruppo dei conflitti.
7. **Senza repository**: aprire un progetto senza Git. La vista lo spiega; Chat e File funzionano.
8. **Sottocartella**: aprire un progetto dentro un repository più grande. Compaiono il nome del repository e le modifiche esterne, distinte.
9. **Chat aperta**: con Claude al lavoro passare a Git e tornare. La risposta non si è interrotta.
10. **Repository grande**: con almeno 10.000 commit, prima schermata entro 1 secondo e scorrimento senza scatti.

## Nessuna modifica al repository

Prima e dopo una consultazione, i risultati devono essere identici:

```sh
shasum .git/index .git/config .git/HEAD; git for-each-ref | shasum
```

Dettagli: [contracts/git-commands.md](./contracts/git-commands.md), [data-model.md](./data-model.md).
