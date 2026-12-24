# Contract: interfaccia

Completa [ui.md di 001](../../001-in-app-chat/contracts/ui.md). Icone: solo SF Symbols.

## Limiti

Aspetto, testi e colori riprendono il widget Agent Usage di herdr power tools (richiesta dell'utente). Restano esclusi progetti, token, costi e altri agenti.

**Posizione**: in cima alla barra laterale, sopra la ricerca e l'elenco. Con la barra nascosta, un solo pulsante nella barra degli strumenti, a sinistra.

**Widget**: un solo limite alla volta, "Settimana" o "5 ore", scelto da solo: prima un limite esaurito, poi quello che finirà per primo, poi quello con l'uso previsto più alto. Il logo di Claude, il nome e la percentuale stanno sopra una barra sottile a tutta larghezza con la tacca del ritmo uniforme. L'ultima riga mostra la previsione di quel limite, le chat al lavoro e il pulsante di aggiornamento. Il suggerimento al passaggio del mouse riporta entrambi i limiti.

| Rischio | Colore | Ultima riga |
|---------|--------|-------------|
| basta | verde | "arriverà al 67%" |
| di misura (previsto dall'85%) | ambra | "di misura: arriverà all'89%" |
| finisce prima | rosso | "finisce sab ~11:30" |
| esaurito | rosso, barra piena | "finito fino a domani 00:54"; ha la precedenza |
| lettura vecchia | grigio | "20% letto 8 h fa" |
| in attesa | nessuna barra, "–" | "in attesa di una lettura" |
| senza limiti | – | "Nessun limite di abbonamento" |

Forma ridotta: logo e percentuale del limite più critico, con il colore del rischio.

Un clic apre un popover con: un titolo per limite ("La settimana arriverà all'89%.") e una riga su consumo e margine al giorno; un righello per limite, con l'uso, il tratteggio di ciò che si consumerà, la tacca del ritmo e i giorni o le ore; il grafico settimanale con uso registrato, ritmo uniforme e proiezione, piatti nelle ore non attive (ombreggiate). Passando sul grafico si leggono i valori di quel momento.

**Impostazioni**, sezione "Limiti": giorni attivi, dalle, alle.

## Chat

| Elemento | Posizione | Comportamento |
|----------|-----------|---------------|
| Contesto | riga del campo di testo, accanto alla modalità | "Contesto 34%"; popover con quantità, capienza, modello, "Compatta la conversazione", "Nuova chat". Assente se il valore è ignoto. Da 80% cambia colore e simbolo |
| Modello | riga del campo di testo, a destra, tra permessi e invio | nome del modello in uso; menu con l'elenco di Claude Code e i meno recenti in "Altri modelli". Vale per questa chat, anche quando riprende; un rifiuto riporta al modello reale con un avviso |
| Subagenti | sopra il campo di testo | un pulsante per agente con stato e descrizione: quelli avviati dall'ultimo messaggio e i precedenti ancora al lavoro. Un clic apre la conversazione dell'agente, aggiornata ogni secondo; lo stesso dall'azione "Agente" nella conversazione |
| Indicatore di attesa | in fondo alla conversazione | "Sta pensando… 12 s", "Sta scrivendo…", "Comando in corso…", "Compatta la conversazione…", seguito da "Esc per interrompere" |
| Diff | azione e richiesta di consenso | percorso, "+12 −3", righe con numeri e segno `+`/`−`; "Mostra tutte le 180 righe"; si chiude e si riapre |
| Controllo remoto | intestazione della chat | pulsante con simbolo; popover con stato, collegamento, codice da inquadrare, "Copia collegamento", "Disattiva" |

Il controllo remoto attivo si vede anche nella riga del progetto. Alla prima attivazione l'app chiede conferma spiegando chi può raggiungere la chat e dove vengono conservati i messaggi.

L'indicatore di attesa viene annunciato alle tecnologie assistive solo quando cambia fase, senza il tempo. Con la riduzione del movimento non è animato.

## Tastiera nel campo di testo

| Tasto | Elenco "/" aperto | Elenco chiuso |
|-------|-------------------|---------------|
| ↑ | voce precedente | sulla prima riga: messaggio precedente; altrimenti muove il cursore |
| ↓ | voce successiva | sull'ultima riga: messaggio successivo, poi la bozza; altrimenti muove il cursore |
| ↩ | sceglie la voce | invia |
| ⇥ | sceglie la voce | comportamento del sistema |
| Esc | chiude l'elenco | interrompe la risposta in corso |
| ⇧↩ | a capo | a capo |

Le frecce con modificatori, con testo selezionato o durante la composizione di un carattere seguono sempre il comportamento del sistema.

Eccezione per ↩: se il testo è già il nome completo di una voce, il messaggio viene inviato.

## Elenco "/"

Compare sopra il campo quando il messaggio inizia con "/" e il cursore è nella prima parola. Mostra al massimo 8 voci per volta e scorre. Ogni voce ha nome, argomenti, descrizione su una riga e provenienza. La scelta inserisce `/nome ` senza inviare.

Un comando solo da terminale è contrassegnato; sceglierlo apre "Questo comando funziona solo nel terminale" con "Apri il terminale incorporato" e "Annulla".

## Codice

Colori per parole chiave, stringhe, commenti e numeri, con contrasto di almeno 4,5:1 nei due temi. Un blocco ancora in arrivo resta senza colori. Oltre 100.000 caratteri il testo resta semplice.
