// Il testo da incollare nella propria IA (AssistantGuide in mac/App/AssistantConnect.swift). È per un'altra IA, non un'etichetta: sta qui intero nelle due lingue, non nel catalogo.
import { italiano } from "../lingua.js";

// Le virgolette doppie valgono in PowerShell e nel Prompt dei comandi; nei percorsi di Windows non possono comparire.
const q = (x) => `"${x}"`;
/** p: { server, archivio } da `percorsi_ia`. L'archivio va sempre indicato. */
export const comando = (p) => `claude mcp add --scope user wellcraft -- ${q(p.server)} --db ${q(p.archivio)}`;
export const codex = (p) => `codex mcp add wellcraft -- ${q(p.server)} --db ${q(p.archivio)}`;
export const configurazione = (p) => JSON.stringify({ mcpServers: { wellcraft: { args: ["--db", p.archivio], command: p.server } } }, null, 2);
export const guidaIA = (p) => (italiano ? IT(p) : EN(p));

const IT = (p) => `Aiutami a collegarti a WellCraft, un'app per il mio benessere che ho installato su questo PC. Io non sono una persona tecnica: guidami con parole semplici, un passo alla volta, e aspetta la mia risposta prima di passare al successivo.

Prima di tutto dimmi se in questa chat puoi eseguire comandi sul mio PC. Se puoi, fai tu i passaggi, spiegandomi ogni comando e chiedendomi il permesso prima di eseguirlo. Se non puoi, dimmi che cosa aprire e che cosa incollare. Se da qui non è possibile collegarti, dimmelo subito e indicami quale app o programma ufficiale della tua azienda serve.

I passi
1. Controlla che il programma ufficiale della tua azienda sia installato e che io abbia fatto l'accesso con il mio abbonamento. Se manca, indicami solo il sito ufficiale. Password e codici li inserisco io: non chiedermeli mai in chat.
2. Collega WellCraft con il comando adatto a te:
   - Claude Code: ${comando(p)}
   - Codex, di ChatGPT: ${codex(p)}
   - altro programma, con questa configurazione MCP:
${configurazione(p)}
   Se WellCraft è già collegato, dimmelo e non creare un doppione.
3. Fammi aprire WellCraft, in Impostazioni, La tua IA. Lì scelgo io che cosa puoi leggere, aggiungere o eliminare, area per area. Spiegami le scelte, ma non decidere al posto mio.
4. Fai una prova: chiama lo strumento di WellCraft che verifica il collegamento, senza leggere i miei dati. Dimmi se funziona.
5. Chiudi dicendomi che cosa ho acceso, come spegnerlo e una prima cosa utile da chiederti.

Regole
- Usa solo i comandi scritti qui. Non aprire né modificare direttamente i file di WellCraft.
- Non cambiare altre impostazioni del PC e non togliere protezioni.
- Non leggere i miei dati durante la configurazione e non chiedermi informazioni sulla salute.
- Se qualcosa non funziona, fermati, spiegami l'errore in una frase e proponi un solo rimedio.`;

const EN = (p) => `Help me connect you to WellCraft, a wellbeing app I installed on this PC. I am not a technical person: guide me in plain words, one step at a time, and wait for my answer before moving to the next step.

First of all, tell me whether you can run commands on my PC from this chat. If you can, do the steps yourself, explaining each command and asking for my permission before you run it. If you can't, tell me what to open and what to paste. If you can't be connected from here, tell me right away and name the official app or program from your company that I need.

The steps
1. Check that your company's official program is installed and that I have signed in with my subscription. If it is missing, point me only to the official website. I enter passwords and codes myself: never ask for them in chat.
2. Connect WellCraft with the command that fits you:
   - Claude Code: ${comando(p)}
   - Codex, by ChatGPT: ${codex(p)}
   - another program, with this MCP configuration:
${configurazione(p)}
   If WellCraft is already connected, tell me and don't create a duplicate.
3. Have me open WellCraft, in Settings, Your AI. There I choose what you can read, add or delete, area by area. Explain the choices, but don't decide for me.
4. Run a test: call the WellCraft tool that checks the connection, without reading my data. Tell me if it works.
5. Finish by telling me what I turned on, how to turn it off, and one useful thing to ask you first.

Rules
- Use only the commands written here. Don't open or edit WellCraft's files directly.
- Don't change other settings on the PC and don't remove protections.
- Don't read my data during setup and don't ask me for health information.
- If something doesn't work, stop, explain the error in one sentence and suggest a single fix.`;
