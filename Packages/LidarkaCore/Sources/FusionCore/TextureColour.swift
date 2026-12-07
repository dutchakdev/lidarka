import Foundation
import MeshCore

/// What the colour step (`TextureAtlas.harmonize`) did: the keyframes' gains and how much the
/// colour steps between keyframes shrank (the finalize's `ql_finalize` fields, `lidarka-replay`'s
/// `colour:` line). Colour differences are in levels (0…255), mean over the three channels.
public struct TextureColourStats: Equatable, Sendable {
    /// Keyframes the bake decoded, and those whose gain the overlaps decided (the rest keep 1).
    public var keyframes = 0
    public var solvedKeyframes = 0
    /// Triangles several baked keyframes see strictly that were sampled, their colour samples (one per
    /// keyframe and triangle) and the samples the robust solve gave no weight (highlights, misses).
    public var samples = 0
    public var observations = 0
    public var outliers = 0
    /// The smallest and the largest gain of any keyframe and channel, and how many hit the clamp.
    public var minGain: Float = 1
    public var maxGain: Float = 1
    public var clampedGains = 0
    /// Too few overlaps to solve: every gain is 1.
    public var identity = true
    /// Mean |difference| between two keyframes' colours of the same triangle: as decoded, with the gains.
    public var overlapBefore: Double = 0
    public var overlapAfter: Double = 0
    /// Mesh edges where charts of two keyframes meet, and the mean |difference| across them: as baked,
    /// with the gains, and in the finished atlas (gains, chart offsets and levelling).
    public var seamEdges = 0
    public var seamBefore: Double = 0
    public var seamGains: Double = 0
    /// …with the gains and the charts' offsets (before the local levelling).
    public var seamCharts: Double = 0
    public var seamAfter: Double = 0
    /// Chart vertices the levelling moved.
    public var levelledVertices = 0

    public init() {}
}

/// The bake's colour samples: triangles that two or more used keyframes see strictly, and where in each
/// keyframe they are. The plan chooses them, `TextureAtlas.bake` samples them from the picture it has
/// decoded anyway, `TextureAtlas.harmonize` solves the gains from them.
struct TextureColourProbes: Sendable {
    /// Per keyframe (the plan's index), its probes: `start[k]..<start[k + 1]`.
    var start: [Int32] = [0]
    /// Per probe: the sampled triangle's number (0..<`samples`), its corners in the keyframe's
    /// full-resolution pixels (continuous: 0 is the left edge of the first pixel), the mean colour the
    /// bake read (x < 0: none, or clipped).
    var sample: [Int32] = []
    var corners: [SIMD2<Float>] = []
    var colour: [SIMD3<Float>] = []
    var samples = 0
    /// Per keyframe: the bake has copied its charts.
    var baked: [Bool] = []

    init() {}

    init(keyframes: Int) {
        start = [Int32](repeating: 0, count: keyframes + 1)
        baked = [Bool](repeating: false, count: keyframes)
    }

    static let none = SIMD3<Float>(repeating: -1)
}

extension TextureAtlas {
    // MARK: Colour: probes (plan) and samples (bake)

    /// Sampled triangles at most, and keyframes per triangle at most (the best seen).
    static let maxColourSamples = 10_000
    static let maxColourViews = 6

    /// The plan's colour probes: of the triangles that two or more used keyframes see strictly, at most
    /// `maxColourSamples`, evenly through the mesh, each with its `maxColourViews` best views.
    static func colourProbes(
        mesh: TriangleMesh, keyframes: [TextureKeyframe], viewers: [RigidTransform], used: [Bool],
        candidateStart: [Int32], candidateKeyframe: [Int32], candidateScore: [Float], candidateStrict: [Bool]
    ) -> TextureColourProbes {
        var probes = TextureColourProbes(keyframes: keyframes.count)
        let triangleCount = mesh.triangleCount
        var eligible: [Int32] = []
        for t in 0..<triangleCount {
            var views = 0
            for slot in Int(candidateStart[t])..<Int(candidateStart[t + 1])
            where candidateStrict[slot] && used[Int(candidateKeyframe[slot])] {
                views += 1
            }
            if views >= 2 { eligible.append(Int32(t)) }
        }
        guard !eligible.isEmpty else { return probes }
        let step = max(1, (eligible.count + maxColourSamples - 1) / maxColourSamples)
        // Per sample, its best views (keyframe, score), then rows per keyframe.
        var chosen: [(sample: Int32, triangle: Int32, keyframe: Int32)] = []
        chosen.reserveCapacity(min(eligible.count, maxColourSamples) * 3)
        var views: [(keyframe: Int32, score: Float)] = []
        var samples: Int32 = 0
        for index in Swift.stride(from: 0, to: eligible.count, by: step) {
            let t = Int(eligible[index])
            views.removeAll(keepingCapacity: true)
            for slot in Int(candidateStart[t])..<Int(candidateStart[t + 1])
            where candidateStrict[slot] && used[Int(candidateKeyframe[slot])] {
                views.append((candidateKeyframe[slot], candidateScore[slot]))
            }
            views.sort { ($0.score, -$0.keyframe) > ($1.score, -$1.keyframe) }
            for view in views.prefix(maxColourViews) { chosen.append((samples, Int32(t), view.keyframe)) }
            samples += 1
        }
        probes.samples = Int(samples)
        for probe in chosen { probes.start[Int(probe.keyframe) + 1] += 1 }
        for k in 0..<keyframes.count { probes.start[k + 1] += probes.start[k] }
        let count = Int(probes.start[keyframes.count])
        probes.sample = [Int32](repeating: 0, count: count)
        probes.corners = [SIMD2<Float>](repeating: .zero, count: count * 3)
        probes.colour = [SIMD3<Float>](repeating: TextureColourProbes.none, count: count)
        var cursor = Array(probes.start.dropLast())
        for probe in chosen {
            let k = Int(probe.keyframe)
            let slot = Int(cursor[k])
            cursor[k] += 1
            probes.sample[slot] = probe.sample
            for corner in 0..<3 {
                let position = mesh.positions[Int(mesh.indices[Int(probe.triangle) * 3 + corner])]
                probes.corners[slot * 3 + corner] = pixel(of: position, in: keyframes[k], worldToCamera: viewers[k]) + 0.5
            }
        }
        return probes
    }

    /// The bake's part: the mean colour of each probe of `keyframe` in its picture (four points inside
    /// the triangle). Clipped (a channel ≥ 250) or nearly black (< 6) samples say nothing about gain.
    static func sampleColours(_ probes: inout TextureColourProbes, keyframe: Int, image: RGBAImage, ratio: Float) {
        guard keyframe >= 0, keyframe < probes.baked.count else { return }
        probes.baked[keyframe] = true
        for p in Int(probes.start[keyframe])..<Int(probes.start[keyframe + 1]) {
            let a = probes.corners[p * 3], b = probes.corners[p * 3 + 1], c = probes.corners[p * 3 + 2]
            let centre = (a + b + c) / 3
            var sum = SIMD3<Float>.zero
            var brightest: Float = 0
            @inline(__always) func add(_ point: SIMD2<Float>) {
                let value = image.sample(x: point.x * ratio - 0.5, y: point.y * ratio - 0.5)
                sum += value
                brightest = max(brightest, value.max())
            }
            add(centre)
            add((centre + a) / 2)
            add((centre + b) / 2)
            add((centre + c) / 2)
            let mean = sum / 4
            probes.colour[p] = brightest >= 250 || mean.min() < 6 ? TextureColourProbes.none : mean
        }
    }

    // MARK: Colour: harmonize

    /// The colour step, after the bake and before `fill`: keyframes were taken at different exposures
    /// and white balances (and the camera tone-maps each picture by its content), so charts of different
    /// keyframes meet in steps.
    ///
    /// 1. **Gains.** One gain per keyframe and channel from the colour samples: in log space every
    ///    sampled triangle has one true colour, and every keyframe sees it times its gain. Regularised
    ///    least squares (gain 1 when the overlaps say little; the gains' geometric mean is 1), robust
    ///    (reweighted 4 times: a highlight or a missed occluder in one keyframe loses its weight),
    ///    clamped to ½…2 and to ±25 % between channels. Too few overlaps: every gain stays 1.
    /// 2. **Chart offsets.** Both sides of every seam are sampled along the edge (with the gains). One
    ///    offset per chart and channel makes the steps across all its seams as small as possible
    ///    (least squares over the charts' graph, pulled weakly to 0): what one gain per keyframe leaves,
    ///    as the camera brightened one part of a picture more than another.
    /// 3. **Seam levelling.** What is left of each step moves each side's vertices halfway to the other,
    ///    fading over `levelRings` rings of vertices into the chart: a smooth offset. No pixel of one
    ///    keyframe is blended into another's, so detail stays sharp and misaligned keyframes do not ghost.
    /// 4. **Texels.** Each chart's texels times its keyframe's gain plus its offset; near seams the
    ///    levelling, interpolated across each triangle (and into the chart's gutter), is added.
    ///
    /// Runs once (`fill` runs it first if it has not run); nothing without `Options.harmonizesColour`.
    public static func harmonize(_ plan: inout TextureAtlasPlan, atlas: inout RGBAImage) {
        guard !plan.isHarmonized, !plan.isFilled else { return }
        plan.isHarmonized = true
        guard plan.harmonizesColour, !plan.charts.isEmpty, let uvs = plan.mesh.uvs, atlas.width == plan.atlasSize,
              atlas.height == plan.atlasSize
        else { return }
        var stats = TextureColourStats()
        let probes = plan.colourProbes
        stats.keyframes = probes.baked.filter { $0 }.count
        let gains = solveGains(probes, stats: &stats)
        plan.keyframeGains = gains
        plan.colourProbes.colour = []
        plan.colourProbes.corners = []
        plan.colourProbes.sample = []

        let mesh = plan.mesh
        let seams = seamEdges(plan, baked: probes.baked)
        stats.seamEdges = seams.count
        let chartGain = plan.charts.map { gains[$0.keyframe] }
        let side = Float(atlas.width)
        func samples(_ atlas: RGBAImage) -> [SIMD3<Float>] {
            var colours = [SIMD3<Float>](repeating: .zero, count: seams.count * seamSamples * 2)
            for (i, seam) in seams.enumerated() {
                for s in 0..<seamSamples {
                    let f = (Float(s) + 0.5) / Float(seamSamples)
                    colours[(i * seamSamples + s) * 2] = seamColour(atlas, uvs[Int(seam.a1)] * (1 - f) + uvs[Int(seam.b1)] * f, side: side)
                    colours[(i * seamSamples + s) * 2 + 1] = seamColour(atlas, uvs[Int(seam.a2)] * (1 - f) + uvs[Int(seam.b2)] * f, side: side)
                }
            }
            return colours
        }
        /// The mean |step| across the seams, weighted by length, with the given correction per chart.
        func seamError(_ colours: [SIMD3<Float>], _ correct: (Int, SIMD3<Float>) -> SIMD3<Float>) -> Double {
            var sum: Double = 0, total: Double = 0
            for (i, seam) in seams.enumerated() {
                let weight = Double(seam.length) / Double(seamSamples)
                for s in 0..<seamSamples {
                    let c1 = correct(Int(seam.chart1), colours[(i * seamSamples + s) * 2])
                    let c2 = correct(Int(seam.chart2), colours[(i * seamSamples + s) * 2 + 1])
                    sum += weight * Double(absolute(c1 - c2).sum() / 3)
                    total += weight
                }
            }
            return total > 0 ? sum / total : 0
        }
        let raw = samples(atlas)
        stats.seamBefore = seamError(raw) { $1 }
        stats.seamGains = seamError(raw) { chartGain[$0] * $1 }

        // One offset per chart, then the levelling's targets at the seam vertices.
        let chartOffset = chartOffsets(seams, raw: raw, chartGain: chartGain, charts: plan.charts.count)
        stats.seamCharts = seamError(raw) { chartGain[$0] * $1 + chartOffset[$0] }
        var offsetSum = [SIMD3<Float>](repeating: .zero, count: mesh.vertexCount)
        var offsetWeight = [Float](repeating: 0, count: mesh.vertexCount)
        for (i, seam) in seams.enumerated() {
            let c1 = Int(seam.chart1), c2 = Int(seam.chart2)
            for s in 0..<seamSamples {
                let f = (Float(s) + 0.5) / Float(seamSamples)
                let raw1 = raw[(i * seamSamples + s) * 2], raw2 = raw[(i * seamSamples + s) * 2 + 1]
                guard let (step, w) = seamStep(raw1, raw2, chartGain[c1], chartGain[c2], chartOffset[c1], chartOffset[c2]) else { continue }
                let half = step / 2 * w
                offsetSum[Int(seam.a1)] += half * (1 - f)
                offsetWeight[Int(seam.a1)] += w * (1 - f)
                offsetSum[Int(seam.b1)] += half * f
                offsetWeight[Int(seam.b1)] += w * f
                offsetSum[Int(seam.a2)] -= half * (1 - f)
                offsetWeight[Int(seam.a2)] += w * (1 - f)
                offsetSum[Int(seam.b2)] -= half * f
                offsetWeight[Int(seam.b2)] += w * f
            }
        }

        // The offsets: at the seams, then fading into the charts.
        let offsets = levelOffsets(mesh: mesh, sums: offsetSum, weights: offsetWeight)
        stats.levelledVertices = offsets.reduce(0) { $0 + (absolute($1).max() > 0.25 ? 1 : 0) }

        // The texels.
        applyColour(plan, atlas: &atlas, chartGain: chartGain, chartOffset: chartOffset, baked: probes.baked, offsets: offsets)
        stats.seamAfter = seamError(samples(atlas)) { $1 }
        plan.colour = stats
    }

    /// The step across a seam sample, `side 2 − side 1`, with gains and offsets, and its weight; nil when it
    /// is no evidence of light: clipped texels hide how bright the surface was, and a step bigger than
    /// `maxSeamStep` is the picture (detail the keyframes do not agree on). Bigger steps weigh less.
    @inline(__always)
    static func seamStep(
        _ raw1: SIMD3<Float>, _ raw2: SIMD3<Float>, _ g1: SIMD3<Float>, _ g2: SIMD3<Float>, _ o1: SIMD3<Float>, _ o2: SIMD3<Float>
    ) -> (step: SIMD3<Float>, weight: Float)? {
        guard raw1.max() < 250, raw2.max() < 250 else { return nil }
        let step = (raw2 * g2 + o2) - (raw1 * g1 + o1)
        let size = absolute(step).max()
        guard size <= maxSeamStep else { return nil }
        return (step, 1 / (1 + (size / seamStepScale) * (size / seamStepScale)))
    }

    // MARK: Chart offsets

    /// The pull of a chart's offset to 0, as a share of its seams' weight.
    static let chartOffsetPrior: Double = 0.05
    /// The largest offset a chart gets, levels.
    static let maxChartOffset: Float = 96

    /// One offset per chart and channel: least squares of the steps across every seam sample (weighted
    /// by length and `seamStep`), plus a weak pull to 0; conjugate gradients over the charts' graph.
    static func chartOffsets(_ seams: [SeamEdge], raw: [SIMD3<Float>], chartGain: [SIMD3<Float>], charts: Int) -> [SIMD3<Float>] {
        var offsets = [SIMD3<Float>](repeating: .zero, count: charts)
        // Per pair of charts (lower first): the total weight and the weighted sum of steps (higher − lower).
        var pairs: [Int64: (weight: Double, sum: SIMD3<Double>)] = [:]
        for (i, seam) in seams.enumerated() {
            let c1 = Int(seam.chart1), c2 = Int(seam.chart2)
            for s in 0..<seamSamples {
                let raw1 = raw[(i * seamSamples + s) * 2], raw2 = raw[(i * seamSamples + s) * 2 + 1]
                guard let (step, w) = seamStep(raw1, raw2, chartGain[c1], chartGain[c2], .zero, .zero) else { continue }
                let weight = Double(w) * Double(seam.length) / Double(seamSamples)
                let key = Int64(min(c1, c2)) << 32 | Int64(max(c1, c2))
                let signed = SIMD3<Double>(Double(step.x), Double(step.y), Double(step.z)) * (c1 < c2 ? 1 : -1)
                var pair = pairs[key] ?? (0, .zero)
                pair.weight += weight
                pair.sum += weight * signed
                pairs[key] = pair
            }
        }
        guard !pairs.isEmpty else { return offsets }
        // (L + R) o = b: o_low − o_high ≈ step (high − low), so b_low += sum, b_high −= sum.
        var diagonal = [Double](repeating: 0, count: charts)
        var rhs = [SIMD3<Double>](repeating: .zero, count: charts)
        var rows = [Int32](repeating: 0, count: charts + 1)
        for (key, pair) in pairs {
            let a = Int(key >> 32), b = Int(key & 0xFFFF_FFFF)
            diagonal[a] += pair.weight
            diagonal[b] += pair.weight
            rhs[a] += pair.sum
            rhs[b] -= pair.sum
            rows[a + 1] += 1
            rows[b + 1] += 1
        }
        for c in 0..<charts { rows[c + 1] += rows[c] }
        var column = [Int32](repeating: 0, count: Int(rows[charts]))
        var value = [Double](repeating: 0, count: Int(rows[charts]))
        var cursor = Array(rows.dropLast())
        for (key, pair) in pairs {
            let a = Int(key >> 32), b = Int(key & 0xFFFF_FFFF)
            column[Int(cursor[a])] = Int32(b)
            value[Int(cursor[a])] = -pair.weight
            cursor[a] += 1
            column[Int(cursor[b])] = Int32(a)
            value[Int(cursor[b])] = -pair.weight
            cursor[b] += 1
        }
        let smallest = diagonal.filter { $0 > 0 }.min() ?? 1
        for c in 0..<charts { diagonal[c] += chartOffsetPrior * diagonal[c] + 1e-3 * smallest }
        func multiply(_ x: [SIMD3<Double>]) -> [SIMD3<Double>] {
            (0..<charts).map { c in
                var y = diagonal[c] * x[c]
                for i in Int(rows[c])..<Int(rows[c + 1]) { y += value[i] * x[Int(column[i])] }
                return y
            }
        }
        func dotLanes(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> SIMD3<Double> {
            var sum = SIMD3<Double>.zero
            for i in a.indices { sum += a[i] * b[i] }
            return sum
        }
        func ratio(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(b.x > 0 ? a.x / b.x : 0, b.y > 0 ? a.y / b.y : 0, b.z > 0 ? a.z / b.z : 0)
        }
        // Conjugate gradients, Jacobi-preconditioned; each channel its own system (the same matrix).
        var x = [SIMD3<Double>](repeating: .zero, count: charts)
        var r = rhs
        var z = (0..<charts).map { r[$0] / diagonal[$0] }
        var p = z
        var rz = dotLanes(r, z)
        let target = dotLanes(rhs, rhs) * 1e-10
        for _ in 0..<300 {
            let q = multiply(p)
            let alpha = ratio(rz, dotLanes(p, q))
            for i in 0..<charts {
                x[i] += alpha * p[i]
                r[i] -= alpha * q[i]
            }
            let rr = dotLanes(r, r)
            if rr.x <= target.x, rr.y <= target.y, rr.z <= target.z { break }
            for i in 0..<charts { z[i] = r[i] / diagonal[i] }
            let next = dotLanes(r, z)
            let beta = ratio(next, rz)
            rz = next
            for i in 0..<charts { p[i] = z[i] + beta * p[i] }
        }
        let limit = SIMD3<Float>(repeating: maxChartOffset)
        for c in 0..<charts {
            let value = SIMD3<Float>(Float(x[c].x), Float(x[c].y), Float(x[c].z))
            guard value.x.isFinite, value.y.isFinite, value.z.isFinite else { return [SIMD3<Float>](repeating: .zero, count: charts) }
            offsets[c] = pointwiseMin(pointwiseMax(value, -limit), limit)
        }
        return offsets
    }

    // MARK: Gains

    /// The regularisation: a keyframe's log gain is pulled to 0 as strongly as this many samples would.
    static let gainPrior: Double = 8
    static let maxLogGain: Float = logf(2)
    static let maxLogTint: Float = logf(1.25)
    /// Fewer usable samples than this (triangles seen by two or more keyframes): no solve.
    static let minGainSamples = 16

    /// Per keyframe (the plan's index): its gain per channel; 1 where nothing decided it.
    static func solveGains(_ probes: TextureColourProbes, stats: inout TextureColourStats) -> [SIMD3<Float>] {
        let keyframeCount = probes.baked.count
        var gains = [SIMD3<Float>](repeating: SIMD3(repeating: 1), count: keyframeCount)
        // The samples' valid observations, grouped by sample.
        var rows = [Int32](repeating: 0, count: probes.samples + 1)
        for k in 0..<keyframeCount where probes.baked[k] {
            for p in Int(probes.start[k])..<Int(probes.start[k + 1]) where probes.colour[p].x >= 0 {
                rows[Int(probes.sample[p]) + 1] += 1
            }
        }
        for s in 0..<probes.samples { rows[s + 1] += rows[s] }
        let total = Int(rows[probes.samples])
        var keyframeOf = [Int32](repeating: 0, count: total)
        var colourOf = [SIMD3<Float>](repeating: .zero, count: total)
        var cursor = Array(rows.dropLast())
        for k in 0..<keyframeCount where probes.baked[k] {
            for p in Int(probes.start[k])..<Int(probes.start[k + 1]) where probes.colour[p].x >= 0 {
                let s = Int(probes.sample[p])
                keyframeOf[Int(cursor[s])] = Int32(k)
                colourOf[Int(cursor[s])] = probes.colour[p]
                cursor[s] += 1
            }
        }
        // Usable samples: two or more views. Their keyframes, numbered compactly.
        var usable: [Int] = []
        var index = [Int](repeating: -1, count: keyframeCount)
        var keyframes: [Int] = []
        for s in 0..<probes.samples where rows[s + 1] - rows[s] >= 2 {
            usable.append(s)
            for o in Int(rows[s])..<Int(rows[s + 1]) where index[Int(keyframeOf[o])] < 0 {
                index[Int(keyframeOf[o])] = keyframes.count
                keyframes.append(Int(keyframeOf[o]))
            }
        }
        stats.samples = usable.count
        stats.observations = usable.reduce(0) { $0 + Int(rows[$1 + 1] - rows[$1]) }
        func overlap(_ gain: (Int) -> SIMD3<Float>) -> Double {
            var sum: Double = 0, pairs = 0
            for s in usable {
                let range = Int(rows[s])..<Int(rows[s + 1])
                for i in range {
                    for j in range where j > i {
                        let a = colourOf[i] * gain(Int(keyframeOf[i])), b = colourOf[j] * gain(Int(keyframeOf[j]))
                        sum += Double(absolute(a - b).sum() / 3)
                        pairs += 1
                    }
                }
            }
            return pairs > 0 ? sum / Double(pairs) : 0
        }
        stats.overlapBefore = overlap { _ in SIMD3(repeating: 1) }
        stats.overlapAfter = stats.overlapBefore
        let n = keyframes.count
        guard n >= 2, usable.count >= minGainSamples else { return gains }

        let logs = colourOf.map { SIMD3<Double>(log(Double($0.x)), log(Double($0.y)), log(Double($0.z))) }
        var weight = [Double](repeating: 1, count: total)
        var x = [SIMD3<Double>](repeating: .zero, count: n)
        var residual = [Double](repeating: 0, count: total)
        for iteration in 0..<4 {
            // Normal equations of Σ w (x_k + l − a_s)², a_s eliminated per sample, + prior Σ x².
            var matrix = [Double](repeating: 0, count: n * n)
            var rhs = [SIMD3<Double>](repeating: .zero, count: n)
            for s in usable {
                let range = Int(rows[s])..<Int(rows[s + 1])
                var sum: Double = 0, mean = SIMD3<Double>.zero, active = 0
                for o in range where weight[o] > 0 {
                    sum += weight[o]
                    mean += weight[o] * logs[o]
                    active += 1
                }
                guard active >= 2, sum > 0 else { continue }
                mean /= sum
                for i in range where weight[i] > 0 {
                    let ki = index[Int(keyframeOf[i])]
                    matrix[ki * n + ki] += weight[i]
                    rhs[ki] -= weight[i] * (logs[i] - mean)
                    for j in range where weight[j] > 0 {
                        let kj = index[Int(keyframeOf[j])]
                        matrix[ki * n + kj] -= weight[i] * weight[j] / sum
                    }
                }
            }
            for k in 0..<n { matrix[k * n + k] += gainPrior }
            guard let solved = choleskySolve(matrix, rhs, size: n), solved.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            else { return gains }
            x = solved
            guard iteration < 3 else { break }
            // Residuals against each sample's weighted mean; a robust scale; Huber weights, trimmed.
            var magnitudes: [Double] = []
            magnitudes.reserveCapacity(total)
            for s in usable {
                let range = Int(rows[s])..<Int(rows[s + 1])
                var sum: Double = 0, mean = SIMD3<Double>.zero
                for o in range {
                    let w = max(weight[o], 1e-3)
                    sum += w
                    mean += w * (x[index[Int(keyframeOf[o])]] + logs[o])
                }
                mean /= sum
                for o in range {
                    let r = x[index[Int(keyframeOf[o])]] + logs[o] - mean
                    residual[o] = max(abs(r.x), max(abs(r.y), abs(r.z)))
                    magnitudes.append(residual[o])
                }
            }
            magnitudes.sort()
            let scale = max(0.02, 1.4826 * magnitudes[magnitudes.count / 2])
            for s in usable {
                for o in Int(rows[s])..<Int(rows[s + 1]) {
                    let e = residual[o]
                    weight[o] = e <= 1.5 * scale ? 1 : e <= 4 * scale ? 1.5 * scale / e : 0
                }
            }
        }
        stats.outliers = usable.reduce(0) { count, s in
            count + (Int(rows[s])..<Int(rows[s + 1])).filter { weight[$0] == 0 }.count
        }
        // Keyframes with enough evidence of their own; clamped.
        var evidence = [Int](repeating: 0, count: n)
        for s in usable {
            for o in Int(rows[s])..<Int(rows[s + 1]) where weight[o] > 0 { evidence[index[Int(keyframeOf[o])]] += 1 }
        }
        stats.identity = false
        stats.minGain = .infinity
        stats.maxGain = 0
        for (i, k) in keyframes.enumerated() {
            var value = SIMD3<Float>(Float(x[i].x), Float(x[i].y), Float(x[i].z))
            let clamped = clampLogGain(value)
            if clamped != value { stats.clampedGains += 1 }
            value = clamped
            gains[k] = SIMD3(expf(value.x), expf(value.y), expf(value.z))
            if evidence[i] >= 8 { stats.solvedKeyframes += 1 }
        }
        for k in 0..<keyframeCount where probes.baked[k] {
            stats.minGain = min(stats.minGain, gains[k].min())
            stats.maxGain = max(stats.maxGain, gains[k].max())
        }
        if !stats.minGain.isFinite { stats.minGain = 1 }
        stats.overlapAfter = overlap { gains[$0] }
        return gains
    }

    /// A log gain within ½…2 per channel and ±25 % between a channel and the three's mean.
    static func clampLogGain(_ value: SIMD3<Float>) -> SIMD3<Float> {
        var v = pointwiseMin(pointwiseMax(value, SIMD3(repeating: -maxLogGain)), SIMD3(repeating: maxLogGain))
        let mean = v.sum() / 3
        v = mean + pointwiseMin(pointwiseMax(v - mean, SIMD3(repeating: -maxLogTint)), SIMD3(repeating: maxLogTint))
        return pointwiseMin(pointwiseMax(v, SIMD3(repeating: -maxLogGain)), SIMD3(repeating: maxLogGain))
    }

    /// Solves the symmetric positive definite `matrix` (row-major, `size`²) for three right-hand sides;
    /// nil when it is not positive definite.
    static func choleskySolve(_ matrix: [Double], _ rhs: [SIMD3<Double>], size n: Int) -> [SIMD3<Double>]? {
        var l = [Double](repeating: 0, count: n * n)
        for i in 0..<n {
            for j in 0...i {
                var sum = matrix[i * n + j]
                for k in 0..<j { sum -= l[i * n + k] * l[j * n + k] }
                if i == j {
                    guard sum > 1e-12 else { return nil }
                    l[i * n + i] = sum.squareRoot()
                } else {
                    l[i * n + j] = sum / l[j * n + j]
                }
            }
        }
        var y = rhs
        for i in 0..<n {
            var value = y[i]
            for k in 0..<i { value -= l[i * n + k] * y[k] }
            y[i] = value / l[i * n + i]
        }
        for i in Swift.stride(from: n - 1, through: 0, by: -1) {
            var value = y[i]
            for k in (i + 1)..<n { value -= l[k * n + i] * y[k] }
            y[i] = value / l[i * n + i]
        }
        return y
    }

    // MARK: Seams

    /// Samples per seam edge, on each side.
    static let seamSamples = 4
    /// A step across a seam bigger than this (levels, any channel, after the gains) is not levelled:
    /// it is the picture (detail the keyframes do not agree on), not the light.
    static let maxSeamStep: Float = 160
    /// Steps of this size count half in a vertex's mean (smaller ones agree with each other).
    static let seamStepScale: Float = 32
    /// Rings of vertices the levelling fades over, into each chart.
    static let levelRings = 8
    /// The largest offset the levelling gives a vertex, levels.
    static let maxLevelOffset: Float = 40

    /// A mesh edge where two charts meet: both sides' vertex copies (a1–b1 in `chart1`, a2–b2 in `chart2`,
    /// a1 and a2 at the same place), its length in metres.
    struct SeamEdge {
        var a1: Int32, b1: Int32, a2: Int32, b2: Int32
        var chart1: Int32, chart2: Int32
        var length: Float
    }

    /// The edges between charts of different baked keyframes.
    static func seamEdges(_ plan: TextureAtlasPlan, baked: [Bool]) -> [SeamEdge] {
        let mesh = plan.mesh
        var seams: [SeamEdge] = []
        for t in 0..<plan.chartOf.count {
            let c1 = Int(plan.chartOf[t])
            guard c1 >= 0, baked[plan.charts[c1].keyframe] else { continue }
            for n in Int(plan.neighbourStart[t])..<Int(plan.neighbourStart[t + 1]) {
                let other = Int(plan.neighbours[n])
                guard other > t else { continue }
                let c2 = Int(plan.chartOf[other])
                guard c2 >= 0, c2 != c1, baked[plan.charts[c2].keyframe] else { continue }
                // The shared corners: the copies sit at the same position.
                var pairs: [(Int32, Int32)] = []
                for i in 0..<3 {
                    let v1 = mesh.indices[t * 3 + i]
                    for j in 0..<3 {
                        let v2 = mesh.indices[other * 3 + j]
                        if mesh.positions[Int(v1)] == mesh.positions[Int(v2)] { pairs.append((Int32(v1), Int32(v2))) }
                    }
                }
                guard pairs.count == 2 else { continue }
                let length = length(mesh.positions[Int(pairs[0].0)] - mesh.positions[Int(pairs[1].0)])
                guard length > 0 else { continue }
                seams.append(SeamEdge(
                    a1: pairs[0].0, b1: pairs[1].0, a2: pairs[0].1, b2: pairs[1].1, chart1: Int32(c1), chart2: Int32(c2), length: length))
            }
        }
        return seams
    }

    /// The atlas's colour at a UV, averaged over a small cross (one texel each way) against noise.
    @inline(__always)
    static func seamColour(_ atlas: RGBAImage, _ uv: SIMD2<Float>, side: Float) -> SIMD3<Float> {
        let x = uv.x * side - 0.5, y = (1 - uv.y) * side - 0.5
        let centre = atlas.sample(x: x, y: y) * 2
        let cross = atlas.sample(x: x - 1, y: y) + atlas.sample(x: x + 1, y: y) + atlas.sample(x: x, y: y - 1) + atlas.sample(x: x, y: y + 1)
        return (centre + cross) / 6
    }

    /// Every chart vertex's offset: the seam vertices' own (their samples' weighted mean, smoothed along
    /// the seam), fading over `levelRings` rings into the chart (each ring the mean of the ring before,
    /// times a linear falloff), smoothed twice. Chart copies of a vertex are separate vertices, so the
    /// offsets never leak across a seam.
    static func levelOffsets(mesh: TriangleMesh, sums: [SIMD3<Float>], weights: [Float]) -> [SIMD3<Float>] {
        let count = mesh.vertexCount
        var offsets = [SIMD3<Float>](repeating: .zero, count: count)
        var seeds: [Int32] = []
        for v in 0..<count where weights[v] > 0 {
            // A weak pull to 0: one stray sample does not move a vertex all the way.
            offsets[v] = sums[v] / (weights[v] + 0.05)
            seeds.append(Int32(v))
        }
        guard !seeds.isEmpty else { return offsets }
        let (start, neighbours) = vertexAdjacency(mesh)
        // Along the seam: twice the mean with the neighbouring seam vertices.
        for _ in 0..<2 {
            let smoothed = seeds.map { v -> SIMD3<Float> in
                var sum = offsets[Int(v)] * 2, n: Float = 2
                for i in Int(start[Int(v)])..<Int(start[Int(v) + 1]) where weights[Int(neighbours[i])] > 0 {
                    sum += offsets[Int(neighbours[i])]
                    n += 1
                }
                return sum / n
            }
            for (i, v) in seeds.enumerated() { offsets[Int(v)] = smoothed[i] }
        }
        let limit = SIMD3<Float>(repeating: maxLevelOffset)
        for v in seeds { offsets[Int(v)] = pointwiseMin(pointwiseMax(offsets[Int(v)], -limit), limit) }
        // Rings into the charts.
        var ring = [Int16](repeating: -1, count: count)
        for v in seeds { ring[Int(v)] = 0 }
        var frontier = seeds
        var band: [Int32] = []
        for r in 1...levelRings {
            var next: [Int32] = []
            for v in frontier {
                for i in Int(start[Int(v)])..<Int(start[Int(v) + 1]) where ring[Int(neighbours[i])] < 0 {
                    ring[Int(neighbours[i])] = Int16(r)
                    next.append(neighbours[i])
                }
            }
            let falloff = Float(levelRings + 1 - r) / Float(levelRings + 2 - r)
            for v in next {
                var sum = SIMD3<Float>.zero, n: Float = 0
                for i in Int(start[Int(v)])..<Int(start[Int(v) + 1]) where ring[Int(neighbours[i])] == Int16(r - 1) {
                    sum += offsets[Int(neighbours[i])]
                    n += 1
                }
                offsets[Int(v)] = n > 0 ? sum / n * falloff : .zero
            }
            band += next
            frontier = next
            if frontier.isEmpty { break }
        }
        // The rings' fronts would show: smooth the band (outside it, offsets are 0).
        for _ in 0..<2 {
            let smoothed = band.map { v -> SIMD3<Float> in
                var sum = offsets[Int(v)], n: Float = 1
                for i in Int(start[Int(v)])..<Int(start[Int(v) + 1]) {
                    sum += offsets[Int(neighbours[i])]
                    n += 1
                }
                return sum / n
            }
            for (i, v) in band.enumerated() { offsets[Int(v)] = smoothed[i] }
        }
        return offsets
    }

    /// Vertices sharing an edge, compressed rows (an edge of two triangles is listed twice).
    static func vertexAdjacency(_ mesh: TriangleMesh) -> (start: [Int32], neighbours: [Int32]) {
        let count = mesh.vertexCount
        var start = [Int32](repeating: 0, count: count + 1)
        for corner in mesh.indices { start[Int(corner) + 1] += 2 }
        for v in 0..<count { start[v + 1] += start[v] }
        var neighbours = [Int32](repeating: 0, count: Int(start[count]))
        var next = Array(start.dropLast())
        for t in 0..<mesh.triangleCount {
            for corner in 0..<3 {
                let v = Int(mesh.indices[t * 3 + corner])
                neighbours[Int(next[v])] = Int32(mesh.indices[t * 3 + (corner + 1) % 3])
                neighbours[Int(next[v]) + 1] = Int32(mesh.indices[t * 3 + (corner + 2) % 3])
                next[v] += 2
            }
        }
        return (start, neighbours)
    }

    // MARK: Texels

    /// Texels around a triangle that take its offset when no triangle of the chart covers them (its
    /// gutter: bilinear filtering and mipmaps read them).
    static let offsetMargin: Float = 2.5

    /// Each chart: its texels times its keyframe's gain plus its offset, plus the levelling interpolated
    /// over the triangles near a seam and into the gutter around them. Charts own disjoint rectangles: one
    /// thread each.
    static func applyColour(
        _ plan: TextureAtlasPlan, atlas: inout RGBAImage, chartGain: [SIMD3<Float>], chartOffset: [SIMD3<Float>], baked: [Bool],
        offsets: [SIMD3<Float>]
    ) {
        let mesh = plan.mesh
        guard let uvs = mesh.uvs else { return }
        let chartCount = plan.charts.count
        // Each chart's triangles near a seam (an offset at a corner).
        var rows = [Int32](repeating: 0, count: chartCount + 1)
        func moved(_ t: Int) -> Bool {
            (0..<3).contains { absolute(offsets[Int(mesh.indices[t * 3 + $0])]).max() > 0.25 }
        }
        for t in 0..<plan.chartOf.count where plan.chartOf[t] >= 0 && moved(t) { rows[Int(plan.chartOf[t]) + 1] += 1 }
        for c in 0..<chartCount { rows[c + 1] += rows[c] }
        var band = [Int32](repeating: 0, count: Int(rows[chartCount]))
        var cursor = Array(rows.dropLast())
        for t in 0..<plan.chartOf.count where plan.chartOf[t] >= 0 && moved(t) {
            let c = Int(plan.chartOf[t])
            band[Int(cursor[c])] = Int32(t)
            cursor[c] += 1
        }
        let width = atlas.width, height = atlas.height
        let side = Float(width)
        let charts = plan.charts
        let (bandStart, bandTriangles) = (rows, band)
        atlas.pixels.withUnsafeMutableBufferPointer { buffer in
            let pixels = SharedSlots(buffer)
            DispatchQueue.concurrentPerform(iterations: chartCount) { c in
                let chart = charts[c]
                guard baked[chart.keyframe] else { return }
                let gain = chartGain[c], shift = chartOffset[c]
                let x0 = max(0, chart.destination.x), y0 = max(0, chart.destination.y)
                let x1 = min(width, chart.destination.x + chart.destination.width)
                let y1 = min(height, chart.destination.y + chart.destination.height)
                guard x1 > x0, y1 > y0 else { return }
                let w = x1 - x0
                var marked = [Bool](repeating: false, count: w * (y1 - y0))
                @inline(__always) func write(_ x: Int, _ y: Int, _ offset: SIMD3<Float>) {
                    let o = (y * width + x) * 4
                    let raw = SIMD3<Float>(Float(pixels[o]), Float(pixels[o + 1]), Float(pixels[o + 2]))
                    let value = pointwiseMin(pointwiseMax((raw * gain + shift + offset).rounded(.toNearestOrAwayFromZero), .zero), SIMD3(repeating: 255))
                    pixels[o] = UInt8(value.x)
                    pixels[o + 1] = UInt8(value.y)
                    pixels[o + 2] = UInt8(value.z)
                    marked[(y - y0) * w + (x - x0)] = true
                }
                let triangles = bandTriangles[Int(bandStart[c])..<Int(bandStart[c + 1])]
                // Inside the triangles, then the gutter around them.
                for pass in 0..<2 {
                    let margin: Float = pass == 0 ? 0 : offsetMargin
                    for t in triangles {
                        let i0 = Int(mesh.indices[Int(t) * 3]), i1 = Int(mesh.indices[Int(t) * 3 + 1]), i2 = Int(mesh.indices[Int(t) * 3 + 2])
                        let p0 = SIMD2(uvs[i0].x * side, (1 - uvs[i0].y) * side)
                        let p1 = SIMD2(uvs[i1].x * side, (1 - uvs[i1].y) * side)
                        let p2 = SIMD2(uvs[i2].x * side, (1 - uvs[i2].y) * side)
                        let d0 = offsets[i0], d1 = offsets[i1], d2 = offsets[i2]
                        let low = pointwiseMin(p0, pointwiseMin(p1, p2)) - margin
                        let high = pointwiseMax(p0, pointwiseMax(p1, p2)) + margin
                        let tx0 = max(x0, Int((low.x - 0.5).rounded(.down))), tx1 = min(x1 - 1, Int((high.x - 0.5).rounded(.up)))
                        let ty0 = max(y0, Int((low.y - 0.5).rounded(.down))), ty1 = min(y1 - 1, Int((high.y - 0.5).rounded(.up)))
                        guard tx0 <= tx1, ty0 <= ty1 else { continue }
                        let area = CutOutTexture.cross(p1 - p0, p2 - p0)
                        let degenerate = abs(area) < 1e-6
                        for y in ty0...ty1 {
                            for x in tx0...tx1 where !marked[(y - y0) * w + (x - x0)] {
                                let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                                var l0: Float = 1.0 / 3, l1: Float = 1.0 / 3
                                if !degenerate {
                                    l0 = CutOutTexture.cross(p1 - p, p2 - p) / area
                                    l1 = CutOutTexture.cross(p2 - p, p0 - p) / area
                                }
                                var l2 = 1 - l0 - l1
                                if pass == 0 {
                                    guard !degenerate, l0 >= -1e-4, l1 >= -1e-4, l2 >= -1e-4 else { continue }
                                } else {
                                    guard CutOutTexture.distance(p, p0, p1, p2) <= margin else { continue }
                                    l0 = max(0, l0)
                                    l1 = max(0, l1)
                                    l2 = max(0, l2)
                                    let sum = l0 + l1 + l2
                                    if sum > 0 {
                                        l0 /= sum
                                        l1 /= sum
                                        l2 /= sum
                                    } else {
                                        (l0, l1, l2) = (1.0 / 3, 1.0 / 3, 1.0 / 3)
                                    }
                                }
                                write(x, y, d0 * l0 + d1 * l1 + d2 * l2)
                            }
                        }
                    }
                }
                // The rest of the chart: the gain and the chart's offset.
                guard gain != SIMD3(repeating: 1) || absolute(shift).max() >= 0.5 else { return }
                for y in y0..<y1 {
                    for x in x0..<x1 where !marked[(y - y0) * w + (x - x0)] { write(x, y, .zero) }
                }
            }
        }
    }
}

/// |v| per lane (Linux has no `abs` for SIMD).
@inline(__always)
func absolute(_ v: SIMD3<Float>) -> SIMD3<Float> { pointwiseMax(v, -v) }
