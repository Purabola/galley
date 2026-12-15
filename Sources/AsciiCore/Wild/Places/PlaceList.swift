import Foundation

/// Every place the engine knows: the test place and the close-up stage first, the scenes after.
public enum Places {
    public static let all: [Habitat.Type] = [TestPlace.self, StagePlace.self, TestLayoutPlace.self, Jungle.self]
}
