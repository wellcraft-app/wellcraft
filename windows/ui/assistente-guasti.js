// Che cosa non va e come se ne esce (AssistantTroubleView in mac/App/AssistantPanel.swift). La nota veloce non dipende da qui e continua a funzionare.
import { s, f } from "./lingua.js";
import { programma, etichetta } from "./viste/impostazioni-ia-modelli.js";

/** `g`: {tipo, testo}; `p`: chi doveva rispondere. */
export function parole(g, p) {
  const k = programma(p.kind), t = (titolo, corpo) => ({ titolo, corpo });
  switch (g.tipo) {
    case "model": return p.kind === "claude" ? t(s("Questo modello non è disponibile con il tuo abbonamento: scegline un altro"), f("Avevi scelto %@. Appena ne scegli un altro, riprovo con quello. Se il modello è appena uscito, può bastare aggiornare Claude Code.", p.name))
      : t(f("%@ non si può usare adesso", etichetta(p)), s("Può dipendere dal tuo abbonamento o da un programma da aggiornare. Scegli un altro modello qui sotto, poi riprova: non lo cambio io al posto tuo."));
    case "interrupted": return t(s("La risposta si è interrotta"), s("WellCraft si è chiusa prima della fine. Riprova, oppure scrivi un altro messaggio."));
    case "missing": return t(f("Non trovo %@", k.programma), f("È il programma ufficiale che fa funzionare %@ qui dentro. Installalo, poi riprova. Le note veloci funzionano comunque.", k.nome));
    case "loggedOut": return t(f("%@ non è collegato al tuo account", k.programma), f("Apri il Terminale, scrivi «%@» e segui i passaggi. Poi riprova.", k.accesso));
    case "offline": return t(s("Non c’è connessione"), s("La tua IA ha bisogno di internet. Le note veloci si salvano lo stesso: le riordini dopo."));
    case "limit": return t(f("Hai raggiunto il limite di %@", k.nome), s("Dipende dal tuo abbonamento. Riprova più tardi, o scegli un altro modello qui sotto."));
    case "busy": return t(f("%@ è occupato", k.nome), s("Riprova fra qualche minuto."));
    case "foreign": return t(s("Mi sono fermata per sicurezza"), f("%@ ha aperto uno strumento che non è di WellCraft (%@). Aggiornalo, poi riprova.", k.programma, g.testo));
    case "server": return t(s("La tua IA non raggiunge WellCraft"), s("Chiudi e riapri WellCraft, poi riprova. Se non basta, scarica di nuovo l’app."));
    case "sessionLost": return t(s("Questa conversazione non si riapre"), s("Comincia una conversazione nuova: quello che hai confermato resta."));
    case "stopped": return t(s("Fermata"), "");
    default: return t(s("Non è riuscito"), g.testo ? f("%@ risponde: «%@»", k.programma, g.testo) : s("La tua IA si è chiusa senza rispondere. Riprova."));
  }
}
