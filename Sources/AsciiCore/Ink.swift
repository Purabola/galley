import Foundation

public struct Ink: Equatable {
    public var r: Float
    public var g: Float
    public var b: Float

    public init(r: Float, g: Float, b: Float) {
        self.r = r
        self.g = g
        self.b = b
    }

    public init(_ hex: UInt32) {
        self.r = Float((hex >> 16) & 0xFF) / 255.0
        self.g = Float((hex >> 8) & 0xFF) / 255.0
        self.b = Float(hex & 0xFF) / 255.0
    }

    public static let clear = Ink(r: 0, g: 0, b: 0)

    public func mix(_ other: Ink, _ t: Float) -> Ink {
        let t = max(0, min(1, t))
        return Ink(
            r: r + (other.r - r) * t,
            g: g + (other.g - g) * t,
            b: b + (other.b - b) * t
        )
    }

    public func scaled(_ k: Float) -> Ink {
        Ink(r: r * k, g: g * k, b: b * k)
    }
}

public struct Palette {
    public var backgroundTop: Ink
    public var backgroundBottom: Ink
    public var light: Ink
    public var inks: [Ink]
    public var glow: Float

    public init(backgroundTop: Ink, backgroundBottom: Ink, light: Ink = .clear, inks: [Ink], glow: Float = 0.35) {
        self.backgroundTop = backgroundTop
        self.backgroundBottom = backgroundBottom
        self.light = light
        self.inks = inks
        self.glow = glow
    }
}
