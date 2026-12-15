// Galley V2 art: the imported Bengal tiger, for side-by-side tests against the hand-coded `Tiger`.
// Written against the engine ported from ASCII Reef 1.9.0 (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The tiger exported from Blender (`assets/export/animals/tiger.glb`), drawn by `ModelCreature` with its clips.
/// It has no home: it is off in every scene by default, and is switched on to compare it with `Tiger`. It wanders
/// the ground, sits now and then, and rests with `yawn` and `lie.idle` when the asset has them.
final class ImportedTiger: ModelCreature {
    private static let importedSpecies = Species(
        key: "tigerglb", name: "imported tiger", names: "imported tigers", title: "Tiger (imported)",
        about: "The tiger exported from Blender: the imported model, for comparing against the hand-coded tiger.",
        realms: [.ground], home: [], size: 1.9,
        // like `Tiger`: the stage is a patch of ground about 1.6 m across, where a tiger of 0.8 m fits whole
        sizes: [.stage: 0.8], most: 3, parts: 10, heft: 4)

    override class var species: Species { importedSpecies }

    /// The asset file is `tiger.glb` (and `tiger_mask.png`), not `tigerglb.glb`.
    override class var assetKey: String { "tiger" }

    /// the clip it plays at rest instead of `idle`, nil when it just idles
    private var restClip: String? = nil
    private var restLeft: Float = 0
    /// seconds until the next yawn or lie-down when idle
    private var restIn: Float = 5
    /// this animal's own seeded dice for when it yawns or lies down
    private var restDice: RNG

    required init(_ birth: Birth) {
        restDice = RNG(UInt64(truncatingIfNeeded: birth.id) &* 0x9E37_79B9_7F4A_7C15
                       &+ UInt64(truncatingIfNeeded: birth.index) &* 0x2545_F491)
        super.init(birth)
        // the hand-coded tiger's colours and light: orange fill, white/cream pale areas, the stripe colour for the
        // mask's red marks, the averaged texture only as a tint, and Tiger.shade's light weights
        var striped = ModelLook()
        striped.palette = ModelLookPalette(fill: Tiger.orange, pale: Tiger.white, stripe: Tiger.stripe)
        striped.textureMix = 0.2
        striped.lumAmbient = 0.32
        striped.lumSun = 0.45
        striped.lumFacing = 0.4
        striped.partGap = 0.04
        look = striped
    }

    override func chooseClip(world: World) -> String {
        if activity == .idle, let rest = restClip { return rest }
        return super.chooseClip(world: world)
    }

    override func step(dt: Float, world: World) {
        let h = dt.isFinite && dt > 0 ? min(dt, 0.1) : 0
        if activity == .walk || activity == .sit || activity == .stand {
            restClip = nil
            restLeft = 0
        }
        if let rest = restClip {
            restLeft -= h
            let duration = compiled.asset.clips[rest]?.duration ?? 0
            let finished = rest == "yawn" && currentClip == rest && fade >= 1 && duration.isFinite && duration > 0
                && clipTime >= duration - 0.02
            if restLeft <= 0 || finished {
                restClip = nil
                restLeft = 0
            }
        } else if activity == .idle {
            restIn -= h
            if restIn <= 0 {
                restIn = restDice.range(8, 18)
                if hasClip("yawn") && restDice.uni() < 0.4 {
                    let d = compiled.asset.clips["yawn"]?.duration ?? 0
                    restClip = "yawn"
                    restLeft = max(d.isFinite ? d : 1.5, 0.5) + 0.15
                } else if hasClip("lie.idle") {
                    restClip = "lie.idle"
                    restLeft = restDice.range(3.5, 8)
                }
            }
        }
        super.step(dt: dt, world: world)
    }

}
