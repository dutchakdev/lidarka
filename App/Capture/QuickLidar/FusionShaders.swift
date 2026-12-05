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

    // One voxel by block-local coordinates 0...8 (8 reaches into the +x/+y/+z neighbours).
    static inline bool corner(device const half2 *pool, device const int *neighbours, int block,
                              int x, int y, int z, thread float &tsdf, thread float &weight) {
        int bits = (x >> 3) | ((y >> 3) << 1) | ((z >> 3) << 2);
        int owner = bits == 0 ? block : neighbours[block * 8 + bits];
        if (owner < 0) return false;
        half2 v = pool[owner * VOXELS + (x & 7) + 8 * (y & 7) + 64 * (z & 7)];
        tsdf = float(v.x);
        weight = float(v.y);
        return true;
    }

    struct PreviewVertex { packed_float3 position; packed_float3 normal; };

    // FusionCore.MarchingCubes.extract for the live mesh: unwelded triangles with flat normals.
    // Well-observed triangles fill the buffer from the front, partly observed ones from the back.
    // counters: [0] good written, [1] partial written, [2] every triangle the volume has.
    kernel void extractPreview(device const half2 *pool [[buffer(0)]],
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
                               uint gid [[thread_position_in_grid]]) {
        uint block = gid / VOXELS;
        if (block >= blockCount) return;
        uint local = gid % VOXELS;
        int lx = local & 7, ly = (local >> 3) & 7, lz = local >> 6;
        float3 cube = float3(coords[block].xyz * 8 + int3(lx, ly, lz));
        if (P[14] > 0.5f) {
            // «Обмежити»: cubes whose centre is outside the box make no surface.
            float3 centre = (cube + 1.0f) * P[0];
            if (any(centre < float3(P[15], P[16], P[17])) || any(centre > float3(P[18], P[19], P[20]))) return;
        }
        float values[8];
        float strongest = 0.0f, weakest = 1e9f;
        int config = 0;
        for (int i = 0; i < 8; i++) {
            float tsdf, weight;
            if (!corner(pool, neighbours, int(block), lx + (i & 1), ly + ((i >> 1) & 1), lz + ((i >> 2) & 1), tsdf, weight)) return;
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
                float3 pa = (cube + float3(a & 1, (a >> 1) & 1, (a >> 2) & 1) + 0.5f) * voxelSize;
                float3 pb = (cube + float3(b & 1, (b >> 1) & 1, (b >> 2) & 1) + 0.5f) * voxelSize;
                float s = values[a] / (values[a] - values[b]);
                p[k] = pa + (pb - pa) * s;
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
