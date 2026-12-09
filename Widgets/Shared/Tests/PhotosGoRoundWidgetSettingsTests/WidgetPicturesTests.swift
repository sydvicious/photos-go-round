import CoreGraphics
import Foundation
import PhotosGoRoundAgentAPI
import PhotosGoRoundWidgetFace
import Synchronization
import Testing

@testable import PhotosGoRoundWidgetSettings
@testable import TinyCache

/// A Photos library that answers from a script, and counts the pictures asked
/// of it. With the script used up it gives a picture.
final class ScriptedLibrary: PhotoLibraryPictures {
    enum Answer { case picture, timeout }

    private let script: Mutex<[Answer]>
    private let asked = Mutex(0)

    var timesAsked: Int { asked.withLock { $0 } }

    init(_ script: [Answer]) {
        self.script = Mutex(script)
    }

    func picture(
        inCollection identifier: String, fitting box: CGSize, pick: PicturePick
    ) throws -> LibraryPicture? {
        asked.withLock { $0 += 1 }
        switch script.withLock({ $0.isEmpty ? Answer.picture : $0.removeFirst() }) {
        case .picture:
            return LibraryPicture(
                image: try makeImage(width: 40, height: 30), originalWidth: 4032, originalHeight: 3024)
        case .timeout:
            throw TimedOut(after: .seconds(15))
        }
    }

    func count(inCollection identifier: String) throws -> Int { 3 }

    func selectedPicture(fitting box: CGSize, pick: PicturePick) throws -> LibraryPicture? { nil }

    func selectedCount() throws -> Int { 0 }
}

@Suite("What a widget shows each time the system wakes it")
struct WidgetPicturesTests {
    let box = CGSize(width: 200, height: 200)
    let album = SourceSpec(kind: .photosCollection, locator: "A1")
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: Caches no widget has any more

    func folders(in root: ScratchFolder) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.url.path(percentEncoded: false)).sorted()
    }

    @Test("A cache whose setting no widget has is cleared away, and the others are left")
    func clearsAway() throws {
        let root = try ScratchFolder()
        for name in ["systemSmall", "systemSmall-300", "systemSmall-1800", "systemLarge-300"] {
            try root.picture("\(name)/492x492/sources-1/shown/0000000001-AAAA.jpg")
        }

        let cleared = WidgetPictures.clearAway(in: root.url, keeping: ["systemSmall-1800", "systemLarge-300"])

        #expect(cleared.sorted() == ["systemSmall", "systemSmall-300"])
        #expect(try folders(in: root) == ["systemLarge-300", "systemSmall-1800"])
    }

    @Test("With no widget known of, nothing is cleared away: the list could not be had")
    func clearsNothingWithoutAList() throws {
        let root = try ScratchFolder()
        try root.picture("systemSmall-300/492x492/sources-1/shown/0000000001-AAAA.jpg")

        #expect(WidgetPictures.clearAway(in: root.url, keeping: []).isEmpty)
        #expect(try folders(in: root) == ["systemSmall-300"])
    }

    @Test("A file beside the caches is left alone, and so is a folder that is not there")
    func clearsOnlyFolders() throws {
        let root = try ScratchFolder()
        try root.picture("systemSmall-300/492x492/sources-1/shown/0000000001-AAAA.jpg")
        _ = try root.text("notes.txt")

        #expect(WidgetPictures.clearAway(in: root.url, keeping: ["systemLarge-300"]) == ["systemSmall-300"])
        #expect(try folders(in: root) == ["notes.txt"])
        #expect(WidgetPictures.clearAway(in: root.url.appending(path: "none"), keeping: ["x"]).isEmpty)
    }

    // MARK: When Photos does not answer

    @Test("When Photos does not answer and nothing has been shown, it says No Photos found, and asks once")
    func timedOutWithNothing() async throws {
        let cache = try ScratchFolder()
        let library = ScriptedLibrary([.timeout])
        let widget = WidgetPictures(directory: cache.url, library: library)

        #expect(await widget.turn(from: [album], fitting: box, at: start) == .noPhotos)

        #expect(library.timesAsked == 1)
        #expect(widget.wait(at: start) == 5)
    }

    @Test("When Photos does not answer, the picture already showing stays, with nothing over it")
    func timedOutWithAPicture() async throws {
        let cache = try ScratchFolder()
        let widget = WidgetPictures(directory: cache.url, library: ScriptedLibrary([.picture, .timeout]))

        let shown = await widget.turn(from: [album], fitting: box, at: start)
        let held = await widget.turn(from: [album], fitting: box, at: start + 300)

        #expect(isPicture(shown))
        #expect(isPicture(held))
        #expect(file(held) == file(shown))
        #expect(widget.wait(at: start + 300) == 5)
    }

    @Test("The picture stays as it is through the wait, and the next comes when Photos answers")
    func heldUntilAnswered() async throws {
        let cache = try ScratchFolder()
        let widget = WidgetPictures(directory: cache.url, library: ScriptedLibrary([.picture, .timeout]))
        let shown = await widget.turn(from: [album], fitting: box, at: start)
        _ = await widget.turn(from: [album], fitting: box, at: start + 300)

        let during = await widget.turn(from: [album], fitting: box, at: start + 302)
        #expect(isPicture(during))
        #expect(file(during) == file(shown))
        #expect(isPicture(await widget.turn(from: [album], fitting: box, at: start + 305)))
    }

    @Test("It asks nothing more until the wait is over, and then makes a new request")
    func waitsBeforeAskingAgain() async throws {
        let cache = try ScratchFolder()
        let library = ScriptedLibrary([.timeout, .picture])
        let widget = WidgetPictures(directory: cache.url, library: library)

        #expect(await widget.turn(from: [album], fitting: box, at: start) == .noPhotos)
        #expect(await widget.turn(from: [album], fitting: box, at: start + 2) == .noPhotos)
        #expect(library.timesAsked == 1)

        #expect(isPicture(await widget.turn(from: [album], fitting: box, at: start + 5)))
        #expect(library.timesAsked == 2)
        #expect(widget.wait(at: start + 5) == nil)
    }

    @Test("Each time in a row that Photos does not answer, the wait doubles")
    func waitDoubles() async throws {
        let cache = try ScratchFolder()
        let widget = WidgetPictures(
            directory: cache.url, library: ScriptedLibrary([.timeout, .timeout, .timeout]))

        _ = await widget.turn(from: [album], fitting: box, at: start)
        _ = await widget.turn(from: [album], fitting: box, at: start + 5)
        #expect(widget.wait(at: start + 5) == 10)

        _ = await widget.turn(from: [album], fitting: box, at: start + 15)
        #expect(widget.wait(at: start + 15) == 20)
    }

    @Test("Fetching one ahead starts the wait when Photos does not answer, and asks nothing during it")
    func makeReadyWaits() async throws {
        let cache = try ScratchFolder()
        let library = ScriptedLibrary([.picture, .timeout])
        let widget = WidgetPictures(directory: cache.url, library: library)
        #expect(isPicture(await widget.turn(from: [album], fitting: box, at: start)))

        await widget.makeReady(from: [album], fitting: box, at: start)
        #expect(library.timesAsked == 2)
        #expect(widget.wait(at: start) == 5)

        await widget.makeReady(from: [album], fitting: box, at: start + 1)
        #expect(library.timesAsked == 2)
    }

    @Test("Whoever is measuring is told what each fetch read and wrote: the wake's own, and the one made ahead")
    func tellsOfEachFetch() async throws {
        let cache = try ScratchFolder()
        let fetched = Mutex<[PictureResizer.Resize]>([])
        let widget = WidgetPictures(
            directory: cache.url, library: ScriptedLibrary([]),
            onFetch: { resize in fetched.withLock { $0.append(resize) } })

        #expect(isPicture(await widget.turn(from: [album], fitting: box, at: start)))
        #expect(fetched.withLock { $0.count } == 1)

        await widget.makeReady(from: [album], fitting: box, at: start)
        let all = fetched.withLock { $0 }
        #expect(all.count == 2)
        #expect(all.map(\.originalWidth) == [4032, 4032])
        #expect(all.map(\.writtenWidth) == [40, 40])

        // The one made ahead is what the next wake shows, with nothing fetched.
        #expect(isPicture(await widget.turn(from: [album], fitting: box, at: start + 300)))
        #expect(fetched.withLock { $0.count } == 2)
    }

    /// Room for a fetch from Photos comes and goes with what the extension
    /// holds, so a widget that has none for one now goes on showing what it
    /// has, and tries again at its next wake.
    @Test("When a photograph will not fit for now, the picture showing stays, with nothing over it")
    func noRoomForNow() async throws {
        let cache = try ScratchFolder()
        let megabyte: Int64 = 1_048_576
        let held = Mutex<Int64>(6)
        let widget = WidgetPictures(
            directory: cache.url, library: ScriptedLibrary([]),
            resizer: PictureResizer(memory: {
                let now = held.withLock { $0 }
                return Footprint.Reading(footprint: now * megabyte, resident: now * megabyte, left: (30 - now) * megabyte)
            }))
        let extraLarge = CGSize(width: 1590, height: 757)

        let shown = await widget.turn(from: [album], fitting: extraLarge, at: start)
        // 2 MB left: not enough for even a small picture.
        held.withLock { $0 = 28 }
        let next = await widget.turn(from: [album], fitting: extraLarge, at: start + 300)

        #expect(isPicture(shown))
        #expect(isPicture(next))
        #expect(file(next) == file(shown))
        // Not a wait, as when Photos does not answer: the next wake asks.
        #expect(widget.wait(at: start + 300) == nil)
    }

    @Test("With nothing shown yet and no room for a photograph, it says No Photos found")
    func noRoomAndNothingShown() async throws {
        let cache = try ScratchFolder()
        let megabyte: Int64 = 1_048_576
        let widget = WidgetPictures(
            directory: cache.url, library: ScriptedLibrary([]),
            resizer: PictureResizer(memory: {
                Footprint.Reading(footprint: 28 * megabyte, resident: 28 * megabyte, left: 2 * megabyte)
            }))

        #expect(await widget.turn(from: [album], fitting: CGSize(width: 1590, height: 757), at: start) == .noPhotos)
    }

    @Test("A picture no wake could shrink is passed over, and whoever is listening is told which source it was in")
    func tellsOfASkip() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("large.png", width: 4000, height: 3000)
        let megabyte: Int64 = 1_048_576
        let skipped = Mutex<[SourceSpec]>([])
        let widget = WidgetPictures(
            directory: cache.url,
            // An extension holding 6 MB of a limit of 22.
            resizer: PictureResizer(memory: {
                Footprint.Reading(footprint: 6 * megabyte, resident: 6 * megabyte, left: 16 * megabyte)
            }),
            onSkip: { source in skipped.withLock { $0.append(source) } })

        let face = await widget.turn(from: [folder(pictures)], fitting: CGSize(width: 1590, height: 756))

        #expect(face == .noPhotos)
        #expect(Set(skipped.withLock { $0 }.map(\.locator)) == [folder(pictures).locator])
    }

    // MARK: -

    func folder(_ scratch: ScratchFolder) -> SourceSpec {
        .folder(scratch.url.path(percentEncoded: false))
    }

    func counts(in cache: ScratchFolder) -> Bool {
        FileManager.default.fileExists(
            atPath: cache.url.appending(path: "counts.json").path(percentEncoded: false))
    }

    func isPicture(_ face: WidgetFace.Content) -> Bool {
        if case .picture = face { return true }
        return false
    }

    /// The picture's file by name: the same file can be spelled two ways as a
    /// path, through `/var` and through `/private/var`.
    func file(_ face: WidgetFace.Content) -> String? {
        if case .picture(let file) = face { return file.lastPathComponent }
        return nil
    }

    @Test("With nothing chosen it shows the plain icon")
    func nothingChosen() async throws {
        let cache = try ScratchFolder()

        #expect(await WidgetPictures(directory: cache.url).turn(from: [], fitting: box) == .nothingChosen)
    }

    @Test("Its first picture is the first source's own, and nothing is counted to get it")
    func firstTurn() async throws {
        let empty = try ScratchFolder()
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)

        let face = await WidgetPictures(directory: cache.url).turn(from: [folder(empty), folder(pictures)], fitting: box)

        #expect(isPicture(face))
        #expect(!counts(in: cache))
    }

    @Test("After the first, each picture is picked by how many each source holds")
    func laterTurns() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let widget = WidgetPictures(directory: cache.url)
        let first = await widget.turn(from: [folder(pictures)], fitting: box)

        let second = await widget.turn(from: [folder(pictures)], fitting: box)

        #expect(isPicture(second))
        #expect(file(second) != file(first))
        #expect(counts(in: cache))
    }

    @Test("With sources chosen and no picture in any of them it says No Photos found")
    func noPhotos() async throws {
        let empty = try ScratchFolder()
        let cache = try ScratchFolder()

        #expect(await WidgetPictures(directory: cache.url).turn(from: [folder(empty)], fitting: box) == .noPhotos)
    }

    @Test("A library that refuses is No Photos Access, and any other failure is No Photos found")
    func failures() {
        #expect(WidgetPictures.face(for: SystemPhotoLibraryPictures.Refused(status: "denied")) == .noAccess)
        #expect(WidgetPictures.face(for: CocoaError(.fileReadUnknown)) == .noPhotos)
    }

    @Test("What it showed last can be had at once, for the gallery, without asking any source")
    func last() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let widget = WidgetPictures(directory: cache.url)
        #expect(widget.last(from: [folder(pictures)], fitting: box) == .noPhotos)
        #expect(widget.last(from: [], fitting: box) == .nothingChosen)

        let shown = await widget.turn(from: [folder(pictures)], fitting: box)

        #expect(file(shown) != nil)
        #expect(file(widget.last(from: [folder(pictures)], fitting: box)) == file(shown))
    }

    @Test("A picture made ready ahead of time is the next one shown, with nothing fetched then")
    func madeReady() async throws {
        let pictures = try ScratchFolder()
        let cache = try ScratchFolder()
        let coin = try pictures.picture("coin.png", width: 800, height: 600)
        let widget = WidgetPictures(directory: cache.url)
        _ = await widget.turn(from: [folder(pictures)], fitting: box)

        await widget.makeReady(from: [folder(pictures)], fitting: box)
        try FileManager.default.removeItem(at: coin)

        #expect(isPicture(await widget.turn(from: [folder(pictures)], fitting: box)))
    }

    // MARK: Another Fit, Fill or Actual Size

    /// A widget's cache for one setting, under one folder, as the extension
    /// keeps them.
    func widget(_ framing: Framing, in root: ScratchFolder) -> WidgetPictures {
        WidgetPictures(
            directory: root.url.appending(
                path: WidgetPictures.folder(forFamily: "systemSmall", every: .fiveMinutes, framing: framing)),
            among: root.url, framing: framing)
    }

    func origin(_ face: WidgetFace.Content) -> PictureOrigin? {
        if case .picture(let file) = face { return TinyCache.origin(of: file) }
        return nil
    }

    /// Syd, 2026-10-31: "try to display the same pic in a widget when
    /// changing widget fit/fill/actual size settings".
    @Test("A widget given another framing shows the photograph it was showing, drawn again for it")
    func sameAfterAnotherFraming() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        let earlier = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let sources = [folder(earlier), folder(pictures)]
        let fit = widget(.fit, in: root)
        let shown = await fit.turn(from: sources, fitting: box)
        #expect(origin(shown) != nil)
        // A first wake with no setting before shows the first source's.
        try earlier.picture("dime.png", width: 600, height: 800)
        await #expect(origin(widget(.fill, in: try ScratchFolder()).turn(from: sources, fitting: box)) != origin(shown))

        let filled = await widget(.fill, in: root).turn(from: sources, fitting: box, after: fit)

        #expect(origin(filled) == origin(shown))
        #expect(file(filled) != file(shown))
    }

    /// Syd, 2026-11-01: "please make it where changing the interval keeps
    /// the same picture as well". Each interval has a cache of its own.
    @Test("A widget given another interval shows the photograph it was showing")
    func sameAfterAnotherInterval() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        let earlier = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let sources = [folder(earlier), folder(pictures)]
        let fiveMinutes = widget(.fit, in: root)
        let shown = await fiveMinutes.turn(from: sources, fitting: box)
        try earlier.picture("dime.png", width: 600, height: 800)
        let hourly = WidgetPictures(
            directory: root.url.appending(
                path: WidgetPictures.folder(forFamily: "systemSmall", every: .oneHour, framing: .fit)),
            among: root.url, framing: .fit)

        let again = await hourly.turn(from: sources, fitting: box, after: fiveMinutes)

        #expect(origin(again) == origin(shown))
    }

    /// The other widget with those settings shares the timeline, so it shows
    /// the same. Syd, 2026-11-01.
    @Test("A widget changed to settings another widget has shows its own photograph, not the other's")
    func ownOverAnothers() async throws {
        let theirs = try ScratchFolder()
        let ours = try ScratchFolder()
        let root = try ScratchFolder()
        try theirs.picture("coin.png", width: 800, height: 600)
        let sources = [folder(ours), folder(theirs)]
        let filled = widget(.fill, in: root)
        let other = await filled.turn(from: sources, fitting: box)
        try ours.picture("dime.png", width: 600, height: 800)
        let fit = widget(.fit, in: root)
        let shown = await fit.turn(from: sources, fitting: box)
        #expect(origin(shown) != origin(other))

        let changed = await filled.turn(from: sources, fitting: box, after: fit)

        #expect(origin(changed) == origin(shown))
    }

    @Test("Between Fit and Actual Size, which share their pictures, the same file is shown again")
    func sameFileFitAndActualSize() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        try pictures.picture("dime.png", width: 600, height: 800)
        let fit = widget(.fit, in: root)
        let shown = await fit.turn(from: [folder(pictures)], fitting: box)

        let actual = await widget(.actualSize, in: root).turn(from: [folder(pictures)], fitting: box, after: fit)

        #expect(file(actual) == file(shown))
    }

    @Test("When the photograph cannot be had again, the next picture is shown")
    func nextWhenItCannotBe() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        let coin = try pictures.picture("coin.png", width: 800, height: 600)
        let fit = widget(.fit, in: root)
        let shown = await fit.turn(from: [folder(pictures)], fitting: box)
        try FileManager.default.removeItem(at: coin)
        try pictures.picture("dime.png", width: 600, height: 800)

        let filled = await widget(.fill, in: root).turn(from: [folder(pictures)], fitting: box, after: fit)

        #expect(isPicture(filled))
        #expect(origin(filled) != origin(shown))
    }

    @Test("With nothing shown before, it is any first wake")
    func nothingBefore() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)

        let filled = await widget(.fill, in: root).turn(
            from: [folder(pictures)], fitting: box, after: widget(.fit, in: root))

        #expect(isPicture(filled))
    }

    /// Two sizes of widget, each with a cache of its own under one folder,
    /// as the extension keeps them.
    func sizes(in root: ScratchFolder) -> (small: WidgetPictures, large: WidgetPictures) {
        (
            WidgetPictures(directory: root.url.appending(path: "systemSmall"), among: root.url),
            WidgetPictures(directory: root.url.appending(path: "systemLarge"), among: root.url)
        )
    }

    @Test("In the gallery, a size with no picture of its own shows the last one another size showed")
    func anotherSizesPicture() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let (small, large) = sizes(in: root)
        let shown = await small.turn(from: [folder(pictures)], fitting: box)

        let borrowed = large.last(from: [folder(pictures)], fitting: CGSize(width: 600, height: 600))

        #expect(file(shown) != nil)
        #expect(file(borrowed) == file(shown))
    }

    @Test("Of the other sizes' pictures it takes the one made for the biggest widget")
    func theBiggest() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let (small, large) = sizes(in: root)
        let medium = WidgetPictures(directory: root.url.appending(path: "systemMedium"), among: root.url)
        _ = await small.turn(from: [folder(pictures)], fitting: box)
        let wide = await medium.turn(from: [folder(pictures)], fitting: CGSize(width: 400, height: 200))

        let borrowed = large.last(from: [folder(pictures)], fitting: CGSize(width: 600, height: 600))

        #expect(file(borrowed) == file(wide))
    }

    @Test("A picture from other sources than are chosen now is not shown")
    func otherSources() async throws {
        let pictures = try ScratchFolder()
        let others = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let (small, large) = sizes(in: root)
        _ = await small.turn(from: [folder(pictures)], fitting: box)

        #expect(large.last(from: [folder(others)], fitting: CGSize(width: 600, height: 600)) == .noPhotos)
    }

    @Test("In the gallery, with no picture from any size, it shows the plain icon and not No Photos found")
    func galleryWithNothing() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let (small, large) = sizes(in: root)

        #expect(large.last(from: [folder(pictures)], fitting: box, inGallery: true) == .nothingChosen)

        let shown = await small.turn(from: [folder(pictures)], fitting: box)
        #expect(file(large.last(from: [folder(pictures)], fitting: box, inGallery: true)) == file(shown))
    }

    @Test("A placeholder shows the last picture put in the cache by any size, whatever its sources")
    func placeholderBorrows() async throws {
        let pictures = try ScratchFolder()
        let others = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        try others.picture("stamp.png", width: 800, height: 600)
        let (small, large) = sizes(in: root)
        let big = await large.turn(from: [folder(others)], fitting: CGSize(width: 600, height: 600))
        let latest = await small.turn(from: [folder(pictures)], fitting: box)
        // An hour apart, so the order does not rest on how fine the file
        // system's clock is.
        try written(big, at: start)
        try written(latest, at: start + 3600)

        let face = WidgetPictures.placeholder(in: root.url)

        #expect(file(latest) != nil)
        #expect(file(face) == file(latest))
    }

    /// Dates a picture's file as written at `date`.
    func written(_ face: WidgetFace.Content, at date: Date) throws {
        guard case .picture(let url) = face else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.setAttributes(
            [.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
    }

    @Test("With no picture from any size, a placeholder says No Photos found")
    func placeholderWithNothing() throws {
        let root = try ScratchFolder()

        #expect(WidgetPictures.placeholder(in: root.url) == .noPhotos)
        #expect(WidgetPictures.placeholder(in: root.url.appending(path: "not there")) == .noPhotos)
    }

    /// A photograph from Photos is copied beside the cache before it is
    /// shrunk, and the copy is deleted after. A process ended in between, as
    /// one is when it runs out of memory, leaves the copy behind.
    @Test("A wake deletes the copies of photographs a process left behind, at every size, and keeps the pictures")
    func leftCopies() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let (small, _) = sizes(in: root)
        let shown = await small.turn(from: [folder(pictures)], fitting: box)
        let manager = FileManager.default
        let deep = root.url.appending(path: "systemLarge/600x600/some sources")
        try manager.createDirectory(at: deep, withIntermediateDirectories: true)
        let left = [
            root.url.appending(path: "systemSmall/.photograph-\(UUID().uuidString)"),
            deep.appending(path: ".photograph-\(UUID().uuidString)"),
        ]
        for file in left { try Data(count: 1024).write(to: file) }

        let next = await small.turn(from: [folder(pictures)], fitting: box)

        for file in left { #expect(!manager.fileExists(atPath: file.path(percentEncoded: false))) }
        #expect(isPicture(next))
        #expect(file(small.last(from: [folder(pictures)], fitting: box)) == file(next))
        #expect(file(shown) != nil)
    }

    @Test("Its own last picture comes before another size's")
    func itsOwnFirst() async throws {
        let pictures = try ScratchFolder()
        let root = try ScratchFolder()
        try pictures.picture("coin.png", width: 800, height: 600)
        let (small, large) = sizes(in: root)
        _ = await small.turn(from: [folder(pictures)], fitting: box)
        let own = await large.turn(from: [folder(pictures)], fitting: CGSize(width: 600, height: 600))

        #expect(file(large.last(from: [folder(pictures)], fitting: CGSize(width: 600, height: 600))) == file(own))
    }
}
