import Foundation
import MeshCore

/// How well a mesh sits on LiDAR frames: the median |mesh − LiDAR| over the pixels where both see
/// something, the sensor's high-confidence ones only. The mesh is rendered into each frame's depth
/// camera (`MeshRasterizer`) and compared pixel by pixel.
///
/// For a Quick LiDAR model measured against its own recording this is *agreement with the sensor*:
/// how far the finished surface (fused, cleaned, simplified) strays from the depth it was made of. It
/// is not accuracy against a tape measure: a bias the sensor shares with every frame (scale, a
/// warped pose track) does not show. A model scaled in the editor, or from another scan, is
/// centimetres off; the scan's own model, millimetres. The object cleanup uses it to check that a
/// model belongs to its capture.
public enum DepthAgreement {
    public struct Measurement: Equatable, Sendable {
        /// Metres.
        public var median: Float
        /// Pixels compared and frames that had some.
        public var pixels: Int
        public var frames: Int
    }

    /// The median over `frames`, rendered as many at once as there are cores. nil without frames or
    /// common pixels.
    public static func measure(_ mesh: TriangleMesh, frames: [DepthFrame]) -> Measurement? {
        guard !frames.isEmpty, mesh.triangleCount > 0 else { return nil }
        var slots = [[Float]](repeating: [], count: frames.count)
        slots.withUnsafeMutableBufferPointer { buffer in
            let shared = SharedSlots(buffer)
            DispatchQueue.concurrentPerform(iterations: frames.count) { k in
                shared[k] = differences(mesh, frame: frames[k])
            }
        }
        var all: [Float] = []
        all.reserveCapacity(slots.reduce(0) { $0 + $1.count })
        for slot in slots { all += slot }
        guard !all.isEmpty else { return nil }
        let middle = all.count / 2
        // The median without sorting everything.
        let median = select(&all, middle)
        return Measurement(median: median, pixels: all.count, frames: slots.filter { !$0.isEmpty }.count)
    }

    /// |mesh − LiDAR| at every high-confidence pixel the mesh covers.
    static func differences(_ mesh: TriangleMesh, frame: DepthFrame) -> [Float] {
        let raster = MeshRasterizer.render(mesh, cameraToWorld: frame.cameraToWorld, intrinsics: frame.intrinsics)
        var result: [Float] = []
        for i in 0..<frame.depth.count where raster.depth[i] > 0 {
            let measured = frame.depth[i]
            guard measured.isFinite, measured > 0, (frame.confidence?[i] ?? DepthFrame.Confidence.high) >= DepthFrame.Confidence.high else { continue }
            result.append(abs(raster.depth[i] - measured))
        }
        return result
    }

    /// The k-th smallest value (quickselect, the array is reordered).
    static func select(_ values: inout [Float], _ k: Int) -> Float {
        var low = 0, high = values.count - 1
        while low < high {
            let pivot = values[(low + high) / 2]
            var i = low, j = high
            while i <= j {
                while values[i] < pivot { i += 1 }
                while values[j] > pivot { j -= 1 }
                if i <= j {
                    values.swapAt(i, j)
                    i += 1
                    j -= 1
                }
            }
            if k <= j {
                high = j
            } else if k >= i {
                low = i
            } else {
                break
            }
        }
        return values[k]
    }

    /// Up to `count` depth frames spread evenly over a capture's recording (first to last), without
    /// the `held` ones (`QuickLidarReplay.heldRecords`: fusion left them out, their poses may be off).
    public static func frames(from reader: LidarCaptureReader, count: Int, skipping held: Set<Int> = []) -> [DepthFrame] {
        let records = held.isEmpty ? reader.records : reader.records.filter { !held.contains($0.index) }
        guard count > 0, !records.isEmpty,
              let handle = try? FileHandle(forReadingFrom: reader.lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile))
        else { return [] }
        defer { try? handle.close() }
        let picked: [Int] = records.count <= count
            ? Array(records.indices)
            : (0..<count).map { count > 1 ? $0 * (records.count - 1) / (count - 1) : records.count / 2 }
        return picked.compactMap { reader.depthFrame(records[$0], handle: handle) }
    }
}
