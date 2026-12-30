CREATE TABLE medicines (id INTEGER PRIMARY KEY, kind TEXT NOT NULL DEFAULT 'medicine', name TEXT NOT NULL, dose TEXT, unit TEXT, taken TEXT,
    other_days TEXT NOT NULL DEFAULT '[]', starts TEXT, ends TEXT, prescriber TEXT, note TEXT, status TEXT NOT NULL DEFAULT 'current',
    remind INTEGER NOT NULL DEFAULT 0, remind_times TEXT NOT NULL DEFAULT '', remind_days TEXT NOT NULL DEFAULT '',
    remind_name INTEGER NOT NULL DEFAULT 0, remind_on TEXT NOT NULL DEFAULT 'phone', source TEXT, created_at TEXT NOT NULL);
CREATE TABLE about_me (id INTEGER PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL, date TEXT, note TEXT,
    document_id INTEGER REFERENCES documents(id) ON DELETE SET NULL, source TEXT, created_at TEXT NOT NULL);
CREATE TABLE body_composition (id INTEGER PRIMARY KEY, date TEXT NOT NULL, method TEXT NOT NULL DEFAULT '',
    weight_id INTEGER REFERENCES body_metrics(id) ON DELETE SET NULL, weight_own INTEGER NOT NULL DEFAULT 0,
    fat_id INTEGER REFERENCES body_metrics(id) ON DELETE SET NULL, fat_own INTEGER NOT NULL DEFAULT 0,
    fat_kg REAL, lean_kg REAL, lean_pct REAL, muscle_kg REAL, water_l REAL, water_pct REAL, phase_deg REAL, cell_kg REAL, cell_pct REAL,
    bone_kg REAL, bmr_kcal REAL, note TEXT, source TEXT, created_at TEXT NOT NULL);
CREATE INDEX body_composition_date ON body_composition(date);
CREATE TABLE day_totals (date TEXT NOT NULL, source TEXT NOT NULL, kcal REAL NOT NULL, protein REAL, carbs REAL, fat REAL,
    micros TEXT NOT NULL DEFAULT '{}', note TEXT, created_at TEXT NOT NULL, PRIMARY KEY (date, source));
CREATE TABLE exercise_totals (date TEXT NOT NULL, source TEXT NOT NULL, name TEXT NOT NULL,
    exercise_id INTEGER REFERENCES exercises(id) ON DELETE SET NULL, sets INTEGER, reps INTEGER, max_kg REAL, volume_kg REAL, seconds INTEGER,
    note TEXT, created_at TEXT NOT NULL, PRIMARY KEY (date, source, name));
CREATE INDEX exercise_totals_exercise ON exercise_totals(exercise_id);
CREATE TABLE lab_favorites (id INTEGER PRIMARY KEY, name TEXT NOT NULL, unit TEXT NOT NULL DEFAULT '', pos INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE TABLE medicine_doses (id INTEGER PRIMARY KEY, medicine_id INTEGER NOT NULL REFERENCES medicines(id) ON DELETE CASCADE, date TEXT NOT NULL,
    time TEXT NOT NULL DEFAULT '', taken_at TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE INDEX medicine_doses_day ON medicine_doses(medicine_id, date);
