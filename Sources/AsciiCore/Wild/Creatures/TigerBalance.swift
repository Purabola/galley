import simd

/// Secondary weight transfer over the tiger's authored footwork. All offsets
/// are in the rig's metres, before the animal is scaled into the scene.
enum TigerBalance {
    // A short gather, then a quicker transfer of weight and a soft landing.
    // Offsets vanish at both ends, preserving duration and clip joins.
    static func timingOffset(_ name: String, elapsed: Float, duration: Float) -> Float {
        guard duration > 0, elapsed > 0, elapsed < duration else { return 0 }
        let u = elapsed / duration
        func beat(_ a: Float, _ b: Float, _ c: Float) -> Float {
            smooth(a, b, u) * smooth(c, b, u)
        }
        switch name {
        case "sit", "lie", "soak.in":
            return duration * (-0.030 * beat(0, 0.22, 0.5) + 0.049 * beat(0.3, 0.64, 0.96))
        case "stand", "rise", "soak.out":
            return duration * (-0.026 * beat(0, 0.17, 0.4) + 0.044 * beat(0.23, 0.52, 0.95))
        default:
            guard name.hasPrefix("turn.") else { return 0 }
            return duration * (-0.019 * beat(0, 0.15, 0.36) + 0.024 * beat(0.42, 0.72, 0.96))
        }
    }

    static func apply(to pose: inout Pose, skeleton sk: ModelSkeleton, clip: ModelClip,
                      name: String, time: Float, entry: Pose?) {
        let pivot = name.hasPrefix("turn.")
        let sitting = name == "sit" || name == "stand"
        let rising = name == "rise" || name == "soak.out" || name == "stand"
        guard pivot || sitting || rising || name == "lie" || name == "soak.in",
              clip.duration > 0, let hip = sk.index(of: "spine.0"), let neck = sk.index(of: "neck"),
              let head = sk.index(of: "head"), sk.parents[hip] >= 0, sk.parents[neck] >= 0 else { return }
        let u = clamp01(time / clip.duration)
        let envelope = smooth(0, 0.13, u) * smooth(1, 0.84, u)
        guard envelope > 0 else { return }

        // Transfer weight just before a paw leaves the ground. Use the
        // actual gaps between plants, including the short steps of a 45° turn.
        func unload(_ foot: String) -> Float {
            guard let ranges = clip.contacts[foot], ranges.count > 1 else { return 0 }
            let t = time + 0.072
            for j in 1..<ranges.count {
                let a = ranges[j-1].y, b = ranges[j].x
                if t < a - 0.08 { break }
                if t > b + 0.08 { continue }
                let middle = (a + b) * 0.5
                return smooth(a - 0.08, middle, t) * smooth(b + 0.08, middle, t)
            }
            return 0
        }
        let front = unload("leg.FL") - unload("leg.FR")
        let hind = unload("leg.BL") - unload("leg.BR")
        let side: Float = name.hasPrefix("turn.L") ? 1 : -1
        func pulse(_ a: Float, _ b: Float, _ c: Float) -> Float {
            smooth(a, b, u) * smooth(c, b, u)
        }
        var shift: V3
        var pitch: Float
        var nod: Float
        if pivot {
            let brace = pulse(0, 0.14, 0.39)
            let catchStep = pulse(0.62, 0.84, 1)
            shift = V3(-0.024 * hind, -0.018 * brace - 0.013 * catchStep + 0.010 * abs(hind),
                       -0.025 * brace + 0.016 * catchStep)
            pitch = 0.018 * (abs(hind) - abs(front)) + 0.025 * brace
            nod = 0.065 * brace + 0.038 * catchStep
        } else if sitting {
            // Rock forward over the wrists before folding or pushing up.
            let load = rising ? pulse(0, 0.32, 0.90) : pulse(0, 0.24, 0.72)
            shift = V3(-0.017 * hind, -0.028 * load, 0.052 * load)
            pitch = 0.033 * load
            nod = load * (rising ? 0.24 : 0.15)
        } else {
            // The clips already fold the elbows first and rock over the
            // fore paws on rising. Lean a little further the same way.
            let load = rising ? pulse(0.06, 0.43, 0.93) : pulse(0, 0.32, 0.78)
            let settle = pulse(0.55, 0.81, 1)
            shift = V3(-0.017 * hind, rising ? -0.020 * load : 0.010 * load - 0.016 * settle,
                       rising ? 0.040 * load : -0.031 * load)
            pitch = rising ? -0.045 * load : 0.055 * load - 0.020 * settle
            nod = rising ? 0.21 * pulse(0, 0.19, 0.58) - 0.055 * settle : 0.16 * load
        }

        let world = pose.worldMatrices(sk)
        let x = V3(1,0,0), y = V3(0,1,0)
        let sway = 0.025 * (hind - front)
        let lean = simd_quatf(angle: pitch * envelope, axis: x) * simd_quatf(angle: sway * envelope, axis: y)
        // A sniff bends the entire upper spine. Let the chest unfold
        // into the pivot while the neck and tail take longer to catch up.
        if pivot, let prior = entry, time < 0.46 {
            for (i, joint) in sk.names.enumerated() {
                let duration: Float
                switch joint {
                case "spine.1", "spine.2": duration = 0.25
                case "neck", "head", "jaw": duration = 0.36
                default:
                    guard joint.hasPrefix("tail.") else { continue }
                    duration = 0.46
                }
                pose.joints[i].rotation = simd_slerp(prior.joints[i].rotation, pose.joints[i].rotation,
                                                     smooth(0, duration, time))
            }
        }
        let root = Pose.rotation(of: world[sk.parents[hip]])
        pose.joints[hip].translation += root.inverse.act(shift * envelope)
        pose.joints[hip].rotation = root.inverse * lean * root * pose.joints[hip].rotation

        // The neck reaches into the turn early. The skull steadies as the
        // shoulders rock underneath it, before the normal gaze solver runs.
        let lead = pivot ? side * (0.14 * pulse(0, 0.17, 0.52) - 0.05 * pulse(0.54, 0.76, 1)) : 0
        let chest = Pose.rotation(of: world[sk.parents[neck]])
        let reach = simd_quatf(angle: lead, axis: y) * simd_quatf(angle: nod, axis: x)
        pose.joints[neck].rotation = chest.inverse * lean.inverse * reach * chest * pose.joints[neck].rotation
        let n = Pose.rotation(of: world[neck])
        let steady = simd_quatf(angle: -0.62 * nod, axis: x)
        pose.joints[head].rotation = n.inverse * steady * n * pose.joints[head].rotation

        // A wave travels down the tail after the haunches have committed.
        for j in 0..<6 {
            guard let tail = sk.index(of: "tail.\(j)"), sk.parents[tail] >= 0 else { continue }
            let lag = Float(j) * 0.045
            let sweep = pulse(lag, 0.23 + lag, 0.66 + lag) - 0.62 * pulse(0.52 + lag, 0.73 + lag, 1)
            let turn = simd_quatf(angle: (pivot ? -side * 0.055 : 0.044) * sweep, axis: y)
            let parent = Pose.rotation(of: world[sk.parents[tail]])
            // near the ground the tail does not dip with the leaning rump
            let level = j == 0 && !pivot ? lean.inverse * turn : turn
            pose.joints[tail].rotation = parent.inverse * level * parent * pose.joints[tail].rotation
        }

        // Re-solve shoulder to wrist and hip to hock, keeping the original
        // roll and position of every paw, including during its swing.
        let moved = pose.worldMatrices(sk)
        for (limb, first) in [("leg.FL", 1), ("leg.FR", 1), ("leg.BL", 0), ("leg.BR", 0)] {
            guard let a = sk.index(of: "\(limb).\(first)"),
                  let b = sk.index(of: "\(limb).\(first + 1)"),
                  let c = sk.index(of: "\(limb).\(first + 2)"),
                  sk.parents[a] >= 0, sk.parents[b] == a, sk.parents[c] == b else { continue }
            if !pivot, first == 0, let ball = sk.index(of: "\(limb).3"), sk.parents[ball] == c {
                fold(&pose, world, a, b, c, ball, Pose.point(moved[a], .zero), Pose.rotation(of: moved[sk.parents[a]]))
                continue
            }
            solve(&pose, world, a, b, c, Pose.point(moved[a], .zero), Pose.rotation(of: moved[sk.parents[a]]))
        }
    }

    /// A folded hind leg turns a centimetre at the hip into four at the
    /// knee when the hock stays put. Down to a rest and up again the thigh
    /// keeps its authored way instead: the knee moves with the hip, and the
    /// hock gives way between the knee and the planted ball.
    private static func fold(_ pose: inout Pose, _ world: [simd_float4x4], _ a: Int, _ b: Int, _ c: Int,
                             _ ball: Int, _ moved: V3, _ base: simd_quatf) {
        let p = Pose.point(world[a], .zero), q = Pose.point(world[b], .zero)
        let r = Pose.point(world[c], .zero), s = Pose.point(world[ball], .zero)
        let l = simd_distance(q,r), m = simd_distance(r,s)
        let knee = moved + q - p
        let axis = norm(s - knee)
        let d = clampf(simd_distance(s, knee), abs(l - m) + 0.0001, l + m - 0.0001)
        let start = s - axis * d
        let along = (l*l - m*m + d*d) / (2*d)
        let oldAxis = norm(s - q)
        let bend = r - q - oldAxis * simd_dot(r - q, oldAxis)
        let pole = simd_quatf(from: oldAxis, to: axis).act(norm(bend, V3(0,0,-1)))
        let hock = start + axis * along + pole * max(0, l*l - along*along).squareRoot()
        let upper = Pose.rotation(of: world[a])
        let lower = simd_quatf(from: norm(r - q), to: norm(hock - start)) * Pose.rotation(of: world[b])
        let foot = simd_quatf(from: norm(s - r), to: norm(s - hock)) * Pose.rotation(of: world[c])
        pose.joints[a].translation += base.inverse.act(start - knee)
        pose.joints[a].rotation = base.inverse * upper
        pose.joints[b].rotation = upper.inverse * lower
        pose.joints[c].rotation = lower.inverse * foot
        pose.joints[ball].rotation = foot.inverse * Pose.rotation(of: world[ball])
    }

    /// Two-link IK with the bend plane from the authored knee or elbow.
    /// At full extension, let the shoulder blade slide instead of stretching
    /// the forearm or pulling the wrist away from its contact.
    private static func solve(_ pose: inout Pose, _ world: [simd_float4x4],
                              _ a: Int, _ b: Int, _ c: Int, _ moved: V3, _ base: simd_quatf) {
        let p = Pose.point(world[a], .zero), q = Pose.point(world[b], .zero), r = Pose.point(world[c], .zero)
        let l = simd_distance(p,q), m = simd_distance(q,r)
        let axis = norm(r - moved)
        let d = clampf(simd_distance(r, moved), abs(l - m) + 0.0001, l + m - 0.0001)
        let start = r - axis * d
        let along = (l*l - m*m + d*d) / (2*d)
        let oldAxis = norm(r - p)
        let bend = q - p - oldAxis * simd_dot(q - p, oldAxis)
        let pole = simd_quatf(from: oldAxis, to: axis).act(norm(bend, V3(0,0,1)))
        let elbow = start + axis * along + pole * max(0, l*l - along*along).squareRoot()
        let upper = simd_quatf(from: norm(q - p), to: norm(elbow - start)) * Pose.rotation(of: world[a])
        let lower = simd_quatf(from: norm(r - q), to: norm(r - elbow)) * Pose.rotation(of: world[b])
        pose.joints[a].translation += base.inverse.act(start - moved)
        pose.joints[a].rotation = base.inverse * upper
        pose.joints[b].rotation = upper.inverse * lower
        pose.joints[c].rotation = lower.inverse * Pose.rotation(of: world[c])
    }
}
