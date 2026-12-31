// Galley V2 import: animation pose sampling, cross-fading, aiming and linear-blend skinning for imported animals.
// The contract for the files these read is docs/ASSETS.md.
import Foundation
#if canImport(simd)
import simd
#endif

/// One pose of a skeleton: the local transform of each joint, indexed like `ModelSkeleton`. Lengths are the model's
/// metres; rotations are unit quaternions.
public struct Pose {
    /// The local transform of one joint in its parent's space.
    public struct Joint {
        public var translation: V3
        public var rotation: simd_quatf
        public var scale: V3

        public init(translation: V3 = .zero, rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
                    scale: V3 = V3(1, 1, 1)) {
            self.translation = translation
            self.rotation = rotation
            self.scale = scale
        }
    }

    public var joints: [Joint]

    /// Zero pose of `count` joints: no translation, no rotation, unit scale.
    public init(count: Int) {
        joints = [Joint](repeating: Joint(), count: max(count, 0))
    }

    /// The skeleton's rest pose.
    public init(rest skeleton: ModelSkeleton) {
        let n = skeleton.jointCount
        joints = [Joint](repeating: Joint(), count: n)
        for j in 0..<n {
            let t = j < skeleton.restTranslation.count ? skeleton.restTranslation[j] : .zero
            let r = j < skeleton.restRotation.count ? skeleton.restRotation[j] : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            let s = j < skeleton.restScale.count ? skeleton.restScale[j] : V3(1, 1, 1)
            joints[j] = Joint(translation: Pose.finite(t, .zero), rotation: Pose.sanitized(r), scale: Pose.finite(s, V3(1, 1, 1)))
        }
    }

    public var count: Int { joints.count }

    // MARK: sampling a clip

    /// Samples `clip` at `time` seconds on top of the skeleton's rest pose. A looping clip wraps `time` into its
    /// duration; a clip that does not loop clamps it. Channels are `LINEAR` (lerp for translation and scale, slerp
    /// along the shortest arc for rotation) or `STEP` (the key at or before the time). A joint or path the clip has
    /// no channel for keeps its rest value. A nil clip, an empty clip, a duration of zero, or a time that is not a
    /// number gives the rest pose (a not-a-number time is taken as 0).
    public static func sample(clip: ModelClip?, at time: Float, rest skeleton: ModelSkeleton) -> Pose {
        var pose = Pose(rest: skeleton)
        guard let clip = clip, !clip.channels.isEmpty else { return pose }
        let duration = clip.duration.isFinite && clip.duration > 0 ? clip.duration : 0
        var t = time.isFinite ? time : 0
        if duration > 0 {
            if clip.loop {
                t -= (t / duration).rounded(.down) * duration
                if t < 0 || t >= duration { t = 0 }
            } else {
                t = clampf(t, 0, duration)
            }
        } else {
            t = 0
        }
        let n = pose.joints.count
        for ch in clip.channels {
            guard ch.joint >= 0, ch.joint < n, !ch.times.isEmpty, !ch.values.isEmpty else { continue }
            guard let v = value(of: ch, at: t) else { continue }
            switch ch.path {
            case .translation:
                pose.joints[ch.joint].translation = finite(V3(v.x, v.y, v.z), pose.joints[ch.joint].translation)
            case .scale:
                pose.joints[ch.joint].scale = finite(V3(v.x, v.y, v.z), pose.joints[ch.joint].scale)
            case .rotation:
                pose.joints[ch.joint].rotation = quaternion(v)
            }
        }
        return pose
    }

    /// One channel at `t`, as `(x, y, z, w)`: clamped before its first key and after its last, held on `STEP`, and
    /// interpolated between the two keys around `t` on `LINEAR`. Channel times are expected in ascending order; an
    /// empty or malformed channel gives nil.
    private static func value(of ch: ModelClip.Channel, at t: Float) -> SIMD4<Float>? {
        let n = min(ch.times.count, ch.values.count)
        guard n > 0 else { return nil }
        if n == 1 || t <= ch.times[0] { return finite4(ch.values[0]) }
        if t >= ch.times[n - 1] { return finite4(ch.values[n - 1]) }
        // the last key at or before t, scanning from the start: clips have a handful to a few dozen keys
        var i = 0
        while i + 1 < n && ch.times[i + 1] <= t { i += 1 }
        if ch.interpolation == .step || i + 1 >= n { return finite4(ch.values[i]) }
        let t0 = ch.times[i], t1 = ch.times[i + 1]
        let a = finite4(ch.values[i]), b = finite4(ch.values[i + 1])
        let span = t1 - t0
        let u = span > 1e-9 ? clamp01((t - t0) / span) : 0
        if ch.path == .rotation {
            let q0 = quaternion(a), q1 = quaternion(b)
            let q = simd_slerp(q0, q1, u)
            return SIMD4<Float>(q.imag.x, q.imag.y, q.imag.z, q.real)
        }
        return a + (b - a) * u
    }

    // MARK: cross-fading

    /// Cross-fades two poses: weight 0 is `a`, weight 1 is `b`, anything between is continuous (lerp for translation
    /// and scale, slerp for rotation). A weight that is not a number is 0; the weight is kept in 0...1. Joints
    /// missing from one pose take the other.
    public static func blend(_ a: Pose, _ b: Pose, weight: Float) -> Pose {
        let w = weight.isFinite ? clamp01(weight) : 0
        if w <= 0 { return a }
        if w >= 1 { return b }
        let n = max(a.joints.count, b.joints.count)
        var out = Pose(count: n)
        for j in 0..<n {
            if j >= b.joints.count {
                out.joints[j] = a.joints[j]
            } else if j >= a.joints.count {
                out.joints[j] = b.joints[j]
            } else {
                let x = a.joints[j], y = b.joints[j]
                out.joints[j] = Joint(translation: x.translation + (y.translation - x.translation) * w,
                                      rotation: sanitized(simd_slerp(x.rotation, y.rotation, w)),
                                      scale: x.scale + (y.scale - x.scale) * w)
            }
        }
        return out
    }

    // MARK: root motion

    /// The yaw about the up axis (+Y) of `q` measured against the start rotation `start`: the rotation is
    /// decomposed as yaw about +Y times the remainder (the start orientation and any pitch or roll the clip
    /// carries), so this is the yaw of `q * start⁻¹`, read off where it carries the model's forward (+Z) in the
    /// X/Z plane. Positive is a left turn (counter-clockwise seen from above, towards +X when facing +Z), the
    /// same sign as the body's yaw in `ModelCreature.facing`. A rotation that carries +Z straight up or down,
    /// or any non-finite input, gives 0.
    public static func yaw(aboutUpOf q: simd_quatf, relativeTo start: simd_quatf) -> Float {
        let d = sanitized(q * simd_conjugate(sanitized(start)))
        let f = d.act(V3(0, 0, 1))
        guard f.x.isFinite, f.y.isFinite, f.z.isFinite else { return 0 }
        let h2 = f.x * f.x + f.z * f.z
        guard h2.isFinite, h2 > 1e-12 else { return 0 }
        let y = atan2(f.x, f.z)
        return y.isFinite ? y : 0
    }

    /// Holds the `root` joint of a root-motion pose at its start values: the joint's X/Z translation goes back to
    /// `startTranslation`'s X/Z (its Y is kept, so a crouch or rise in the clip still draws) and its rotation has
    /// the yaw measured against `startRotation` removed (pitch and roll stay). The engine applies that removed
    /// yaw and X/Z travel to the body instead, so a planted foot stays on the ground. A joint index out of
    /// range leaves the pose unchanged.
    public mutating func stripRootMotion(joint: Int, startTranslation: V3, startRotation: simd_quatf) {
        guard joint >= 0, joint < joints.count else { return }
        let cur = joints[joint]
        let st = Pose.finite(startTranslation, cur.translation)
        let sy = st.x.isFinite && st.z.isFinite ? st : cur.translation
        let yaw = Pose.yaw(aboutUpOf: cur.rotation, relativeTo: startRotation)
        var t = cur.translation
        t.x = sy.x.isFinite ? sy.x : t.x
        t.z = sy.z.isFinite ? sy.z : t.z
        if !(t.x.isFinite && t.y.isFinite && t.z.isFinite) { t = cur.translation }
        joints[joint] = Joint(translation: t,
                              rotation: Pose.sanitized(simd_quatf(angle: -yaw, axis: V3(0, 1, 0)) * cur.rotation),
                              scale: cur.scale)
    }

    // MARK: matrices

    /// The local matrix of joint `j`: translation times rotation times scale. A joint out of range is the identity.
    public func localMatrix(_ j: Int) -> simd_float4x4 {
        guard j >= 0, j < joints.count else { return matrix_identity_float4x4 }
        let jt = joints[j]
        let q = Pose.sanitized(jt.rotation)
        let r = simd_float4x4(q)
        let s = Pose.finite(jt.scale, V3(1, 1, 1))
        let t = Pose.finite(jt.translation, .zero)
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4<Float>(r.columns.0.x * s.x, r.columns.0.y * s.x, r.columns.0.z * s.x, 0)
        m.columns.1 = SIMD4<Float>(r.columns.1.x * s.y, r.columns.1.y * s.y, r.columns.1.z * s.y, 0)
        m.columns.2 = SIMD4<Float>(r.columns.2.x * s.z, r.columns.2.y * s.z, r.columns.2.z * s.z, 0)
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }

    /// The world matrix of each joint: its local matrix composed down the joint tree. A parent index out of range, or
    /// a joint that is its own ancestor, leaves that joint at its own local matrix. Every joint gets one matrix,
    /// indexed like the skeleton.
    public func worldMatrices(_ skeleton: ModelSkeleton) -> [simd_float4x4] {
        let n = skeleton.jointCount
        var world = [simd_float4x4](repeating: matrix_identity_float4x4, count: n)
        var done = [Bool](repeating: false, count: n)
        func solve(_ j: Int, _ depth: Int) -> simd_float4x4 {
            if j < 0 || j >= n { return matrix_identity_float4x4 }
            if done[j] { return world[j] }
            if depth > 128 {
                world[j] = localMatrix(j)
                done[j] = true
                return world[j]
            }
            let local = localMatrix(j)
            let p = j < skeleton.parents.count ? skeleton.parents[j] : -1
            let w = (p >= 0 && p < n && p != j) ? solve(p, depth + 1) * local : local
            world[j] = w
            done[j] = true
            return w
        }
        for j in 0..<n { _ = solve(j, 0) }
        return world
    }

    // MARK: aiming

    /// The rest world matrices of a skeleton, used to know which way a joint faces at rest.
    private static func restWorld(_ skeleton: ModelSkeleton) -> [simd_float4x4] {
        Pose(rest: skeleton).worldMatrices(skeleton)
    }

    /// The world position of a named joint in this pose, or nil when the skeleton has no such joint.
    public func worldPosition(ofJoint name: String, skeleton: ModelSkeleton) -> V3? {
        guard let j = skeleton.index(of: name), j >= 0, j < skeleton.jointCount, j < joints.count else { return nil }
        let world = worldMatrices(skeleton)
        let p = j < skeleton.parents.count ? skeleton.parents[j] : -1
        let parent = (p >= 0 && p < world.count && p != j) ? world[p] : matrix_identity_float4x4
        return Pose.point(parent, joints[j].translation)
    }

    /// The direction in model space the named joint faces in this pose: the model's forward (+Z) carried by the
    /// joint's world rotation, measured against the skeleton's rest orientation. Nil when the joint is missing.
    public func forward(ofJoint name: String, skeleton: ModelSkeleton) -> V3? {
        guard let j = skeleton.index(of: name), j >= 0, j < skeleton.jointCount, j < joints.count else { return nil }
        let world = worldMatrices(skeleton)
        let rest = Pose.restWorld(skeleton)
        let z = V3(0, 0, 1)
        let restRot = Pose.rotation(of: rest[j])
        let localForward = simd_conjugate(restRot).act(z)
        let nowRot = Pose.rotation(of: world[j])
        return norm(nowRot.act(localForward), z)
    }

    /// Rotates one joint so that what it faces in model space (the model's +Z carried by its world rotation) turns
    /// towards the world point `target`, about the joint's own origin. `weight` (0...1) scales how far of the turn is
    /// taken and `limit` caps the angle in radians; the turn is kept in the joint's parent's space, so the joint keeps
    /// its own rest orientation and its parent's motion. A not-a-number or non-positive weight or limit, a target or
    /// skeleton without the joint, and a target at the joint itself all leave the pose unchanged. The way round
    /// changes at once when a target passes behind the joint: a head that follows something uses `turnHead`.
    public mutating func aim(joint name: String, at target: V3, weight: Float, limit: Float, skeleton: ModelSkeleton) {
        guard target.x.isFinite, target.y.isFinite, target.z.isFinite else { return }
        let w = weight.isFinite ? clamp01(weight) : 0
        let lim = limit.isFinite && limit > 0 ? limit : 0
        guard w > 0, lim > 0 else { return }
        guard let j = skeleton.index(of: name), j >= 0, j < skeleton.jointCount, j < joints.count else { return }

        let world = worldMatrices(skeleton)
        let p = j < skeleton.parents.count ? skeleton.parents[j] : -1
        let parent = (p >= 0 && p < world.count && p != j) ? world[p] : matrix_identity_float4x4
        let jointW = Pose.point(parent, joints[j].translation)
        let toTarget = target - jointW
        let dist = simd_length(toTarget)
        guard dist.isFinite, dist > 1e-6 else { return }

        // target direction in the parent's space
        let parentRot = Pose.rotation(of: parent)
        let targetLocal = norm(simd_conjugate(parentRot).act(toTarget), V3(0, 0, 1))

        // where the joint faces now, in the parent's space: its rest model-forward carried by its local rotation
        let rest = Pose.restWorld(skeleton)
        let restRot = Pose.rotation(of: rest[j])
        let localForward = simd_conjugate(restRot).act(V3(0, 0, 1))
        let facingLocal = joints[j].rotation.act(localForward)
        let a = norm(facingLocal, V3(0, 0, 1))
        let b = targetLocal
        let d = clampf(simd_dot(a, b), -1, 1)
        let full = acos(d)
        guard full.isFinite, full > 1e-4 else { return }
        let angle = min(full, lim) * w
        guard angle > 1e-5 else { return }
        var axis = simd_cross(a, b)
        if simd_length_squared(axis) < 1e-10 {
            // opposite directions: any axis square to a turns it
            let alt = abs(a.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
            axis = simd_cross(a, alt)
        }
        let q = simd_quatf(angle: angle, axis: norm(axis, V3(1, 0, 0)))
        joints[j].rotation = Pose.sanitized(simd_normalize(q * joints[j].rotation))
    }

    /// Aims the head at a point in model space, sharing the turn between `neck` and `head` as `turnHead` does, and
    /// only as far round as `lookAngles` allows.
    public mutating func aimHead(at target: V3, weight: Float = 1, limit: Float = 0.7, skeleton: ModelSkeleton) {
        guard let from = worldPosition(ofJoint: "head", skeleton: skeleton) else { return }
        let to = Pose.lookAngles(toward: target - from)
        turnHead(yaw: to.x, pitch: to.y, weight: weight * to.z, limit: limit, skeleton: skeleton)
    }

    /// The way a head looks along `d` (model space): x its yaw (positive to +X) and y its pitch (positive up), held
    /// within `reach` radians of straight ahead, and z how far the look is worth taking, 0...1. A target past the
    /// side is held at that side, and let go as it passes behind. Every step of this is gradual: no direction, also
    /// straight behind, above or below, is next to one with a very different look.
    public static func lookAngles(toward d: V3, reach: SIMD2<Float> = SIMD2(1.25, 0.75)) -> V3 {
        let len = simd_length(d)
        guard len.isFinite, len > 1e-6 else { return .zero }
        let flat = (d.x * d.x + d.z * d.z).squareRoot() / len
        let yaw = flat > 1e-6 ? atan2(d.x, d.z) : 0
        let side = min(reach.x, 1.8)
        // straight above or below there is no side to turn to
        let level = smooth(0.1, 0.4, flat)
        let ahead = 1 - smooth(side + 0.6, side + 1.2, abs(yaw))
        let heed = lerp(1, ahead, level)
        return V3(clampf(yaw, -side, side) * ahead * level,
                  clampf(asin(clampf(d.y / len, -1, 1)), -reach.y, reach.y) * heed, heed)
    }

    /// Turns the head from where the pose has it towards facing `yaw` and `pitch` (model space, as `lookAngles` gives
    /// them) with its crown up, `weight` of the way there. The neck leads with up to 55% of `limit` radians, the head
    /// takes the rest, up to `limit`. A skeleton without a neck turns the head alone.
    public mutating func turnHead(yaw: Float, pitch: Float, weight: Float, limit: Float, skeleton: ModelSkeleton) {
        let w = weight.isFinite ? clamp01(weight) : 0
        let lim = limit.isFinite && limit > 0 ? limit : 0
        guard yaw.isFinite, pitch.isFinite, w > 0, lim > 0, let head = skeleton.index(of: "head"),
              head >= 0, head < skeleton.jointCount, head < joints.count else { return }
        let world = worldMatrices(skeleton)
        let now = Pose.rotation(of: world[head]) * simd_conjugate(Pose.rotation(of: Pose.restWorld(skeleton)[head]))
        let want = simd_quatf(angle: yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: -pitch, axis: V3(1, 0, 0))
        var q = want * simd_conjugate(now)
        if q.real < 0 { q = simd_quatf(vector: -q.vector) }
        let s = simd_length(q.imag)
        guard s.isFinite, s > 1e-5 else { return }
        let full = 2 * atan2(s, q.real)
        // Half way round, both ways there are as short. No look asks for it
        // from a posture that is near it, so let it fade out before that.
        var turn = full * w * (1 - smooth(2.7, 3.1, full))
        let axis = q.imag / s
        func bend(_ j: Int, _ angle: Float) {
            let p = j < skeleton.parents.count ? skeleton.parents[j] : -1
            let parent = p >= 0 && p < world.count && p != j ? Pose.rotation(of: world[p]) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            let about = simd_conjugate(parent).act(axis)
            joints[j].rotation = Pose.sanitized(simd_quatf(angle: angle, axis: about) * joints[j].rotation)
        }
        if let neck = skeleton.index(of: "neck"), neck >= 0, neck < skeleton.jointCount, neck < joints.count {
            let part = lim * 0.55 * tanh(turn / (lim * 0.55))
            bend(neck, part)
            turn -= part
        }
        // the neck turned about the same axis, so the head's own share is the same from either parent
        bend(head, min(turn, lim))
    }

    // MARK: helpers

    /// `m` applied to the point `p`.
    @inline(__always)
    public static func point(_ m: simd_float4x4, _ p: V3) -> V3 {
        let c = m.columns
        return V3(c.0.x * p.x + c.1.x * p.y + c.2.x * p.z + c.3.x,
                  c.0.y * p.x + c.1.y * p.y + c.2.y * p.z + c.3.y,
                  c.0.z * p.x + c.1.z * p.y + c.2.z * p.z + c.3.z)
    }

    /// `m` applied to the direction `v`.
    @inline(__always)
    public static func direction(_ m: simd_float4x4, _ v: V3) -> V3 {
        let c = m.columns
        return V3(c.0.x * v.x + c.1.x * v.y + c.2.x * v.z,
                  c.0.y * v.x + c.1.y * v.y + c.2.y * v.z,
                  c.0.z * v.x + c.1.z * v.y + c.2.z * v.z)
    }

    /// The rotation part of a matrix, its columns normalised. A degenerate column falls back to the axis it names.
    public static func rotation(of m: simd_float4x4) -> simd_quatf {
        let c = m.columns
        let x = norm(V3(c.0.x, c.0.y, c.0.z), V3(1, 0, 0))
        let y = norm(V3(c.1.x, c.1.y, c.1.z), V3(0, 1, 0))
        let z = norm(V3(c.2.x, c.2.y, c.2.z), V3(0, 0, 1))
        return sanitized(simd_quatf(simd_float3x3(columns: (x, y, z))))
    }

    private static func finite(_ v: V3, _ fallback: V3) -> V3 {
        V3(v.x.isFinite ? v.x : fallback.x, v.y.isFinite ? v.y : fallback.y, v.z.isFinite ? v.z : fallback.z)
    }

    private static func finite4(_ v: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4<Float>(v.x.isFinite ? v.x : 0, v.y.isFinite ? v.y : 0, v.z.isFinite ? v.z : 0, v.w.isFinite ? v.w : 0)
    }

    /// A unit quaternion from a stored `(x, y, z, w)`; a zero or malformed one is the identity.
    private static func quaternion(_ v: SIMD4<Float>) -> simd_quatf {
        let f = finite4(v)
        let len = (f.x * f.x + f.y * f.y + f.z * f.z + f.w * f.w).squareRoot()
        guard len.isFinite, len > 1e-8 else { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
        return simd_quatf(ix: f.x / len, iy: f.y / len, iz: f.z / len, r: f.w / len)
    }

    private static func sanitized(_ q: simd_quatf) -> simd_quatf {
        let len = (q.imag.x * q.imag.x + q.imag.y * q.imag.y + q.imag.z * q.imag.z + q.real * q.real).squareRoot()
        guard len.isFinite, len > 1e-8 else { return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
        if abs(len - 1) < 1e-6 { return q }
        return simd_quatf(ix: q.imag.x / len, iy: q.imag.y / len, iz: q.imag.z / len, r: q.real / len)
    }
}

/// Linear-blend skinning: the matrix each joint moves its vertices by, and the skinned positions and normals of a
/// mesh with up to four weights a vertex.
public enum Skinning {
    /// The matrix of each joint: its world matrix times its inverse bind matrix. A skeleton with no inverse bind
    /// for a joint gives that joint the identity.
    public static func matrices(pose: Pose, skeleton: ModelSkeleton) -> [simd_float4x4] {
        let world = pose.worldMatrices(skeleton)
        let n = min(world.count, skeleton.inverseBind.count)
        var out = [simd_float4x4](repeating: matrix_identity_float4x4, count: max(world.count, skeleton.inverseBind.count))
        for j in 0..<n { out[j] = world[j] * skeleton.inverseBind[j] }
        return out
    }

    /// Linear-blend skins `mesh` into `positions` and `normals` (in the model's own space, the rest pose's space).
    /// A vertex follows up to four joints with its stored weights; the weights are clamped to 0...1 and normalised,
    /// and a vertex whose weights are all zero (or name no valid joint) keeps its bind position. Normals are
    /// rotated by the weighted joint matrices and normalised. A mesh with no skin is copied through unchanged. The
    /// output arrays are replaced, keeping their capacity.
    public static func apply(_ mesh: ModelMesh, matrices: [simd_float4x4], positions: inout [V3], normals: inout [V3]) {
        let n = mesh.positions.count
        positions.removeAll(keepingCapacity: true)
        normals.removeAll(keepingCapacity: true)
        positions.reserveCapacity(n)
        normals.reserveCapacity(n)
        guard let joints = mesh.joints, let weights = mesh.weights, !matrices.isEmpty,
              joints.count >= n, weights.count >= n else {
            positions.append(contentsOf: mesh.positions)
            normals.append(contentsOf: mesh.normals)
            if normals.count < n { normals.append(contentsOf: [V3](repeating: V3(0, 1, 0), count: n - normals.count)) }
            return
        }
        let jc = matrices.count
        let hasNormals = mesh.normals.count >= n
        for i in 0..<n {
            let p = mesh.positions[i]
            let jj = joints[i]
            let ww = weights[i]
            // four influences, each finite and positive
            let w0 = ww.x.isFinite && ww.x > 0 ? ww.x : 0
            let w1 = ww.y.isFinite && ww.y > 0 ? ww.y : 0
            let w2 = ww.z.isFinite && ww.z > 0 ? ww.z : 0
            let w3 = ww.w.isFinite && ww.w > 0 ? ww.w : 0
            let sum = w0 + w1 + w2 + w3
            if !(sum > 1e-8) {
                positions.append(p)
                normals.append(hasNormals ? mesh.normals[i] : V3(0, 1, 0))
                continue
            }
            let k = 1 / sum
            let j0 = Int(jj.x), j1 = Int(jj.y), j2 = Int(jj.z), j3 = Int(jj.w)
            var pos = V3.zero
            var nrm = V3.zero
            let nrm0 = hasNormals ? mesh.normals[i] : V3(0, 1, 0)
            func accumulate(_ j: Int, _ w: Float) {
                guard w > 0, j >= 0, j < jc else { return }
                let m = matrices[j]
                pos += Pose.point(m, p) * w
                nrm += Pose.direction(m, nrm0) * w
            }
            accumulate(j0, w0 * k)
            accumulate(j1, w1 * k)
            accumulate(j2, w2 * k)
            accumulate(j3, w3 * k)
            if !(pos.x.isFinite && pos.y.isFinite && pos.z.isFinite) { pos = p }
            let nn = norm(nrm, V3(0, 1, 0))
            positions.append(pos)
            normals.append(nn.x.isFinite && nn.y.isFinite && nn.z.isFinite ? nn : V3(0, 1, 0))
        }
    }
}
