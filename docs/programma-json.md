# Programma in JSON

Comando del nucleo: `training.programs.apply`. Crea o modifica un programma da un documento JSON. Lo stesso formato esce da `training.programs.get` → «Esporta» (`training.export.program`, formato `json`).

## Argomenti

| Campo | Predefinito | Cosa fa |
| --- | --- | --- |
| `program` | obbligatorio | il documento, come oggetto o come testo JSON |
| `dry_run` | `true` | `true`: controlla e mostra l’anteprima, non scrive nulla |
| `activate` | `false` | rende il programma quello attivo |
| `create_missing` | `false` | crea come esercizi personali i nomi non in catalogo |
| `strict` | `true` | rifiuta campi sconosciuti e superserie spezzate. L’interfaccia usa `false` per le bozze |

Uso consigliato: chiamare prima con `dry_run: true`, mostrare `changes` e `preview` alla persona, poi richiamare con `dry_run: false`.

`rep_scheme` (`fixed`, `linear`, `reverse`, `undulating`) e `deload` sono facoltativi: ciclo di 4 settimane, scarico nell'ultima. Se mancano, un programma esistente conserva i suoi.

Facoltativi allo stesso modo:
- `cycles`: settimane del ciclo, da 1 a 12;
- `deload_at`: `last` o `first`;
- `rir_weeks`: `fixed` o `variable` (più riserva all'inizio, meno alla fine);
- `rir_sets`: `fixed`, `rising` o `falling` (una ripetizione di riserva in più o in meno a ogni serie);
- `color` (`blu`, `verde`, `ocra`, `rosso`, `viola`, `grigio`) e `icon` (`train`, `list`, `target`, `flag`, `flask`, `timer`, `bench`, `body`).

Un giorno può avere `gym`, il nome di una palestra salvata.

Un giorno può avere `weekdays`, i giorni della settimana da 1 (lunedì) a 7 (domenica): `[1, 4]` oppure `"1,4"`. Se manca resta com'è; `null` o vuoto toglie i giorni.

## Risposta

```json
{ "ok": true, "applied": false, "errors": [], "warnings": [], "changes": ["Crea il programma «…» con 3 giorni."], "preview": { } }
```

- `errors`: elenco `{ "path": "days[0].exercises[1].sets", "message": "…" }`. Con almeno un errore non si scrive nulla.
- `preview`: il programma normalizzato; ogni giorno ha `total_sets` e `estimated_min`, ogni esercizio `new` se verrà creato.
- Se scritto: `id`, `created_exercises`, `activated`.

## Documento

```json
{
  "format": "wellcraft-program",
  "version": 2,
  "name": "Spinta e tirata",
  "goal": "Massa",
  "days_per_week": 3,
  "minutes": 60,
  "rep_scheme": "linear",
  "deload": true,
  "days": [
    {
      "name": "Spinta",
      "exercises": [
        { "name": "Panca piana", "sets": 4, "reps": "6-8", "rir": 2, "load_kg": 62.5, "rest_s": 150 },
        { "name": "Croci ai cavi", "sets": 3, "reps_min": 12, "reps_max": 15, "rest_s": 60, "superset": "A" },
        { "name": "Alzate laterali", "sets": 3, "reps": 15, "rest_s": 60, "superset": "A" }
      ]
    },
    { "kind": "rest" }
  ]
}
```

### Programma

| Campo | Regola |
| --- | --- |
| `id` | solo per modificare un programma esistente; senza, ne crea uno |
| `name` | obbligatorio, al massimo 80 caratteri |
| `goal` | testo libero |
| `days_per_week` | 1–14; senza, il numero di giorni di allenamento |
| `minutes` | 10–300, tempo previsto a seduta |
| `days` | da 1 a 21 voci, nell’ordine della sequenza (non legate ai giorni della settimana) |

### Giorno

| Campo | Regola |
| --- | --- |
| `id` | facoltativo, da `programs.get` |
| `name` | obbligatorio per l’allenamento |
| `kind` | `training` (predefinito) o `rest` |
| `exercises` | al massimo 30; vuoto per il riposo |

### Esercizio

| Campo | Regola |
| --- | --- |
| `name` o `exercise_id` | nome del catalogo (maiuscole e accenti non contano), da `training.exercises.list` |
| `sets` | obbligatorio, 1–20 |
| `reps` oppure `reps_min`, `reps_max` | 1–100; `reps` accetta `10` o `"8-12"` |
| `rir` | 0–10, predefinito 2 |
| `load_kg` | 0–1000. In una modifica: assente conserva il carico, `null` lo toglie |
| `rest_s` | 0–900, predefinito 120 |
| `custom` | serie scritte a mano per certe settimane: `[{"week": 2, "sets": [{"reps_min": 5, "reps_max": 6, "rir": 1, "set_type": "backoff", "note": "presa stretta"}]}]` |
| `set_list` | le serie una per una: `[{"reps_min": 6, "reps_max": 8, "rir": 1, "set_type": "working", "note": "…"}, …]`. `sets` si ricava e `rir_sets` non conta. `set_type`: `warmup`, `working`, `backoff`, `myo_reps`, `drop_set`, `rest_pause`, `failure`, `partials` (alias storici `normal`, `drop`, `myo` normalizzati) |
| `weeks` | valori propri di certe settimane, vedi sotto |
| `note` | testo di al massimo 200 caratteri, mostrato in allenamento accanto al nome |
| `superset` | stessa etichetta su almeno due esercizi consecutivi; viene riscritta in A, B, C… |
| `muscle`, `equipment` | usati solo per gli esercizi da creare |

### Settimane con valori propri

```json
"weeks": [
  { "week": 3, "reps_min": 4, "reps_max": 6 },
  { "week": 4, "set_list": [{ "reps_min": 3, "reps_max": 5, "rir": 1 }, { "reps_min": 3, "reps_max": 5, "rir": 0 }] },
  { "week": 5, "reps_min": 3, "reps_max": 5, "deload": "override" }
]
```

- `week` va da 1 a `cycles`, una volta sola. Le settimane non elencate seguono lo schema.
- Ogni voce può avere `sets`, `reps_min`, `reps_max`, `rir`, `set_list`. Ciò che manca resta quello dello schema.
- `deload`: con `auto` (predefinito) lo scarico si applica sopra, metà serie e due di RIR in più; con `override` valgono i valori scritti. In entrambi i casi la settimana di scarico non muove i carichi.
- Le serie scritte a mano nell'app (`custom`) vincono su `weeks`.
- In una modifica: un campo assente resta com'è, `null` lo toglie. Se cambiano serie, ripetizioni o RIR di base e `set_list` non è nel documento, `set_list` si toglie, con un avviso.

Con `dry_run` ogni esercizio dell'anteprima ha `by_week`: `[{"week", "sets", "reps_min", "reps_max", "rir", "deload", "list"}]`.

## Modifica di un programma

La modifica sostituisce l’intero documento: un giorno o un esercizio non elencato viene tolto. I giorni si riconoscono per `id`, poi per nome: conservano il legame con le sedute fatte e con la prossima seduta. Lo storico non si cancella mai.

## Sostituire un esercizio senza riscrivere il programma

`training.programs.replace_exercise {program_day_id, from_exercise_id, to_exercise_id, position?, keep_load?, preview?}`
sostituisce una occorrenza in un giorno conservando posizione, serie, ripetizioni, RIR, recupero,
superserie, `weeks`, `set_list`, `note` e `custom`. Il carico si azzera salvo `keep_load: true`, perché
era dell'esercizio precedente. Nella seduta in corso vale invece
`training.workout.replace_exercise`: conserva serie da fare, tipologie e note, lascia le serie già
fatte sotto l'esercizio precedente e propone l'ultimo carico noto del nuovo esercizio.
