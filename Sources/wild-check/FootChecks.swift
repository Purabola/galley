import Foundation
import simd
import AsciiCore

/// The "model foot slide" check: the imported tiger alone in the Jungle for 60 s at the fixed step,
/// measuring how much its feet slide while planted. It passes while the measurement itself is sane
/// (four feet found, planted samples in straight walk and standing, every number finite); no
/// threshold on the slide amounts yet — those come once the motion is fixed. The summary line
/// reports the numbers either way.
func runFootChecks() {
    guard let jungle = Places.all.first(where: { $0.place.key == "jungle" }) else {
        expect(false, "model foot slide", "no jungle place in Places.all")
        return
    }
    var opts = SceneOptions()
    for type in Creatures.all {
        let k = type.species.key
        opts.species[k] = SpeciesOptions(on: k == "tiger", count: 1)
    }
    let seedVal: UInt64 = 0x5EED_0001
    let scene = WildScene(place: jungle, grid: Grid(cols: 120, rows: 40, cellAspect: 2),
                          seed: seedVal, options: opts)
    guard let creature = scene.troupe("tiger")?.animals.first as? ModelCreature else {
        expect(false, "model foot slide", "no imported (ModelCreature) tiger in the jungle scene")
        return
    }
    // the classifier's boundaries, from the spec numbers (walkSpeed 1.1: straight above 0.33,
    // stopping below 0.55 while falling; turning at 0.15 rad/s; standing at 0.02 m/s and 0.05 rad/s;
    // wading above 0.02 m of sink, and first)
    let classifyOK =
        FootSlideSampler.classify(speed: 2, prevSpeed: 2, yawRate: 0.15, sink: 0, walkSpeed: 1.1) == .turning
        && FootSlideSampler.classify(speed: 0.34, prevSpeed: 0.34, yawRate: 0.1, sink: 0, walkSpeed: 1.1) == .straightWalk
        && FootSlideSampler.classify(speed: 0.32, prevSpeed: 0.32, yawRate: 0, sink: 0, walkSpeed: 1.1) == .other
        && FootSlideSampler.classify(speed: 0.4, prevSpeed: 0.5, yawRate: 0, sink: 0, walkSpeed: 1.1) == .stopping
        && FootSlideSampler.classify(speed: 0.4, prevSpeed: 0.4, yawRate: 0, sink: 0, walkSpeed: 1.1) == .straightWalk
        && FootSlideSampler.classify(speed: 0.02, prevSpeed: 0.02, yawRate: 0.049, sink: 0, walkSpeed: 1.1) == .standing
        && FootSlideSampler.classify(speed: 0.02, prevSpeed: 0.02, yawRate: 0.05, sink: 0, walkSpeed: 1.1) == .other
        && FootSlideSampler.classify(speed: 2, prevSpeed: 2, yawRate: 1, sink: 0.03, walkSpeed: 1.1) == .wading
        && FootSlideSampler.classify(speed: 2, prevSpeed: 2, yawRate: 1, sink: 0.02, walkSpeed: 1.1) == .turning
        && FootSlideSampler.classify(speed: 1, prevSpeed: 1, yawRate: 0, sink: 0, walkSpeed: 0) == .other
    let sampler = FootSlideSampler(creature: creature, room: scene.room)
    let steps = 60 * 60
    for _ in 0..<steps {
        scene.advance(1.0 / 60.0)
        sampler.observe(dt: 1.0 / 60.0)
    }
    let report = sampler.report()
    let straight = report.total(in: .straightWalk)
    let standing = report.total(in: .standing)
    let turning = report.total(in: .turning)
    func fmt(_ b: FootSlideBucket?) -> String {
        guard let b, b.samples > 0 else { return "no samples" }
        return "\(b.samples) samples, mean \(String(format: "%.3f", b.meanSlide)) m/s, p90 \(String(format: "%.3f", b.p90Slide)) m/s"
    }
    let strideText: String
    if let stride = report.strideMeanSpeed {
        strideText = "walk stride \(String(format: "%.3f", stride)) m/s vs declared \(String(format: "%.3f", report.declaredWalkSpeed)) m/s (\(report.strideSamples) samples)"
    } else {
        strideText = "walk stride none"
    }
    let ok = classifyOK && report.pawJoints.count == 4
        && (straight?.samples ?? 0) > 0
        && (standing?.samples ?? 0) > 0
        && report.allFinite
        && report.totalContactSamples > 0
    expect(ok, "model foot slide",
           "jungle tiger, 60 s at 1/60 s, seed \(seedVal): classify boundaries = \(classifyOK), feet \(report.pawJoints.count) (\(report.pawJoints.joined(separator: ", "))), contact < \(String(format: "%.3f", report.contactHeight)) m; straight walk \(fmt(straight)); standing \(fmt(standing)); turning \(fmt(turning)); \(strideText); all finite = \(report.allFinite)")
}
