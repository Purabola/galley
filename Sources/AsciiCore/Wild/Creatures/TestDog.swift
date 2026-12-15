// Galley V2 art: an imported animal for tests and tools. Written against the engine ported from ASCII Reef 1.9.0
// (MIT); see THIRD_PARTY_NOTICES.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// The test dog: the rigged quadruped fixture in `Tests/Fixtures/testdog.glb`, drawn by `ModelCreature` with its
/// idle, walk and sit clips. It wanders the ground, sits now and then, and glances at the eye.
final class TestDog: ModelCreature {
    private static let dogSpecies = Species(
        key: "testdog", name: "test dog", names: "test dogs", title: "Test dog",
        about: "The test dog: the imported test fixture, wandering, sitting and looking about.",
        realms: [.ground], home: [.test], size: 1.0, most: 5, parts: 9, heft: 1.5,
        knobs: [Species.Knob(key: "speed", title: "Speed",
                             about: "How fast it walks next to the usual: -0.5 slow, 1 fast.",
                             kind: .amount(-0.5...1))])

    override class var species: Species { dogSpecies }
}
