import Foundation

/// The keyframes' cameras for desktop tools.
///
/// - **Nerfstudio** `transforms.json`: `transform_matrix` is camera-to-world with OpenGL camera axes
///   (+x right, +y up, +z back), exactly ARKit's; intrinsics per frame, no distortion (ARKit's
///   images are undistorted enough for this; Lidarka stores no lens model in format 1).
/// - **COLMAP** text model (`cameras.txt`, `images.txt`, empty `points3D.txt`): world-to-camera with
///   computer-vision axes (+y down, +z forward), quaternion `qw qx qy qz`, one PINHOLE camera per
///   image.
public enum CameraExport {
    public static func nerfstudioTransforms(_ reader: LidarCaptureReader) throws -> Data {
        try nerfstudioTransforms(records: reader.keyframeRecords, width: reader.info.imageWidth, height: reader.info.imageHeight)
    }

    public static func nerfstudioTransforms(records: [LidarFrameRecord], width: Int, height: Int) throws -> Data {
        struct Frame: Encodable {
            let file_path: String
            let transform_matrix: [[Float]]
            let fl_x: Float, fl_y: Float, cx: Float, cy: Float
            let w: Int, h: Int
        }
        struct Transforms: Encodable {
            let camera_model = "PINHOLE"
            let w: Int, h: Int
            let fl_x: Float, fl_y: Float, cx: Float, cy: Float
            let frames: [Frame]
        }
        let frames: [Frame] = records.compactMap { record in
            guard let path = record.keyframe, let pose = record.cameraToWorld,
                  let k = record.colorIntrinsics(width: width, height: height) else { return nil }
            return Frame(file_path: path, transform_matrix: pose.rows, fl_x: k.fx, fl_y: k.fy, cx: k.cx, cy: k.cy, w: width, h: height)
        }
        let first = frames.first
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Transforms(
            w: width, h: height, fl_x: first?.fl_x ?? 0, fl_y: first?.fl_y ?? 0, cx: first?.cx ?? 0, cy: first?.cy ?? 0,
            frames: frames))
    }

    /// `cameras.txt`, `images.txt`, `points3D.txt` for `colmap` with `images/` beside them.
    public static func colmapText(_ reader: LidarCaptureReader) -> [(name: String, contents: String)] {
        colmapText(records: reader.keyframeRecords, width: reader.info.imageWidth, height: reader.info.imageHeight)
    }

    public static func colmapText(records: [LidarFrameRecord], width: Int, height: Int) -> [(name: String, contents: String)] {
        var cameras = "# Camera list with one line of data per camera:\n#   CAMERA_ID, MODEL, WIDTH, HEIGHT, PARAMS[]\n"
        var images = "# Image list with two lines of data per image:\n#   IMAGE_ID, QW, QX, QY, QZ, TX, TY, TZ, CAMERA_ID, NAME\n#   POINTS2D[] as (X, Y, POINT3D_ID)\n"
        var id = 0
        for record in records {
            guard let path = record.keyframe, let pose = record.cameraToWorld,
                  let k = record.colorIntrinsics(width: width, height: height) else { continue }
            id += 1
            cameras += "\(id) PINHOLE \(width) \(height) \(number(k.fx)) \(number(k.fy)) \(number(k.cx)) \(number(k.cy))\n"
            // ARKit camera axes → computer vision: flip y and z, then invert.
            let cv = RigidTransform(columns: (pose.columns.0, -pose.columns.1, -pose.columns.2), translation: pose.translation)
            let worldToCamera = cv.inverse
            let q = quaternion(worldToCamera)
            let t = worldToCamera.translation
            let name = path.hasPrefix("images/") ? String(path.dropFirst("images/".count)) : path
            images += "\(id) \(number(q.w)) \(number(q.x)) \(number(q.y)) \(number(q.z)) \(number(t.x)) \(number(t.y)) \(number(t.z)) \(id) \(name)\n\n"
        }
        return [
            ("cameras.txt", cameras),
            ("images.txt", images),
            ("points3D.txt", "# 3D point list (empty: run point_triangulator with these poses)\n"),
        ]
    }

    /// The rotation's unit quaternion (w ≥ 0).
    static func quaternion(_ transform: RigidTransform) -> (w: Float, x: Float, y: Float, z: Float) {
        let (c0, c1, c2) = transform.columns
        let m00 = c0.x, m10 = c0.y, m20 = c0.z
        let m01 = c1.x, m11 = c1.y, m21 = c1.z
        let m02 = c2.x, m12 = c2.y, m22 = c2.z
        let trace = m00 + m11 + m22
        var q: (w: Float, x: Float, y: Float, z: Float)
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            q = (0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s)
        } else if m00 > m11 && m00 > m22 {
            let s = (1 + m00 - m11 - m22).squareRoot() * 2
            q = ((m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s)
        } else if m11 > m22 {
            let s = (1 + m11 - m00 - m22).squareRoot() * 2
            q = ((m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s)
        } else {
            let s = (1 + m22 - m00 - m11).squareRoot() * 2
            q = ((m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s)
        }
        if q.w < 0 { q = (-q.w, -q.x, -q.y, -q.z) }
        let norm = (q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z).squareRoot()
        return (q.w / norm, q.x / norm, q.y / norm, q.z / norm)
    }

    /// Locale-independent, up to 7 significant decimals.
    static func number(_ value: Float) -> String {
        var text = String(format: "%.7f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
        while text.contains(".") && (text.hasSuffix("0") || text.hasSuffix(".")) { text.removeLast() }
        return text == "-0" ? "0" : text
    }
}
