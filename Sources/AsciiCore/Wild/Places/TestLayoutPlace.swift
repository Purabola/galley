// Galley V2: the test layout place, built from the glTF fixture in Tests/Fixtures/testplace.glb.
import Foundation

/// A place built from the test layout fixture: a 20 x 20 m sloped ground, two rocks, a trunk, a pool and a few
/// grass blades. Not offered in menus; for checks and tools.
final class TestLayoutPlace: ModelPlace {
    override class var place: Place {
        Place(key: "testlayout", title: "Test layout",
              about: "The test place layout: a sloped ground, rocks, a trunk and a pool, imported from glTF.",
              listed: false)
    }
    override class var layoutFile: String { "testplace.glb" }
}
