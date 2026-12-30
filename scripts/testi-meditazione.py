#!/usr/bin/env python3
"""Testi della meditazione guidata: l'unica fonte. Scrive il file letto dall'app e, se gli si dà un percorso, il documento da approvare.
Uso: python3 scripts/testi-meditazione.py [documento.md]
Ogni frase: italiano, inglese, secondi di silenzio dopo. Gli audio si chiamano <seduta>-<numero>-<lingua>.m4a (per esempio prime-1-03-it.m4a)."""
import json, sys, pathlib

S = [
 ("prime-1", "prime", "Segui il respiro", "Follow your breath", [
  ("Ciao. Per qualche minuto seguiamo il respiro. Nient'altro.", "Hello. For a few minutes we follow the breath. Nothing else.", 4),
  ("Siediti come ti è comodo. Puoi chiudere gli occhi, oppure tenerli aperti e guardare un punto fermo.", "Sit however is comfortable. You can close your eyes, or keep them open and look at one spot.", 10),
  ("Senti dove il corpo tocca la sedia, o il pavimento.", "Feel where your body touches the chair, or the floor.", 15),
  ("Respira come ti viene. Non devi cambiare niente.", "Breathe the way you normally do. You don't have to change anything.", 20),
  ("Dove senti di più il respiro? Nel naso, nel petto o nella pancia?", "Where do you feel your breath the most? In your nose, your chest or your belly?", 20),
  ("Resta su quel punto. L'aria entra, l'aria esce.", "Stay with that spot. The air comes in, the air goes out.", 30),
  ("Se ti metti a pensare ad altro, va bene. Succede a tutti.", "If you start thinking about something else, that's fine. It happens to everyone.", 8),
  ("Ricomincia dal prossimo respiro.", "Start again from the next breath.", 35),
  ("Ancora qualche respiro, con calma.", "A few more breaths, taking your time.", 30),
  ("Torna alla stanza: i suoni, la luce, se fa caldo o freddo.", "Come back to the room: the sounds, the light, whether it's warm or cold.", 12),
  ("Quando vuoi, muovi le mani e riapri gli occhi. Per oggi è tutto.", "When you like, move your hands and open your eyes. That is all for today.", 0)]),
 ("prime-2", "prime", "Conta i respiri", "Count your breaths", [
  ("Ciao di nuovo. Oggi contiamo i respiri: aiuta a non perdersi.", "Hello again. Today we count breaths: it helps you not lose track.", 4),
  ("Mettiti in una posizione comoda. Lascia andare le spalle.", "Get comfortable. Let your shoulders drop.", 12),
  ("Fai qualche respiro normale.", "Take a few normal breaths.", 15),
  ("Alla prossima volta che butti fuori l'aria, conta dentro di te: uno.", "The next time you breathe out, count silently: one.", 6),
  ("A quella dopo: due. Vai avanti fino a dieci, poi ricomincia da uno.", "The one after that: two. Go on to ten, then start again from one.", 45),
  ("Se perdi il conto, non importa. Ricomincia da uno.", "If you lose count, it doesn't matter. Start again from one.", 45),
  ("Continua a contare, con calma.", "Keep counting, taking your time.", 40),
  ("Adesso smetti di contare. Ancora qualche respiro, senza numeri.", "Now stop counting. A few more breaths, without numbers.", 25),
  ("Senti la sedia sotto di te. Senti i piedi per terra.", "Feel the chair under you. Feel your feet on the ground.", 10),
  ("Quando ti va, riapri gli occhi.", "When you are ready, open your eyes.", 0)]),
 ("prime-3", "prime", "Dalla testa ai piedi", "From head to toe", [
  ("Oggi andiamo dalla testa ai piedi, un pezzo alla volta. Non devi rilassarti per forza.", "Today we go from head to toe, one part at a time. You don't have to relax.", 5),
  ("Siediti, oppure sdraiati. Fai un respiro un po' più lungo degli altri.", "Sit, or lie down. Take one breath that is a little longer than the others.", 12),
  ("Comincia dal viso: la fronte, gli occhi, la mandibola.", "Start with your face: the forehead, the eyes, the jaw.", 20),
  ("Le spalle e il collo. Se sono tesi, non devi farci niente.", "Your shoulders and neck. If they are tense, you don't have to do anything about it.", 20),
  ("Le mani. Prova a sentirle senza muoverle.", "Your hands. Try to feel them without moving them.", 20),
  ("La schiena e la pancia. Qui senti il respiro che si muove.", "Your back and belly. You can feel your breath moving here.", 22),
  ("Scendi alle gambe. Senti dove si appoggiano.", "Move down to your legs. Feel where they rest.", 20),
  ("E infine i piedi. Sono caldi o freddi?", "And finally your feet. Are they warm or cold?", 20),
  ("Se in un punto non senti niente, va bene. Se dà fastidio, passa oltre.", "If you feel nothing in one place, that's fine. If it's uncomfortable, move on.", 15),
  ("Ora tutto il corpo insieme, mentre respiri.", "Now your whole body together, as you breathe.", 30),
  ("Muovi le dita delle mani e dei piedi. Quando vuoi, torna alla tua giornata.", "Move your fingers and toes. When you like, go back to your day.", 0)]),
 ("prime-4", "prime", "Lascia passare i pensieri", "Let thoughts pass", [
  ("Oggi lasciamo passare i pensieri, senza seguirli.", "Today we let thoughts pass, without following them.", 4),
  ("Mettiti in una posizione comoda e comincia dal respiro, come nei giorni scorsi.", "Get comfortable and start with your breath, as on the past days.", 25),
  ("Prima o poi arriverà un pensiero. Una cosa da fare, un ricordo, una frase.", "Sooner or later a thought will come. Something to do, a memory, a sentence.", 15),
  ("Quando arriva, digli che cos'è: una cosa da fare, un ricordo, una preoccupazione.", "When it comes, say what it is: something to do, a memory, a worry.", 20),
  ("Poi torna al respiro. Non devi mandare via il pensiero.", "Then go back to your breath. You don't have to push the thought away.", 35),
  ("Se ne arriva un altro, fai lo stesso.", "If another one comes, do the same.", 40),
  ("Se un pensiero è pesante, puoi aprire gli occhi, sentire i piedi per terra, o fermarti qui.", "If a thought is heavy, you can open your eyes, feel your feet on the ground, or stop here.", 20),
  ("Ancora qualche respiro.", "A few more breaths.", 30),
  ("Se vuoi tenere uno di questi pensieri, dopo puoi scriverlo nel Diario.", "If you want to keep one of these thoughts, you can write it in the Journal afterwards.", 5),
  ("Riapri gli occhi, con calma.", "Open your eyes, in your own time.", 0)]),
 ("prime-5", "prime", "Quasi in silenzio", "Almost in silence", [
  ("Ultimo giorno. Oggi parlo poco: sai già come si fa.", "Last day. Today I'll say little: you already know how it works.", 5),
  ("Mettiti in una posizione comoda e segui il respiro.", "Get comfortable and follow your breath.", 45),
  ("Se stai pensando ad altro, torna al respiro.", "If you're thinking about something else, go back to your breath.", 60),
  ("Conta i respiri, se ti aiuta. Oppure no.", "Count your breaths, if it helps. Or don't.", 60),
  ("Senti tutto il corpo, dalla testa ai piedi.", "Feel your whole body, from head to toe.", 40),
  ("Grazie per questi cinque giorni. Puoi rifarli quando vuoi, o scegliere solo quelli che ti sono piaciuti.", "Thank you for these five days. You can do them again whenever you like, or just the ones you enjoyed.", 0)]),
 ("pausa", "pausa", "Tre minuti di pausa", "A three-minute break", [
  ("Fermati un momento, dove sei. Bastano tre minuti.", "Stop for a moment, where you are. Three minutes are enough.", 5),
  ("Se stai guidando o usando un attrezzo, chiudi qui. Riprova quando puoi fermarti.", "If you're driving or using a tool, close this now. Try again when you can stop.", 6),
  ("Appoggia i piedi per terra. Lascia le mani dove sono.", "Put your feet on the ground. Leave your hands where they are.", 10),
  ("Ascolta tre suoni, uno alla volta. Vicini o lontani.", "Listen for three sounds, one at a time. Near or far.", 25),
  ("Ora butta fuori l'aria piano. Poi respira come ti viene.", "Now breathe out slowly. Then breathe the way you normally do.", 12),
  ("Fallo ancora per qualche respiro.", "Do it again for a few breaths.", 35),
  ("Di che cosa hai bisogno adesso? Anche una cosa piccola.", "What do you need right now? Even something small.", 20),
  ("Se non ti viene in mente niente, va bene.", "If nothing comes to mind, that's fine.", 15),
  ("Guardati intorno. Scegli la prossima cosa da fare, una sola.", "Look around you. Choose the next thing to do, just one.", 8),
  ("Puoi ripartire.", "You can carry on.", 0)]),
 ("notte", "notte", "Per addormentarsi", "Falling asleep", [
  ("La giornata è finita. Stasera non devi fare altro.", "The day is over. There's nothing else to do tonight.", 6),
  ("Sdraiati come fai di solito. Puoi lasciare il telefono a schermo spento: la voce continua.", "Lie down the way you usually do. You can leave the phone with its screen off: the voice goes on.", 12),
  ("Senti il peso della testa sul cuscino.", "Feel the weight of your head on the pillow.", 15),
  ("Le spalle, la schiena, le gambe: lascia che si appoggino al letto.", "Shoulders, back, legs: let them rest on the bed.", 20),
  ("Respira come ti viene.", "Breathe the way you normally do.", 30),
  ("Ripensa a un momento qualunque di oggi, anche piccolo. Restaci un po'.", "Think back to any moment of today, even a small one. Stay with it for a while.", 30),
  ("Ora lascialo andare.", "Now let it go.", 30),
  ("Se ti viene in mente una cosa da fare, può aspettare domani.", "If you think of something you need to do, it can wait until tomorrow.", 30),
  ("Conta i respiri all'indietro, da dieci. Se ti perdi, non importa.", "Count your breaths backwards, from ten. If you get lost, it doesn't matter.", 60),
  ("Non devi addormentarti adesso. Stare sdraiati in silenzio va già bene.", "You don't have to fall asleep now. Lying quietly is already fine.", 45),
  ("Ora smetto di parlare. Buonanotte.", "I'll stop talking now. Good night.", 0)]),
]
PATHS = [("prime", "Per cominciare", "Getting started", "Cinque giorni per provare, pochi minuti ciascuno.", "Five days to try it out, a few minutes each."),
         ("pausa", "Tre minuti di pausa", "A three-minute break", "Un momento per fermarsi, dove sei.", "A moment to stop, wherever you are."),
         ("notte", "Per addormentarsi", "Falling asleep", "Una voce tranquilla mentre sei già a letto.", "A quiet voice while you are already in bed.")]

def voice(text): return round(max(1.5, len(text) / 14), 1)

here = pathlib.Path(__file__).resolve().parent.parent
out = {"paths": [{"id": i, "it": a, "en": b, "about_it": c, "about_en": d} for i, a, b, c, d in PATHS],
       "sessions": [{"id": i, "path": p, "it": a, "en": b, "phrases": [{"it": x, "en": y, "pause": z, "voice_it": voice(x), "voice_en": voice(y)} for x, y, z in ph]} for i, p, a, b, ph in S]}
(here / "apple/App/Meditation.json").write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n")
if len(sys.argv) > 1:
    m = ["# Testi della meditazione guidata", "", "Bozza da approvare. Testi originali. Fonte unica: `scripts/testi-meditazione.py`; correggere lì.",
         "", "- «Pausa» sono i secondi di silenzio dopo la frase: li gestisce l'app, non vanno registrati.",
         "- Un file audio per frase e per lingua: `<seduta>-<numero>-<lingua>.m4a`, per esempio `prime-1-03-it.m4a`.",
         "- Durate stimate su circa 14 caratteri al secondo: si aggiornano con gli audio veri.",
         "- Nessuna promessa di cura o di effetti. Dove un pensiero o un punto del corpo pesa, il testo dice che ci si può fermare.",
         "- Le frasi in italiano non danno del maschile o del femminile a chi ascolta.", ""]
    for i, a, b, c, d in PATHS:
        m += [f"## {a} / {b}", "", f"{c} / {d}", ""]
        for sid, p, t, e, ph in S:
            if p != i: continue
            tot = sum(voice(x) + z for x, _, z in ph)
            m += [f"### {t} / {e} (`{sid}`, circa {int(tot//60)} min {int(tot%60)} s)", "", "| N. | Italiano | English | Pausa |", "| --- | --- | --- | --- |"]
            m += [f"| {k:02d} | {x} | {y} | {z} s |" for k, (x, y, z) in enumerate(ph, 1)] + [""]
    pathlib.Path(sys.argv[1]).write_text("\n".join(m))
