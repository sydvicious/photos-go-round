import CoreGraphics
import Foundation
import ImageIO
import PhotosGoRoundAgentAPI
import Testing

@testable import TinyCache

/// A picture is not started on when shrinking it would take more memory than
/// the extension has left: going over the limit is not an error it is handed,
/// the system ends it. `Plans/PGR Widgets - iOS.md`, *The guard*.
@Suite("A picture too large to shrink is passed over")
struct TooLargeTests {
    static let megabyte: Int64 = 1_048_576

    /// An iPad's extra large widget, in pixels.
    let box = CGSize(width: 1590, height: 756)

    /// What a process holding `held` megabytes of a limit of `limit` reads.
    static func memory(held: Int64, of limit: Int64) -> @Sendable () -> Footprint.Reading? {
        {
            Footprint.Reading(
                footprint: held * megabyte, resident: held * megabyte, lifetimePeak: held * megabyte,
                left: (limit - held) * megabyte)
        }
    }

    // MARK: What a shrink is reckoned to need

    /// What a JPEG in bands is reckoned at: 14 MB, as measured for the guard
    /// on iOS, and 16 MB on a Mac, where a 4000 by 3000 JPEG added 15.3 MB
    /// in a loaded test run, 2026-10-28. Syd, the same day: "You can split
    /// the estimate based on platform; we carefully measured the guard on
    /// iOS".
    #if os(macOS)
        static let jpegInBands: Int64 = 16 * megabyte
    #else
        static let jpegInBands: Int64 = 14 * megabyte
    #endif

    @Test("A JPEG in bands needs the same whatever its size")
    func aJPEGNeedsLittle() {
        let resizer = PictureResizer()
        let small = resizer.needs(type: "public.jpeg", storedWidth: 4000, storedHeight: 3000, fraction: 2)
        let largest = resizer.needs(type: "public.jpeg", storedWidth: 33280, storedHeight: 20395, fraction: 8)

        #expect(small == Self.jpegInBands)
        #expect(largest == Self.jpegInBands)
    }

    /// The three colour scans of 9920 by 12925 were shrunk at an eighth on
    /// an iPad, unguarded, 16 times, 2026-10-15: none added more than about
    /// 6 MB. `Plans/PGR Widgets - iOS.md`, *A scan at full colour*.
    @Test("A JPEG at full colour needs what any other JPEG does")
    func aFullColourJPEGNeedsLittle() {
        #expect(
            PictureResizer().needs(type: "public.jpeg", storedWidth: 9920, storedHeight: 12925, fraction: 8)
                == Self.jpegInBands)
    }

    @Test("A PNG or a TIFF needs the picture at the fraction it is decoded at, and a little more again than a JPEG")
    func aPNGNeedsItsDecoding() {
        let resizer = PictureResizer()

        // Four bytes a pixel, at a half each way.
        #expect(
            resizer.needs(type: "public.png", storedWidth: 4000, storedHeight: 3000, fraction: 2)
                == 4000 * 3000 * 4 / 4 + 14 * Self.megabyte)
        #expect(
            resizer.needs(type: "public.tiff", storedWidth: 16000, storedHeight: 12000, fraction: 8)
                == 16000 * 12000 * 4 / 64 + 14 * Self.megabyte)
    }

    @Test("A HEIC is shrunk in one piece, and needs the same whatever its size")
    func aHEICNeedsLittle() {
        let resizer = PictureResizer()

        #expect(!PictureResizer.shrinksInBands("public.heic", pixels: 48_000_000, above: 1_000_000))
        #expect(
            resizer.needs(type: "public.heic", storedWidth: 8064, storedHeight: 6048, fraction: 4)
                == 14 * Self.megabyte)
    }

    @Test("Every other kind is shrunk in bands once it is past a million pixels")
    func whatGoesInBands() {
        #expect(PictureResizer.shrinksInBands("public.jpeg", pixels: 12_000_000, above: 1_000_000))
        #expect(PictureResizer.shrinksInBands("public.png", pixels: 1_000_001, above: 1_000_000))
        #expect(!PictureResizer.shrinksInBands("public.jpeg", pixels: 800_000, above: 1_000_000))
    }

    // MARK: The fraction a picture is decoded at

    /// Two photographs from an iPhone ended an extension on an iPad in the
    /// night of 2026-10-12. Asked for at a quarter, each was decoded at its
    /// full size and made smaller afterwards: 48 MB for a strip that should
    /// have been two. At an eighth the same file is decoded at an eighth, and
    /// at its own size there is nothing to go wrong. `Plans/PGR Widgets -
    /// iOS.md`, *A JPEG at a half or a quarter*.
    /// A grey scan of 9920 by 12925 ended an iPad's extension at an eighth
    /// twice, 2026-10-14, drawn in one band: in two, a Mac takes less than
    /// 14 MB for one. `Plans/PGR Widgets - iOS.md`, *The iPad overnight
    /// with every source*.
    @Test("A grey JPEG is decoded at an eighth, as any other JPEG is")
    func aGreyJPEGAtAnEighth() {
        #expect(PictureResizer.fraction(of: 12925, for: 340, type: "public.jpeg") == 8)
    }

    @Test("A JPEG is decoded at an eighth where that is enough, and at its own size where it is not: never a half or a quarter")
    func aJPEGAtAnEighthOrWhole() {
        // The largest coin scan, for an iPad's extra large widget.
        #expect(PictureResizer.fraction(of: 33280, for: 1234, type: "public.jpeg") == 8)
        // Exactly enough at an eighth.
        #expect(PictureResizer.fraction(of: 8000, for: 1000, type: "public.jpeg") == 8)
        // The photograph that ended the extension: a quarter would have done.
        #expect(PictureResizer.fraction(of: 3660, for: 756, type: "public.jpeg") == 1)
        // A phone's ordinary photograph: a half would have done.
        #expect(PictureResizer.fraction(of: 4032, for: 1008, type: "public.jpeg") == 1)
    }

    @Test("Any other kind is decoded at the smallest of an eighth, a quarter and a half that is enough")
    func otherKindsAtAnyFraction() {
        #expect(PictureResizer.fraction(of: 4000, for: 1008, type: "public.png") == 2)
        #expect(PictureResizer.fraction(of: 6000, for: 1134, type: "public.tiff") == 4)
        #expect(PictureResizer.fraction(of: 16000, for: 1134, type: "public.png") == 8)
        #expect(PictureResizer.fraction(of: 1500, for: 1008, type: "public.png") == 1)
    }

    // MARK: Said before it starts

    /// A fetch's own line is written when the fetch ends, so a picture that
    /// ends the extension is named only by a line written before.
    @Test("What is about to be shrunk is said in a line: its kind and size, the size wanted, and the way")
    func saidBeforeItStarts() {
        let megabyte: Int64 = 1_048_576

        #expect(
            PictureResizer.starting(
                "public.jpeg", width: 3264, height: 2448, toWidth: 1008, height: 756,
                inBands: true, fraction: 2, needing: 12 * megabyte)
                == "shrinking public.jpeg 3264x2448 to 1008x756, in bands at 1/2, reckoned at 12 MB")
        #expect(
            PictureResizer.starting(
                "public.png", width: 900, height: 700, toWidth: 900, height: 700,
                inBands: false, fraction: 1, needing: 9 * megabyte)
                == "shrinking public.png 900x700 to 900x700, in one piece, reckoned at 9 MB")
        #expect(
            PictureResizer.starting(
                "public.tiff", width: 1500, height: 1200, toWidth: 1008, height: 806,
                inBands: true, fraction: 1, needing: 20 * megabyte)
                == "shrinking public.tiff 1500x1200 to 1008x806, in bands at full size, reckoned at 20 MB")
    }

    /// Syd, 2026-10-14: "it would be good to log titles if there, and
    /// filenames if there. capture dates are a bonus". The log could not say
    /// which photograph cost an iPad's widget 19 MB, and so it could not be
    /// found among 9,000 favorites.
    @Test("With a name and the day it was taken, the line says both, before the rest")
    func saidWithItsName() {
        #expect(
            PictureResizer.starting(
                "public.jpeg", width: 4000, height: 6000, toWidth: 227, height: 340,
                inBands: true, fraction: 8, needing: 14 * 1_048_576,
                named: "DSC_0815.JPG", taken: "2024-09-21 18:03")
                == "shrinking \u{201C}DSC_0815.JPG\u{201D}, taken 2024-09-21 18:03, public.jpeg 4000x6000 to 227x340, "
                + "in bands at 1/8, reckoned at 14 MB")
        #expect(
            PictureResizer.starting(
                "public.jpeg", width: 4000, height: 6000, toWidth: 227, height: 340,
                inBands: true, fraction: 8, needing: 14 * 1_048_576, named: "DSC_0815.JPG")
                == "shrinking \u{201C}DSC_0815.JPG\u{201D}, public.jpeg 4000x6000 to 227x340, "
                + "in bands at 1/8, reckoned at 14 MB")
    }

    @Test("When a picture was taken is read from its EXIF, to the minute")
    func takenFromEXIF() {
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:09:21 18:03:12"]
        ]

        #expect(PictureResizer.taken(in: properties) == "2024-09-21 18:03")
        #expect(PictureResizer.taken(in: [:]) == nil)
    }

    @Test("When a photograph from Photos was taken is said the same way, in the device's own time")
    func takenFromADate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let date = try #require(
            calendar.date(from: DateComponents(year: 2024, month: 9, day: 21, hour: 18, minute: 3)))

        #expect(PictureResizer.taken(date, in: calendar.timeZone) == "2024-09-21 18:03")
    }

    // MARK: Refusing

    @Test("A picture that could not be shrunk inside the limit by any wake is refused, and nothing is written")
    func refusedForGood() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.png", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(memory: Self.memory(held: 6, of: 22))

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: true)) {
            try await resizer.write(original, fitting: box, to: resized)
        }
        #expect(byteCount(of: resized) == nil)
    }

    /// An extension holds about 12 MB at rest once it has drawn and asked
    /// Photos, read on an iPad overnight, 2026-10-16: of 30 MB, a picture
    /// reckoned at more than 18 MB is never shown. Syd, the same day, of
    /// counting it so: "1". `Plans/PGR Widgets - iOS.md`, *The iPad
    /// overnight with every source*.
    @Test("A picture reckoned at more than 18 MB of a widget's 30 is refused for good")
    func refusedForGoodAboveEighteen() async throws {
        let scratch = try ScratchFolder()
        // Decoded at its own size: 6.1 MB, and 14 MB more.
        let original = try scratch.picture("wide.png", width: 1600, height: 1000)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(memory: Self.memory(held: 20, of: 30))

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: true)) {
            try await resizer.write(original, fitting: box, to: resized)
        }
    }

    @Test("One that an extension holding less could shrink is refused only for now")
    func refusedForNow() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.png", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(memory: Self.memory(held: 30, of: 44))

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: false)) {
            try await resizer.write(original, fitting: box, to: resized)
        }
    }

    @Test("A JPEG of the same size is shrunk in the same memory")
    func aJPEGIsNotRefused() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.jpg", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(memory: Self.memory(held: 6, of: 22))

        let resize = try await resizer.write(original, fitting: box, to: resized)

        #expect(resize.writtenHeight == 756)
    }

    @Test("Where the kernel tells of no limit, nothing is refused")
    func noLimitNoRefusal() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.png", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(memory: {
            Footprint.Reading(footprint: 900 * Self.megabyte, resident: 900 * Self.megabyte)
        })

        #expect(try await resizer.write(original, fitting: box, to: resized).writtenHeight == 756)
    }

    // MARK: As a widget would

    /// The app has gigabytes to shrink a picture in, and its preview is of a
    /// widget. Syd, 2026-10-12: "the preview should use the exact same
    /// methodology as the widgets".
    @Test("Judging as a widget would, a picture no widget could shrink is refused, whatever the process has")
    func asAWidgetRefuses() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.png", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: true)) {
            try await PictureResizer.asAWidget.write(original, fitting: box, to: resized)
        }
    }

    @Test("Judging as a widget would, a picture a widget can shrink is shrunk")
    func asAWidgetShrinks() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.jpg", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")

        #expect(try await PictureResizer.asAWidget.write(original, fitting: box, to: resized).writtenHeight == 756)
    }

    // MARK: Each kind, judged as a widget

    /// An iPad's large widget, in pixels.
    let large = CGSize(width: 757, height: 757)

    /// A TIFF is shrunk in bands at the fraction it can be decoded at, and
    /// needs the picture at that fraction: at the extra large widget's size
    /// a half, 26 MB, which no wake has; at the large widget's a quarter,
    /// 17 MB, which a wake at rest has. Syd, 2026-10-16, of PNG, TIFF and
    /// HEIC: "add the code for TIFF and HEIC with good unit tests".
    /// `Plans/PGR Widgets - iOS.md`, *The guard*.
    @Test("Judging as a widget would, a TIFF too large for the extra large widget is refused for good there")
    func aTIFFRefusedForTheExtraLarge() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("scan.tiff", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")

        await #expect(throws: PictureResizer.Failure.tooLarge(original, ever: true)) {
            try await PictureResizer.asAWidget.write(original, fitting: box, to: resized)
        }
        #expect(byteCount(of: resized) == nil)
    }

    @Test("Judging as a widget would, the same TIFF is shrunk for the large widget")
    func aTIFFShrunkForTheLarge() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("scan.tiff", width: 4000, height: 3000)
        let resized = scratch.url.appending(path: "resized.jpg")

        let resize = try await PictureResizer.asAWidget.write(original, fitting: large, to: resized)

        #expect(resize.originalType == "public.tiff")
        #expect(resize.writtenWidth == 757)
        #expect(resize.writtenHeight == 568)
        #expect(pixelSize(of: resized)?.width == 757)
    }

    /// A HEIC is shrunk in one piece, and needs 14 MB whatever its size, so
    /// a widget at rest can always start on one. Measured on a Mac up to 49
    /// million pixels.
    @Test("Judging as a widget would, a HEIC is shrunk for the extra large widget, in one piece")
    func aHEICShrunkForTheExtraLarge() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("photo.heic", width: 4032, height: 3024)
        let resized = scratch.url.appending(path: "resized.jpg")

        let resize = try await PictureResizer.asAWidget.write(original, fitting: box, to: resized)

        #expect(resize.originalType == "public.heic")
        #expect(resize.writtenHeight == 756)
        #expect(resize.writtenWidth == 1008)
        #expect(pixelSize(of: resized)?.height == 756)
    }

    @Test("A HEIC is reckoned at 14 MB however large, so no widget at rest refuses one")
    func aHEICNeverRefusedForGood() {
        let resizer = PictureResizer()
        let largest = resizer.needs(type: "public.heic", storedWidth: 12000, storedHeight: 9000, fraction: 8)

        #expect(largest == 14 * Self.megabyte)
        #expect(largest <= PictureResizer.widgetLimit - PictureResizer.heldIdle)
    }

    @Test("A folder of TIFFs too large for the widget passes each over for good, and says which")
    func aFolderOfTIFFsPassesOver() async throws {
        let scratch = try ScratchFolder()
        let first = try scratch.picture("pictures/one.tiff", width: 4000, height: 3000)
        let second = try scratch.picture("pictures/two.tif", width: 4000, height: 3000)
        let skipped = Collected<URL>()
        let source = FolderSource(
            folder: scratch.url.appending(path: "pictures"), resizer: .asAWidget,
            skipped: { skipped.add($0) })

        #expect(try await source.writePicture(fitting: box, to: scratch.url.appending(path: "resized.jpg")) == nil)
        #expect(
            Set(skipped.values.map(\.lastPathComponent)) == [first.lastPathComponent, second.lastPathComponent])
    }

    // MARK: Passing over

    @Test("A folder passes a refused picture over for another, and says so when no wake could show it")
    func aFolderPassesOver() async throws {
        let scratch = try ScratchFolder()
        let large = try scratch.picture("pictures/large.png", width: 4000, height: 3000)
        try scratch.picture("pictures/small.jpg", width: 800, height: 600)
        let skipped = Collected<URL>()
        let source = FolderSource(
            folder: scratch.url.appending(path: "pictures"),
            resizer: PictureResizer(memory: Self.memory(held: 6, of: 22)),
            skipped: { skipped.add($0) })

        // The two are tried in an order that is drawn each time: the large
        // one is missed every time once in a million runs. What is written
        // goes outside the folder, which is walked with its subfolders; in
        // it, each copy of the small one was one more to draw, and the large
        // one was missed once in 21 runs.
        for turn in 0..<20 {
            let resized = scratch.url.appending(path: "out/resized-\(turn).jpg")
            try FileManager.default.createDirectory(
                at: resized.deletingLastPathComponent(), withIntermediateDirectories: true)
            let resize = try #require(try await source.writePicture(fitting: box, to: resized))
            #expect(resize.originalWidth == 800)
        }
        #expect(!skipped.values.isEmpty)
        #expect(Set(skipped.values.map(\.lastPathComponent)) == [large.lastPathComponent])
    }

    @Test("One refused only for now is passed over and nothing is said")
    func aFolderSaysNothingForNow() async throws {
        let scratch = try ScratchFolder()
        try scratch.picture("pictures/large.png", width: 4000, height: 3000)
        let skipped = Collected<URL>()
        let source = FolderSource(
            folder: scratch.url.appending(path: "pictures"),
            resizer: PictureResizer(memory: Self.memory(held: 30, of: 44)),
            skipped: { skipped.add($0) })

        #expect(try await source.writePicture(fitting: box, to: scratch.url.appending(path: "resized.jpg")) == nil)
        #expect(skipped.values.isEmpty)
    }

    @Test("Gone through for a picture, a folder passes a refused one over too")
    func goingThroughPassesOver() async throws {
        let scratch = try ScratchFolder()
        try scratch.picture("pictures/large.png", width: 4000, height: 3000)
        let skipped = Collected<URL>()
        let source = FolderSource(
            folder: scratch.url.appending(path: "pictures"),
            resizer: PictureResizer(memory: Self.memory(held: 6, of: 22)),
            skipped: { skipped.add($0) })

        let resized = scratch.url.appending(path: "resized.jpg")
        #expect(try await source.writePictureGoingThrough(fitting: box, to: resized) == nil)
        #expect(skipped.values.count == 1)
    }

    @Test("A file chosen by itself and refused gives no picture, and says so")
    func aFileGivesNone() async throws {
        let scratch = try ScratchFolder()
        let large = try scratch.picture("large.png", width: 4000, height: 3000)
        let skipped = Collected<URL>()
        let source = FileSource(
            file: large, resizer: PictureResizer(memory: Self.memory(held: 6, of: 22)),
            skipped: { skipped.add($0) })

        #expect(try await source.writePicture(fitting: box, to: scratch.url.appending(path: "resized.jpg")) == nil)
        #expect(skipped.values == [large])
    }
}
