import Foundation
import Testing

@testable import TinyCache

/// What a widget extension remembers of each picture it deals, from one
/// process to the next. Syd, 2026-12-11: "When it is dealt, we check the cache
/// and see what happened last time we tried it." `Plans/PGR Widgets - iOS.md`,
/// *A record for each picture*.
@Suite("A record for each picture")
struct PictureRecordsTests {
    let photo = PictureOrigin.photo("ABC-123/L0/001")
    let file = PictureOrigin.file("/Pictures/Album Covers/Cover.jpeg")

    @Test("A picture never dealt has no mark for any stage")
    func neverDealt() throws {
        let scratch = try ScratchFolder()
        let records = PictureRecords(folder: scratch.url)

        for stage in PictureRecords.Stage.allCases {
            #expect(records.mark(stage, for: photo) == nil)
            #expect(!records.leftPending(stage, for: photo))
        }
    }

    @Test("A stage begun is pending, and this process's own pending is not left behind")
    func begun() throws {
        let scratch = try ScratchFolder()
        let records = PictureRecords(folder: scratch.url)

        records.begin(.vision, for: photo)

        #expect(records.mark(.vision, for: photo)?.outcome == .pending)
        #expect(!records.leftPending(.vision, for: photo))
    }

    @Test("A stage ended says how it went", arguments: [true, false])
    func ended(_ succeeded: Bool) throws {
        let scratch = try ScratchFolder()
        let records = PictureRecords(folder: scratch.url)

        records.begin(.shrink, for: file)
        records.end(.shrink, for: file, succeeded: succeeded)

        #expect(records.mark(.shrink, for: file)?.outcome == (succeeded ? .succeeded : .failed))
    }

    /// The whole point: a process ended in the middle of a stage leaves its
    /// mark, and the next process finds it.
    @Test("Pending written by another process is left behind, and seen by the next")
    func leftBehind() throws {
        let scratch = try ScratchFolder()
        let ended = PictureRecords(folder: scratch.url, process: UUID())
        let next = PictureRecords(folder: scratch.url, process: UUID())

        ended.begin(.vision, for: photo)

        #expect(next.leftPending(.vision, for: photo))
    }

    @Test("Pending that another process ended is not left behind")
    func endedByAnother() throws {
        let scratch = try ScratchFolder()
        let earlier = PictureRecords(folder: scratch.url, process: UUID())
        let next = PictureRecords(folder: scratch.url, process: UUID())

        earlier.begin(.vision, for: photo)
        earlier.end(.vision, for: photo, succeeded: true)

        #expect(!next.leftPending(.vision, for: photo))
    }

    @Test("Each stage is marked on its own")
    func stagesApart() throws {
        let scratch = try ScratchFolder()
        let records = PictureRecords(folder: scratch.url)

        records.begin(.vision, for: photo)
        records.begin(.shrink, for: photo)
        records.end(.shrink, for: photo, succeeded: true)

        #expect(records.mark(.vision, for: photo)?.outcome == .pending)
        #expect(records.mark(.shrink, for: photo)?.outcome == .succeeded)
        #expect(records.mark(.download, for: photo) == nil)
    }

    @Test("Each picture is marked on its own, a photograph apart from a file of the same name")
    func picturesApart() throws {
        let scratch = try ScratchFolder()
        let records = PictureRecords(folder: scratch.url)
        let sameName = PictureOrigin.file("ABC-123/L0/001")

        records.begin(.vision, for: photo)

        #expect(records.mark(.vision, for: file) == nil)
        #expect(records.mark(.vision, for: sameName) == nil)
    }

    @Test("A folder that cannot be written to marks nothing, and says nothing is pending")
    func cannotWrite() throws {
        let scratch = try ScratchFolder()
        // A file where the folder would be.
        let blocked = try scratch.text("records")
        let records = PictureRecords(folder: blocked)

        records.begin(.vision, for: photo)

        #expect(records.mark(.vision, for: photo) == nil)
        #expect(!records.leftPending(.vision, for: photo))
    }
}
