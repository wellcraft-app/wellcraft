// Le condizioni d'uso, copiate identiche da mac/App/Terms.swift: testo approvato il 30 dicembre 2026.
// Non si cambia una lettera senza una nuova approvazione: l'accettazione vale per l'impronta di questo testo. Resta fuori dal catalogo delle lingue.
// Qui manca apposta: il testo d'uso proprio di Windows. Il Mac rimanda alle condizioni di Apple altrove; per Windows il testo deve ancora arrivare e starà qui.
import { italiano } from "../lingua.js";

export const VERSIONE = 1;
export const IT = {
  title: "Prima di iniziare",
  accept: "Ho almeno 18 anni, ho letto le condizioni d'uso e le accetto.",
  limits: "Limiti di responsabilità",
  limitsText: "WellCraft è gratuito e fornito così com'è. Nei limiti consentiti dalla legge, chi lo sviluppa non risponde dei danni causati dall'uso dell'app, dalle risposte dei servizi di IA che hai collegato o da dati che non hai ricontrollato. Restano fermi la responsabilità per dolo e colpa grave, quella per morte o danni alla persona quando la legge non permette di escluderla, e i diritti inderogabili dei consumatori.",
  acceptLimits: "Ho letto i limiti di responsabilità e li accetto in modo specifico.",
  enter: "Entra in WellCraft",
  privacy: "Informativa sulla privacy",
  hint: "Per entrare spunta le due caselle.",
  missingLimits: "Manca la seconda casella, qui sotto",
  missingTerms: "Manca la prima casella, più in alto",
  export: "Esporta i tuoi dati",
  points: [
    ["Che cos'è.", "WellCraft è un diario personale, gratuito e a codice aperto, per allenamento, alimentazione, salute e benessere. Conserva e mostra ciò che inserisci. La sviluppa Luca Pileri: contatti@wellcraft.eu."],
    ["Che cosa non è.", "Non è un dispositivo medico. Non fa diagnosi, non interpreta esami e non sostituisce un medico. Non controlla dosi e interazioni dei farmaci che scrivi. Un promemoria può non arrivare: non affidarti solo a quello. Per la tua salute rivolgiti a un professionista; in emergenza chiama il 112."],
    ["Allenamento e alimentazione.", "Schede, carichi e fabbisogni sono stime e proposte, non prescrizioni: decidi tu se seguirle. I valori degli alimenti vengono da banche dati o da te e possono essere imprecisi. Se hai una malattia, un infortunio o un disturbo alimentare, o se sei in gravidanza o in allattamento, chiedi prima a un professionista."],
    ["I tuoi dati.", "Stanno sui tuoi dispositivi e li custodisci tu. Se attivi la sincronizzazione, una copia cifrata sta anche sul server che scegli tu. Salva una copia ogni tanto: noi non li abbiamo e non possiamo recuperarli."],
    ["La tua IA.", "Se colleghi un servizio di IA, lo scegli tu. Ciò che gli permetti di leggere viene inviato a quel servizio, secondo le sue condizioni. Se chiedi a più servizi insieme, viene inviato a ognuno. Le risposte possono essere sbagliate: controllale prima di usarle e non usarle per decidere cure o farmaci."],
    ["Età.", "Devi avere almeno 18 anni."],
    ["Licenza.", "Il codice è distribuito con la Mozilla Public License 2.0. Il nome e il logo WellCraft sono riservati."],
  ],
};
export const EN = {
  title: "Before you start",
  accept: "I am at least 18, I have read the terms of use and I accept them.",
  limits: "Limits of liability",
  limitsText: "WellCraft is free and provided as is. To the extent permitted by law, its developer is not liable for damage caused by use of the app, by answers from AI services you connected, or by data you did not check. This does not limit liability for wilful misconduct or gross negligence, liability for death or personal injury where the law does not allow it to be excluded, or mandatory consumer rights.",
  acceptLimits: "I have read the limits of liability and I specifically accept them.",
  enter: "Enter WellCraft",
  privacy: "Privacy policy",
  hint: "To enter, tick both boxes.",
  missingLimits: "The second box is still empty, below",
  missingTerms: "The first box is still empty, further up",
  export: "Export your data",
  points: [
    ["What it is.", "WellCraft is a free, open source personal log for training, nutrition, health and wellbeing. It stores and shows what you enter. It is developed by Luca Pileri: contatti@wellcraft.eu."],
    ["What it is not.", "It is not a medical device. It does not diagnose, interpret test results or replace a doctor. It does not check doses or interactions of the medicines you write down. A reminder may fail to arrive: do not rely on it alone. For your health, ask a professional; in an emergency call 112 or your local emergency number."],
    ["Training and nutrition.", "Programs, loads and energy needs are estimates and suggestions, not prescriptions: you decide whether to follow them. Food values come from databases or from you and may be inaccurate. If you have a medical condition, an injury or an eating disorder, or if you are pregnant or breastfeeding, ask a professional first."],
    ["Your data.", "It stays on your devices and you look after it. If you turn on sync, an encrypted copy is also kept on the server you choose. Save a copy from time to time: we do not have it and cannot recover it."],
    ["Your AI.", "If you connect an AI service, you choose it. What you let it read is sent to that service under its own terms. If you ask more than one service at once, it is sent to each of them. Its answers may be wrong: check them before using them, and do not use them to decide on treatments or medicines."],
    ["Age.", "You must be at least 18."],
    ["License.", "The code is released under the Mozilla Public License 2.0. The WellCraft name and logo are reserved."],
  ],
};
export const parole = italiano ? IT : EN;
/** L'impronta SHA-256 di ciò che la persona accetta, come sul Mac: titolo, punti, prima casella, limiti, seconda casella. */
export async function impronta(w) {
  const testo = [w.title, ...w.points.flat(), w.accept, w.limits, w.limitsText, w.acceptLimits].join("\n");
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(testo)))].map((b) => b.toString(16).padStart(2, "0")).join("");
}
