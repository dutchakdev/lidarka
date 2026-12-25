import MeshCore

extension TextureAtlas {
    /// The photos every triangle could take its colour from, as compressed rows.
    struct Candidates {
        var start: [Int32]
        var keyframe: [Int32]
        var score: [Float]
        var strict: [Bool]
    }

    /// Fewer seams through what a person reads. Two photos never meet exactly, and a seam breaks the text it
    /// crosses: a side of a thing is better taken from one photo that sees it well than from the best one for
    /// every triangle. A photo takes over a whole region when the seams that go are worth more than the
    /// quality that goes with them (the greedy form of the expansion moves of Boykov et al., 2001), so seams end
    /// up at the thing's edges, where photos change anyway.
    ///
    /// `cost`: how much surface a seam is worth, per its length (metres).
    static func joinRegions(
        _ choice: inout [Int], mesh: TriangleMesh, areas: [Float], candidates: Candidates,
        adjacency: (start: [Int32], neighbours: [Int32]), cost: Float
    ) {
        // The share of the triangle's best score.
        var share = [Float](repeating: 0, count: candidates.keyframe.count)
        var own = [Float](repeating: 0, count: choice.count)
        var slotsOf: [Int: [(triangle: Int, share: Float)]] = [:]
        for t in choice.indices where choice[t] >= 0 {
            var row = Array(Int(candidates.start[t])..<Int(candidates.start[t + 1]))
            // A fallback shows the triangle cut off or from the side: only where nothing better does.
            if row.contains(where: { candidates.strict[$0] }) { row.removeAll { !candidates.strict[$0] } }
            guard let best = row.map({ candidates.score[$0] }).max(), best > 0 else { continue }
            for slot in row {
                share[slot] = candidates.score[slot] / best
                let k = Int(candidates.keyframe[slot])
                slotsOf[k, default: []].append((t, share[slot]))
                if k == choice[t] { own[t] = share[slot] }
            }
        }
        let lengths = sharedEdges(mesh, adjacency)
        var region = [Int32](repeating: -1, count: choice.count), regions: Int32 = 0
        var theirs = [Float](repeating: 0, count: choice.count)
        for _ in 0..<8 {
            var hasChanged = false
            for (k, slots) in slotsOf.sorted(by: { ($1.value.count, $0.key) < ($0.value.count, $1.key) }) {
                // A wide region first; the part of it the photo sees best, when the whole isn't worth it.
                for least in [0.35, 0.55, 0.75] as [Float] {
                    regions += 1
                    let isIn = regions
                    for slot in slots where slot.share >= least && choice[slot.triangle] != k {
                        region[slot.triangle] = isIn
                        theirs[slot.triangle] = slot.share
                    }
                    for slot in slots where region[slot.triangle] == isIn {
                        var members = [slot.triangle], next = 0
                        region[slot.triangle] = -1
                        while next < members.count {
                            let t = members[next]
                            next += 1
                            for n in Int(adjacency.start[t])..<Int(adjacency.start[t + 1]) {
                                let other = Int(adjacency.neighbours[n])
                                guard region[other] == isIn else { continue }
                                region[other] = -1
                                members.append(other)
                            }
                        }
                        let isMember = Set(members)
                        var change: Float = 0
                        for t in members {
                            change += areas[t] * (own[t] - theirs[t])
                            for n in Int(adjacency.start[t])..<Int(adjacency.start[t + 1]) {
                                let other = Int(adjacency.neighbours[n])
                                let was = choice[other] != choice[t]
                                if isMember.contains(other) {
                                    // Counted from both sides.
                                    if was { change -= cost * lengths[n] / 2 }
                                } else {
                                    change += cost * lengths[n] * ((choice[other] != k ? 1 : 0) - (was ? 1 : 0))
                                }
                            }
                        }
                        guard change < -1e-9 else { continue }
                        hasChanged = true
                        for t in members {
                            choice[t] = k
                            own[t] = theirs[t]
                        }
                    }
                }
            }
            guard hasChanged else { return }
        }
    }

    /// The length of the edge a triangle shares with each of its neighbours.
    private static func sharedEdges(_ mesh: TriangleMesh, _ adjacency: (start: [Int32], neighbours: [Int32])) -> [Float] {
        var lengths = [Float](repeating: 0, count: adjacency.neighbours.count)
        for t in 0..<mesh.triangleCount {
            for n in Int(adjacency.start[t])..<Int(adjacency.start[t + 1]) {
                let other = Int(adjacency.neighbours[n]) * 3
                let shared = mesh.indices[(3 * t)..<(3 * t + 3)].filter { mesh.indices[other..<(other + 3)].contains($0) }
                guard shared.count >= 2 else { continue }
                lengths[n] = length(mesh.positions[Int(shared[0])] - mesh.positions[Int(shared[1])])
            }
        }
        return lengths
    }
}
