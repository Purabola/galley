// The near face of the sal and the broken lip of the pool. These meshes
// share the Blender layout's metres and depth buffer. Only the canopy moves.
import simd

struct JungleBank {
    var wood = ModelMesh(name: "sal.buttress")
    var saplings = ModelMesh(name: "sal.saplings")
    var stone = ModelMesh(name: "sandstone.shelf")

    init() {
        // The two farther trees leave a dark window above the walking line.
        saplings.bough([(-1.10, 0.34,-4.6,0.21), (-0.84,1.02,-4.65,0.13),
                        (-0.68,1.85,-4.66,0.094), (-0.60,2.41,-4.63,0.069), (-0.41,3.34,-4.56,0.055)])
        saplings.bough([(-0.69,1.86,-4.66,0.066), (-0.57,2.15,-4.53,0.042),
                        (-0.29,2.47,-4.22,0.018), (-0.15,2.54,-4.03,0.006)])
        saplings.bough([(1.66,0.34,-6.27,0.22), (1.39,0.95,-6.38,0.118),
                        (1.25,2.09,-6.33,0.081),(1.34,3.38,-6.25,0.064)])
        saplings.bough([(1.26,1.94,-6.31,0.044),(1.08,2.22,-6.34,0.035),
                        (0.92,2.87,-6.39,0.009)])
        // Outer flange of the scent tree. It twists towards the langur's
        // branch and divides into roots above the flood line.
        wood.bough([(2.65, 3.5, -1.04, 0.19), (2.40, 2.05, -0.96, 0.20),
                    (2.33, 1.65, -0.91, 0.18), (2.32, 1.02, -0.86, 0.205),
                    (2.26, 0.61, -0.76, 0.26), (2.24, 0.30, -0.56, 0.35),
                    (2.19, -0.12, -0.33, 0.44)])
        wood.bough([(2.39, 0.93, -0.72, 0.13), (2.16, 0.54, -0.54, 0.16),
                    (2.02, 0.43, -0.25, 0.13), (1.81, 0.34, -0.08, 0.105),
                    (1.60, 0.28, 0.12, 0.085), (1.48, 0.18, 0.19, 0.065),
                    (1.42, 0.055, 0.31, 0.046), (1.24, -0.02, 0.40, 0.025),
                    (1.13, -0.15, 0.43, 0.009)])
        wood.bough([(1.84, 0.32, -0.10, 0.08), (1.67, 0.25, -0.07, 0.067),
                    (1.47, 0.19, -0.075, 0.05), (1.27, 0.17, 0.04, 0.037),
                    (1.18, 0.045, 0.21, 0.026), (0.93, -0.065, 0.26, 0.008)])
        wood.bough([(2.21, 0.71, -0.77, 0.11), (2.05, 0.40, -0.50, 0.125),
                    (1.94, 0.31, -0.10, 0.11), (1.82, 0.23, 0.22, 0.086),
                    (1.79, 0.13, 0.37, 0.067), (1.68, -0.01, 0.47, 0.048),
                    (1.64, -0.16, 0.58, 0.018)])
        wood.bough([(2.30, 0.55, -0.52, 0.16), (2.18, 0.39, -0.23, 0.14),
                    (2.08, 0.26, 0.15, 0.094), (2.09, 0.12, 0.36, 0.068),
                    (1.99, 0.045, 0.49, 0.049), (1.87, -0.13, 0.52, 0.016)])
        wood.bough([(1.94, 0.33, -0.12, 0.087), (1.72, 0.26, 0.11, 0.065),
                    (1.63, 0.16, 0.29, 0.038), (1.55, 0.095, 0.38, 0.028),
                    (1.48, -0.11, 0.52, 0.011)])
        // A buttress further back, seen through the tips of the grasses.
        saplings.bough([(-1.34, 0.45, -1.70, 0.13), (-1.23, 0.28, -1.62, 0.12),
                    (-1.10, 0.11, -1.51, 0.087), (-0.66, -0.02, -1.37, 0.012)])
        // Low, flaking steps on the left and three rounded stones on the right.
        for (x,y,z,w,h,d): (Float,Float,Float,Float,Float,Float) in [
            (-2.17, 0.02, 0.22, 0.34, 0.24, 0.27), (-1.91, -0.04, 0.32, 0.29, 0.18, 0.26),
            (-1.73, -0.04, 0.29, 0.27, 0.145, 0.16), (-1.45, -0.05, 0.29, 0.30, 0.12, 0.25),
            (-1.24, -0.03, 0.16, 0.24, 0.096, 0.19), (-1.07, -0.057, 0.22, 0.20, 0.065, 0.22),
            (-1.40, -0.083, 0.52, 0.135, 0.087, 0.11), (-1.91, -0.086, 0.63, 0.125, 0.10, 0.13),
            (-0.85, -0.049, 0.18, 0.26, 0.084, 0.25), (-0.47, -0.054, 0.15, 0.23, 0.071, 0.18),
            (-0.16, -0.05, 0.13, 0.17, 0.069, 0.17), (0.19, -0.079, 0.17, 0.29, 0.083, 0.18),
            (0.53, -0.068, 0.09, 0.21, 0.091, 0.15), (0.58, -0.04, 0.19, 0.145, 0.064, 0.19),
            (-1.18, -0.078, 0.41, 0.17, 0.067, 0.19), (-1.25, -0.10, 0.63, 0.115, 0.061, 0.086),
            (0.85, -0.03, -0.065, 0.24, 0.15, 0.21), (1.04, 0.04, -0.12, 0.24, 0.21, 0.23),
            (1.29, 0.02, -0.19, 0.205, 0.23, 0.20), (1.16, -0.017, 0.16, 0.14, 0.16, 0.18),
            (1.39, -0.005, 0.12, 0.23, 0.15, 0.24), (1.99, -0.001, 0.32, 0.17, 0.145, 0.22)
        ] {
            stone.pebble(V3(x,y,z), radii: V3(w,h,d))
        }
    }
}

private extension ModelMesh {
    mutating func joinRing(_ n: Int) {
        for j in 0..<n {
            let a = UInt32(positions.count - n + j)
            let b = j == n - 1 ? a - UInt32(n - 1) : a + 1
            let c = a - UInt32(n), d = b - UInt32(n)
            indices += [c,d,a, a,d,b]
        }
    }

    mutating func bough(_ knots: [(Float, Float, Float, Float)]) {
        let points = knots.map { SIMD4<Float>($0.0, $0.1, $0.2, $0.3) }
        let count = 10
        var across = V3(0, 0, 1)
        for k in 0...((points.count - 1) * 4) {
            let i = min(k / 4, points.count - 2)
            let t = Float(k - i * 4) / 4
            let a = points[i], b = points[i+1]
            let m = (b - points[max(0, i-1)]) * 0.5
            let n = (points[min(points.count-1, i+2)] - a) * 0.5
            let c = (b - a) * 3 - m * 2 - n
            let d = (a - b) * 2 + m + n
            let p = a + t * (m + t * (c + t * d))
            let slope = m + (2*t) * c + (3*t*t) * d
            let axis = norm(V3(slope.x, slope.y, slope.z))
            let up = norm(simd_cross(axis, across))
            across = norm(simd_cross(up, axis))
            for j in 0..<count {
                let angle = TAU * Float(j) / Float(count)
                let normal = across * cos(angle) + up * sin(angle)
                let grain = 0.94 + 0.105 * hash01(j, 83)
                positions.append(V3(p.x,p.y,p.z) + normal * (p.w * grain))
                normals.append(normal)
            }
            if k > 0 { joinRing(count) }
        }
    }

    mutating func pebble(_ p: V3, radii: V3) {
        let key = positions.count
        let count = 13
        for k in 0...7 {
            let a = Float(k) * .pi / 7 - .pi * 0.5
            let radius = pow(max(0, cos(a)), 0.73)
            for j in 0..<count {
                let angle = TAU * Float(j) / Float(count) + 0.14 * sin(a)
                let rim = radius * (0.86 + 0.25 * hash01(j, key))
                let height = sin(a) * (0.91 + 0.09 * hash01(j, key+7))
                let v = V3(cos(angle) * rim, height, -sin(angle) * rim)
                let shear = 0.42 * (hash01(key, 21) - 0.5)
                positions.append(p + (v + V3(0, shear * v.x, 0)) * radii)
                normals.append(norm(v / radii))
            }
            if k > 0 { joinRing(count) }
        }
    }
}
