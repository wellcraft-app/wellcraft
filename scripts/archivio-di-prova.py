#!/usr/bin/env python3
"""Crea un archivio di prova con sei mesi inventati, che riempiono tutte le sezioni.

    cargo build --manifest-path core/Cargo.toml --bin wellcraft-prova
    scripts/file-di-prova.py /percorso/file
    scripts/archivio-di-prova.py --programma <cartella>/debug/wellcraft-prova --db /percorso/prova.sqlite --file /percorso/file

Le date contano all'indietro da oggi, o da --giorno. Tutto passa dai comandi del nucleo, quindi le regole sono quelle dell'app.
Persona, medici e luoghi sono inventati e lo dicono nel nome. Crea solo un archivio nuovo: su un file che c'è già si ferma.
Non è `seed_demo`: i test contano sui valori di quella, questa serve a provare l'app a mano e alle schermate.
"""
import argparse, json, math, pathlib, random, shutil, subprocess, sys
from datetime import date, datetime, timedelta

DAYS = 182
p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument("--programma", required=True); p.add_argument("--db", required=True)
p.add_argument("--file", help="cartella fatta da file-di-prova.py: i documenti prendono posto accanto all'archivio")
p.add_argument("--giorno", default=date.today().isoformat())
o = p.parse_args()
db = pathlib.Path(o.db).expanduser().resolve()
if "Application Support" in db.parts or "Containers" in db.parts:
    sys.exit("Un archivio di prova non si crea dove stanno quelli veri.")
if db.exists():
    sys.exit(f"{db} esiste già: scegli un nome nuovo.")
today = date.fromisoformat(o.giorno)
start = today - timedelta(days=DAYS)
R = random.Random(256)
core = subprocess.Popen([o.programma, "--db", str(db), "--righe"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
count = 0


def send(v):
    global count
    count += 1
    core.stdin.write(json.dumps(v, ensure_ascii=False) + "\n"); core.stdin.flush()
    line = core.stdout.readline()
    if not line:
        sys.exit("Il programma di prova si è fermato.")
    r = json.loads(line)
    if isinstance(r, dict) and r.get("error"):
        sys.exit(f"{v}\n→ {r['error']}")
    return r


def do(cmd, **a): return send({"cmd": cmd, "args": a})
def sql(q, *params): return send({"sql": q, "params": [str(x) for x in params]})
def at(d, h, m=0): return f"{d.isoformat()}T{h:02d}:{m:02d}:00"
def day(n): return today - timedelta(days=n)          # giorni fa
def ahead(n): return today + timedelta(days=n)
def near(x, spread): return x + R.uniform(-spread, spread)


away = {start + timedelta(days=n) for n in range(74, 85)}    # undici giorni di vacanza: niente palestra, poco altro
every = [start + timedelta(days=n) for n in range(DAYS + 1)]

do("settings.set_many", values={"profile.name": "Nina Prova", "onboarding.done": "true", "training.bar_kg": "20", "training.rest_s": "120"})

# ---- Allenamento: forza ------------------------------------------------------------------------------------------------
ex = {e["code"]: e["id"] for e in do("training.exercises.list") if e.get("code")}
own = do("training.exercises.save", name="Tirata alta di prova", muscle="Schiena", equipment="Cavi")["id"]
ex["own"] = own
# codice: (massimale stimato all'inizio, crescita in sei mesi, giorno in cui si ferma o None, giorno in cui scende o None)
power = {
    "bench_press": (66, .20, 120, None), "db_incline_press": (25, .22, None, None), "machine_shoulder_press": (48, .18, None, None), "cable_fly": (17, .25, None, None),
    "cable_pushdown": (27, .20, 90, None), "pull_up": (0, 0, None, None), "barbell_row": (62, .20, None, None), "lat_machine": (60, .15, None, None), "own": (34, .30, None, None),
    "db_curl": (13, .20, 100, None), "back_squat": (84, .28, None, None), "romanian_deadlift": (78, .26, None, 130), "leg_press": (140, .25, None, None),
    "lying_leg_curl": (40, .18, None, None), "standing_calf_machine": (70, .20, None, None), "db_shoulder_press": (20, .16, None, None), "db_row": (28, .22, None, None),
    "hip_thrust": (90, .35, None, None), "lateral_raise": (9, .2, None, None), "plank": (0, 0, None, None), "push_up": (0, 0, None, None),
}


def strength(code, d):
    base, grow, stop, drop = power[code]
    n = (d - start).days
    x = base * (1 + grow * min(n, stop or n) / DAYS)
    if drop and n > drop:
        x *= .93                                       # un calo vero, che l'app mostra senza commenti
    return x * (.95 if any(0 < (d - a).days < 8 for a in away) else 1)


def item(code, sets, lo, hi, rir=2, rest=120):
    kg = None
    if power[code][0]:
        step = 1 if code in ("db_curl", "lateral_raise") else 2.5
        kg = max(step, round(strength(code, start) / (1 + (hi + rir) / 30) / step) * step)
    return {"exercise_id": ex[code], "sets": sets, "reps_min": lo, "reps_max": hi, "rir": rir, "load_kg": kg, "rest_s": rest}


plan = do("training.programs.save", name="Quattro giorni (prova)", goal="Massa muscolare", days_per_week=4, minutes=60, days=[
    {"name": "Spinta", "exercises": [item("bench_press", 4, 6, 8, rest=150), item("db_incline_press", 3, 8, 10), item("machine_shoulder_press", 3, 8, 10), item("cable_fly", 3, 12, 15, rest=75), item("cable_pushdown", 3, 10, 12, rest=75)]},
    {"name": "Gambe", "exercises": [item("back_squat", 4, 5, 8, rest=180), item("romanian_deadlift", 3, 8, 10, rest=150), item("leg_press", 3, 10, 12), item("lying_leg_curl", 3, 10, 12, rest=75), item("standing_calf_machine", 3, 12, 15, rest=60)]},
    {"name": "Tirata", "exercises": [item("pull_up", 3, 6, 10, rest=150), item("barbell_row", 4, 8, 10), item("lat_machine", 3, 8, 12), item("own", 3, 10, 12), item("db_curl", 3, 10, 12, rest=75)]},
    {"name": "Tutto il corpo", "exercises": [item("hip_thrust", 4, 8, 10), item("db_shoulder_press", 3, 8, 10), item("db_row", 3, 8, 12), item("lateral_raise", 3, 12, 15, rest=60), item("plank", 3, 30, 60, rest=60)]},
])
pid = plan.get("id") or do("training.programs.list")[0]["id"]
do("training.programs.activate", id=pid)
days = [d for d in do("training.programs.get", id=pid)["days"] if d["kind"] != "rest"]
name_of = {v: k for k, v in ex.items()}
do("training.programs.save", name="Due giorni a casa (prova)", goal="Mantenimento", days_per_week=2, minutes=35, days=[
    {"name": "Casa A", "exercises": [item("push_up", 4, 10, 15), item("db_row", 3, 10, 12), item("plank", 3, 30, 60)]},
    {"name": "Casa B", "exercises": [item("db_shoulder_press", 3, 8, 10), item("push_up", 3, 10, 15), item("lateral_raise", 3, 12, 15)]}])

turn = 0
for d in every[:-1]:
    if d in away or d.weekday() not in (0, 1, 3, 5) or R.random() < .13:
        continue
    w = do("training.workout.start", program_day_id=days[turn % 4]["id"], started_at=at(d, 18 if d.weekday() < 5 else 10, R.choice([5, 10, 20, 35])))
    turn += 1
    for e in w["exercises"]:
        code, tired = name_of[e.get("exercise_id") or e["id"]], 0
        for st in e["sets"]:
            a = {"id": st["id"], "done": True, "rir": R.choice([1, 2, 2, 3])}
            if not power[code][0]:
                n = (d - start).days / DAYS
                a["reps"] = max(3, round((5 + 6 * n if code == "pull_up" else 35 + 25 * n if code == "plank" else 12) - tired + R.uniform(-1, 1)))
            else:
                kg = st["load_kg"] or 5
                can = strength(code, d) * R.uniform(.985, 1.015)
                # Il carico è quello che la persona mette sul bilanciere: segue la sua forza, non solo la proposta dell'app.
                step = 1 if code in ("db_curl", "lateral_raise") else 2 if code.startswith("db_") else 2.5
                aim = st["target_reps"] or 10
                kg = max(step, round(can / (1 + (aim + 2) / 30) / step) * step)
                a["load_kg"] = kg
                a["reps"] = max(aim - 3, min(aim + 2, round(30 * (can / kg - 1)) - a["rir"] - tired))
            tired += R.choice([0, 0, 1])
            do("training.set.update", **a)
    began = datetime.fromisoformat(w["started_at"])
    end = began + timedelta(minutes=R.randint(48, 72))
    do("training.workout.finish", id=w["id"], ended_at=end.isoformat())
    if R.random() < .5:
        do("training.workout.feel", id=w["id"], feel=R.choice(["facile", "giusta", "giusta", "dura"]))
    if R.random() < .08:
        do("training.workout.note", id=w["id"], note=R.choice(["Palestra piena, riposi più lunghi.", "Provata la presa più stretta.", "Poco tempo, tutto più veloce."]))
    # Il nucleo segna i cambi di carico e l'ora delle serie con l'orologio: qui valgono quelli della seduta.
    sql("UPDATE load_changes SET at = ?1 WHERE at >= ?2", end.isoformat(), at(date.today(), 0))
    sql("UPDATE workout_sets SET done_at = ?1 WHERE workout_id = CAST(?2 AS INTEGER)", end.isoformat(), w["id"])

# ---- Allenamento: cardio, altri sport, intervalli, mobilità --------------------------------------------------------------
runs = do("training.run.plan.save", sessions=[{"name": "Facile", "target_m": 5000}, {"name": "Ripetute", "target_m": 6000}, {"name": "Lungo", "target_m": 10000}, {"name": "Medio", "target_m": 7000}])["sessions"]


def loop(meters):                                       # un giro inventato attorno a un parco
    r = meters / 2 / math.pi
    return [[round(41.9145 + r / 111320 * math.sin(i / 40 * 2 * math.pi), 6), round(12.4923 + r / 82800 * (1 - math.cos(i / 40 * 2 * math.pi)), 6)] for i in range(41)]


k = 0
for d in every[:-1]:
    n = (d - start).days
    if d in away:
        if n % 3 == 0:
            do("cardio.save", sport="walk", started_at=at(d, 9, 30), duration_s=R.randint(60, 110) * 60, distance_m=R.randint(50, 90) * 100, elevation_m=R.randint(80, 320))
        if n % 4 == 1:
            do("cardio.save", sport="swim", started_at=at(d, 17), duration_s=R.randint(20, 35) * 60, distance_m=R.randint(8, 14) * 100, note="Mare")
        continue
    if d.weekday() == 2 and R.random() < .85 or d.weekday() == 6 and n > 60 and R.random() < .5:
        s = runs[k % 4]; k += 1
        m = round(near(s["target_m"], 350))
        pace = near(372 - 34 * n / DAYS + {"Lungo": 14, "Ripetute": -16}.get(s["name"], 0), 6)
        km = [round(near(pace, 7)) for _ in range(m // 1000)]
        a = dict(kind="run", name=s["name"], started_at=at(d, 7, 10), duration_s=round(m / 1000 * pace), distance_m=m, splits_s=km, run_plan_id=s["id"])
        if k % 3 == 0:
            a["route"] = loop(m)
        do("training.activity.save", **a)
    if d.weekday() == 6 and n % 2 == 0:
        km = R.randint(22, 48)
        do("cardio.save", sport="cycle", started_at=at(d, 10), duration_s=round(km / near(23.5, 1.5) * 3600), distance_m=km * 1000, elevation_m=R.randint(120, 480), avg_bpm=R.randint(122, 141))
    if d.weekday() == 3 and (n < 65 or n > 118) and R.random() < .8:      # calcetto lasciato e ripreso
        do("cardio.save", sport="other", name="Calcetto", started_at=at(d, 21), duration_s=3600, effort=R.randint(5, 8))
    if d.weekday() == 5 and n % 21 < 7:
        do("cardio.save", sport="other", name="Padel", started_at=at(d, 17), duration_s=5400, effort=R.randint(4, 7))
    if d.weekday() == 4 and n % 14 < 7:
        do("cardio.save", sport="swim", started_at=at(d, 13), duration_s=R.randint(28, 40) * 60, distance_m=R.randint(10, 17) * 100, pool_m=25)
    if n % 29 == 3:
        do("cardio.save", sport="row", started_at=at(d, 19, 40), duration_s=R.randint(480, 620), distance_m=2000, stroke_rate=R.randint(24, 28))
    if n % 37 == 5:
        do("cardio.save", sport="elliptical", started_at=at(d, 19, 30), duration_s=1500, level=R.randint(6, 10), avg_bpm=R.randint(125, 138))
    if n % 9 == 4:
        kind, secs, laps = R.choice([("Tabata", 240, None), ("EMOM 10", 600, None), ("AMRAP 12 · 5 giri", 720, None), ("For Time", 845, [270, 281, 294])])
        do("training.activity.save", kind="timer", name=kind, started_at=at(d, 7, 40), duration_s=secs, **({"splits_s": laps} if laps else {}))
    if n % 3 == 1 and R.random() < .75:
        do("training.activity.save", kind="stretch", name=R.choice(["Mattina", "Anche e schiena", "Dopo la corsa"]), started_at=at(d, 7, 0), duration_s=R.choice([360, 480, 600]))
do("training.timer.preset.save", name="Circuito di prova", mode="tabata", config={"work_s": 30, "rest_s": 15, "rounds": 10}, favorite=1)
do("training.stretch.save", name="Anche e schiena", items=[{"name": "Gatto e mucca", "seconds": 40, "sides": 1}, {"name": "Allungamento dei flessori dell'anca", "seconds": 45, "sides": 2}, {"name": "Posizione del bambino", "seconds": 60, "sides": 1}])

# Peso e misure
for n in range(0, DAYS + 1, 4):
    d = start + timedelta(days=n)
    do("training.body.save", date=d.isoformat(), kind="weight", value=round(near(71.8 - 3.4 * min(n, 130) / 130 + (.5 if n > 150 else 0), .35), 1), unit="kg")
for n in range(6, DAYS, 28):
    d, z = start + timedelta(days=n), n / DAYS
    for kind, v in [("waist", 82 - 4 * z), ("chest", 98 + 2 * z), ("arm", 32 + 1.4 * z), ("thigh", 56 + 1 * z)]:
        do("training.body.save", date=d.isoformat(), kind=kind, value=round(near(v, .3), 1), unit="cm")

# ---- Nutrizione --------------------------------------------------------------------------------------------------------
do("nutrition.profile.set", height_cm=172, birth_year=1994, activity=1.55, weekly_change_kg=-0.2)
for n, kcal, pr, ca, fa in [(0, 2150, 130, 245, 70), (70, 2050, 140, 215, 68), (135, 2250, 140, 265, 70)]:
    do("nutrition.goals.set", date_from=(start + timedelta(days=n)).isoformat(), kcal=kcal, protein=pr, carbs=ca, fat=fa)
do("nutrition.water.set_goal", ml=2200)
do("nutrition.weight_goals.save", date=start.isoformat(), target_kg=68, start_kg=71.8, weekly_kg=0.2)
food = {}
for name, kcal, pr, ca, fa, fi in [
        ("Fiocchi d'avena", 372, 13, 60, 7, 10), ("Yogurt greco", 97, 9, 4, 5, 0), ("Banana", 89, 1.1, 20, .3, 2.6), ("Mandorle", 603, 22, 5, 55, 12), ("Pane integrale", 243, 9, 43, 3, 7),
        ("Uova", 143, 12.4, .8, 9.9, 0), ("Pasta di semola", 353, 12.5, 71, 1.5, 3), ("Passata di pomodoro", 32, 1.4, 5, .2, 1.5), ("Riso basmati", 350, 8, 77, .8, 1.3), ("Petto di pollo", 110, 23.5, 0, 1.2, 0),
        ("Salmone", 185, 20, 0, 12, 0), ("Ceci lessati", 120, 7, 16, 2.4, 6), ("Zucchine", 17, 1.2, 2.5, .3, 1), ("Insalata mista", 18, 1.4, 2, .3, 1.8), ("Olio extravergine", 899, 0, 0, 99.9, 0),
        ("Parmigiano", 402, 32, 0, 30, 0), ("Mela", 52, .3, 12, .2, 2.4), ("Patate", 79, 2, 17, .1, 1.8), ("Tacchino", 107, 24, 0, 1.2, 0), ("Cioccolato fondente", 560, 8, 40, 40, 11)]:
    food[name] = do("nutrition.foods.save", name=f"{name} (prova)", kcal=kcal, protein=pr, carbs=ca, fat=fa, fiber=fi)["id"]
breakfasts = [[("Fiocchi d'avena", 60), ("Yogurt greco", 170), ("Banana", 120)], [("Pane integrale", 80), ("Uova", 110), ("Mela", 150)], [("Yogurt greco", 200), ("Fiocchi d'avena", 50), ("Mandorle", 15)]]
lunches = [[("Pasta di semola", 90), ("Passata di pomodoro", 120), ("Parmigiano", 15), ("Insalata mista", 100), ("Olio extravergine", 12)], [("Riso basmati", 85), ("Petto di pollo", 170), ("Zucchine", 200), ("Olio extravergine", 14)],
           [("Ceci lessati", 180), ("Pane integrale", 80), ("Insalata mista", 120), ("Olio extravergine", 14)]]
dinners = [[("Salmone", 160), ("Patate", 260), ("Insalata mista", 120), ("Olio extravergine", 10)], [("Tacchino", 180), ("Pane integrale", 90), ("Zucchine", 220), ("Olio extravergine", 14)],
           [("Uova", 160), ("Pane integrale", 80), ("Insalata mista", 150), ("Olio extravergine", 12)], [("Petto di pollo", 180), ("Riso basmati", 80), ("Zucchine", 200), ("Olio extravergine", 12)]]
snacks = [[("Mela", 160), ("Mandorle", 25)], [("Yogurt greco", 150), ("Banana", 110)], [("Pane integrale", 50), ("Cioccolato fondente", 20)]]
rec = lambda items, m=1.0: [{"food_id": food[f], "grams": max(5, round(g * m))} for f, g in items]
for d in every:
    if d in away and R.random() < .75:
        continue
    now = d == today
    for meal, hour, options, chance in [("Colazione", "07:45", breakfasts, .95), ("Pranzo", "13:10", lunches, .97), ("Spuntino", "17:00", snacks, .72), ("Cena", "20:15", dinners, .93)]:
        if now and meal in ("Spuntino", "Cena"):
            if meal == "Cena":
                do("nutrition.diary.add", date=d.isoformat(), meal=meal, time=hour, items=rec(dinners[0]), status="planned", planned=True)
            continue
        if now or R.random() < chance:
            do("nutrition.diary.add", date=d.isoformat(), meal=meal, time=hour, items=rec(R.choice(options), R.uniform(.88, 1.18)))
    if d.weekday() == 5 and not now and R.random() < .4:
        do("nutrition.diary.quick_save", date=d.isoformat(), meal="Cena", time="21:00", label="Dolce fuori (stima)", kcal=R.randint(280, 420), protein=5, carbs=45, fat=16, estimated=True)
    for _ in range(3 if now else R.randint(3, 8)):
        do("nutrition.water.add", date=d.isoformat(), ml=R.choice([250, 250, 330]))
    if not now:
        do("nutrition.steps.save", date=d.isoformat(), count=R.randint(4200, 13800))
bowl = do("nutrition.recipes.save", name="Insalata di riso (prova)", servings=4, items=rec([("Riso basmati", 320), ("Petto di pollo", 400), ("Zucchine", 300), ("Olio extravergine", 40)]))["id"]
do("nutrition.recipes.save", name="Polpette di ceci (prova)", servings=3, items=rec([("Ceci lessati", 480), ("Uova", 110), ("Parmigiano", 40), ("Olio extravergine", 20)]))
do("nutrition.meals.save", name="Colazione di sempre", items=rec(breakfasts[0])); do("nutrition.meals.save", name="Pranzo da portare", items=rec(lunches[1]))
do("nutrition.shopping.set_recipe", id=bowl, servings=4)
for n, q in [("Carta forno", "1 rotolo"), ("Caffè", "250 g")]:
    do("nutrition.shopping.add", name=n, quantity=q)
do("nutrition.plan.import", author="Dott.ssa Esempio (inventata)", updated=day(5).isoformat(), items=[
    {"date": ahead(n).isoformat(), "meal": meal, "time": hour, "name": f"{f} (prova)", "grams": g, "food_id": food[f]}
    for n in range(-1, 6) for meal, hour, opts in [("Colazione", "07:45", breakfasts), ("Pranzo", "13:10", lunches), ("Cena", "20:15", dinners)] for f, g in opts[(n + 1) % len(opts)]])
for place, name, qty, unit, exp in [("Frigo", "Yogurt greco", 500, "g", 4), ("Frigo", "Salmone", 320, "g", 1), ("Frigo", "Uova", 6, "pz", 12), ("Freezer", "Petto di pollo", 700, "g", 60), ("Freezer", "Pane integrale", 400, "g", 40),
                                   ("Dispensa", "Riso basmati", 900, "g", 300), ("Dispensa", "Pasta di semola", 1500, "g", 380), ("Dispensa", "Ceci lessati", 480, "g", 500), ("Dispensa", "Mandorle", 180, "g", 90), ("Frigo", "Insalata mista", 150, "g", -1)]:
    do("pantry.add", place=place, name=f"{name} (prova)", qty=qty, unit=unit, expires=ahead(exp).isoformat(), food_id=food.get(name))

# ---- Salute (solo registrazioni: nessun valore è un giudizio) --------------------------------------------------------------
docs = [do("health.documents.save", title=t, kind=kd, date=day(n).isoformat(), facility=f, tags=tg, note="Documento inventato")["id"] for t, kd, n, f, tg in [
    ("Analisi del sangue (prova)", "Referto", 40, "Laboratorio Esempio", "sangue"), ("Certificato sportivo (prova)", "Certificato", 150, "Centro Esempio", "sport"), ("Visita dermatologica (prova)", "Referto", 96, "Studio Esempio", "pelle"),
    ("Ricetta fisioterapia (prova)", "Ricetta", 70, "Studio Esempio", "spalla"), ("Richiamo antitetanico (prova)", "Vaccinazione", 410, "Ambulatorio Esempio", "vaccino"), ("Radiografia del ginocchio (prova)", "Referto", 260, "Centro Esempio", "ginocchio")]]
visits = {}
for t, kd, who, n, h, st in [("Visita di controllo", "Controllo", "Dott. Esempio", -9, 16, None), ("Dentista", "Dentista", "Dott.ssa Finta", -23, 18, None), ("Fisioterapia", "Fisioterapia", "Dott. Inventato", -3, 12, None), ("Fisioterapia", "Fisioterapia", "Dott. Inventato", -3 - 7, 12, None),
                             ("Oculista", "Visita", "Dott.ssa Esempio", -48, 9, None), ("Prelievo", "Prelievo", None, 40, 8, "done"), ("Visita dermatologica", "Visita", "Dott.ssa Finta", 96, 15, "done"), ("Fisioterapia", "Fisioterapia", "Dott. Inventato", 64, 12, "done"),
                             ("Dentista", "Dentista", "Dott.ssa Finta", 30, 18, "cancelled")]:
    a = dict(title=t, kind=kd, starts_at=at(day(n), h), minutes=40, place="Studio Esempio", reminder_min=60)
    if who:
        a["professional"] = who
    i = do("health.appointments.save", **a)["id"]
    visits.setdefault(t, i)
    if st:
        do("health.appointments.status", id=i, status=st, reason="Spostata a data da definire" if st == "cancelled" else None)
for kd, tx, doc in [("question", "Il certificato va rinnovato quest'anno?", None), ("question", "Quando ripetere le analisi?", None), ("symptom", "Fastidio al ginocchio dopo le corse lunghe", None), ("document", "Analisi del sangue (prova)", docs[0])]:
    do("health.prep.add", appointment_id=visits["Visita di controllo"], kind=kd, text=tx, **({"document_id": doc} if doc else {}))
for t, kd, due, extra in [("Certificato sportivo", "Rinnovo", ahead(17), {"repeat_months": 12, "remind_days": 14}), ("Igiene dentale", "Controllo", ahead(52), {"repeat_months": 6}), ("Richiamo antitetanico", "Vaccino", ahead(300), {"precision": "month"}),
                          ("Controllo dei nei", "Controllo", ahead(33), {"precision": "month"}), ("Ritirare il referto", "Altro", day(3), {}), ("Visita oculistica", "Controllo", None, {})]:
    do("health.deadlines.save", title=t, kind=kd, due=due.isoformat() if due else "", note="Inventata", **extra)
for d in every:
    n = (d - start).days
    if n % 7 == 1:
        do("health.measurements.save", kind="pressure", value=R.randint(112, 126), value2=R.randint(70, 81), at=at(d, 8, 5)); do("health.measurements.save", kind="heart_rate", value=R.randint(54, 63), at=at(d, 8, 6))
    if n % 45 == 20:
        do("health.measurements.save", kind="temperature", value=round(near(36.6, .3), 1), at=at(d, 21))
    if n % 60 == 30:
        do("health.measurements.save", kind="glucose", value=R.randint(82, 95), at=at(d, 7, 30)); do("health.measurements.save", kind="spo2", value=R.randint(96, 99), at=at(d, 8, 10))
for n, tx in [(2, "Ginocchio a posto dopo la corsa breve"), (12, "Raffreddore, due giorni di riposo"), (33, "Dormito poco, mal di testa al mattino"), (71, "Spalla indolenzita dopo la panca"), (120, "Allergia di stagione")]:
    do("health.journal.save", text=tx + " (nota inventata)", at=at(day(n), 21))

# ---- Diario ------------------------------------------------------------------------------------------------------------
for d in every:
    n = (d - start).days
    a = datetime.fromisoformat(at(d - timedelta(days=1), 23)) + timedelta(minutes=R.randint(-35, 65))
    if R.random() < .9:
        do("sleep.save", date=d.isoformat(), start_at=a.isoformat(), end_at=(a + timedelta(minutes=R.randint(365, 500))).isoformat())
    if d != today and R.random() < .72:
        v = lambda c: max(1, min(5, round(near(c, 1.2))))
        do("mind.checkin.save", date=d.isoformat(), stress=v(2.8), energy=v(3.3), mood=v(3.5), sleep=v(3.3), mental_load=v(3))
texts = {"journal": ["Giornata piena ma ordinata. La camminata dopo pranzo ha aiutato.", "Ho rimandato due cose e va bene così.", "Cena con amici, poche notifiche.", "Mattina lenta, pomeriggio più facile."],
         "gratitude": ["Il sole sul balcone, una telefonata, il caffè.", "Una risata in palestra, il libro nuovo, il silenzio."], "thought_dump": ["Preventivo, regalo per Leo, prenotare il treno, chiamare l'idraulico."],
         "evening": ["Domani comincio dalla cosa più corta."], "values": ["Tempo per le persone: questa settimana due sere libere."]}
# Settimane senza una riga: capita, e la pagina deve reggerle.
monday = today - timedelta(days=today.weekday())
silent = {(monday - timedelta(weeks=w)).isoformat() for w in (5, 12, 13, 20)}
quiet = lambda d: (d - timedelta(days=d.weekday())).isoformat() in silent
written = []
for n in range(4, DAYS, 4):
    kd = R.choice(["journal", "journal", "journal", "gratitude", "thought_dump", "evening", "values"])
    d = start + timedelta(days=n)
    clock, words = at(d, 22, R.randint(0, 40)), R.choice(texts[kd]) + " (Testo inventato.)"
    if quiet(d):
        continue
    written.append(do("mind.entries.save", kind=kd, at=clock, date=d.isoformat(), body=words)["entry"]["id"])
    if n % 12 == 0:
        do("mind.entries.save", kind="breathing", at=at(d, 7, 20), date=d.isoformat(), body="", minutes=5, completed=True, prompt="breathing.long_exhale")
# Le sedute guidate, come le scrive «Medita»: stesso segno e stessi minuti. Un caso a parte, per non cambiare il resto dell'archivio.
M = random.Random(276)
guided = json.loads((pathlib.Path(__file__).resolve().parent.parent / "apple/App/Meditation.json").read_text())["sessions"]
for i, d in enumerate(x for x in every[:-1] if not quiet(x)):
    if M.random() < .34:
        g = guided[i // 9 % len(guided)]
        do("mind.entries.save", kind="pause", at=at(d, M.choice([7, 13, 21]), M.randint(0, 50)), date=d.isoformat(), title=g["it"], body="", prompt="guided:" + g["id"], completed=True,
           minutes=max(1, round(sum(f["voice_it"] + f["pause"] for f in g["phrases"]) / 60)))
do("reflections.save", text="Nelle settimane con due sere libere scrivi più spesso di mattine tranquille. (Inventata.)", entry_ids=written[-6:-2])
do("mind.plan.save", early_signals="Sonno leggero e pensieri che girano", what_helps="Camminare, scrivere, chiamare Leo", what_to_avoid="Decidere tardi la sera", first_steps="Respiro lento, poi una cosa sola", evening_routine="Luci basse, telefono in cucina, dieci pagine")
do("mind.contacts.save", name="Leo Esempio", role="Amico", note="Contatto inventato, senza numero")

# ---- Oggi: note, promemoria, giornata a metà -------------------------------------------------------------------------------
for tx, area, n, h, sorted_ in [("Provare la panca con la presa più stretta", "training", 0, 9, False), ("Ricetta di Sara: ceci, limone e cumino", "nutrition", 0, 11, False), ("Chiedere del certificato alla visita", "health", 1, 18, False), ("Comprare le corde nuove per saltare", None, 1, 20, False),
                                ("Cena leggera: uova e insalata", "nutrition", 3, 21, True), ("Trazioni: 9 pulite alla prima serie", "training", 5, 19, True)]:
    i = do("notes.save", text=tx, at=at(day(n), h), **({"area": area} if area else {}))["id"]
    if sorted_:
        do("notes.sort", id=i)
for kd, t, h, wd in [("training", "Allenamento", "17:45", "1,2,4,6"), ("nutrition", "Bere un bicchiere d'acqua", "15:30", None), ("custom", "Preparare la borsa", "21:30", "1,3,5"), ("mind_checkin", "", "22:15", None)]:
    do("settings.reminders.save", kind=kd, title=t, time=h, enabled=True, **({"weekdays": wd} if wd else {}))
do("training.activity.save", kind="stretch", name="Mattina", started_at=at(today, 7, 5), duration_s=480)

# ---- Il disordine di tutti: nomi lunghi, unità miste, date mancanti, doppioni, mesi vuoti ---------------------------
def attach(name, place):
    """Il documento accanto all'archivio, dove lo cerca l'app. Senza --file la voce resta senza file, come da un altro dispositivo."""
    if not o.file:
        return {}
    to = db.parent / place; to.mkdir(parents=True, exist_ok=True)
    kept = f"prova-{abs(hash_of(name)):08x}{pathlib.Path(name).suffix}"
    shutil.copyfile(pathlib.Path(o.file) / name, to / kept)
    kind = {".pdf": "pdf", ".jpg": "image"}.get(pathlib.Path(name).suffix, "text")
    return {"file_path": kept, "file_type": kind}


def hash_of(t): return sum(ord(c) * 31 ** (i % 6) for i, c in enumerate(t)) % 0xFFFFFFFF


LONG = "Rematore con bilanciere a presa inversa, busto a 45 gradi e fermo di due secondi"
odd = do("training.exercises.save", name=LONG, muscle="Schiena", equipment="Bilanciere")["id"]
once = do("training.exercises.save", name="Provato una volta sola (prova)", muscle="Petto", equipment="Manubri")["id"]
# Due sedute vecchie, poi mesi vuoti fino all'inizio dei sei mesi.
for n, e, kg, unit in [(DAYS + 140, odd, 40, "kg"), (DAYS + 133, odd, 95, "lb"), (47, once, 14, "kg")]:
    d = day(n)
    do("settings.import.csv_apply", csv=f"data,esercizio,carico,unita,ripetizioni\n{d},{'"' + LONG + '"' if e == odd else 'Provato una volta sola (prova)'},{kg},{unit},8\n{d},{'"' + LONG + '"' if e == odd else 'Provato una volta sola (prova)'},{kg},{unit},7", dry_run=False)
do("cardio.save", sport="run", started_at=at(day(DAYS + 95), 7), duration_s=1900, distance_m=5000)
do("cardio.save", sport="walk", started_at=at(day(19), 18), duration_s=2700)                                                       # senza distanza
do("cardio.save", sport="other", name="Arrampicata su parete artificiale con l'amica di sempre (prova)", started_at=at(day(26), 19), duration_s=6300, effort=6)
do("nutrition.foods.save", name="Barretta proteica al gusto di biscotto, confezione da dodici, quella del distributore in ufficio (prova)", kcal=371, protein=33, carbs=36, fat=11)
for n in (8, 8):                                                                                                               # la stessa nota scritta due volte
    do("notes.save", text="Comprare le fasce per il polso", at=at(day(n), 12))
do("notes.save", text="Una nota molto lunga, dettata camminando: " + "ricordarsi di chiedere se il programma va bene anche con meno giorni, e che cosa togliere per primo; " * 6 + "fine. (Inventata.)", at=at(day(1), 8))
do("health.documents.save", title="Referto con un titolo inventato lunghissimo, copiato per intero dall'oggetto del messaggio del laboratorio, compresi numero di pratica e sede (prova)", kind="Referto", date=day(300).isoformat())
march = do("health.documents.save", title="Referto di marzo (prova)", kind="Referto", date=day(268).isoformat(), facility="Laboratorio Esempio", tags="sangue", **attach("Referto marzo - due pagine.pdf", "Salute/Documenti"))["id"]
june = do("health.documents.save", title="IMG_4821", kind="Referto", date=day(178).isoformat(), **attach("IMG_4821.jpg", "Salute/Documenti"))["id"]
# Esami: quattro prelievi a distanza irregolare. Unità scritte in due modi, un valore sotto il limite, uno senza numero, un'unità cambiata.
for n, lab_, doc, items in [
        (640, "Laboratorio Vecchio (prova)", None, [("Esame inventato A", "61", "mg/dL"), ("Esame inventato C", "13,6", "g/dL")]),
        (268, "Laboratorio Esempio", march, [("Esame inventato A", "54", "mg/dL"), ("Esame inventato B", "1.234,5", "U/L"), ("Esame inventato C", "13,2", "g/dL"), ("Ricerca inventata D", "assente", ""), ("Esame inventato E", "<0,5", "mg/L"),
                                             ("Esame inventato con un nome lungo che va a capo (metodo di prova)", "7,1", "%"), ("Esame inventato F", "0,04", "ng/mL")]),
        (178, "Laboratorio Esempio", june, [("esame inventato a", "58", "mg/dl"), ("Esame inventato B", "980", "U/L"), ("Esame inventato C", "12,9", "g/dL"), ("Esame inventato F", "0,05", "ng/mL")]),
        (40, "Laboratorio Esempio", docs[0], [("Esame inventato A", "3,1", "mmol/L"), ("Esame inventato B", "1.105,5", "U/L"), ("Esame inventato C", "13,4", "g/dL"), ("Ricerca inventata D", "assente", ""), ("Esame inventato E", "0,8", "mg/L"), ("Esame inventato F", "0,05", "ng/mL")])]:
    do("labs.save_many", date=day(n).isoformat(), lab=lab_, document_id=doc, items=[{"name": a, "value_text": v, "unit": u} for a, v, u in items])
for area, title, when, who, note, name in [
        ("training", "scheda vecchia palestra", day(790), "Istruttore Esempio", None, "scheda vecchia palestra.pdf"), ("training", "allenamenti vecchi", None, None, "Esportati da un'altra app", "allenamenti vecchi.csv"),
        ("nutrition", "PIANO ALIMENTARE_def_v3 (ultimo) (2)", day(458), "Dott.ssa Finta (inventata)", None, "PIANO ALIMENTARE_def_v3 (ultimo) (2).pdf"), ("nutrition", "scansione 2 (1)", None, None, None, "scansione 2 (1).jpg"),
        ("nutrition", "PIANO ALIMENTARE_def_v3 (ultimo) (2)", day(458), None, "Lo stesso, caricato due volte", "PIANO ALIMENTARE_def_v3 (ultimo) (2).pdf")]:
    a = {k: v for k, v in dict(area=area, title=title, date=when and when.isoformat(), author=who, note=note, device="Mac di prova", **attach(name, "Documenti")).items() if v}
    do("docs.save", **a)

mine = do("training.exercises.mine")
core.stdin.close(); core.wait()
print(f"{db}\n{count} comandi · {start} – {today} · {turn} sedute di forza · {len(mine)} esercizi, i primi: " + ", ".join(f"{x['name']} ({x['sessions']})" for x in mine[:5]))
