// What a widget extension remembers of each picture it deals, from one process
// to the next. `Plans/PGR Widgets - iOS.md`, *A record for each picture*.

import Foundation
import OSLog
import PhotosGoRoundAgentAPI

public struct PictureRecords: Sendable {
    /// What is done to a picture on the way to being shown.
    public enum Stage: String, Codable, Sendable, CaseIterable {
        case download
        case vision
        case shrink
    }

    public enum Outcome: String, Codable, Sendable {
        case pending
        case succeeded
        case failed
    }

    public struct Mark: Codable, Sendable, Equatable {
        public let outcome: Outcome
        public let process: UUID
    }

    public let folder: URL

    /// Which process this is, written with every mark.
    public let process: UUID

    public init(folder: URL, process: UUID) {
        self.folder = folder
        self.process = process
    }

    /// Whether Vision has answered in this process: its model is loaded
    /// then, and stays loaded, so asking it again costs much less. Kept here
    /// because a record is one for the life of a process.
    public var visionHasAnswered: Bool { vision.answered }

    public func noteVisionAnswered() { vision.note() }

    private final class VisionAnswered: @unchecked Sendable {
        private let lock = NSLock()
        private var held = false

        var answered: Bool { lock.withLock { held } }

        func note() { lock.withLock { held = true } }
    }

    private let vision = VisionAnswered()

    public init(folder: URL) {
        self.init(folder: folder, process: UUID())
    }

    /// Marks `stage` pending, on disk, before it starts: a process ended in
    /// the middle of it leaves the mark behind.
    public func begin(_ stage: Stage, for origin: PictureOrigin) {
        set(.pending, of: stage, for: origin)
    }

    public func end(_ stage: Stage, for origin: PictureOrigin, succeeded: Bool) {
        set(succeeded ? .succeeded : .failed, of: stage, for: origin)
    }

    public func mark(_ stage: Stage, for origin: PictureOrigin) -> Mark? {
        Self.lock.withLock { read(origin)?.marks[stage] }
    }

    /// Whether `stage` was begun by another process and never ended: that
    /// process was ended in the middle of it.
    public func leftPending(_ stage: Stage, for origin: PictureOrigin) -> Bool {
        guard let mark = mark(stage, for: origin) else { return false }
        return mark.outcome == .pending && mark.process != process
    }

    /// One picture's marks, as its file holds them. The picture is in it
    /// too, so that two whose names hash alike are told apart.
    private struct Record: Codable {
        let origin: PictureOrigin
        var marks: [Stage: Mark]
    }

    /// One process at a time reads and writes a record: several widgets are
    /// answered at once in one process.
    private static let lock = NSLock()

    private func set(_ outcome: Outcome, of stage: Stage, for origin: PictureOrigin) {
        Self.lock.withLock {
            var record = read(origin) ?? Record(origin: origin, marks: [:])
            record.marks[stage] = Mark(outcome: outcome, process: process)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try JSONEncoder().encode(record).write(to: file(for: origin), options: .atomic)
            } catch {
                Log.widget.error(
                    """
                    \(Log.widgetsTag, privacy: .public) could not mark \(stage.rawValue, privacy: .public) \
                    \(outcome.rawValue, privacy: .public): \(String(describing: error), privacy: .public)
                    """)
            }
        }
    }

    private func read(_ origin: PictureOrigin) -> Record? {
        guard
            let data = try? Data(contentsOf: file(for: origin)),
            let record = try? JSONDecoder().decode(Record.self, from: data),
            record.origin == origin
        else { return nil }
        return record
    }

    /// One file for each picture, named for it, so that no other picture's
    /// record is read to find it.
    private func file(for origin: PictureOrigin) -> URL {
        let key =
            switch origin {
            case .photo(let identifier): "photo|" + identifier
            case .file(let path): "file|" + path
            }
        // FNV-1a, 64 bits: the same in every process, as Swift's `Hasher`
        // is not.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return folder.appending(path: String(hash, radix: 16) + ".json")
    }
}
