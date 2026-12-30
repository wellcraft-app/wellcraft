import WellCraftCore

let session = DemoSession()
precondition(session.sets.count == 3)
precondition(session.sets.map(\.repetitions) == [10, 8, 6])
precondition(session.sets.map(\.loadKg) == [40, 45, 50])
precondition(session.volumeKg == 1_060)
let invalid = wellcraft_demo_set(UInt32.max)
precondition(invalid.repetitions == 0 && invalid.load_kg == 0)
print("Ponte Rust–Swift verificato: 3 serie inventate, volume 1.060 kg")
