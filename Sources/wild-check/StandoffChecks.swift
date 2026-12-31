import Foundation
import simd
import AsciiCore

/// The tiger and the langur must never hold each other: a langur caught on the ground at night, with the birds
/// asleep on the branches, once barked for ever at a tiger that stood and listened for ever, in two nights of three
/// with the usual animals. Three langurs on two trunks leave one of them no branch at all.
func runStandoffChecks() {
    let label = "tiger and langur standoff"
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, label, "missing jungle")
        return
    }
    let step: Float = 1.0 / 60.0
    var still: Float = 0, bark: Float = 0, stale: Float = 0
    var bouts = 0, looks = 0, runs = 0
    let nights: [(seed: UInt64, langurs: Int, seconds: Int)] = [
        (5, 1, 900), (7, 1, 900), (9, 1, 900), (11, 1, 900), (1, 3, 600), (2, 3, 600)
    ]
    for (seed, langurs, seconds) in nights {
        var opts = SceneOptions()
        for (key, count) in [("tiger", 1), ("langur", langurs), ("flycatcher", 3)] {
            opts.species[key] = SpeciesOptions(on: true, count: count)
        }
        let scene = WildScene(place: jungle, grid: Grid(cols: 120, rows: 40, cellAspect: 2), seed: seed, options: opts)
        scene.clock = Clock(hour: 22, day: 172)
        guard let tiger = scene.troupe("tiger")?.animals.first as? ModelCreature,
              let troop = scene.troupe("langur")?.animals.compactMap({ $0 as? ModelCreature }), !troop.isEmpty else {
            expect(false, label, "missing tiger or langur")
            return
        }
        runs += 1
        var spot = tiger.pos
        var stood: Float = 0, idle: Float = 0
        var barking = [Float](repeating: 0, count: troop.count)
        var looking = false
        for _ in 0..<(seconds * 60) {
            scene.advance(step)
            // how long it stays within 15 cm of one spot
            let d = simd_distance(tiger.pos, spot)
            if !(d <= 0.15) { spot = tiger.pos; stood = 0 }
            stood += step
            still = d.isFinite ? max(still, stood) : .infinity
            // on its feet while it is meant to lie or sit
            idle = ["lie", "sit"].contains(tiger.mood) && tiger.currentClip == "idle" ? idle + step : 0
            stale = max(stale, idle)
            for (i, langur) in troop.enumerated() {
                let calls = langur.currentClip.hasPrefix("alarm")
                if calls && barking[i] == 0 { bouts += 1 }
                barking[i] = calls ? barking[i] + step : 0
                bark = max(bark, barking[i])
            }
            // it still stops for a call and turns its head to the caller
            let looks0 = tiger.mood == "walk" && tiger.currentClip == "idle" && tiger.lookWeight > 0.8
                && troop.contains { $0.alarm > 0.5 }
            if looks0 && !looking { looks += 1 }
            looking = looks0
        }
    }
    expect(runs == nights.count && still < 75 && bark < 20 && stale < 8 && bouts >= 40 && looks >= 12, label,
           String(format: "%d night runs: tiger at one spot %.0f s at most (under 75), one bark %.0f s (under 20), up while it means to rest %.1f s (under 8), %d barks, %d stops to look",
                  runs, still, bark, stale, bouts, looks))
}
