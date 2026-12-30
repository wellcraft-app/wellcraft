// Prova da riga di comando del lettore di etichette (etichette inventate):
//   swiftc -o /tmp/label-check apple/App/NutritionLabelParse.swift apple/Checks/label/main.swift && /tmp/label-check
// Etichette INVENTATE nel formato tipico italiano, come le restituirebbe Vision (righe già raggruppate per altezza).
func eq(_ a: NutLabelValues, _ b: NutLabelValues, _ n: String) { precondition(a == b, "\(n): \(a) != \(b)") }
let a = NutLabelParser.parse(rows: ["Valori nutrizionali medi", "per 100 g", "Energia 1850 kJ / 440 kcal", "Grassi 12 g", "di cui acidi grassi saturi 3,2 g", "Carboidrati 68 g", "di cui zuccheri 24 g", "Fibre 4,5 g", "Proteine 7,1 g", "Sale 0,8 g"])
eq(a, NutLabelValues(kcal: 440, protein: 7.1, carbs: 68, fat: 12, sugar: 24, saturated: 3.2, fiber: 4.5, salt: 0.8, portion: nil), "a")
// Due colonne, per 100 g prima della porzione.
let b = NutLabelParser.parse(rows: ["Dichiarazione nutrizionale per 100 g per porzione (30 g)", "Energia 1650 kJ/395 kcal 495 kJ/119 kcal", "Grassi 9,5 g 2,9 g", "di cui saturi 1,2 g 0,4 g", "Carboidrati 66 g 20 g", "di cui zuccheri 5 g 1,5 g", "Proteine 10 g 3 g", "Sale 1,1 g 0,3 g"])
eq(b, NutLabelValues(kcal: 395, protein: 10, carbs: 66, fat: 9.5, sugar: 5, saturated: 1.2, fiber: nil, salt: 1.1, portion: 30), "b")
// Porzione prima dei 100 g: si prende la seconda colonna.
let c = NutLabelParser.parse(rows: ["per porzione 25 g per 100 g", "Energia 100 kcal 400 kcal", "Grassi 2 g 8 g", "Carboidrati 15 g 60 g", "Proteine 3 g 12 g"])
eq(c, NutLabelValues(kcal: 400, protein: 12, carbs: 60, fat: 8, sugar: nil, saturated: nil, fiber: nil, salt: nil, portion: 25), "c")
// Solo kJ, errori di lettura O/0, sodio al posto del sale, virgola.
let d = NutLabelParser.parse(rows: ["Energia 836 kJ", "Grassi 1O g", "Carboidrati 5O,5 g", "Proteine 6,O g", "Sodio 400 mg"])
eq(d, NutLabelValues(kcal: 199.8, protein: 6, carbs: 50.5, fat: 10, sugar: nil, saturated: nil, fiber: nil, salt: 1, portion: nil), "d")
// Testo senza tabella: niente.
precondition(NutLabelParser.parse(rows: ["Ingredienti: farina, acqua", "Conservare in luogo fresco"]).isEmpty)
// Avvisi.
precondition(NutLabelValues(kcal: 100, protein: 60, carbs: 60, fat: 10).warnings.count >= 1)
precondition(a.warnings.isEmpty, "\(a.warnings)")
print("OK etichette: 5 casi")
