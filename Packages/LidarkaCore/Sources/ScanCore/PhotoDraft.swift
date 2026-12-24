import Foundation

/// Photos taken or picked for a model that isn't made yet. The list lies beside them and is written after
/// every change, so photos taken with the app's camera survive a call, a crash and a closed sheet.
public struct PhotoDraft: Codable, Equatable, Sendable {
    public struct Photo: Codable, Equatable, Sendable {
        /// The content's digest: a photo picked twice is kept once.
        public var id: String
        /// The file's name in the draft's folder.
        public var file: String
        /// Its place among everything picked and taken.
        public var index: Int
        /// What the app's camera took it as; nil for a photo from the library or Files.
        public var shotAs: PhotoSubject?
        /// The camera's slot, among those of `shotAs`; nil for a photo without one.
        public var slot: PhotoGuide.Slot?
        /// It carries the distances LiDAR measured.
        public var hasDepth: Bool

        public init(
            id: String, file: String, index: Int, shotAs: PhotoSubject? = nil, slot: PhotoGuide.Slot? = nil,
            hasDepth: Bool = false
        ) {
            self.id = id
            self.file = file
            self.index = index
            self.shotAs = shotAs
            self.slot = slot
            self.hasDepth = hasDepth
        }
    }

    public static let fileName = "draft.json"

    public var subject: PhotoSubject
    public var photos: [Photo]

    public init(subject: PhotoSubject, photos: [Photo] = []) {
        self.subject = subject
        self.photos = photos
    }

    /// The draft in `folder`, without the photos whose files are gone; nil when there is none to go on with.
    public static func read(from folder: URL, fileManager: FileManager = .default) -> PhotoDraft? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)),
              var draft = try? JSONDecoder().decode(PhotoDraft.self, from: data)
        else { return nil }
        draft.photos = draft.photos
            .filter { photo in
                ScanManifest.isSafeRelativePath(photo.file) && !photo.file.contains("/")
                    && fileManager.fileExists(atPath: folder.appendingPathComponent(photo.file).path)
            }
            .sorted { $0.index < $1.index }
        return draft.photos.isEmpty ? nil : draft
    }

    public func write(to folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}
