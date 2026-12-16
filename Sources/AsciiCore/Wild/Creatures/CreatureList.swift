import Foundation

/// Every species the engine knows, in the order the scene makes and steps them.
public enum Creatures {
    public static let all: [Creature.Type] = [Probe.self, Tiger.self, ImportedTiger.self, Langur.self, Flycatcher.self, TestDog.self]
}
