import CoreGraphics
import Foundation
import Testing

@testable import TinyCache

/// A widget cannot read a file in iCloud Drive that is not on the device, and
/// its reading does not fetch one: Syd's phone, 2026-10-11. No test can put a
/// file in iCloud Drive, so which files are on the device is told to the
/// source here, and what it asks to be fetched is collected.
@Suite("Files that are not on the device")
struct DeviceFilesTests {
    let box = CGSize(width: 200, height: 200)

    /// Files whose names begin "cloud" are not on the device.
    func device(asking asked: Collected<[String]> = Collected()) -> DeviceFiles {
        DeviceFiles(
            isOnDevice: { !$0.lastPathComponent.hasPrefix("cloud") },
            fetch: { asked.add($0.map(\.lastPathComponent).sorted()) })
    }

    @Test("A folder's pictures are picked from the files that are on the device")
    func picksWhatIsHere() throws {
        let scratch = try ScratchFolder()
        for name in ["here-1.jpg", "here-2.jpg", "cloud-1.jpg", "cloud-2.jpg", "cloud-3.jpg"] {
            try scratch.picture(name)
        }

        let found = try FolderSource(folder: scratch.url, device: device()).pictures(10)

        #expect(Set(found.map(\.lastPathComponent)) == ["here-1.jpg", "here-2.jpg"])
    }

    @Test("Some of the files passed over are asked for, no more than were to be picked")
    func asksForSome() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("here.jpg")
        for number in 1...8 { try scratch.picture("cloud-\(number).jpg") }
        let asked = Collected<[String]>()

        _ = try FolderSource(folder: scratch.url, device: device(asking: asked)).pictures(2)

        let files = try #require(asked.values.first)
        #expect(asked.values.count == 1)
        #expect(files.count == 2)
        #expect(files.allSatisfy { $0.hasPrefix("cloud") })
    }

    @Test("Nothing is asked for when every file is on the device")
    func asksForNothing() throws {
        let scratch = try ScratchFolder()
        try scratch.picture("here-1.jpg")
        try scratch.picture("here-2.jpg")
        let asked = Collected<[String]>()

        _ = try FolderSource(folder: scratch.url, device: device(asking: asked)).pictures(2)

        #expect(asked.values.isEmpty)
    }

    @Test("With none on the device the files are asked for, and tried all the same")
    func noneHere() async throws {
        let scratch = try ScratchFolder()
        try scratch.picture("pictures/cloud-1.jpg", width: 800, height: 600)
        let asked = Collected<[String]>()
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"), device: device(asking: asked))

        // The app's reading fetches the file, which here is simply there.
        let resize = try await source.writePicture(fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(resize != nil)
        #expect(asked.values == [["cloud-1.jpg"]])
    }

    @Test("A folder counts every picture, on the device or not")
    func countsAll() async throws {
        let scratch = try ScratchFolder()
        try scratch.picture("here.jpg")
        try scratch.picture("cloud-1.jpg")
        try scratch.picture("cloud-2.jpg")
        let source = FolderSource(folder: scratch.url, device: device())

        #expect(try source.pictureCount() == 3)
        #expect(
            try await source.writePictureAndCount(fitting: box, to: scratch.url.appending(path: "written.heic"))
                .pictures == 3)
    }

    @Test("A single file that is not on the device is asked for, and tried all the same")
    func singleFile() async throws {
        let scratch = try ScratchFolder()
        let file = try scratch.picture("cloud-moon.jpg")
        let asked = Collected<[String]>()

        let resize = try await FileSource(file: file, device: device(asking: asked))
            .writePicture(fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(resize != nil)
        #expect(asked.values == [["cloud-moon.jpg"]])
    }

    @Test("A single file that is on the device is not asked for")
    func singleFileHere() async throws {
        let scratch = try ScratchFolder()
        let file = try scratch.picture("moon.jpg")
        let asked = Collected<[String]>()

        _ = try await FileSource(file: file, device: device(asking: asked))
            .writePicture(fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(asked.values.isEmpty)
    }

    // MARK: - Going through the rest

    /// Syd, 2026-10-11: "If a file can't be served, go through the files in
    /// that source sequentially until you find one, or until we determine
    /// that there are zero in that source, and only then, show "No Photos
    /// Found"". When a source is gone through is `SeveralSources`'.
    @Test("Gone through, a folder comes to the one file that gives a picture")
    func goesThroughTheRest() async throws {
        let scratch = try ScratchFolder()
        for number in 1...40 { try scratch.text("pictures/broken-\(number).jpg") }
        try scratch.picture("pictures/good.jpg", width: 800, height: 600)
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"), device: device())

        let resize = try await source.writePictureGoingThrough(
            fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(resize?.writtenWidth == 200)
    }

    @Test("A file that is not on the device is come to once every one that is has given nothing")
    func comesToWhatIsAway() async throws {
        let scratch = try ScratchFolder()
        for number in 1...10 { try scratch.text("pictures/here-\(number).jpg") }
        // Read by the app, whose reading fetches it.
        try scratch.picture("pictures/cloud-good.jpg", width: 800, height: 600)
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"), device: device())

        let resize = try await source.writePictureGoingThrough(
            fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(resize?.writtenWidth == 200)
    }

    /// Syd, 2026-10-11: "I prefer for the widget to try until the system
    /// kills it or it runs out of files". One file that is not on the device
    /// failing to read is no reason to pass over the others like it: one of
    /// them may have come since.
    @Test("Every file that is not on the device is tried, however many before it gave nothing")
    func triesEveryFileThatIsAway() async throws {
        let scratch = try ScratchFolder()
        for number in 1...40 { try scratch.text("pictures/cloud-\(number).jpg") }
        try scratch.picture("pictures/cloud-good.jpg", width: 800, height: 600)
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"), device: device())

        let resize = try await source.writePictureGoingThrough(
            fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(resize?.writtenWidth == 200)
    }

    @Test("Gone through with no file giving a picture, a folder has none")
    func noneAfterAll() async throws {
        let scratch = try ScratchFolder()
        for number in 1...10 { try scratch.text("pictures/here-\(number).jpg") }
        for number in 1...10 { try scratch.text("pictures/cloud-\(number).jpg") }
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"), device: device())

        let resize = try await source.writePictureGoingThrough(
            fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(resize == nil)
    }

    @Test("A pick at random does not go through the folder: it gives up after a few")
    func aPickDoesNotGoThrough() async throws {
        let scratch = try ScratchFolder()
        for number in 1...40 { try scratch.text("pictures/broken-\(number).jpg") }
        let source = FolderSource(folder: scratch.url.appending(path: "pictures"), device: device())

        let answer = try await source.writePictureAndCount(fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(answer.resize == nil)
        #expect(answer.pictures == 40)
    }

    // MARK: - Where going through starts

    /// Syd's iPad, 2026-12-11: every pick that fell through to going through
    /// came to the same coin, at every size. Syd chose that it start at a
    /// random file: "3". `Plans/PGR Widgets - iOS.md`, *The same picture at
    /// every size*.
    @Test("Going through starts at the picture it is told to, so what it comes to differs")
    func startsWhereItIsTold() async throws {
        let scratch = try ScratchFolder()
        // Smaller than the box, so each is written at its own width and can
        // be told from the others by it.
        for width in [100, 120, 140] { try scratch.picture("pictures/here-\(width).jpg", width: width, height: 80) }
        var widths: Set<Int> = []

        for start in 0..<3 {
            let source = FolderSource(
                folder: scratch.url.appending(path: "pictures"), device: device(), choosing: { _ in start })
            let resize = try await source.writePictureGoingThrough(
                fitting: box, to: scratch.url.appending(path: "written-\(start).heic"))
            if let width = resize?.writtenWidth { widths.insert(width) }
        }

        #expect(widths == [100, 120, 140])
    }

    @Test("Going through comes round to the pictures before the one it started at")
    func comesRound() async throws {
        let scratch = try ScratchFolder()
        try scratch.text("pictures/here-broken-1.jpg")
        try scratch.text("pictures/here-broken-2.jpg")
        try scratch.picture("pictures/here-good.jpg", width: 100, height: 80)

        for start in 0..<3 {
            let source = FolderSource(
                folder: scratch.url.appending(path: "pictures"), device: device(), choosing: { _ in start })
            let resize = try await source.writePictureGoingThrough(
                fitting: box, to: scratch.url.appending(path: "written-\(start).heic"))

            #expect(resize?.writtenWidth == 100, "starting at \(start)")
        }
    }

    @Test("Where going through starts is chosen from the pictures on the device, then from the rest")
    func startChosenFromEachKind() async throws {
        let scratch = try ScratchFolder()
        try scratch.text("pictures/here-1.jpg")
        try scratch.text("pictures/here-2.jpg")
        for number in 1...3 { try scratch.text("pictures/cloud-\(number).jpg") }
        try scratch.text("pictures/notes.txt")
        let ranges = Collected<Range<Int>>()
        let source = FolderSource(
            folder: scratch.url.appending(path: "pictures"), device: device(),
            choosing: { range in
                ranges.add(range)
                return range.lowerBound
            })

        _ = try await source.writePictureGoingThrough(fitting: box, to: scratch.url.appending(path: "written.heic"))

        #expect(ranges.values == [0..<2, 0..<3])
    }
}
