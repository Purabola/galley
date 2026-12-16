import Foundation
import simd
import AsciiCore

// `--footslide <species>`: run one imported animal alone in its scene at the fixed 1/60 s step and
// report how much its feet slide while planted, by what the body was doing and by clip. Measurement
// only: it steps the scene exactly as a normal run does and never steers the animal.

func fsPad(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

func fsShare(_ bucket: FootSlideBucket) -> String {
    guard let share = bucket.shareOfBodySpeed, share.isFinite else { return "n/a" }
    return String(format: "%.1f%%", share * 100)
}

func fsRow(_ bucket: FootSlideBucket) -> String {
    String(format: "%@ %@ samples %6d mean %7.3f p90 %7.3f share %@",
           fsPad(bucket.classification.rawValue, 14), fsPad(bucket.clip, 12),
           bucket.samples, bucket.meanSlide, bucket.p90Slide, fsShare(bucket))
}

/// `--footslide`: the species alone (count 1, every other species off) in `--scene`, stepped at
/// 1/60 s for `seconds`, then the table. Returns the exit status.
func runFootSlide(plate: Plate, wild: WildPlateProtocol, species key: String, seconds: Double,
                  options base: SceneOptions, seed: UInt64) -> Int32 {
    guard let type = Creatures.all.first(where: { $0.species.key == key }) else {
        failUsage("unknown species '\(key)' (species: \(speciesKeys()))")
    }
    guard seconds.isFinite, seconds > 0, seconds <= 3600 else {
        failUsage("--footslide --time must be above 0 and at most 3600 seconds, got \(seconds)")
    }
    _ = type

    var opts = base
    for kind in Creatures.all {
        let k = kind.species.key
        var so = opts.species[k] ?? SpeciesOptions()
        so.on = (k == key)
        if k == key { so.count = 1 }
        opts.species[k] = so
    }
    plate.apply(options: opts)

    let scene = wild.scene
    guard let creature = scene.troupe(key)?.animals.first as? ModelCreature else {
        print("footslide: species '\(key)' is not an imported (ModelCreature) animal here; skipped")
        return 2
    }
    let sampler = FootSlideSampler(creature: creature, room: scene.room)
    guard !sampler.pawJoints.isEmpty else {
        print("footslide: species '\(key)' has no leg.* joints in its rig; skipped (no feet to measure)")
        return 2
    }

    let steps = Int((seconds * 60).rounded())
    for _ in 0..<steps {
        scene.advance(1.0 / 60.0)
        sampler.observe(dt: 1.0 / 60.0)
    }
    let report = sampler.report()
    let sz = creature.size.isFinite && creature.size > 0 ? creature.size : 1

    print("footslide \(key) · \(seconds) s (\(steps) steps at 1/60 s) · seed \(seed)")
    print("feet: \(report.pawJoints.joined(separator: ", "))")
    print(String(format: "contact rule: foot height above room.ground < %.3f m (0.03 m + 2%% of size %.3f m) and |vertical speed| < %.2f m/s",
                 report.contactHeight, sz, FootSlideSampler.maxPlantedVerticalSpeed))
    print(String(format: "declared walk speed: %.3f m/s (walk clip speed x modelScale %.3f)",
                 report.declaredWalkSpeed, creature.modelScale))
    if let lowest = report.minFootHeight {
        print(String(format: "lowest foot above ground over the run: %.3f m", lowest))
    }
    print("")
    print("per class and clip (slide = horizontal speed of a planted foot, m/s):")
    if report.buckets.isEmpty {
        print("  no planted-foot samples")
    }
    for bucket in report.buckets {
        print("  " + fsRow(bucket))
    }
    print("")
    print("per class (all clips):")
    if report.classTotals.isEmpty {
        print("  no planted-foot samples")
    }
    for bucket in report.classTotals {
        print("  " + fsRow(bucket))
    }
    print("")
    print("contacts measure (clip contacts, first/last 20% of each interval left out; paw joints):")
    print("per class and clip (slide = horizontal speed of a planted foot, m/s):")
    if report.contactsBuckets.isEmpty {
        print("  no planted-foot samples")
    }
    for bucket in report.contactsBuckets {
        print("  " + fsRow(bucket))
    }
    print("")
    print("per class (all clips):")
    if report.contactsClassTotals.isEmpty {
        print("  no planted-foot samples")
    }
    for bucket in report.contactsClassTotals {
        print("  " + fsRow(bucket))
    }
    print("")
    if let stride = report.strideMeanSpeed, let body = report.strideBodyMeanSpeed {
        let declared = report.declaredWalkSpeed
        let strideRatio = declared > 1e-6 ? stride / declared : 0
        let bodyRatio = declared > 1e-6 ? body / declared : 0
        print(String(format: "walk stride (straight walk, walk clip, %d samples): planted feet move %.3f m/s relative to the body, body %.3f m/s, declared %.3f m/s (stride/declared %.2f, body/declared %.2f)",
                     report.strideSamples, stride, body, declared, strideRatio, bodyRatio))
    } else {
        print("walk stride (straight walk, walk clip): no samples")
    }
    return 0
}
