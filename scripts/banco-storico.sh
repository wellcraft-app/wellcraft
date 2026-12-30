#!/bin/bash
# Archivio di prova con uno storico grande, tutto inventato: dati demo più 600 sedute (15.000 serie), 400 alimenti e 6.000 voci di diario.
# Serve al banco delle prestazioni: scripts/banco-desk.sh <app> --archivio <file>. Uso: scripts/banco-storico.sh <file.sqlite>
set -euo pipefail
cd "$(dirname "$0")/.."
out="$1"; rm -f "$out" "$out-wal" "$out-shm"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/core/target}"
(cd core && cargo build -q --release --bin wellcraft-prova)
"$CARGO_TARGET_DIR/release/wellcraft-prova" --db "$out" system.load_demo > /dev/null
sqlite3 "$out" <<'SQL'
BEGIN;
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 600)
INSERT INTO workouts (name, kind, started_at, ended_at, status, duration_s)
SELECT 'Seduta inventata ' || i, 'strength', datetime('2026-12-03 18:00', '-' || i || ' days'), datetime('2026-12-03 19:05', '-' || i || ' days'), 'done', 3900 FROM n;
CREATE TEMP TABLE ex AS SELECT id, ROW_NUMBER() OVER (ORDER BY id) - 1 AS k FROM exercises;
WITH RECURSIVE s(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM s WHERE i < 24),
w AS (SELECT id, ROW_NUMBER() OVER (ORDER BY id) AS r FROM workouts WHERE name LIKE 'Seduta inventata %')
INSERT INTO workout_sets (workout_id, exercise_id, position, set_index, load_kg, reps, rir, done, done_at)
SELECT w.id, (SELECT id FROM ex WHERE k = (w.r * 7 + s.i / 3) % (SELECT COUNT(*) FROM ex)), s.i / 3, s.i % 3, 40 + (s.i % 9) * 5, 8, 2, 1, '2026-01-01T18:00:00'
FROM w, s;
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 400)
INSERT INTO foods (name, kcal, protein, carbs, fat, source, custom) SELECT 'Alimento inventato ' || i, 50 + i % 300, i % 25, i % 60, i % 20, 'Dati di prova', 1 FROM n;
CREATE TEMP TABLE f AS SELECT id, ROW_NUMBER() OVER (ORDER BY id) - 1 AS k FROM foods;
WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 5999)
INSERT INTO diary (date, meal, food_id, grams)
SELECT date('2026-12-03', '-' || (i / 10 + 1) || ' days'), CASE i % 4 WHEN 0 THEN 'Colazione' WHEN 1 THEN 'Pranzo' WHEN 2 THEN 'Cena' ELSE 'Spuntino' END,
       (SELECT id FROM f WHERE k = (i * 13) % (SELECT COUNT(*) FROM f)), 50 + i % 200 FROM n;
COMMIT;
SQL
sqlite3 "$out" "PRAGMA wal_checkpoint(TRUNCATE);" > /dev/null
echo "Archivio pronto: $out ($(sqlite3 "$out" 'SELECT COUNT(*) FROM workouts') sedute, $(sqlite3 "$out" 'SELECT COUNT(*) FROM workout_sets') serie, $(sqlite3 "$out" 'SELECT COUNT(*) FROM diary') voci di diario)"
