import FusionCore

/// Quick LiDAR's Metal kernels, compiled at run time from this source (`MTLDevice.makeLibrary(source:)`)
/// so the build needs no Metal toolchain. Each kernel follows FusionCore's CPU reference line by
/// line; AppTests compare them on synthetic frames (`MetalFusionTests`).
///
/// Parameters travel as one array of floats (`FusionShaderParameters`), indexed by the constants
/// below: no struct layout to keep in step between Swift and MSL.
enum FusionShaders {
    enum Index {
        static let voxelSize = 0
        static let truncation = 1
        static let behind = 2
        static let maxWeight = 3
        static let minDepth = 4
        static let maxDepth = 5
        static let mediumWeight = 6
        static let minConfidence = 7
        static let fx = 8
        static let fy = 9
        static let cx = 10
        static let cy = 11
        static let width = 12
        static let height = 13
        static let hasBounds = 14
        static let boundsMin = 15  // 3 floats
        static let boundsMax = 18  // 3 floats
        /// World to camera: rotation columns (3 × 3) then translation (3), 12 floats.
        static let worldToCamera = 21
        static let minWeight = 33
        static let goodWeight = 34
        static let count = 35
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant int VOXELS = 512;

    // FusionCore.TSDFVolume.update, on the GPU. One thread per voxel of each listed block.
    kernel void integrate(device half2 *pool [[buffer(0)]],
                          device const int4 *coords [[buffer(1)]],
                          device const int *list [[buffer(2)]],
                          device const float *depth [[buffer(3)]],
                          device const uchar *confidence [[buffer(4)]],
                          constant float *P [[buffer(5)]],
                          constant uint &count [[buffer(6)]],
                          uint gid [[thread_position_in_grid]]) {
        uint item = gid / VOXELS;
        if (item >= count) return;
        uint local = gid % VOXELS;
        int block = list[item];
        int3 g = coords[block].xyz * 8 + int3(local & 7, (local >> 3) & 7, local >> 6);
        float voxelSize = P[0];
        float3 c = (float3(g) + 0.5f) * voxelSize;
        if (P[14] > 0.5f) {
            if (c.x < P[15] || c.y < P[16] || c.z < P[17] || c.x > P[18] || c.y > P[19] || c.z > P[20]) return;
        }
        float3 r0 = float3(P[21], P[22], P[23]);
        float3 r1 = float3(P[24], P[25], P[26]);
        float3 r2 = float3(P[27], P[28], P[29]);
        float3 t = float3(P[30], P[31], P[32]);
        float3 l = r0 * c.x + r1 * c.y + r2 * c.z + t;
        float d = -l.z;
        if (!(d > 1e-6f)) return;
        float px = P[8] * l.x / d + P[10];
        float py = P[9] * -l.y / d + P[11];
        float width = P[12], height = P[13];
        // floor(p + 0.5) inside [0, size): p in [-0.5, size - 0.5).
        if (!(px >= -0.5f && py >= -0.5f && px < width - 0.5f && py < height - 0.5f)) return;
        int x = int(floor(px + 0.5f)), y = int(floor(py + 0.5f));
        int index = y * int(width) + x;
        float measured = depth[index];
        if (!isfinite(measured) || !(measured > P[4]) || !(measured < P[5])) return;
        float level = float(confidence[index]);
        if (level < P[7]) return;
        float sampleWeight = level >= 2.0f ? 1.0f : P[6];
        float sdf = measured - d;
        float behind = P[2];
        if (!(sdf > -behind)) return;
        float tsdf = min(1.0f, sdf / P[1]);
        float fade = (sdf < -voxelSize && behind > voxelSize) ? (behind + sdf) / (behind - voxelSize) : 1.0f;
        float w = sampleWeight * fade;
        half2 v = pool[block * VOXELS + local];
        float oldWeight = float(v.y);
        float weight = oldWeight + w;
        float value = (float(v.x) * oldWeight + tsdf * w) / weight;
        pool[block * VOXELS + local] = half2(half(value), half(min(weight, P[3])));
    }

    // One value of `grid` by block-local coordinates 0…n, n = 1 << shift values a side (n reaches
    // into the +x/+y/+z neighbours). The pool is the grid of voxels (shift 3); at stride s > 1 the
    // samples are the grid of the coarse lattice (n = 8 / s).
    static inline bool corner(device const half2 *grid, device const int *neighbours, int block, int shift,
                              int x, int y, int z, thread float &tsdf, thread float &weight) {
        int bits = (x >> shift) | ((y >> shift) << 1) | ((z >> shift) << 2);
        int owner = bits == 0 ? block : neighbours[block * 8 + bits];
        if (owner < 0) return false;
        int mask = (1 << shift) - 1;
        half2 v = grid[(owner << (3 * shift)) + (x & mask) + ((y & mask) << shift) + ((z & mask) << (2 * shift))];
        tsdf = float(v.x);
        weight = float(v.y);
        return true;
    }

    // One voxel by block-local coordinates −8…15: `around` holds each block's 26 neighbours and
    // itself, slot (dx + 1) + 3 (dy + 1) + 9 (dz + 1), −1 where there is none.
    static inline bool aroundVoxel(device const half2 *pool, device const int *around, int block, int3 p,
                                   thread half2 &v) {
        int3 d = int3(p >= 8) - int3(p < 0);
        int owner = around[block * 27 + (d.x + 1) + 3 * (d.y + 1) + 9 * (d.z + 1)];
        if (owner < 0) return false;
        v = pool[owner * VOXELS + (p.x & 7) + 8 * (p.y & 7) + 64 * (p.z & 7)];
        return true;
    }

    // FusionCore.PreviewExtraction.sample: the corner's voxel when observed; else the mean of the
    // observed voxels of the smallest cube [g − k, g + k]³ (k < s) around it that has any; weight 0
    // when none. `g` is block-local, 0…8, so the cube stays within one block of `block`.
    static inline half2 latticeSample(device const half2 *pool, device const int *around, int block, int3 g, int s) {
        float tsdf = 0.0f, weight = 0.0f;
        int count = 0;
        for (int k = 0; k < s && count == 0; k++) {
            // The inner cubes had nothing: the shell is the whole cube's observed part.
            for (int dz = -k; dz <= k; dz++) {
                for (int dy = -k; dy <= k; dy++) {
                    for (int dx = -k; dx <= k; dx++) {
                        if (max(abs(dx), max(abs(dy), abs(dz))) != k) continue;
                        half2 v;
                        if (!aroundVoxel(pool, around, block, g + int3(dx, dy, dz), v) || !(float(v.y) > 0.0f)) continue;
                        tsdf += float(v.x);
                        weight += float(v.y);
                        count++;
                    }
                }
            }
        }
        return count > 0 ? half2(half(tsdf / float(count)), half(weight / float(count))) : half2(0.0h, 0.0h);
    }

    // The live mesh's corners at stride s > 1: one thread per lattice point (every s-th voxel of
    // each block).
    kernel void previewSamples(device const half2 *pool [[buffer(0)]],
                               device const int *around [[buffer(1)]],
                               device half2 *samples [[buffer(2)]],
                               constant uint &blockCount [[buffer(3)]],
                               constant uint &stride [[buffer(4)]],
                               uint gid [[thread_position_in_grid]]) {
        int s = int(stride);
        int shift = s == 2 ? 2 : 1;
        uint points = 1u << (3 * shift);
        uint block = gid / points;
        if (block >= blockCount) return;
        int local = int(gid % points);
        int mask = (1 << shift) - 1;
        int3 g = int3(local & mask, (local >> shift) & mask, local >> (2 * shift)) * s;
        samples[gid] = latticeSample(pool, around, int(block), g, s);
    }


    struct PreviewVertex { packed_float3 position; packed_float3 normal; };

    // FusionCore.MarchingCubes.extract for the live mesh (PreviewExtraction.extract at stride s > 1:
    // cells s voxels wide over `grid`, the samples): unwelded triangles with flat normals.
    // Well-observed triangles fill the buffer from the front, partly observed ones from the back.
    // counters: [0] good written, [1] partial written, [2] every triangle the volume has.
    kernel void extractPreview(device const half2 *grid [[buffer(0)]],
                               device const int4 *coords [[buffer(1)]],
                               device const int *neighbours [[buffer(2)]],
                               device const char *table [[buffer(3)]],
                               device const uchar *edges [[buffer(4)]],
                               device PreviewVertex *vertices [[buffer(5)]],
                               device atomic_uint *counters [[buffer(6)]],
                               constant float *P [[buffer(7)]],
                               constant uint &blockCount [[buffer(8)]],
                               constant uint &capacity [[buffer(9)]],
                               constant uint &tableWidth [[buffer(10)]],
                               device const half2 *pool [[buffer(11)]],
                               constant uint &stride [[buffer(12)]],
                               device const int *around [[buffer(13)]],
                               uint gid [[thread_position_in_grid]]) {
        int s = int(stride);
        int shift = s == 1 ? 3 : s == 2 ? 2 : 1;
        uint cells = 1u << (3 * shift);
        uint block = gid / cells;
        if (block >= blockCount) return;
        uint local = gid % cells;
        int mask = (1 << shift) - 1;
        int lx = local & mask, ly = (local >> shift) & mask, lz = local >> (2 * shift);
        // The cell's lowest voxel: block-local, and global.
        int3 low = int3(lx, ly, lz) * s;
        float3 cube = float3(coords[block].xyz * 8 + low);
        if (P[14] > 0.5f) {
            // «Обмежити»: cells whose centre is outside the box make no surface.
            float3 centre = (cube + 0.5f * float(s) + 0.5f) * P[0];
            if (any(centre < float3(P[15], P[16], P[17])) || any(centre > float3(P[18], P[19], P[20]))) return;
        }
        float values[8];
        float strongest = 0.0f, weakest = 1e9f;
        int config = 0;
        for (int i = 0; i < 8; i++) {
            int3 c = int3(lx + (i & 1), ly + ((i >> 1) & 1), lz + ((i >> 2) & 1));
            float tsdf, weight;
            if (!corner(grid, neighbours, int(block), shift, c.x, c.y, c.z, tsdf, weight)) {
                // Past stride 1, a corner in a block never allocated: the voxels around it decide.
                if (s == 1) return;
                half2 v = latticeSample(pool, around, int(block), c * s, s);
                tsdf = float(v.x);
                weight = float(v.y);
            }
            if (!(weight > 0.0f)) return;
            values[i] = tsdf;
            strongest = max(strongest, weight);
            weakest = min(weakest, weight);
            if (tsdf < 0.0f) config |= 1 << i;
        }
        if (strongest < P[33]) return;
        device const char *row = table + config * tableWidth;
        uint count = 0;
        while (row[count * 3] >= 0) count++;
        if (count == 0) return;
        // The cube's triangles first take their places in the shared total (counters[2]): past the
        // capacity they are left out. So good + partial never exceeds it, and the two ends of the
        // buffer never meet (they would write one slot from two cubes at once: a sliver).
        uint total = atomic_fetch_add_explicit(&counters[2], count, memory_order_relaxed);
        if (total >= capacity) return;
        uint kept = min(count, capacity - total);
        bool good = weakest >= P[34];
        uint first = atomic_fetch_add_explicit(&counters[good ? 0 : 1], kept, memory_order_relaxed);
        float voxelSize = P[0];
        for (uint t = 0; t < kept; t++) {
            float3 p[3];
            for (int k = 0; k < 3; k++) {
                int e = row[t * 3 + k];
                int a = edges[e * 2], b = edges[e * 2 + 1];
                int3 oa = int3(a & 1, (a >> 1) & 1, (a >> 2) & 1), ob = int3(b & 1, (b >> 1) & 1, (b >> 2) & 1);
                int3 step = ob - oa;
                int3 start = low + oa * s;
                float along = values[a] / (values[a] - values[b]) * float(s);
                if (s > 1) {
                    // PreviewExtraction.cut: the first sign change between two observed voxels on the edge.
                    float pt = 0.0f, pw = 0.0f, qt = 0.0f, qw = 0.0f;
                    bool previous = corner(pool, neighbours, int(block), 3, start.x, start.y, start.z, pt, pw);
                    for (int j = 0; j < s; j++) {
                        int3 q = start + step * (j + 1);
                        bool next = corner(pool, neighbours, int(block), 3, q.x, q.y, q.z, qt, qw);
                        if (previous && next && pw > 0.0f && qw > 0.0f && (pt < 0.0f) != (qt < 0.0f)) {
                            along = float(j) + pt / (pt - qt);
                            break;
                        }
                        previous = next;
                        pt = qt;
                        pw = qw;
                    }
                }
                p[k] = (float3(coords[block].xyz * 8 + start) + float3(step) * along + 0.5f) * voxelSize;
            }
            float3 n = cross(p[1] - p[0], p[2] - p[0]);
            float len = length(n);
            n = len > 0.0f ? n / len : float3(0.0f, 1.0f, 0.0f);
            uint slot = good ? first + t : capacity - 1u - (first + t);
            for (int k = 0; k < 3; k++) {
                vertices[slot * 3 + k].position = packed_float3(p[k]);
                vertices[slot * 3 + k].normal = packed_float3(n);
            }
        }
    }
    """
}

/// The kernels' parameter array for one frame.
struct FusionShaderParameters {
    var values = [Float](repeating: 0, count: FusionShaders.Index.count)

    init(_ parameters: FusionParameters, minWeight: Float = QuickLidarPolicy.minExtractionWeight,
         goodWeight: Float = QuickLidarPolicy.goodCoverageWeight) {
        typealias I = FusionShaders.Index
        values[I.voxelSize] = parameters.voxelSize
        values[I.truncation] = parameters.truncation
        values[I.behind] = parameters.behind
        values[I.maxWeight] = parameters.maxWeight
        values[I.minDepth] = parameters.minDepth
        values[I.maxDepth] = parameters.maxDepth
        values[I.mediumWeight] = parameters.mediumConfidenceWeight
        values[I.minConfidence] = Float(parameters.minConfidence)
        if let bounds = parameters.bounds {
            values[I.hasBounds] = 1
            values[I.boundsMin] = bounds.min.x
            values[I.boundsMin + 1] = bounds.min.y
            values[I.boundsMin + 2] = bounds.min.z
            values[I.boundsMax] = bounds.max.x
            values[I.boundsMax + 1] = bounds.max.y
            values[I.boundsMax + 2] = bounds.max.z
        }
        values[I.minWeight] = minWeight
        values[I.goodWeight] = goodWeight
    }

    /// The depth camera and its pose for `integrate`.
    mutating func setFrame(_ frame: DepthFrame) {
        typealias I = FusionShaders.Index
        let k = frame.intrinsics
        values[I.fx] = k.fx
        values[I.fy] = k.fy
        values[I.cx] = k.cx
        values[I.cy] = k.cy
        values[I.width] = Float(k.width)
        values[I.height] = Float(k.height)
        let inverse = frame.cameraToWorld.inverse
        let (c0, c1, c2) = inverse.columns
        for (i, v) in [c0.x, c0.y, c0.z, c1.x, c1.y, c1.z, c2.x, c2.y, c2.z,
                       inverse.translation.x, inverse.translation.y, inverse.translation.z].enumerated() {
            values[I.worldToCamera + i] = v
        }
    }
}
