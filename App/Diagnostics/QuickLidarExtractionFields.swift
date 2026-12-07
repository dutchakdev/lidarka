import FusionCore

extension QuickLidarReconstruction.GeometryReport {
    /// The final surface's extraction (docs/dev/quick-lidar.md «Пам'ять фіналізації») in `ql_finalize`
    /// and `lidar_replay_finalize`: its stride, the triangles predicted at that stride and at stride 1
    /// (`extracted_tri` is the actual count), the memory budget and the bytes predicted, the
    /// extraction's own peak, the attempts and whether the surface was cut short.
    var extractionFields: Log.Fields {
        let e = extraction
        var fields: Log.Fields = ["extract_stride": .int(e.stride), "extract_peak_mb": .megabytes(e.peakBytes)]
        if e.budgetBytes > 0 {
            fields["extract_budget_mb"] = .megabytes(e.budgetBytes)
            fields["extract_predicted_tri"] = .int(e.predictedTriangles)
            fields["extract_predicted_full_tri"] = .int(e.predictedFullTriangles)
            fields["extract_predicted_mb"] = .megabytes(e.predictedBytes)
            fields["extract_attempts"] = .int(e.attempts)
        }
        if e.truncated { fields["extract_truncated"] = true }
        return fields
    }
}
