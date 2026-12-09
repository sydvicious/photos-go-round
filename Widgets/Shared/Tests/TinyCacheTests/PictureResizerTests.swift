import CoreGraphics
import Foundation
import Testing

@testable import TinyCache

@Suite("Resizing a picture to fit a widget")
struct PictureResizerTests {

    @Test("A wide picture is shrunk until its width is the box's, and its height is inside it")
    func wideIntoSquare() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await PictureResizer().write(original, fitting: CGSize(width: 400, height: 400), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 400)
        #expect(size.height == 200)
    }

    @Test("A tall picture is shrunk until its height is the box's, and its width is inside it")
    func tallIntoWide() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("tall.jpg", width: 1000, height: 2000)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await PictureResizer().write(original, fitting: CGSize(width: 400, height: 200), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.height == 200)
        #expect(size.width == 100)
    }

    @Test("A picture smaller than the box is written at its own size, not enlarged")
    func smallIsNotEnlarged() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("small.png", width: 120, height: 90)
        let resized = scratch.url.appending(path: "resized.jpg")

        try await PictureResizer().write(original, fitting: CGSize(width: 400, height: 400), to: resized)

        let size = try #require(pixelSize(of: resized))
        #expect(size.width == 120)
        #expect(size.height == 90)
    }

    @Test("It reports what it read and what it wrote, in pixels and in bytes")
    func reportsTheResize() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.picture("wide.jpg", width: 2000, height: 1000)
        let resized = scratch.url.appending(path: "resized.jpg")

        let resize = try await PictureResizer().write(
            original, fitting: CGSize(width: 400, height: 400), to: resized)

        #expect(resize.originalType == "public.jpeg")
        #expect(resize.originalWidth == 2000)
        #expect(resize.originalHeight == 1000)
        #expect(resize.originalBytes == byteCount(of: original))
        #expect(resize.writtenWidth == 400)
        #expect(resize.writtenHeight == 200)
        #expect(resize.writtenBytes == byteCount(of: resized))
        #expect(resize.writtenBytes > 0)
    }

    @Test("A resize is said in a line: what was read, with its bytes, and what was written")
    func saidForAFile() {
        let resize = PictureResizer.Resize(
            originalType: "public.tiff", originalWidth: 6000, originalHeight: 4500,
            originalBytes: 54 * 1_048_576 + 104_858, writtenWidth: 438, writtenHeight: 328,
            writtenBytes: 41 * 1024 + 100)

        #expect(resize.said == "public.tiff 6000x4500, 54.1 MB → 438x328, 41 KB")
    }

    @Test("A photograph Photos handed over has no bytes of its own to say")
    func saidForAPhotograph() {
        let resize = PictureResizer.Resize(
            originalType: "photos", originalWidth: 4032, originalHeight: 3024, originalBytes: 0,
            writtenWidth: 1092, writtenHeight: 819, writtenBytes: 212 * 1024)

        #expect(resize.said == "photos 4032x3024 → 1092x819, 212 KB")
    }

    @Test("A file that is not a picture is an error, and nothing is written")
    func notAPicture() async throws {
        let scratch = try ScratchFolder()
        let original = try scratch.text("coin.jpg")
        let resized = scratch.url.appending(path: "resized.jpg")

        await #expect(throws: (any Error).self) {
            try await PictureResizer().write(original, fitting: CGSize(width: 400, height: 400), to: resized)
        }
        #expect(!FileManager.default.fileExists(atPath: resized.path(percentEncoded: false)))
    }
}
