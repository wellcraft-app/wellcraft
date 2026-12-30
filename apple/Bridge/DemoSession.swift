import WellCraftCore

struct DemoSet: Identifiable {
    let id: Int
    let repetitions: UInt32
    let loadKg: UInt32
}

struct DemoSession {
    let sets: [DemoSet]
    let volumeKg: UInt64

    init() {
        sets = (0..<wellcraft_demo_set_count()).map { index in
            let set = wellcraft_demo_set(index)
            return DemoSet(id: Int(index), repetitions: set.repetitions, loadKg: set.load_kg)
        }
        volumeKg = wellcraft_demo_volume_kg()
    }
}
