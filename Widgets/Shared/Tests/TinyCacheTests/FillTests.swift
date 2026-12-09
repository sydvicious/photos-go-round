import CoreGraphics
import Foundation
import ImageIO
import PhotosGoRoundAgentAPI
import Testing
import UniformTypeIdentifiers

@testable import TinyCache

/// Writing a picture to fill a widget: shrunk until it covers the box, and
/// cropped about the middle to the box's shape. `Plans/Widget Settings.md`,
/// *The crop is made when the picture is written*.
@Suite("Resizing a picture to fill a widget")
struct FillTests {
    static let megabyte: Int64 = 1_048_576

    static func memory(held: Int64, of limit: Int64) -> @Sendable () -> Footprint.Reading? {
        {
            Footprint.Reading(
                footprint: held * megabyte, resident: held * megabyte, lifetimePeak: held * megabyte,
                left: (limit - held) * megabyte)
        }
    }


    let filling = PictureResizer(framing: .fill)
    let aboutTheMiddle = PictureResizer(framing: .fill, finding: { _ in .middle })

    @Test("A wide picture filling a square box is the box, cut from its middle")
    func wideIntoSquare() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await filling.write(original, fitting: CGSize(width: 400, height: 400), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 400)
        #expect(size.height == 400)
    }

    @Test("A tall picture filling a wide box is the box")
    func tallIntoWide() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("tall.jpg", width: 1000, height: 2000)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await filling.write(original, fitting: CGSize(width: 400, height: 200), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 400)
        #expect(size.height == 200)
    }

    @Test("A picture shrunk in bands is cropped as it is drawn")
    func inBands() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("large.png", width: 3000, height: 2000)
        let resized = scratch.url.appending(path: "resized.jpg")

        let resize = try await filling.write(original, fitting: CGSize(width: 200, height: 400), to: resized)

        #expect(resize.writtenWidth == 200)
        #expect(resize.writtenHeight == 400)
        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 200)
        #expect(size.height == 400)
    }

    /// A picture of four by four squares, each its own colour, filling a wide
    /// box and a tall one. What is written is the middle of the picture: its
    /// whole width in the wide box, its whole height in the tall one.
    ///
    /// **Which part, and not only what size.** A HEIC from Photos, shrunk in
    /// one piece, was written at the box's size and showed a small part of
    /// the photograph, much enlarged. On *Claude iPhone*, 2026-10-25.
    ///
    /// Told to crop about the middle: Vision finds a subject in the grid.
    @Test(
        "What is written is the middle of the picture, whatever its kind and however it is shrunk",
        arguments: [
            ("photo.heic", 4032, 3024), ("photo.jpg", 4032, 3024), ("photo.png", 800, 600),
            ("photo.png", 3000, 2250),
        ])
    func middleIsWritten(_ name: String, _ width: Int, _ height: Int) async throws {
        let scratch = try ScratchFolder()
        let original = scratch.url.appending(path: name)
        try writeGrid(to: original, width: width, height: height)

        // Wide: 4 by 3 covering 2 by 1 keeps rows from a sixth to five
        // sixths of the way down, and every column.
        let wide = scratch.url.appending(path: "wide.jpg")
        try await aboutTheMiddle.write(original, fitting: CGSize(width: 800, height: 400), to: wide)
        for (across, column) in [(0.125, 0), (0.375, 1), (0.625, 2), (0.875, 3)] {
            for (down, row) in [(0.05, 0), (0.3125, 1), (0.6875, 2), (0.95, 3)] {
                let found = try square(in: wide, across: across, down: down)
                #expect(
                    found == Square(column: column, row: row), "wide, \(across) across and \(down) down: \(found)")
            }
        }

        // Tall: 4 by 3 covering 1 by 2 keeps the middle 3/8 of its width,
        // from 0.31 to 0.69 across, and every row.
        let tall = scratch.url.appending(path: "tall.jpg")
        try await aboutTheMiddle.write(original, fitting: CGSize(width: 200, height: 400), to: tall)
        for (across, column) in [(0.05, 1), (0.95, 2)] {
            for (down, row) in [(0.125, 0), (0.375, 1), (0.625, 2), (0.875, 3)] {
                let found = try square(in: tall, across: across, down: down)
                #expect(
                    found == Square(column: column, row: row), "tall, \(across) across and \(down) down: \(found)")
            }
        }
    }

    @Test("A picture smaller than the box is cropped to its shape at its own size, not enlarged")
    func smallIsNotEnlarged() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("small.png", width: 120, height: 90)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await filling.write(original, fitting: CGSize(width: 400, height: 400), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 90)
        #expect(size.height == 90)
    }

    @Test("Actual Size writes what Fit does: the whole picture, fitted")
    func actualSizeIsFitted() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await PictureResizer(framing: .actualSize).write(
            original, fitting: CGSize(width: 400, height: 400), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 400)
        #expect(size.height == 200)
    }

    /// Decoded in one piece at 900 by 900: about 10 MB to fit a box 900 by
    /// 100, and 3 MB more to cover it, with 12 MB left. Syd, 2026-10-28, of a
    /// portrait photograph fitted into an Extra Large with Fill set: "when
    /// "fill" is set this should not happen", and "its precisely these
    /// portrait pics that need it the most". So it is covered at the largest
    /// size that fits what is left, and drawn larger where it is shown.
    @Test("One too large to cover at full size is covered smaller, in the box's shape, and never fitted")
    func coveredSmallerWhenCoveringIsTooLarge() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("square.png", width: 900, height: 900)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(
            memory: Self.memory(held: 10, of: 22), framing: .fill,
            finding: { _ in .middle })

        let resize = try await resizer.write(original, fitting: CGSize(width: 900, height: 100), to: resized)

        // The box's shape, nine to one, to the pixel.
        #expect(abs(resize.writtenWidth - 9 * resize.writtenHeight) <= 9)
        // Smaller than the box, and larger than the fitted picture's width.
        #expect(resize.writtenWidth < 900)
        #expect(resize.writtenWidth > 100)
    }

    @Test("Covering smaller takes the largest size that fits what is left")
    func coveredAsLargeAsFits() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("square.png", width: 900, height: 900)
        let box = CGSize(width: 900, height: 100)
        let tight = PictureResizer(
            memory: Self.memory(held: 10, of: 22), framing: .fill,
            finding: { _ in .middle })
        let roomier = PictureResizer(
            memory: Self.memory(held: 10, of: 23), framing: .fill,
            finding: { _ in .middle })

        let smaller = try await tight.write(original, fitting: box, to: scratch.url.appending(path: "a.jpg"))
        let larger = try await roomier.write(original, fitting: box, to: scratch.url.appending(path: "b.jpg"))

        #expect(larger.writtenWidth > smaller.writtenWidth)
    }

    /// An 800 by 600 PNG filling 200 by 400 is reckoned at about 9 MB, and
    /// Vision at `PictureResizer.visionNeeds` more. Two processes on Syd's
    /// phone were ended asking Vision on top of a large fill, 2026-10-25.
    @Test(
        "Vision is asked only when it fits in what is left; otherwise the crop is about the middle",
        arguments: [(left: 20 as Int64, asked: false), (left: 30, asked: true)])
    func visionOnlyWhenItFits(_ left: Int64, _ asked: Bool) async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("photo.png", width: 800, height: 600)
        let resized = scratch.url.appending(path: "resized.jpg")
        let calls = Collected<Bool>()
        let resizer = PictureResizer(
            memory: Self.memory(held: 10, of: 10 + left), framing: .fill,
            finding: { _ in
                calls.add(true)
                return .middle
            })

        let resize = try await resizer.write(original, fitting: CGSize(width: 200, height: 400), to: resized)

        #expect(resize.writtenWidth == 200)
        #expect(resize.writtenHeight == 400)
        #expect(!calls.values.isEmpty == asked)
    }

    @Test("Where the kernel tells of no limit, the same picture fills")
    func filledWithNoLimit() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("square.png", width: 900, height: 900)
        let resized = scratch.url.appending(path: "resized.jpg")
        let resizer = PictureResizer(memory: { nil }, framing: .fill)

        let resize = try await resizer.write(original, fitting: CGSize(width: 900, height: 100), to: resized)

        #expect(resize.writtenWidth == 900)
        #expect(resize.writtenHeight == 100)
    }

    // MARK: Toward faces, or else the subject

    /// A picture 1000 by 500 in a box twice as tall as it is wide: the crop is
    /// 250 by 500, and slides across.
    static let wide = (width: 1000, height: 500, box: CGSize(width: 200, height: 400))

    static func across(_ x: Double) -> CGRect { CGRect(x: x, y: 0, width: 250, height: 500) }

    static func face(from left: Double, to right: Double) -> CGRect {
        CGRect(x: left, y: 100, width: right - left, height: right - left)
    }

    func crop(toward focus: CropFocus) -> CGRect {
        PictureResizer.crop(ofWidth: Self.wide.width, height: Self.wide.height, shapedLike: Self.wide.box, toward: focus)
    }

    @Test("With neither faces nor a subject, the middle")
    func towardNothing() {
        #expect(crop(toward: .middle) == Self.across(375))
        #expect(crop(toward: .faces([])) == Self.across(375))
    }

    @Test("Centred on one face")
    func towardOneFace() {
        #expect(crop(toward: .faces([Self.face(from: 600, to: 700)])) == Self.across(525))
    }

    @Test("Kept inside the picture: a face at an edge takes the crop to that edge and no further")
    func keptInside() {
        #expect(crop(toward: .faces([Self.face(from: 50, to: 150)])) == Self.across(0))
        #expect(crop(toward: .faces([Self.face(from: 900, to: 990)])) == Self.across(750))
    }

    @Test("Faces that fit together are centred on together")
    func towardFacesThatFit() {
        #expect(
            crop(toward: .faces([Self.face(from: 300, to: 350), Self.face(from: 450, to: 500)]))
                == Self.across(275))
    }

    @Test("As many faces as it can hold: two close together over one far away")
    func towardMostFaces() {
        #expect(
            crop(toward: .faces([
                Self.face(from: 100, to: 150), Self.face(from: 600, to: 650), Self.face(from: 680, to: 730),
            ])) == Self.across(540))
    }

    @Test("Of faces held one at a time, the larger")
    func towardTheLargerFace() {
        #expect(
            crop(toward: .faces([Self.face(from: 700, to: 760), Self.face(from: 100, to: 200)]))
                == Self.across(25))
    }

    @Test("A face wider than the crop is centred on")
    func towardAFaceTooLarge() {
        #expect(crop(toward: .faces([Self.face(from: 300, to: 700)])) == Self.across(375))
    }

    @Test("Centred on the subject")
    func towardTheSubject() {
        #expect(crop(toward: .subject(CGRect(x: 700, y: 50, width: 200, height: 300))) == Self.across(675))
    }

    @Test("A tall picture in a wide box slides down")
    func slidesDown() {
        #expect(
            PictureResizer.crop(
                ofWidth: 500, height: 1000, shapedLike: CGSize(width: 400, height: 200),
                toward: .faces([CGRect(x: 200, y: 800, width: 100, height: 100)]))
                == CGRect(x: 0, y: 725, width: 500, height: 250))
    }

    /// A grey picture 800 by 600 with one bright square, a little left of the
    /// middle. Filling a box twice as tall as it is wide, the middle would
    /// leave the square out. What Vision would find is handed over: a grey
    /// square is not a photograph, and Vision found it no subject, or one
    /// six times its width, 2026-10-25.
    @Test("Filled, a picture is cropped toward what is found in it")
    func croppedTowardWhatIsFound() async throws {
        let scratch = try ScratchFolder()
        let original = scratch.url.appending(path: "subject.png")
        try writeSubject(to: original, width: 800, height: 600, at: CGRect(x: 100, y: 250, width: 100, height: 100))
        let resized = scratch.url.appending(path: "resized.jpg")
        // The square in the picture made to cover, at two thirds its size.
        let resizer = PictureResizer(
            framing: .fill,
            finding: { _ in .subject(CGRect(x: 67, y: 167, width: 66, height: 66)) })

        try await resizer.write(original, fitting: CGSize(width: 200, height: 400), to: resized)

        // The square is 100 to 200 across of 800: at two thirds the size,
        // 67 to 133 of the 533 the picture covers, all inside a crop 200
        // wide that starts at the left edge.
        #expect(try brightness(in: resized, across: 0.5, down: 0.5) > 0.9)
    }

    // MARK: Shrunk in bands, toward what a small copy shows

    /// The subject picture, 800 by 600, shrunk in bands because `bandsAbove`
    /// is low. Its square in the small copy, 512 by 384, is 64 to 128 across
    /// and 160 to 224 down.
    static let squareInTheSmallCopy = CGRect(x: 64, y: 160, width: 64, height: 64)

    @Test("Shrunk in bands, a picture is cropped toward what Vision finds in a small copy of it")
    func bandsTowardWhatVisionFinds() async throws {
        let scratch = try ScratchFolder()
        let original = scratch.url.appending(path: "subject.png")
        try writeSubject(to: original, width: 800, height: 600, at: CGRect(x: 100, y: 250, width: 100, height: 100))
        let resized = scratch.url.appending(path: "resized.jpg")
        let shown = Collected<CGSize>()
        let resizer = PictureResizer(
            bandsAbove: 1000, framing: .fill,
            finding: { image in
                shown.add(CGSize(width: image.width, height: image.height))
                return .subject(Self.squareInTheSmallCopy)
            })

        try await resizer.write(original, fitting: CGSize(width: 200, height: 400), to: resized)

        #expect(shown.values == [CGSize(width: 512, height: 384)])
        #expect(try brightness(in: resized, across: 0.5, down: 0.5) > 0.9)
    }

    /// Asked in bands, what is held while asking is the small copy: the
    /// shrink's bands are drawn afterwards. Left room for the copy and
    /// Vision, and for the shrink and the copy, but not for all three,
    /// Vision is asked. Syd, 2026-12-08.
    @Test("Asked in bands, the guard counts the small copy and not the shrink")
    func bandsCountOnlyTheCopy() async throws {
        let scratch = try ScratchFolder()
        let original = scratch.url.appending(path: "subject.png")
        try writeSubject(to: original, width: 800, height: 600, at: CGRect(x: 100, y: 250, width: 100, height: 100))
        let resized = scratch.url.appending(path: "resized.jpg")
        let shrink = PictureResizer().needs(type: "public.png", storedWidth: 800, storedHeight: 600, fraction: 1)
        let copy: Int64 = 512 * 384 * 4
        let left = PictureResizer.visionNeeds + copy + shrink / 2
        let calls = Collected<Bool>()
        let resizer = PictureResizer(
            bandsAbove: 1000,
            memory: { Footprint.Reading(footprint: 12 * Self.megabyte, resident: 12 * Self.megabyte, left: left) },
            framing: .fill,
            finding: { _ in
                calls.add(true)
                return .subject(Self.squareInTheSmallCopy)
            })

        try await resizer.write(original, fitting: CGSize(width: 200, height: 400), to: resized)

        #expect(calls.values == [true])
        #expect(try brightness(in: resized, across: 0.5, down: 0.5) > 0.9)
    }

    /// The preview reckons as a widget for what it shows, and asks against
    /// what the app itself has left. Here a widget's reading leaves no room
    /// for Vision, and the app's does.
    @Test("Asking against memory of its own, a resizer asks where its widget reckoning would not")
    func asksAgainstItsOwnMemory() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("photo.png", width: 800, height: 600)
        let resized = scratch.url.appending(path: "resized.jpg")
        let calls = Collected<Bool>()
        let resizer = PictureResizer(
            memory: Self.memory(held: 10, of: 20),
            askingMemory: Self.memory(held: 300, of: 3000), framing: .fill,
            finding: { _ in
                calls.add(true)
                return .middle
            })

        let resize = try await resizer.write(original, fitting: CGSize(width: 200, height: 400), to: resized)

        #expect(resize.writtenWidth == 200)
        #expect(resize.writtenHeight == 400)
        #expect(calls.values == [true])
    }

    /// The test process holds far more than an idle widget does, so a
    /// reading of more than `heldIdle` is the process's own.
    @Test("The preview's resizer asks against the process's own memory, framed or not")
    func thePreviewAsksAgainstTheApp() throws {
        for resizer in [PictureResizer.asAWidget, PictureResizer.asAWidget.framed(.fill)] {
            let asking = try #require(resizer.askingMemory)
            let reading = try #require(asking())
            #expect(reading.footprint > PictureResizer.heldIdle)
        }
    }

    @Test("What is found in a small copy lies on the picture drawn larger")
    func scaledUp() {
        let small = CGRect(x: 10, y: 20, width: 30, height: 40)
        let large = CGRect(x: 20, y: 60, width: 60, height: 120)
        #expect(CropFocus.subject(small).scaled(x: 2, y: 3) == .subject(large))
        #expect(CropFocus.faces([small, small]).scaled(x: 2, y: 3) == .faces([large, large]))
        #expect(CropFocus.middle.scaled(x: 2, y: 3) == .middle)
    }

    /// What Vision held in a widget, 8 to 23 MB on Syd's phone, 2026-10-25,
    /// asked of the whole picture made to cover the box. Syd, the same day:
    /// ask it of a smaller one.
    @Test("Vision is shown the picture no more than 512 pixels on its long side, and never enlarged")
    func visionIsShownLess() throws {
        let wide = try #require(CropFocus.shownToVision(try blankImage(width: 1049, height: 787)))
        #expect(wide.width == 512)
        #expect(wide.height == 384)
        let tall = try #require(CropFocus.shownToVision(try blankImage(width: 1049, height: 1697)))
        #expect(tall.width == 316)
        #expect(tall.height == 512)
        let small = try #require(CropFocus.shownToVision(try blankImage(width: 300, height: 200)))
        #expect(small.width == 300)
        #expect(small.height == 200)
    }

    @Test("Already the box's shape, all of it")
    func nothingToSlide() {
        #expect(
            PictureResizer.crop(
                ofWidth: 1014, height: 474, shapedLike: CGSize(width: 1014, height: 474),
                toward: .faces([CGRect(x: 0, y: 0, width: 100, height: 100)]))
                == CGRect(x: 0, y: 0, width: 1014, height: 474))
    }

    @Test("The middle of a picture in a box's shape: as large as it can be, and centred")
    func middle() {
        #expect(
            PictureResizer.middle(ofWidth: 1000, height: 500, shapedLike: CGSize(width: 400, height: 400))
                == CGRect(x: 250, y: 0, width: 500, height: 500))
        #expect(
            PictureResizer.middle(ofWidth: 100, height: 300, shapedLike: CGSize(width: 200, height: 100))
                == CGRect(x: 0, y: 125, width: 100, height: 50))
        // Already the box's shape: all of it.
        #expect(
            PictureResizer.middle(ofWidth: 1014, height: 474, shapedLike: CGSize(width: 1014, height: 474))
                == CGRect(x: 0, y: 0, width: 1014, height: 474))
    }

    /// Covering 900 by 100 with 900 by 900: 800,000 pixels beyond the fitted
    /// picture, and the crop, 90,000, drawn into a bitmap of its own.
    @Test(
        "A covering picture decoded in one piece is reckoned at what it holds beyond the fitted one, and its crop")
    func coveringNeedsMore() {
        let resizer = PictureResizer()
        let fitted = PictureResizer.Sized(width: 100, height: 100)
        let covering = PictureResizer.Sized(width: 900, height: 900)
        let crop = PictureResizer.Sized(width: 900, height: 100)
        let fitting = resizer.needs(type: "public.png", storedWidth: 900, storedHeight: 900, fraction: 1)

        #expect(
            resizer.needs(
                type: "public.png", storedWidth: 900, storedHeight: 900, fraction: 1, inBands: false,
                wanted: covering, fitted: fitted, cropped: crop) == fitting + 800_000 * 4 + 90_000 * 4)
        // In bands only the crop is drawn, so it needs what fitting does.
        #expect(
            resizer.needs(
                type: "public.png", storedWidth: 900, storedHeight: 900, fraction: 1, inBands: true,
                wanted: covering, fitted: fitted, cropped: crop) == fitting)
    }

    /// The Extra Large Portrait from a 5712 by 4284 HEIC on Syd's phone,
    /// 2026-10-25: covering 2263 by 1697 took the extension from 17 to 20 MB
    /// up to 51 to 54 MB before the crop was drawn, and three processes were
    /// ended drawing it. Reckoned at one copy of what covering adds, it was 32
    /// MB; at two, 44.
    @Test("A HEIC made to cover in one piece is reckoned at two copies of what covering adds, and its crop")
    func heicCoveringNeedsTwoCopies() {
        let resizer = PictureResizer()
        let fitted = PictureResizer.Sized(width: 1049, height: 787)
        let covering = PictureResizer.Sized(width: 2263, height: 1697)
        let crop = PictureResizer.Sized(width: 1049, height: 1697)
        let fitting = resizer.needs(type: "public.heic", storedWidth: 5712, storedHeight: 4284, fraction: 1)

        #expect(
            resizer.needs(
                type: "public.heic", storedWidth: 5712, storedHeight: 4284, fraction: 1, inBands: false,
                wanted: covering, fitted: fitted, cropped: crop)
                == fitting + Int64(covering.pixels - fitted.pixels) * 4 * 2 + Int64(crop.pixels) * 4)
    }

    @Test("The line before a fill says what it is cropped to")
    func saysTheCrop() {
        #expect(
            PictureResizer.starting(
                "public.jpeg", width: 3000, height: 4000, toWidth: 1014, height: 1352, inBands: true,
                fraction: 2, needing: 14 * Self.megabyte, croppedTo: (width: 1014, height: 474))
                == "shrinking public.jpeg 3000x4000 to 1014x1352, cropped to 1014x474, in bands at 1/2, "
                + "reckoned at 14 MB")
    }
}

/// Which of the grid's squares a colour is: red counts the columns and green
/// the rows. Each is one of four levels, kept off black and full colour so
/// that compressing the picture never moves one level into the next.
struct Square: Equatable, CustomStringConvertible {
    let column: Int
    let row: Int

    var description: String { "column \(column), row \(row)" }
}

/// Writes a picture of four by four squares, counted from the top left, each
/// told apart by its red and green. A HEIC, a PNG or a JPEG by its name.
func writeGrid(to file: URL, width: Int, height: Int) throws {
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PictureNotWritten() }
    let side = (width: Double(width) / 4, height: Double(height) / 4)
    for column in 0..<4 {
        for row in 0..<4 {
            context.setFillColor(
                CGColor(red: level(column), green: level(row), blue: 0.5, alpha: 1))
            // A bitmap counts up from its bottom row.
            context.fill(
                CGRect(
                    x: Double(column) * side.width, y: Double(3 - row) * side.height, width: side.width,
                    height: side.height))
        }
    }
    let type = UTType(filenameExtension: file.pathExtension.lowercased()) ?? .jpeg
    guard
        let image = context.makeImage(),
        let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil)
    else { throw PictureNotWritten() }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw PictureNotWritten() }
}

/// The grid square at a point of the picture in `file`, given as fractions of
/// its width and height from the top left.
func square(in file: URL, across: Double, down: Double) throws -> Square {
    guard
        let source = CGImageSourceCreateWithURL(file as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PictureNotWritten() }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let data = context.data else { throw PictureNotWritten() }
    // A bitmap's first row in memory is its top one.
    let x = min(image.width - 1, Int(across * Double(image.width)))
    let y = min(image.height - 1, Int(down * Double(image.height)))
    let pixel = data.advanced(by: y * image.width * 4 + x * 4).assumingMemoryBound(to: UInt8.self)
    return Square(column: step(pixel[0]), row: step(pixel[1]))
}

/// One of four levels of a colour, from 0.15 to 0.85.
func level(_ step: Int) -> Double { 0.15 + 0.7 * Double(step) / 3 }

/// Which of the four levels a colour, read back, is nearest.
func step(_ value: UInt8) -> Int { Int(((Double(value) / 255 - 0.15) / 0.7 * 3).rounded()) }

/// Writes a grey picture with one white square at `square`, counted from the
/// top left. A HEIC, a PNG or a JPEG by its name.
func writeSubject(to file: URL, width: Int, height: Int, at square: CGRect) throws {
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PictureNotWritten() }
    context.setFillColor(CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    // A bitmap counts up from its bottom row.
    context.fill(
        CGRect(x: square.minX, y: Double(height) - square.maxY, width: square.width, height: square.height))
    let type = UTType(filenameExtension: file.pathExtension.lowercased()) ?? .jpeg
    guard
        let image = context.makeImage(),
        let destination = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil)
    else { throw PictureNotWritten() }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw PictureNotWritten() }
}

/// How bright the picture in `file` is at a point, from 0 to 1, given as
/// fractions of its width and height from the top left.
func brightness(in file: URL, across: Double, down: Double) throws -> Double {
    guard
        let source = CGImageSourceCreateWithURL(file as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PictureNotWritten() }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard let data = context.data else { throw PictureNotWritten() }
    let x = min(image.width - 1, Int(across * Double(image.width)))
    let y = min(image.height - 1, Int(down * Double(image.height)))
    let pixel = data.advanced(by: y * image.width * 4 + x * 4).assumingMemoryBound(to: UInt8.self)
    return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / (3 * 255)
}

/// A grey picture of the given size, held in memory.
func blankImage(width: Int, height: Int) throws -> CGImage {
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw PictureNotWritten() }
    context.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { throw PictureNotWritten() }
    return image
}
