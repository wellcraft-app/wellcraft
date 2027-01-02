// Una cosa per volta fra tutte le finestre: chi legge e poi riscrive lo fa qui dentro, così un'altra finestra non scrive nel mezzo. Il segno cade da solo
// se la finestra si chiude. Non vale per la tua IA e per la sincronizzazione, che scrivono da fuori: per loro serve un controllo nel nucleo.
export const aTurno = (nome, fai) => (globalThis.navigator?.locks ? navigator.locks.request("wellcraft." + nome, fai) : fai());
