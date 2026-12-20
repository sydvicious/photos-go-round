import CoreGraphics
import Foundation
import PhotosGoRoundAgentAPI
import Testing

@testable import TinyCache

/// A resizer that keeps a record of each picture it writes: Vision and the
/// shrink are marked pending before they start, and Vision left pending by a
/// process that was ended is not asked again. `Plans/PGR Widgets - iOS.md`,
/// *A record for each picture*.
@Suite("Writing a picture with a record kept of it")
struct RecordedResizeTests {
    let box = CGSize(width: 400, height: 400)

    /// Counts how often Vision was asked, and what the record said each time.
    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var marks: [PictureRecords.Mark?] = []

        var count: Int { lock.withLock { marks.count } }
        var seen: [PictureRecords.Mark?] { lock.withLock { marks } }

        func add(_ mark: PictureRecords.Mark?) { lock.withLock { marks.append(mark) } }
    }

    func resizer(_ records: PictureRecords, asked: Asked, origin: PictureOrigin) -> PictureResizer {
        PictureResizer(
            framing: .fill,
            finding: { _ in
                asked.add(records.mark(.vision, for: origin))
                return .middle
            },
            records: records)
    }

    @Test("Vision is marked pending while it looks, and succeeded once it has")
    func visionMarked() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let origin = PictureOrigin.file(original.path(percentEncoded: false))
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let asked = Asked()

        try await resizer(records, asked: asked, origin: origin)
            .write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))

        #expect(asked.seen.map { $0?.outcome } == [.pending])
        #expect(records.mark(.vision, for: origin)?.outcome == .succeeded)
    }

    @Test("Vision left pending by an ended process is not asked again, and the picture is still written")
    func visionLeftPending() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let origin = PictureOrigin.file(original.path(percentEncoded: false))
        let folder = scratch.url.appending(path: "records")
        PictureRecords(folder: folder, process: UUID()).begin(.vision, for: origin)
        let records = PictureRecords(folder: folder, process: UUID())
        let asked = Asked()
        let resized = scratch.url.appending(path: "resized.jpg")

        let resize = try await resizer(records, asked: asked, origin: origin).write(original, fitting: box, to: resized)

        #expect(asked.count == 0)
        #expect(resize.writtenWidth == 400)
        #expect(resize.writtenHeight == 400)
    }

    @Test("The shrink is marked succeeded once the picture is written")
    func shrinkMarked() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let origin = PictureOrigin.file(original.path(percentEncoded: false))
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))

        try await resizer(records, asked: Asked(), origin: origin)
            .write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))

        #expect(records.mark(.shrink, for: origin)?.outcome == .succeeded)
    }

    /// A PNG: with a record kept, a JPEG in bands is not refused.
    @Test("A picture passed over as too large was never begun, so nothing is marked")
    func passedOverIsNotMarked() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.png", width: 2000, height: 1000)
        let origin = PictureOrigin.file(original.path(percentEncoded: false))
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 29, of: 30), framing: .fill, finding: { _ in .middle },
            records: records)

        await #expect(throws: PictureResizer.Failure.self) {
            try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.png"))
        }

        #expect(records.mark(.shrink, for: origin) == nil)
        #expect(records.mark(.vision, for: origin) == nil)
    }

    /// A photograph from Photos is shrunk from a copy whose name is new each
    /// time; it is recorded under its identifier.
    @Test("A picture written under an origin of its own is marked under that origin")
    func underItsOrigin() async throws {
        let scratch = try ScratchFolder()
        let copy = try scratch.picture(".photograph-1234", width: 2000, height: 1000)
        let origin = PictureOrigin.photo("ABC-123/L0/001")
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))

        try await resizer(records, asked: Asked(), origin: origin)
            .write(copy, fitting: box, to: scratch.url.appending(path: "resized.jpg"), origin: origin)

        #expect(records.mark(.shrink, for: origin)?.outcome == .succeeded)
        #expect(records.mark(.vision, for: origin)?.outcome == .succeeded)
        #expect(records.mark(.shrink, for: .file(copy.path(percentEncoded: false))) == nil)
    }

    // MARK: - A shrink left pending

    /// Syd, 2026-12-11: "1". A picture whose shrink ended a process is passed
    /// over from then on, and its source told, as for one no widget can show.
    @Test("A picture whose shrink was left pending by an ended process is passed over for good")
    func shrinkLeftPending() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let origin = PictureOrigin.file(original.path(percentEncoded: false))
        let folder = scratch.url.appending(path: "records")
        PictureRecords(folder: folder, process: UUID()).begin(.shrink, for: origin)
        let records = PictureRecords(folder: folder, process: UUID())
        let resized = scratch.url.appending(path: "resized.jpg")

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: true)) {
            try await resizer(records, asked: Asked(), origin: origin).write(original, fitting: box, to: resized)
        }
        #expect(!FileManager.default.fileExists(atPath: resized.path(percentEncoded: false)))
    }

    // MARK: - The JPEG guard, where a record is kept

    /// Syd, 2026-12-11: "1". With a record kept, a JPEG that ends the process
    /// is passed over the next time, so it is no longer refused beforehand.
    @Test("With a record kept, a JPEG in bands is shrunk to cover the box with less left than it is reckoned at")
    func jpegTriedWithARecord() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 20, of: 30), framing: .fill, finding: { _ in .middle },
            records: records)

        let resize = try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))

        #expect(resize.writtenWidth == 400)
        #expect(resize.writtenHeight == 400)
    }

    @Test("Without a record, the same JPEG is still passed over")
    func jpegRefusedWithoutARecord() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 20, of: 30), framing: .fill, finding: { _ in .middle })

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: false)) {
            try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))
        }
    }

    @Test("With a record kept, a PNG in bands is still refused")
    func pngStillRefused() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.png", width: 2000, height: 1000)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 20, of: 30), framing: .fill, finding: { _ in .middle },
            records: records)

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: false)) {
            try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.png"))
        }
    }

    // MARK: - Vision, once it has answered

    /// Syd, 2026-12-11: "1". Once Vision has answered in a process, asking it
    /// again costs what a repeat does, not its first loading.
    @Test("Once Vision has answered in the process, it is asked again with less left than its first asking needs")
    func visionAgainWithLessLeft() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let asked = Asked()
        func resizer(held: Int64) -> PictureResizer {
            PictureResizer(
                memory: FillTests.memory(held: held, of: 30), framing: .fill,
                finding: { _ in
                    asked.add(nil)
                    return .middle
                }, records: records)
        }

        try await resizer(held: 4).write(original, fitting: box, to: scratch.url.appending(path: "first.jpg"))
        try await resizer(held: 20).write(original, fitting: box, to: scratch.url.appending(path: "again.jpg"))

        #expect(asked.count == 2)
    }

    @Test("Before Vision has answered in the process, it is not asked with that little left, and the picture is still written")
    func visionFirstWithLessLeft() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let asked = Asked()
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 20, of: 30), framing: .fill,
            finding: { _ in
                asked.add(nil)
                return .middle
            }, records: records)

        let resize = try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))

        #expect(asked.count == 0)
        #expect(resize.writtenWidth == 400)
    }

    /// A picture small enough to shrink in one piece, with room for the
    /// shrink and for asking Vision again, but not for its first loading.
    @Test("In one piece too, Vision is asked again once it has answered, and not before")
    func visionAgainInOnePiece() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("small.jpg", width: 900, height: 700)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let asked = Asked()
        func resizer(held: Int64) -> PictureResizer {
            PictureResizer(
                memory: FillTests.memory(held: held, of: 30), framing: .fill,
                finding: { _ in
                    asked.add(nil)
                    return .middle
                }, records: records)
        }

        try await resizer(held: 12).write(original, fitting: box, to: scratch.url.appending(path: "before.jpg"))
        #expect(asked.count == 0)

        try await resizer(held: 4).write(original, fitting: box, to: scratch.url.appending(path: "first.jpg"))
        try await resizer(held: 12).write(original, fitting: box, to: scratch.url.appending(path: "again.jpg"))
        #expect(asked.count == 2)
    }

    @Test("Without a record, Vision is reckoned at its first loading every time")
    func visionWithoutARecord() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("small.jpg", width: 900, height: 700)
        let asked = Asked()
        func resizer(held: Int64) -> PictureResizer {
            PictureResizer(
                memory: FillTests.memory(held: held, of: 30), framing: .fill,
                finding: { _ in
                    asked.add(nil)
                    return .middle
                })
        }

        try await resizer(held: 4).write(original, fitting: box, to: scratch.url.appending(path: "first.jpg"))
        try await resizer(held: 12).write(original, fitting: box, to: scratch.url.appending(path: "again.jpg"))

        #expect(asked.count == 1)
    }

    // MARK: - HEIC, where a record is kept

    /// Syd, 2026-12-11: "1". A HEIC is treated as a JPEG in bands is.
    @Test("With a record kept, a HEIC is shrunk to cover the box with less left than it is reckoned at")
    func heicTriedWithARecord() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.heic", width: 2000, height: 1000)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 20, of: 30), framing: .fill, finding: { _ in .middle },
            records: records)

        let resize = try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))

        #expect(resize.writtenWidth == 400)
        #expect(resize.writtenHeight == 400)
    }

    @Test("Without a record, the same HEIC is still passed over")
    func heicRefusedWithoutARecord() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.heic", width: 2000, height: 1000)
        let resizer = PictureResizer(
            memory: FillTests.memory(held: 20, of: 30), framing: .fill, finding: { _ in .middle })

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: false)) {
            try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))
        }
    }

    @Test("Once Vision has answered, a HEIC is asked of with less left than its shrink is reckoned at")
    func heicVisionAgain() async throws {
        let scratch = try ScratchFolder()
        let first = try scratch.picture("first.jpg", width: 2000, height: 1000)
        let heic = try scratch.picture("wide.heic", width: 2000, height: 1000)
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let asked = Asked()
        func resizer(held: Int64) -> PictureResizer {
            PictureResizer(
                memory: FillTests.memory(held: held, of: 30), framing: .fill,
                finding: { _ in
                    asked.add(nil)
                    return .middle
                }, records: records)
        }

        try await resizer(held: 4).write(first, fitting: box, to: scratch.url.appending(path: "first-out.jpg"))
        try await resizer(held: 20).write(heic, fitting: box, to: scratch.url.appending(path: "heic-out.jpg"))

        #expect(asked.count == 2)
    }

    @Test("A resizer framed again keeps its record")
    func framedKeepsRecords() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let origin = PictureOrigin.file(original.path(percentEncoded: false))
        let records = PictureRecords(folder: scratch.url.appending(path: "records"))
        let resizer = PictureResizer(finding: { _ in .middle }, records: records).framed(.fill)

        try await resizer.write(original, fitting: box, to: scratch.url.appending(path: "resized.jpg"))

        #expect(records.mark(.vision, for: origin)?.outcome == .succeeded)
    }
}
