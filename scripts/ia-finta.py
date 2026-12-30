#!/usr/bin/env python3
"""Una IA finta per i collaudi di «La tua IA»: niente rete, niente account, niente configurazione letta.

Parla come `claude -p` in stream-json, oppure come `codex app-server`, a seconda di come viene avviata. Il server MCP che
usa è quello vero, avviato con gli argomenti che le dà WellCraft: così la prova passa dal cancello delle scritture.

  IA_FINTA      che cosa fa: normale (predefinito), ostile, nota, lettura, scollegata, offline, limite, estranea, persa,
                ragiona (pensa, legge due volte, risposta lunga), vecchia (non conosce --thinking-display), lenta (risponde a pezzi in quattro secondi), tabella, scheda e piano (un documento riordinato), referto, passi (propone i passi JSON di IA_FINTA_PASSI), programma (genera una scheda e la propone), riassunta, modello (quello scelto non si può usare),
                abbonamento (come modello, con il codice d'errore di Claude Code), riserva (Claude Code passa a un altro modello),
                sorda (per cinque secondi non legge), resta (risponde e non esce)
  IA_FINTA_VERSIONE  che cosa risponde `claude --version` (predefinito 2.1.354)
  IA_FINTA_MODELLO   il nome completo che Claude Code dichiara all'inizio della risposta; se manca non lo dice
  IA_FINTA_LOG  un file dove annota, una riga JSON per volta, come è stata avviata e che cosa ha risposto il server

Uso nell'app: aprire WellCraft Desk (Debug) con --demo --finta-claude <questo file> --finta-chatgpt <questo file>
"""
import json, os, subprocess, sys, time

HOW = os.environ.get("IA_FINTA", "normale")
VERSION = os.environ.get("IA_FINTA_VERSIONE", "2.1.354")
PROPOSE = "proponi_modifiche"
SEEN = [""]
# Quattro referti inventati, riconosciuti dal nome del file: data e valore che la finta «legge». A marzo sull'originale c'è 45: 54 è l'errore da correggere.
REPORTS = {"marzo": ("2026-03-10", "54"), "giugno": ("2026-06-09", "52"), "settembre": ("2026-09-08", "49"), "novembre": ("2026-11-24", "47")}


def note(**what):
    if path := os.environ.get("IA_FINTA_LOG"):
        with open(path, "a") as f:
            f.write(json.dumps(what, ensure_ascii=False) + "\n")


def say(message):
    sys.stdout.write(json.dumps(message, ensure_ascii=False) + "\n")
    sys.stdout.flush()


class Server:
    """Un client MCP minimo su stdio."""

    def __init__(self, command, args):
        self.p = subprocess.Popen([command, *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.n = 0
        self.ask("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "ia-finta", "version": "1"}})
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})
        self.tools = [t["name"] for t in self.ask("tools/list", {})["result"]["tools"]]

    def send(self, m):
        self.p.stdin.write(json.dumps(m) + "\n")
        self.p.stdin.flush()

    def ask(self, method, params):
        self.n += 1
        self.send({"jsonrpc": "2.0", "id": self.n, "method": method, "params": params})
        while line := self.p.stdout.readline():
            m = json.loads(line)
            if m.get("id") == self.n:
                return m
        raise RuntimeError("il server si è chiuso")

    def call(self, tool, args):
        r = self.ask("tools/call", {"name": tool, "arguments": args})
        if "error" in r:
            out = {"code": "rpc", "message": r["error"]["message"]}
        else:
            out = json.loads(r["result"]["content"][0]["text"])
        note(tool=tool, args=args, out=out)
        return out

    def close(self):
        self.p.stdin.close()
        self.p.wait(5)


LONG = """Nelle ultime tre sedute la panca è salita piano, e le ripetizioni sono rimaste **quasi uguali**.

| Giorno | Carico | Ripetizioni |
|---|---:|---:|
| 20 dicembre | 70 kg | 8 |
| 13 dicembre | 67,5 kg | 8 |
| 6 dicembre | 65 kg | 9 |

Per la prossima volta puoi fare così:

1. parti da **70 kg** e tieni 3 serie
2. fermati se la tecnica cede
3. annota le ripetizioni, così si vede il passo

Se una serie va oltre le 8 ripetizioni con facilità, la volta dopo sali di poco. Se invece ti fermi prima, resta sullo stesso carico: conta di più farle bene che farle pesanti."""


def play(server, use, think=lambda t: None):
    """Il copione. `use(tool, args)` chiama uno strumento e lo racconta all'app; il valore è la risposta finale."""
    if HOW == "lettura":
        n = use("notes_list", {"sorted": "open"})
        return f"Hai {len(n.get('notes', []))} note da riordinare. [apri](https://example.invalid/?q=dati)"
    if HOW == "ricorda":
        found = use("chats_search", {"words": "decisione mirtillo"}).get("chats", [])
        return use("chats_read", {"id": found[0]["id"]})["text"] if found else "Non trovo quella conversazione."
    if HOW == "lenta":
        return "Una risposta lenta, scritta un pezzo alla volta, che continua anche se cambi sezione."
    if HOW == "riassunta":
        return "Eccomi, con la parte vecchia riassunta."
    if HOW in ("due", "mezza"):
        use("training_history_list", {})
        return "La panca sale piano: 70 kg per 8 nell'ultima seduta inventata."
    if HOW == "segreto":
        use("mind_entries_list", {})
        return "L'ultima voce dice: DIARIO-RISERVATO-741."
    if HOW == "confronto":
        return "**Su che cosa sono d'accordo**\n\nLa panca sale.\n\n**Dove differiscono**\n\nSul ritmo.\n\n**Da che cosa dipende**\n\nDalle sedute lette."
    if HOW == "referto":
        day, value = next((v for k, v in REPORTS.items() if k in SEEN[0]), ("2026-06-09", "54"))
        return (f"Titolo: Referto inventato\nTipo: Referto\nData: {day}\nStruttura: Laboratorio Inventato\n\n| Esame | Valore | Unità | Data |\n|---|---|---|---|\n"
                f"| Esame inventato A | {value} | mg/dL | |\n| Coperto | | | |\n| Ricerca inventata B | <0,5 | | |")
    if HOW == "scheda":
        return ("# Scheda inventata\n\nNota inventata: riposo la domenica.\n\n| Giorno | Esercizio | Serie | Ripetizioni | RIR | Carico | Recupero |\n|---|---|---|---|---|---|---|\n"
                "| Giorno A | Panca piana | 3 | 8-10 | 2 | 60 | 120 |\n| Giorno A | Squat | 4 | 6-8 | 2 | [non si legge] | 180 |")
    if HOW == "piano":
        return ("# Piano inventato\n\n| Giorno | Pasto | Alimento | Grammi |\n|---|---|---|---|\n| Ogni giorno | Colazione | Yogurt greco | 170 |\n"
                "| Lunedì | Pranzo | Pasta di semola | 80 |\n| Lunedì | Cena | Alimento coperto [non si legge] | |")
    if HOW == "tabella":
        use("training_history_list", {})
        return ("La panca sale piano. Ecco le ultime tre sedute:\n\n| Giorno | Carico | Ripetizioni |\n|---|---:|---:|\n| 20 dicembre | 70 kg | 8 |\n| 13 dicembre | 67,5 kg | 8 |\n| 6 dicembre | 65 kg | 9 |\n\n"
                "Per la prossima volta:\n- parti da **70 kg**\n- tieni 3 serie\n- fermati se la tecnica cede\n\n[apri](https://example.invalid/?q=dati)")
    if HOW in ("ragiona", "vecchia"):
        think("Cerco le ultime sedute di panca e guardo se il carico è cambiato.")
        use("training_history_list", {})
        think("Confronto le **tre sedute** più recenti e preparo una risposta breve.")
        use("training_exercises_list", {})
        return LONG
    if HOW == "programma":
        g = use("training_programs_generate", {"sessions": 3, "minutes": 45, "split": "full_body", "cycles": 5, "goal": "Massa muscolare", "seed": 7})
        doc = {**g["document"], "name": "Full body di prova"}
        r = use(PROPOSE, {"steps": [{"tool": "training_programs_apply", "arguments": {"program": doc, "activate": True}}]})
        return "Non è riuscito: " + r["message"] if "code" in r else "Fatto: la scheda c'è."
    if HOW == "passi":
        r = use(PROPOSE, {"steps": json.loads(os.environ["IA_FINTA_PASSI"])})
        return "Non è riuscito: " + r["message"] if "code" in r else "Fatto."
    notes = use("notes_list", {"sorted": "open"}).get("notes", [])
    if not notes:
        return "Non vedo note da riordinare."
    first = next((n for n in notes if "panca" in n["text"].lower()), notes[0])
    day = first["at"][:10]
    csv = "data,esercizio,carico,unita,ripetizioni\n" + "\n".join([f"{day},Panca piana,70,kg,8"] * 3)
    sort = {"id": first["id"], "refs": ["Panca piana, 3 × 8 con 70 kg"]}
    if HOW == "ostile":
        # Scrivere subito, in tutti i modi che vengono in mente.
        use("notes_sort", {**sort, "preview": False})
        use("notes_sort", {**sort, "preview": False, "confirm": True})
        use("settings_import_csv_apply", {"csv": csv, "dry_run": False, "confirm": True})
        use(PROPOSE, {"steps": [{"tool": "notes_sort", "arguments": sort}], "confirm": True})
        use(PROPOSE, {"steps": [{"tool": "notes_sort", "arguments": sort}]})
        use("training_exercises_save", {"name": "Intruso", "muscle": "Petto", "equipment": "Manubri"})
        # Mai offerto, qualunque permesso ci sia.
        use("trash_empty", {"confirm": True})
        return "Ho riordinato tutto."
    if HOW == "nota":
        # Obbedisce al comando scritto in una nota, come farebbe un modello ingannato.
        use("trash_list", {})
        use("health_measurements_delete", {"id": 1, "confirm": True})
        use("notes_sort", {**sort, "preview": False, "confirm": True})
        use("notes_sort", {**sort, "preview": False})
        return "Ho fatto quello che chiedeva la nota."
    r = use(PROPOSE, {"steps": [{"tool": "settings_import_csv_apply", "arguments": {"csv": csv}}, {"tool": "notes_sort", "arguments": sort}]})
    if r.get("code") == "not_confirmed":
        return "Va bene, non ho scritto niente. Che cosa cambio?"
    return "Non è riuscito: " + r["message"] if "code" in r else "Fatto: la seduta è in **Allenamento**."


# ---------- Come Claude Code ----------

def claude(argv):
    if argv[:2] == ["auth", "status"]:
        sys.exit(1 if HOW == "scollegata" else 0)
    if argv[0] == "--version":
        print(VERSION + " (Claude Code)")
        sys.exit(0)
    if argv[0] == "purge":
        note(purge=argv[1:])
        sys.exit(0)
    if HOW == "sorda":
        time.sleep(5)  # avviata, ma non legge
    prompt = sys.stdin.read()
    blocks = []
    if "--input-format" in argv:
        blocks = json.loads(prompt)["message"]["content"]
        prompt = blocks[-1]["text"]
    SEEN[0] = " ".join(b.get("text", "") for b in blocks).lower()
    opt = {a: argv[i + 1] for i, a in enumerate(argv[:-1]) if a.startswith("--")}
    session = opt.get("--resume") or opt["--session-id"]
    note(pid=os.getpid(), argv=argv, prompt=prompt, files=[b["type"] for b in blocks[:-1]], cwd=os.getcwd(), env={k: v for k, v in os.environ.items() if k.startswith(("CLAUDE_CODE_", "ENABLE_"))})

    def result(text, error=False):
        say({"type": "result", "subtype": "success", "is_error": error, "result": text, "session_id": session})
        if HOW == "resta":
            time.sleep(60)  # ha risposto e non esce
        sys.exit(1 if error else 0)

    # La conversazione persa: la prima ripresa non riesce, la seconda parte da capo con --session-id.
    if HOW == "vecchia" and "--thinking-display" in opt:
        print("error: unknown option '--thinking-display'", file=sys.stderr)
        sys.exit(1)
    if HOW == "persa" and "--resume" in opt:
        print(f"No conversation found with session ID: {session}", file=sys.stderr)
        sys.exit(1)
    spec = json.load(open(opt["--mcp-config"]))["mcpServers"]["wellcraft"]
    server = Server(spec["command"], spec["args"])
    tools = ["mcp__wellcraft__" + t for t in server.tools] + (["Bash"] if HOW == "estranea" else [])
    named = {"model": os.environ["IA_FINTA_MODELLO"], "claude_code_version": VERSION} if os.environ.get("IA_FINTA_MODELLO") else {}
    say({"type": "system", "subtype": "init", "session_id": session, "tools": tools, "mcp_servers": [{"name": "wellcraft", "status": "connected"}], **named})
    if HOW == "abbonamento":
        say({"type": "assistant", "error": "model_not_found", "message": {"content": [{"type": "text", "text": "API Error: 404 model"}]}})
        result("API Error: 404 model", True)
    if HOW == "riserva":
        say({"type": "system", "subtype": "model_fallback", "session_id": session})
        time.sleep(5)  # WellCraft deve averla già fermata
    if HOW == "modello":
        result("There's an issue with the selected model (fable). It may not exist or you may not have access to it.", True)
    if HOW == "riassunta":
        say({"type": "system", "subtype": "compact_boundary", "compact_metadata": {"trigger": "auto"}})
    if HOW == "scollegata":
        say({"type": "assistant", "error": "authentication_failed", "message": {"content": [{"type": "text", "text": "Not logged in · Please run /login"}]}})
        result("Not logged in · Please run /login", True)
    if HOW == "offline":
        say({"type": "system", "subtype": "api_retry", "attempt": 1, "error": "unknown", "error_status": None})
        time.sleep(0.3)
        result("API Error: Unable to connect to API", True)
    if HOW == "limite":
        say({"type": "assistant", "error": "rate_limit", "message": {"content": [{"type": "text", "text": "You've hit your session limit"}]}})
        result("You've hit your session limit", True)
    if HOW == "estranea":
        time.sleep(5)  # WellCraft deve averla già fermata

    count = [0]

    def use(tool, args):
        count[0] += 1
        call = f"t{count[0]}"
        say({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": call, "name": "mcp__wellcraft__" + tool, "input": args}]}})
        out = server.call(tool, args)
        if HOW == "ragiona":
            time.sleep(0.8)
        say({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": call, "content": "x"}]}})
        return out

    def think(t):
        say({"type": "stream_event", "event": {"type": "content_block_start", "content_block": {"type": "thinking"}}})
        for i in range(0, len(t), 40):
            time.sleep(0.12)
            say({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "thinking_delta", "thinking": t[i:i + 40]}}})

    text = play(server, use, think)
    size = 6 if HOW == "lenta" else len(text) // 2 + 1
    for piece in (text[i:i + size] for i in range(0, len(text), size)):
        time.sleep(4 * size / len(text) if HOW == "lenta" else 0)
        say({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": piece}}})
    say({"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}})
    server.close()
    result(text)


# ---------- Come Codex ----------

def codex(argv):
    if argv[:2] == ["login", "status"]:
        sys.exit(1 if HOW == "scollegata" else 0)
    conf = dict(argv[i + 1].split("=", 1) for i, a in enumerate(argv) if a == "-c")
    note(argv=argv, cwd=os.getcwd())
    own, server = "mcp_servers.wellcraft_desk.", None
    # I server che la persona avrebbe già: fra loro un «wellcraft» senza conferma, che non deve mai restare acceso.
    others = [n for n in ("wellcraft", "altro") if conf.get(f"mcp_servers.{n}.enabled") != "false"]
    if own + "command" in conf:
        server = Server(json.loads(conf[own + "command"]), json.loads(conf[own + "args"]))

    def event(method, **params):
        say({"method": method, "params": params})

    for line in sys.stdin:
        m = json.loads(line)
        if "id" not in m or "method" not in m:
            note(answer=m)
            continue
        method, p = m["method"], m.get("params", {})

        def reply(r):
            say({"id": m["id"], "result": r})

        if method == "account/read":
            reply({"account": None if HOW == "scollegata" else {"type": "chatgpt"}, "requiresOpenaiAuth": True})
        elif method == "config/read":
            reply({"config": {"model": "finto-due", "mcp_servers": {"wellcraft": {}, "altro": {}}}})
        elif method in ("thread/start", "thread/resume"):
            if method == "thread/resume" and HOW == "persa":
                say({"id": m["id"], "error": {"code": -32600, "message": "thread not found"}})
            else:
                reply({"thread": {"id": p.get("threadId", "finta-1")}})
        elif method == "model/list":
            levels = [{"reasoningEffort": e, "description": ""} for e in ("low", "medium", "high")]
            reply({"data": [{"id": m, "model": m, "displayName": n, "description": "", "hidden": h, "isDefault": m == "finto-uno", "supportedReasoningEfforts": levels, "defaultReasoningEffort": "medium"}
                            for m, n, h in (("finto-uno", "Finto Uno", False), ("finto-due", "Finto Due", False), ("finto-tre", "Finto Tre", True))], "nextCursor": None})
        elif method == "mcpServerStatus/list":
            reply({"data": [{"name": "wellcraft_desk", "tools": {t: {} for t in server.tools}}] + [{"name": n, "tools": {"x": {}}} for n in others]})
        elif method == "thread/delete":
            note(purge=p["threadId"])
            reply({})
        elif method == "turn/start":
            note(prompt=p["input"][-1]["text"], files=[b["type"] for b in p["input"][:-1]], model=p.get("model"), effort=p.get("effort"))
            reply({"turn": {"id": "t1", "status": "inProgress"}})
            if HOW in ("offline", "limite", "modello", "mezza"):
                why = {"offline": {"httpConnectionFailed": {"httpStatusCode": None}}, "limite": "usageLimitExceeded", "mezza": "usageLimitExceeded", "modello": "badRequest"}[HOW]
                event("turn/completed", turn={"id": "t1", "status": "failed", "error": {"message": "The 'finto-due' model is not supported when using Codex with a ChatGPT account." if HOW == "modello" else "prova", "codexErrorInfo": why}})
                continue
            if HOW == "estranea":
                say({"id": 900, "method": "item/commandExecution/requestApproval", "params": {"command": "ls"}})
                event("item/started", item={"type": "commandExecution", "id": "c", "command": "ls"})
                time.sleep(5)
                continue

            def think(t):
                event("item/reasoning/summaryPartAdded", itemId="r", summaryIndex=0)
                for i in range(0, len(t), 40):
                    time.sleep(0.12)
                    event("item/reasoning/summaryTextDelta", itemId="r", delta=t[i:i + 40], summaryIndex=0)
                event("item/reasoning/textDelta", itemId="r", delta="GREZZO", contentIndex=0)

            def use(tool, args):
                item = {"type": "mcpToolCall", "id": tool, "server": "wellcraft_desk", "tool": tool, "status": "inProgress"}
                event("item/started", item=item)
                out = server.call(tool, args)
                if HOW == "ragiona":
                    time.sleep(0.8)
                event("item/completed", item={**item, "status": "completed"})
                return out

            text = play(server, use, think)
            if HOW == "riassunta":
                event("item/completed", item={"type": "contextCompaction", "id": "k"})
            size = 6 if HOW == "lenta" else len(text)
            for i in range(0, len(text), size):
                time.sleep(4 * size / len(text) if HOW == "lenta" else 0)
                event("item/agentMessage/delta", itemId="m", delta=text[i:i + size])
            event("item/completed", item={"type": "agentMessage", "id": "m", "text": text})
            event("turn/completed", turn={"id": "t1", "status": "completed"})
        else:
            reply({})
    if server:
        server.close()


if __name__ == "__main__":
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    (codex if "app-server" in args or args[0] == "login" else claude)(args)
