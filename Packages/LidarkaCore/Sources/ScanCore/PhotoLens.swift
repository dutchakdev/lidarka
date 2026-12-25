/// One choice in the photo camera's row: a camera of the phone, or the main one's middle at 2×.
public struct PhotoLens: Equatable, Hashable, Identifiable, Sendable {
    /// As Camera names it: 0.5, 1, 2, 4. The main camera is 1.
    public var zoom: Double
    /// Its photos carry the distances LiDAR measured, so they know the real size.
    public var hasDepth: Bool

    public var id: Double { zoom }

    public init(zoom: Double, hasDepth: Bool) {
        self.zoom = zoom
        self.hasDepth = hasDepth
    }

    /// The names of a phone's cameras, from the factors at which its joint camera moves on from one to the
    /// next, widest first. `main`: which of them is the main one.
    public static func zooms(switchingAt factors: [Double], main: Int) -> [Double] {
        let starts = [1] + factors
        guard starts.indices.contains(main), starts.allSatisfy({ $0 > 0 }) else { return [] }
        // 0.5 and 1, 4.2 and 4: as short as Camera has them.
        return starts.map { ($0 / starts[main] * 2).rounded() / 2 }
    }

    /// The camera to begin with: the person's choice while the phone has it. A thing gets 2×, where it fills
    /// the frame from a hand's reach without bending, unless that costs its size; a place gets the main one.
    public static func first(for subject: PhotoSubject, of lenses: [PhotoLens], chosen: Double? = nil) -> PhotoLens? {
        if let chosen, let lens = lenses.first(where: { $0.zoom == chosen }) { return lens }
        let main = lenses.first { $0.zoom == 1 } ?? lenses.first
        guard subject == .object, let main, let close = lenses.first(where: { $0.zoom == 2 }), close.hasDepth || !main.hasDepth
        else { return main }
        return close
    }
}
